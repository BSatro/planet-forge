--!strict
-- ProtectionService — owner: Live Gameplay (Base Protection System, 2026-12-07). Server authority for base
-- protection (ProtectionConfig / ProtectionRules). The client is never trusted: it only reads replicated attributes.
--   * NEWBIE   a brand-new profile (planet stage 0) gets NEWBIE_DURATION (10 min): cannot attack, cannot be attacked,
--              even in a war zone. Ends at newbieUntil or as soon as the planet stage passes MAX_STAGE_FOR_NEWBIE.
--   * TIMED    protection never shortens (max of the current end and now + seconds):
--              login (ProfileLoaded, unless still a newbie or already protected) and raid end (SettlementService
--              .ColonyDestroyed, the owner) grant the planet level's duration: 60 s, 75 s from LV 5, 90 s from LV 15;
--              a level-up (EconomyService.LevelUp) and a stage change (EvolutionService.StageChanged) grant it too;
--              a verified Robux purchase (MonetizationService.ProductGranted, product Protection90s) grants 90 s.
--   * DAMAGE   wired into SettlementService on Init (the colony replaced the economy structures, 2026-12-09):
--              :SetProtectionProvider (owner protected? newbie = protected even in a war zone) and :SetAttackGate
--              (newbies may not attack -> ATTACKER_NEWBIE). SettlementService asks both on EVERY colony damage
--              attempt; codes NEWBIE_PROTECTED / ATTACKER_NEWBIE / PROTECTED (outside war zones). Owners that are
--              offline or not loaded count as protected; a protected colony can't be damaged.
--   * PERSIST  profile.protection = { protectionUntil, newbieUntil } (unix s; additive section, no schema bump).
-- Replicated (player attributes, server-authored): PF_ProtectedUntil (unix s when protection of any kind ends,
--   0 = vulnerable), PF_NewbieUntil (0 = not a newbie). The HUD counts down against Workspace:GetServerTimeNow().
-- Remote: Protection_Request {requestId, action = "getState" | "buyRobux"} -> Action_Result
--   getState: OK { protected, newbie, protectedUntil, newbieUntil, protectedLeft, newbieLeft, canAttack,
--   canBeAttacked, robuxAvailable, now }; buyRobux: prompts the product through MonetizationService (PROMPTED) or
--   answers NOT_CONFIGURED / that service's code without prompting (never advertised while unconfigured).
-- Public API: :GetProtectionUntil(player) :IsProtected(player) :IsNewbie(player) :CanAttack(player)
--   :CanBeAttacked(player) :ActivateProtection(player, seconds) :ActivateRobuxProtection(player) :GetView(player)
--   signals ProtectionChanged(player, protected, reason) and NewbieExpired(player).
-- Studio only: ServerStorage.PF_ProtectionHook (state / set / grant / clear / robux).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.PF_Shared
local Signal = require(Shared.Util.Signal)
local ProtectionConfig = require(Shared.Config.ProtectionConfig)
local ProtectionRules = require(Shared.Protection.ProtectionRules)
local MonetizationConfig = require(Shared.Config.MonetizationConfig)
local RemoteGuard = require(script.Parent.Parent.Net.RemoteGuard)
local ProfileService = require(script.Parent.ProfileService)
local EconomyService = require(script.Parent.EconomyService)
local EvolutionService = require(script.Parent.EvolutionService)
local SettlementService = require(script.Parent.SettlementService)
local MonetizationService = require(script.Parent.MonetizationService)

local ProtectionService = {}
ProtectionService.ProtectionChanged = Signal.new() -- (player, protected: boolean, reason: string)
ProtectionService.NewbieExpired = Signal.new() -- (player)

local lastProtected: { [Player]: boolean } = {}
local lastNewbie: { [Player]: boolean } = {}

local function now(): number
	return os.time()
end

-- profile.protection (the live, saved table) + the profile; nil while not loaded
local function stateOf(player: Player): (any?, any?)
	local d = ProfileService:GetData(player)
	if not d then
		return nil, nil
	end
	if type(d.protection) ~= "table" then
		d.protection = ProtectionRules.reconcile(nil, now())
	end
	return d.protection, d
end

local function stageOf(d: any): number
	return if d and d.planet and type(d.planet.stage) == "number" then d.planet.stage else 0
end

local function levelOf(d: any): number
	return if d and type(d.level) == "number" then d.level else 1
end

