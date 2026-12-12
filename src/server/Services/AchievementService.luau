--!strict
-- AchievementService — owner: Live Gameplay. Roblox Badges (retention feature #3, 2026-11-30; INTERFACES §12).
--   * which badges exist, their Creator Hub ids and conditions: PF_Shared/Config/BadgesConfig (id 0 = not configured
--     = silent no-op, never called, never advertised)
--   * SERVER ONLY, no remotes: a badge is checked from the server-side profile or a committed server event:
--       First World Forged / Terraformer / Advanced World  planet stage >= 1 / 3 / 4   (EvolutionService.StageChanged)
--       Cosmic Collector  15 reactions discovered in the Codex                       (EvolutionService.ReactionCompleted)
--       Rift Master       a completed rift run (InventoryService:RecordExpedition -> ProfileChanged "expeditions")
--       Solar Survivor    SOLAR_SURVIVOR_SECONDS on a planet while a Solar Storm is active (WorldEventService signals;
--                         "on a planet" = in a planet world, not in a rift, alive, near that planet)
--       Week Warrior      paid together with a login-streak payout at streak >= 7 (QuestService.StreakClaimed)
--     Every condition is also re-checked when the profile loads, so a badge whose id is filled in later, or whose
--     award call failed, is still awarded.
--   * BadgeService:AwardBadge runs in pcall; profile.badgesAwarded[tostring(id)] = time stops repeat calls (only set
--     after Roblox confirms the badge: AwardBadge true, or UserHasBadgeAsync true). A failed call is retried at the
--     next check. Event badges are remembered in profile.badgesEarned[key] = time.
--   * BadgeAwarded(player, key, badgeId) -> TelemetryService custom event "BadgeEarned"
-- Studio only: ServerStorage.PF_BadgeHook (BindableFunction) for tests: mock / real / ids / fail / calls / state /
--   check / earn / reset (the mock replaces BadgeService, so tests never award real badges).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")
local BadgeService = game:GetService("BadgeService")

local Shared = ReplicatedStorage.PF_Shared
local Signal = require(Shared.Util.Signal)
local BadgesConfig = require(Shared.Config.BadgesConfig)
local WorldLayout = require(Shared.Config.WorldLayout)
local ProfileService = require(script.Parent.ProfileService)
local EvolutionService = require(script.Parent.EvolutionService)
local CharacterService = require(script.Parent.CharacterService)
local RiftService = require(script.Parent.RiftService)
local WorldEventService = require(script.Parent.WorldEventService)
local QuestService = require(script.Parent.QuestService)

local AchievementService = {}
AchievementService.BadgeAwarded = Signal.new() -- (player, badgeKey, badgeId) after Roblox confirmed the badge

local STORM_TICK = 2 -- seconds between Solar Survivor checks while a storm is active

-- Roblox backend; Studio tests swap in a recording mock through PF_BadgeHook.
local realBackend = {
	award = function(userId: number, id: number): boolean
		return BadgeService:AwardBadge(userId, id)
	end,
	has = function(userId: number, id: number): boolean
		return BadgeService:UserHasBadgeAsync(userId, id)
	end,
}
local backend: any = realBackend
local idOverride: { [string]: number }? = nil -- Studio tests only (key -> test id)

local running: { [Player]: boolean } = {}
local dirty: { [Player]: boolean } = {}
local warned: { [string]: boolean } = {}
local stormSeconds: { [Player]: number } = {}
local stormInstance: string? = nil

local function sections(d: any): ({ [string]: number }, { [string]: number })
	if type(d.badgesAwarded) ~= "table" then
		d.badgesAwarded = {}
	end
	if type(d.badgesEarned) ~= "table" then
		d.badgesEarned = {}
	end
	return d.badgesAwarded, d.badgesEarned
end

-- One award attempt. Marks the badge only once Roblox confirms the player has it.
local function tryAward(player: Player, d: any, b: BadgesConfig.Badge, id: number)
	local ok, res = pcall(backend.award, player.UserId, id)
	local got = ok and res == true
	if ok and not got then
		-- false = already owned, disabled, or not this experience's badge: only "owned" counts as done
		local ok2, has = pcall(backend.has, player.UserId, id)
		got = ok2 and has == true
	end
	if not ok then
		local k = b.key .. ":" .. tostring(id)
		if not warned[k] then
			warned[k] = true
			warn(string.format("[PF][Badges] %s (%d) not awarded yet, will retry: %s", b.key, id, tostring(res)))
		end
	end
	if got and ProfileService:GetData(player) == d then
		local awarded = sections(d)
		if awarded[tostring(id)] == nil then
			awarded[tostring(id)] = os.time()
			ProfileService:MarkChanged(player, "badges")
			AchievementService.BadgeAwarded:Fire(player, b.key, id)
		end
	end
end

-- Awards every due badge for this player. Serialized per player (AwardBadge yields); a check requested while one
-- runs is folded into one more pass.
local function check(player: Player)
	if running[player] then
		dirty[player] = true
		return
	end
	running[player] = true
	task.spawn(function()
		repeat
			dirty[player] = nil
			local d = ProfileService:GetData(player)
			if not d then
				break
			end
			local awarded, earned = sections(d)
			for _, b in BadgesConfig.due(d, awarded, earned, idOverride) do
				if player.Parent ~= Players then
					break
				end
				tryAward(player, d, b, BadgesConfig.idOf(b, idOverride))
			end
		until not dirty[player]
		running[player] = nil
	end)
end

-- Records an event badge as earned (even while its id is still 0) and awards what is due.
local function earn(player: Player, key: string)
	local d = ProfileService:GetData(player)
	if not d or not BadgesConfig.BY_KEY[key] then
		return
	end
	local _, earned = sections(d)
	if earned[key] == nil then
		earned[key] = os.time()
		ProfileService:MarkChanged(player, "badges")
	end
	check(player)
end

local function onPlanet(player: Player): boolean
	local okRun, run = pcall(RiftService.GetRun, RiftService, player)
	if not okRun or run ~= nil then
		return false
	end
	local target = CharacterService:GetSpawnTarget(player)
	if type(target) ~= "number" then
		return false -- THE FORGE hub or nowhere yet
	end
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not hum or hum.Health <= 0 or not root or not root:IsA("BasePart") then
		return false
	end
	local okC, centre = pcall(WorldLayout.getSlotCenter, target)
	if not okC then
		return false
	end
	local world = Workspace:FindFirstChild("PF_World")
	local planets = world and world:FindFirstChild("Planets")
	local model = planets and planets:FindFirstChild("Slot_" .. target)
	local r = model and model:GetAttribute("PFRadius")
	local radius = if type(r) == "number" and r > 0 then r else WorldLayout.PLANET_RADIUS
	return BadgesConfig.isOnPlanet(((root :: BasePart).Position - centre).Magnitude, radius)
end

-- Solar Survivor: time on a planet during one active storm; reaching the threshold earns the badge.
local function trackStorm(instanceId: string)
	if stormInstance == instanceId then
		return
	end
	stormInstance = instanceId
	table.clear(stormSeconds)
	task.spawn(function()
		local last = os.clock()
		while stormInstance == instanceId and WorldEventService:IsActive("SolarStorm") do
			task.wait(STORM_TICK)
			local t = os.clock()
			local dt = math.min(t - last, STORM_TICK * 2)
			last = t
			for _, p in ProfileService:GetLoadedPlayers() do
				local ok, on = pcall(onPlanet, p)
				if ok and on then
					stormSeconds[p] = (stormSeconds[p] or 0) + dt
					if stormSeconds[p] >= BadgesConfig.SOLAR_SURVIVOR_SECONDS then
						local d = ProfileService:GetData(p)
						if d and not (type(d.badgesEarned) == "table" and d.badgesEarned.SolarSurvivor) then
							earn(p, "SolarSurvivor")
						end
					end
				end
			end
		end
		if stormInstance == instanceId then
			stormInstance = nil
		end
	end)
end

local function installHook()
	if not RunService:IsStudio() then
		return
	end
	local hook = ServerStorage:FindFirstChild("PF_BadgeHook") or Instance.new("BindableFunction")
	hook.Name = "PF_BadgeHook"
	hook.Archivable = false
	local mock: any = nil
	;(hook :: BindableFunction).OnInvoke = function(cmd: string, userId: number?, arg: any): any
		if cmd == "mock" then
			mock = { calls = {}, fail = false, owned = {} }
			backend = {
				award = function(uid: number, id: number): boolean
					table.insert(mock.calls, { userId = uid, id = id })
					if mock.fail then
						error("mock BadgeService failure")
					end
					mock.owned[uid .. ":" .. id] = true
					return true
				end,
				has = function(uid: number, id: number): boolean
					return mock.owned[uid .. ":" .. id] == true
				end,
			}
			return true
		elseif cmd == "real" then
			backend, mock, idOverride = realBackend, nil, nil
			return true
		elseif cmd == "ids" then
			idOverride = if type(arg) == "table" then table.clone(arg) else nil
			return true
		elseif cmd == "fail" then
			if mock then
				mock.fail = arg == true
			end
			return mock ~= nil
		elseif cmd == "calls" then
			return mock and table.clone(mock.calls) or {}
		end
		local player = type(userId) == "number" and Players:GetPlayerByUserId(userId)
		local d = player and ProfileService:GetData(player)
		if not player or not d then
			return { error = "NO_PLAYER" }
		end
		if cmd == "state" then
			local awarded, earned = sections(d)
			return { awarded = table.clone(awarded), earned = table.clone(earned), storm = stormSeconds[player] or 0, stormInstance = stormInstance, onPlanet = onPlanet(player) }
		elseif cmd == "check" then
			check(player)
			return true
		elseif cmd == "earn" then
			earn(player, tostring(arg))
			return true
		elseif cmd == "reset" then
			d.badgesAwarded, d.badgesEarned = {}, {}
			ProfileService:MarkChanged(player, "badges")
			return true
		end
		return { error = "UNKNOWN_COMMAND" }
	end
	hook.Parent = ServerStorage
end

function AchievementService:Init() end

function AchievementService:Start()
	ProfileService.ProfileLoaded:Connect(function(player: Player)
		check(player)
	end)
	ProfileService.ProfileChanged:Connect(function(player: Player, section: string?)
		if section == "expeditions" then
			check(player) -- a completed rift raised expeditions.totalCompleted
		end
	end)
	EvolutionService.StageChanged:Connect(function(player: Player)
		check(player)
	end)
	EvolutionService.ReactionCompleted:Connect(function(player: Player)
		check(player)
	end)
	QuestService.StreakClaimed:Connect(function(player: Player, _trackDay: number, streak: number)
		if type(streak) == "number" and streak >= BadgesConfig.STREAK_DAYS then
			earn(player, "WeekWarrior")
		end
	end)
	WorldEventService.EventActivated:Connect(function(eventId: string, instanceId: string)
		if eventId == "SolarStorm" then
			trackStorm(instanceId)
		end
	end)
	for _, e in WorldEventService:GetActive() do
		if e.eventId == "SolarStorm" and e.phase == "active" then
			trackStorm(e.instanceId)
		end
	end
	Players.PlayerRemoving:Connect(function(p: Player)
		dirty[p] = nil
		stormSeconds[p] = nil
	end)
	installHook()
end

return AchievementService
