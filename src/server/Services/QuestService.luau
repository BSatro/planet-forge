--!strict
-- QuestService — owner: Live Gameplay. Daily + weekly quests (INTERFACES §11), server-authoritative.
--   * state lives in the profile (profile.quests, repaired by ProfileSchema via QuestRules.reconcile) and reaches
--     the owning client inside Profile_Snapshot (`quests` = QuestRules.view), so the HUD updates live
--   * progress comes ONLY from committed server events: harvest captures, reactions, sells, credits earned,
--     completed rifts, cosmic-event rewards (WorldEventService.RewardGranted: the rewarding instance counts once).
--     Clients send nothing but "claim quest N".
--   * rewards go through EconomyService with reason "Quest" (credits) + GrantXp; a failed grant undoes the claim
--   * period rollover (00:00 UTC / Monday 00:00 UTC) is checked on load, before every claim and every 30 s;
--     finished-but-unclaimed quests of an expired period are granted automatically
--   * 2026-11-30 (retention #1/#2): DAILY LOGIN STREAK (profile.login, pure rules in Quests/LoginStreak): advances
--     on the first sight of a new UTC day (join or the 30 s rollover check), claimed once per day; a reward not
--     claimed that day is LOST (owner decision 2026-11-30, no automatic payout); rewards credits / materials /
--     catalysts / one-time cosmetics (reason "Streak"); StreakClaimed feeds the Week Warrior badge
--     (AchievementService). STARTER quests (period "once") seeded from what the profile already did.
--     Quest rewards may include materials / catalysts. New metrics: matter, rare, hub, stage.
-- Remote: Quest_Action {requestId, action = "claim", period = "day"|"week"|"once", index} -> Action_Result
--         Quest_Action {requestId, action = "streak"} -> Action_Result data { day, streak, credits, cosmetic?, ... }
--         (RemoteGuard default rate limit). Signals: QuestCompleted(player, kind, id), QuestClaimed(player, kind, id,
--         auto), StreakClaimed(player, trackDay, streak, auto).
-- Studio only: ServerStorage.PF_QuestHook (BindableFunction) for tests: state / raw / progress / offset / reset /
--         streak / setStreak.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.PF_Shared
local Signal = require(Shared.Util.Signal)
local QuestConfig = require(Shared.Quests.QuestConfig)
local QuestRules = require(Shared.Quests.QuestRules)
local LoginStreak = require(Shared.Quests.LoginStreak)
local HarvestConfig = require(Shared.Config.HarvestConfig)
local ItemCatalog = require(Shared.Config.ItemCatalog)
local RemoteGuard = require(script.Parent.Parent.Net.RemoteGuard)
local ProfileService = require(script.Parent.ProfileService)
local EconomyService = require(script.Parent.EconomyService)
local HarvestService = require(script.Parent.HarvestService)
local EvolutionService = require(script.Parent.EvolutionService)
local WorldEventService = require(script.Parent.WorldEventService)
local CharacterService = require(script.Parent.CharacterService)

local QuestService = {}
QuestService.QuestCompleted = Signal.new() -- (player, kind, questId)
QuestService.QuestClaimed = Signal.new() -- (player, kind, questId, auto: boolean)
QuestService.StreakClaimed = Signal.new() -- (player, trackDay, streak, auto: boolean)

local clockOffset = 0 -- Studio tests only (PF_QuestHook "offset")
local lastExpeditions: { [Player]: number } = {}

local function now(): number
	return os.time() + clockOffset
end

local function stateOf(player: Player): any
	local d = ProfileService:GetData(player)
	if not d then
		return nil, nil
	end
	if type(d.quests) ~= "table" then
		d.quests = QuestRules.reconcile(nil)
	end
	return d.quests, d
end

-- transaction for credits + optional materials / catalysts (config tables are copied, never handed out)
local function rewardTx(credits: number, materials: any?, catalysts: any?): any
	local tx: any = { currencies = { Credits = credits } }
	if type(materials) == "table" then
		tx.materials = table.clone(materials)
	end
	if type(catalysts) == "table" then
		tx.catalysts = table.clone(catalysts)
	end
	return tx
end

local function grant(player: Player, r: QuestRules.Reward, auto: boolean): (boolean, string)
	local ok, code = EconomyService:Transact(player, rewardTx(r.credits, r.materials, r.catalysts), "Quest", { overflow = "clamp" })
	if not ok then
		warn(string.format("[PF][Quest] %s: %s reward not granted (%s)", player.Name, r.id, tostring(code)))
		return false, code
	end
	EconomyService:GrantXp(player, r.xp, "Quest")
	QuestService.QuestClaimed:Fire(player, r.kind, r.id, auto)
	return true, "OK"
end

-- what the profile already did (starter quests are credited for it): capture / reaction / stage / rift counts
local function facts(d: any): { [string]: number }
	local reactions = 0
	if type(d.reactions) == "table" then
		for _, rec in d.reactions do
			if type(rec) == "table" and (rec.n or 0) > 0 then
				reactions += 1
			end
		end
	end
	return {
		capture = if type(d.stats) == "table" then d.stats.harvests or 0 else 0,
		reaction = reactions,
		stage = if type(d.planet) == "table" then d.planet.stage or 0 else 0,
		rift = if type(d.expeditions) == "table" then d.expeditions.totalCompleted or 0 else 0,
	}
end

local function loginOf(d: any): any
	if type(d.login) ~= "table" then
		d.login = LoginStreak.reconcile(nil)
	end
	return d.login
end

-- Pays a streak reward: credits + items in one transaction (reason "Streak"), then the one-time cosmetic
-- (already owned -> DUPLICATE_CREDITS instead, decided before the transaction).
local function grantStreak(player: Player, d: any, r: LoginStreak.Reward, n: number, auto: boolean): (boolean, string, any?)
	local credits = r.credits
	local cosmetic, duplicate = nil, false
	if r.cosmetic and ItemCatalog.COSMETICS[r.cosmetic] then
		if type(d.cosmetics) == "table" and d.cosmetics[r.cosmetic] == nil then
			cosmetic = r.cosmetic
		else
			duplicate = true
			credits += LoginStreak.DUPLICATE_CREDITS
		end
	end
	local ok, code = EconomyService:Transact(player, rewardTx(credits, r.materials, r.catalysts), "Streak", { overflow = "clamp" })
	if not ok then
		warn(string.format("[PF][Streak] %s: day %d reward not granted (%s)", player.Name, LoginStreak.trackDay(n), tostring(code)))
		return false, code, nil
	end
	if cosmetic then
		d.cosmetics[cosmetic] = now()
		ProfileService:MarkChanged(player, "cosmetics")
	end
	if r.xp and r.xp > 0 then
		EconomyService:GrantXp(player, r.xp, "Streak")
	end
	QuestService.StreakClaimed:Fire(player, LoginStreak.trackDay(n), n, auto)
	return true, "OK", { day = LoginStreak.trackDay(n), streak = n, credits = credits, materials = r.materials, catalysts = r.catalysts, cosmetic = cosmetic, duplicate = duplicate }
end

-- Rolls periods over (granting finished-but-unclaimed quests of expired periods), adds starter quests and
-- advances the login streak (an unclaimed earlier streak reward is lost). Returns the quest state.
local function ensure(player: Player): any
	local s, d = stateOf(player)
	if not s then
		return nil
	end
	local rolled, changed = QuestRules.ensure(s, player.UserId, now(), d.level or 1)
	if QuestRules.ensureOnce(s, facts(d)) then
		changed = true
	end
	for _, r in rolled do
		grant(player, r, true)
	end
	if changed or #rolled > 0 then
		ProfileService:MarkChanged(player, "quests")
	end
	if LoginStreak.ensure(loginOf(d), now()) then
		ProfileService:MarkChanged(player, "login")
	end
	return s
end

local function addProgress(player: Player, metric: string, amount: number)
	local s = ensure(player)
	if not s then
		return
	end
	local done, changed = QuestRules.progress(s, metric, amount)
	if changed then
		ProfileService:MarkChanged(player, "quests")
	end
	for _, q in done do
		QuestService.QuestCompleted:Fire(player, q.kind, q.id)
	end
end

function QuestService:Claim(player: Player, kind: any, index: any): (boolean, string, any?)
	local s = ensure(player)
	if not s then
		return false, "NOT_READY", nil
	end
	local ok, code, reward = QuestRules.claim(s, kind, index, now())
	if not ok or not reward then
		return false, code, nil
	end
	local granted, gcode = grant(player, reward, false)
	if not granted then
		QuestRules.unclaim(s, kind, index)
		return false, gcode, nil
	end
	ProfileService:MarkChanged(player, "quests")
	return true, "OK", { id = reward.id, credits = reward.credits, xp = reward.xp, materials = reward.materials, catalysts = reward.catalysts }
end

-- Claims today's login-streak reward. Returns ok, code, data.
function QuestService:ClaimStreak(player: Player): (boolean, string, any?)
	local s = ensure(player)
	local d = ProfileService:GetData(player)
	if not s or not d then
		return false, "NOT_READY", nil
	end
	local login = loginOf(d)
	local ok, code, reward, prev = LoginStreak.claim(login, now())
	if not ok or not reward then
		return false, code, nil
	end
	local granted, gcode, data = grantStreak(player, d, reward, login.n, false)
	if not granted then
		LoginStreak.unclaim(login, prev :: number)
		return false, gcode, nil
	end
	ProfileService:MarkChanged(player, "login")
	return true, "OK", data
end

function QuestService:View(player: Player): any
	local s = ensure(player)
	return QuestRules.view(s, now())
end

function QuestService:Init() end

function QuestService:Start()
	ProfileService.ProfileLoaded:Connect(function(player: Player)
		local _, d = stateOf(player)
		lastExpeditions[player] = if d and d.expeditions then d.expeditions.totalCompleted or 0 else 0
		ensure(player)
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		lastExpeditions[player] = nil
	end)
	for _, player in ProfileService:GetLoadedPlayers() do
		local _, d = stateOf(player)
		lastExpeditions[player] = if d and d.expeditions then d.expeditions.totalCompleted or 0 else 0
		ensure(player)
	end

	HarvestService.CaptureCompleted:Connect(function(player: Player, info: any)
		addProgress(player, "capture", 1)
		if type(info) == "table" then
			if info.quality == "perfect" then
				addProgress(player, "perfect", 1)
			end
			if type(info.amount) == "number" and info.amount > 0 then
				addProgress(player, "matter", info.amount)
			end
			local rar = HarvestConfig.RARITIES[info.rarity]
			if rar and rar.order >= HarvestConfig.RARITIES.uncommon.order then
				addProgress(player, "rare", 1)
			end
		end
	end)
	EvolutionService.ReactionCompleted:Connect(function(player: Player)
		addProgress(player, "reaction", 1)
	end)
	EvolutionService.StageChanged:Connect(function(player: Player, before: number, after: number)
		if type(before) == "number" and type(after) == "number" and after > before then
			addProgress(player, "stage", after - before)
		end
	end)
	CharacterService.Warped:Connect(function(player: Player, destination: any)
		if destination == "station" then
			addProgress(player, "hub", 1)
		end
	end)
	EconomyService.TransactionCompleted:Connect(function(player: Player, reason: string, applied: any)
		if type(applied) ~= "table" then
			return
		end
		if reason == "Sell" and type(applied.materials) == "table" then
			local sold = 0
			for _, v in applied.materials do
				if type(v) == "number" and v < 0 then
					sold -= v
				end
			end
			addProgress(player, "sell", sold)
		end
		local credits = type(applied.currencies) == "table" and applied.currencies.Credits
		if type(credits) == "number" and credits > 0 and reason ~= "Quest" and reason ~= "Dev" and reason ~= "Streak" then
			addProgress(player, "earn", credits)
		end
	end)
	-- cosmic events: the event instance that actually rewarded the player counts once (not every event running)
	WorldEventService.RewardGranted:Connect(function(player: Player, instanceId: string)
		local s = ensure(player)
		if s and QuestRules.recordEvent(s, instanceId) then
			addProgress(player, "event", 1)
		end
	end)
	-- completed rifts: InventoryService:RecordExpedition raises expeditions.totalCompleted (completed runs only)
	ProfileService.ProfileChanged:Connect(function(player: Player, section: string?)
		if section == "quests" then
			return
		end
		local d = ProfileService:GetData(player)
		local total = d and d.expeditions and d.expeditions.totalCompleted
		local last = lastExpeditions[player]
		if type(total) == "number" and last ~= nil and total > last then
			lastExpeditions[player] = total
			addProgress(player, "rift", total - last)
		end
	end)

	RemoteGuard.bind("Quest_Action", function(player: Player, payload: any)
		if payload.action == "claim" then
			return QuestService:Claim(player, payload.period, payload.index)
		elseif payload.action == "streak" then
			return QuestService:ClaimStreak(player)
		end
		return false, "INVALID_PAYLOAD"
	end)

	-- midnight / Monday rollover for players who stay online
	task.spawn(function()
		while true do
			task.wait(QuestConfig.ROLLOVER_CHECK_SECONDS)
			for _, player in ProfileService:GetLoadedPlayers() do
				pcall(ensure, player)
			end
		end
	end)

	if RunService:IsStudio() then
		local hook = (ServerStorage:FindFirstChild("PF_QuestHook") :: BindableFunction?) or Instance.new("BindableFunction")
		hook.Name = "PF_QuestHook"
		hook.Archivable = false
		hook.OnInvoke = function(cmd: string, userId: number?, arg: any): any
			if cmd == "offset" then
				clockOffset = tonumber(arg) or 0
				return clockOffset
			end
			local player = userId and Players:GetPlayerByUserId(userId)
			if not player then
				return { error = "NO_PLAYER" }
			end
			if cmd == "state" then
				return QuestService:View(player)
			elseif cmd == "raw" then
				return (stateOf(player))
			elseif cmd == "progress" then
				addProgress(player, arg.metric, arg.amount)
				return QuestService:View(player)
			elseif cmd == "reset" then
				local _, d = stateOf(player)
				d.quests = QuestRules.reconcile(nil)
				return QuestService:View(player)
			elseif cmd == "streak" then
				local d = ProfileService:GetData(player)
				return d and table.clone(loginOf(d))
			elseif cmd == "setStreak" then
				local d = ProfileService:GetData(player)
				if d and type(arg) == "table" then
					d.login = LoginStreak.reconcile(table.clone(arg))
					ProfileService:MarkChanged(player, "login")
				end
				return d and table.clone(d.login)
			end
			return { error = "UNKNOWN_COMMAND" }
		end
		hook.Parent = ServerStorage
	end
end

return QuestService