local function robuxProduct(): any?
	local prod = MonetizationConfig.product(ProtectionConfig.ROBUX_PRODUCT_KEY)
	return if prod and type(prod.productId) == "number" then prod else nil
end

-- Replicate the state and fire the signals on transitions (or always when a grant gives a reason).
local function publish(player: Player, reason: string?)
	local st, d = stateOf(player)
	if not st then
		return
	end
	local t = now()
	local stage = stageOf(d)
	local newbie = ProtectionRules.isNewbie(st, stage, t)
	local untilAt = ProtectionRules.effectiveUntil(st, stage, t)
	player:SetAttribute("PF_ProtectedUntil", untilAt)
	player:SetAttribute("PF_NewbieUntil", if newbie then st.newbieUntil else 0)
	if lastNewbie[player] == true and not newbie then
		lastNewbie[player] = false
		ProtectionService.NewbieExpired:Fire(player)
	end
	lastNewbie[player] = newbie
	local prot = untilAt > t
	if reason or lastProtected[player] ~= prot then
		lastProtected[player] = prot
		ProtectionService.ProtectionChanged:Fire(player, prot, reason or (if prot then "protected" else "expired"))
	end
end

local function grant(player: Player, reason: string): number?
	local st, d = stateOf(player)
	if not st then
		return nil
	end
	st.protectionUntil = ProtectionRules.computeUntil(st, reason, levelOf(d), stageOf(d), now())
	publish(player, reason)
	return st.protectionUntil
end

---------------------------------------------------------------- public API

-- When protection of any kind (timed or newbie) ends; 0 = none.
function ProtectionService:GetProtectionUntil(player: Player): number
	local st, d = stateOf(player)
	return if st then ProtectionRules.effectiveUntil(st, stageOf(d), now()) else 0
end

-- Protected right now (timed protection or the newbie shield).
function ProtectionService:IsProtected(player: Player): boolean
	return self:GetProtectionUntil(player) > now()
end

function ProtectionService:IsNewbie(player: Player): boolean
	local st, d = stateOf(player)
	return st ~= nil and ProtectionRules.isNewbie(st, stageOf(d), now())
end

-- Newbies (and players whose profile is not loaded) may not attack.
function ProtectionService:CanAttack(player: Player): boolean
	local st, d = stateOf(player)
	return st ~= nil and ProtectionRules.canAttack(st, stageOf(d), now())
end

-- Raid target selection: only loaded players that are neither newbies nor protected.
function ProtectionService:CanBeAttacked(player: Player): boolean
	local st, d = stateOf(player)
	return st ~= nil and ProtectionRules.canBeAttacked(st, stageOf(d), now())
end

-- protectionUntil = max(current end, now + seconds). Returns the new end (nil while not loaded).
function ProtectionService:ActivateProtection(player: Player, seconds: number): number?
	local st = stateOf(player)
	if not st or type(seconds) ~= "number" or seconds ~= seconds or seconds <= 0 then
		return nil
	end
	st.protectionUntil = ProtectionRules.extend(st.protectionUntil, now(), math.min(seconds, ProtectionConfig.NEWBIE_DURATION))
	publish(player, "timed")
	return st.protectionUntil
end

-- Only after a verified purchase (MonetizationService.ProductGranted). Silent no-op while the product has no id.
function ProtectionService:ActivateRobuxProtection(player: Player): boolean
	if not robuxProduct() then
		return false
	end
	return grant(player, "robux") ~= nil
end

function ProtectionService:GetView(player: Player): any?
	local st, d = stateOf(player)
	if not st then
		return nil
	end
	local t = now()
	local v = ProtectionRules.view(st, stageOf(d), t)
	v.robuxAvailable = robuxProduct() ~= nil
	v.now = t
	return v
end

---------------------------------------------------------------- lifecycle

local function playerOf(userId: number, owner: Player?): Player?
	if owner and owner.Parent then
		return owner
	end
	return Players:GetPlayerByUserId(userId)
end

function ProtectionService:Init()
	-- asked by SettlementService on every colony damage attempt
	SettlementService:SetProtectionProvider(function(ownerUserId: number, owner: Player?): (boolean, boolean?)
		local p = playerOf(ownerUserId, owner)
		if not p then
			return true, false -- offline / unknown owner: protected
		end
		local st, d = stateOf(p)
		if not st then
			return true, false -- not loaded: protected
		end
		local t = now()
		local stage = stageOf(d)
		return ProtectionRules.effectiveUntil(st, stage, t) > t, ProtectionRules.isNewbie(st, stage, t)
	end)
	SettlementService:SetAttackGate(function(attacker: Player): (boolean, string?)
		local st, d = stateOf(attacker)
		if not st then
			return false, "NOT_READY"
		end
		if not ProtectionRules.canAttack(st, stageOf(d), now()) then
			return false, "ATTACKER_NEWBIE"
		end
		return true, nil
	end)

	ProfileService.ProfileLoaded:Connect(function(player: Player, _slot: number?, isNew: boolean?)
		local st, d = stateOf(player)
		if not st then
			return
		end
		local s, reason = ProtectionRules.onJoin(st, isNew == true, stageOf(d), levelOf(d), now())
		st.protectionUntil, st.newbieUntil = s.protectionUntil, s.newbieUntil
		lastProtected[player], lastNewbie[player] = nil, nil
		publish(player, reason)
	end)
	EconomyService.LevelUp:Connect(function(player: Player)
		grant(player, "level")
	end)
	EvolutionService.StageChanged:Connect(function(player: Player)
		-- a stage past MAX_STAGE_FOR_NEWBIE ends the newbie shield (publish fires NewbieExpired); the change itself
		-- grants the level's protection
		grant(player, "stage")
	end)
	SettlementService.ColonyDestroyed:Connect(function(ownerUserId: number)
		local p = playerOf(ownerUserId, nil)
		if p then
			grant(p, "raid")
		end
	end)
	MonetizationService.ProductGranted:Connect(function(player: Player, productKey: string)
		if productKey == ProtectionConfig.ROBUX_PRODUCT_KEY then
			ProtectionService:ActivateRobuxProtection(player)
		end
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		lastProtected[player], lastNewbie[player] = nil, nil
	end)
end

function ProtectionService:Start()
	RemoteGuard.bind(ProtectionConfig.REMOTE_REQUEST, function(player: Player, p: any)
		if p.action == "getState" then
			local v = ProtectionService:GetView(player)
			if not v then
				return false, "NOT_READY"
			end
			return true, "OK", v
		elseif p.action == "buyRobux" then
			if not robuxProduct() then
				return false, "NOT_CONFIGURED" -- silent: the HUD never shows the button in this case
			end
			return MonetizationService:PromptProduct(player, ProtectionConfig.ROBUX_PRODUCT_KEY)
		end
		return false, "INVALID_PAYLOAD"
	end)
	task.spawn(function()
		while true do
			task.wait(ProtectionConfig.TICK)
			for _, player in Players:GetPlayers() do
				local ok, err = pcall(publish, player, nil)
				if not ok then
					warn("[PF][Protection] tick error: " .. tostring(err))
				end
			end
		end
	end)
	if RunService:IsStudio() then
		local hook = (ServerStorage:FindFirstChild("PF_ProtectionHook") :: BindableFunction?) or Instance.new("BindableFunction")
		hook.Name = "PF_ProtectionHook"
		hook.Archivable = false;
		(hook :: BindableFunction).OnInvoke = function(cmd: string, p: Player?, arg: any)
			if not p then
				return nil
			end
			local st = stateOf(p)
			if cmd == "state" then
				local v = ProtectionService:GetView(p)
				if v then
					v.saved = st and { protectionUntil = st.protectionUntil, newbieUntil = st.newbieUntil }
					v.attrProtectedUntil = p:GetAttribute("PF_ProtectedUntil")
					v.attrNewbieUntil = p:GetAttribute("PF_NewbieUntil")
				end
				return v
			elseif cmd == "set" and st and type(arg) == "table" then
				-- absolute unix timestamps (tests): { protectionUntil?, newbieUntil? }
				if type(arg.protectionUntil) == "number" then
					st.protectionUntil = arg.protectionUntil
				end
				if type(arg.newbieUntil) == "number" then
					st.newbieUntil = arg.newbieUntil
				end
				publish(p, "test")
				return true
			elseif cmd == "grant" then
				return grant(p, tostring(arg))
			elseif cmd == "clear" and st then
				st.protectionUntil, st.newbieUntil = 0, 0
				publish(p, "test")
				return true
			elseif cmd == "robux" then
				return ProtectionService:ActivateRobuxProtection(p)
			end
			return nil
		end
		hook.Parent = ServerStorage
	end
end

return ProtectionService
