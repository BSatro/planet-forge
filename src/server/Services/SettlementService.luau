--!strict
-- SettlementService — owner: Gameplay (Settlement Progression, 2026-12-09). Server authority for the player's colony,
-- the stage ladder in SettlementStageConfig (Lone Survivor -> Hamlet -> Village -> Town -> City -> Metropolis ->
-- Province). Replaced StructureService (placeable economy structures, retired with its Build menu): one colony per
-- planet that grows; its surface buildings are the result of the stage, not placeable objects.
--   * ADVANCE  :Advance(player) — SettlementRules.canAdvance (the next stage's minDna, this stage's costToAdvance),
--              then the cost is paid in one EconomyService transaction (reason ColonyAdvance), then the stage is
--              written to profile.colony (same thread, no yield in between). HP refills; the surface is rebuilt.
--   * PRODUCE  every TICK s while the owner is online: the stage's generatePerSecond goes into the colony's store
--              (capped at STORE_CAP_SECONDS of output); every DEPOSIT_INTERVAL s the whole units are deposited (one
--              transaction, reason ColonyIncome). HP regenerates HP_REGEN_PER_SECOND. No offline production.
--   * DAMAGE   :DamageColony(attacker?, owner, amount, source?) — asked on EVERY attempt: the attacker gate
--              (:SetAttackGate, ProtectionService: newbies answer ATTACKER_NEWBIE) and the owner's protection
--              (:SetProtectionProvider, ProtectionService: protected timer or newbie; newbie = protected even in a
--              war zone; without a provider every owner counts as protected). Outside a war zone (:SetWarZone) only
--              unprotected owners can be damaged; owners never damage their own colony. At HP 0 the colony drops one
--              stage (ON_DESTROYED), loses everything stored, refills HP, and the raider gets the stored output +
--              RAID_COST_SHARE of the Credits that stage cost (reason ColonyRaid); ColonyDestroyed fires
--              (ProtectionService grants the owner raid protection).
--   * SURFACE  World/ColonyBuilder on SettlementLayout.sites: maxStructuresOnSurface buildings of the stage's look,
--              rebuilt when the stage changes. The planet's public visual tag goes through PlanetVisualPublisher.
--   * PERSIST  profile.colony (additive, ProfileSchema reconcile, no schema bump). A retired profile.structures
--              section is refunded once (SettlementRules.legacyRefund, reason ColonyRefund) and removed.
-- God-Creator view (2026-12-12): the stage now FOLLOWS THE POPULATION (PopulationConfig). Every TICK the population
--   grows (owner online) towards the capacity the planet's DNA allows; crossing a band threshold changes the stage
--   automatically (StageChanged reason "population"); no Advance button, no cost (:Advance answers AUTOMATIC). The
--   surface grows with it: one tiny building per sqrt(population) on a fixed spiral (SettlementLayout.growthSites),
--   added / removed as people come and go, rebuilt only when the stage's look changes; a share are DNA theme
--   structures (PopulationConfig.themeFor). A fallen colony loses one stage of people (PopulationConfig.afterRaid).
--   profile.colony.population persists; player attributes PF_ColonyPopulation, PF_ColonyCapacity, PF_ColonyGrowth.
-- Instances: Workspace.PF_Colonies.Slot_n (Folder, attribute WarZone) .Colony_<userId> (Model, tag "Colony",
--   attributes OwnerUserId, Slot, Stage, HP, MaxHP). Player attributes PF_ColonyStage, PF_ColonyHp, PF_ColonyMaxHp.
--   Planet slot model attributes PF_SettlementStage / PF_SettlementTag / PF_SettlementPopulation (publisher).
-- Remote: Settlement_Request {requestId, action = "advance"} -> Action_Result
--   OK {from, to, stageIndex, population}; DNA_LOW {unmet}, INSUFFICIENT_FUNDS {unmet}, MAX_STAGE, UNKNOWN_STAGE,
--   NOT_READY, INVALID_PAYLOAD (+ VISITING from the visit gate).
-- Public API: :GetStage(player) :GetStageIndex(player) (1-based ORDER position) :CanAdvance(player) :Advance(player)
--   :GetProduction(player) :GetPopulation(player) :GetColony(player) :IsProtected(player)
--   :DamageColony(attacker?, owner (Player | userId), amount, source?) :DamageStructure(owner, amount) (environment)
--   :SetStage(player, stageId, reason?) (dev / tests) :SetWarZone(slot, on) :IsWarZone(slot)
--   :SetProtectionProvider(fn(ownerUserId, owner?) -> protected, absolute?) :SetAttackGate(fn(attacker) -> ok, code?)
--   ; signals StageChanged(player, oldStage, newStage, reason), ColonyDamaged(ownerUserId, info),
--   ColonyDestroyed(ownerUserId, info, attacker?).
-- Studio only: ServerStorage.PF_SettlementHook (BindableFunction) for tests.

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.PF_Shared
local Signal = require(Shared.Util.Signal)
local WorldLayout = require(Shared.Config.WorldLayout)
local Config = require(Shared.Config.SettlementStageConfig)
local Rules = require(Shared.Settlement.SettlementRules)
local Layout = require(Shared.Settlement.SettlementLayout)
local Population = require(Shared.Config.PopulationConfig)
local ColonyBuilder = require(script.Parent.Parent.World.ColonyBuilder)
local RemoteGuard = require(script.Parent.Parent.Net.RemoteGuard)
local ProfileService = require(script.Parent.ProfileService)
local PlanetSlotService = require(script.Parent.PlanetSlotService)
local EconomyService = require(script.Parent.EconomyService)
local PlanetVisualPublisher = require(script.Parent.PlanetVisualPublisher)

local SettlementService = {}
SettlementService.StageChanged = Signal.new()
SettlementService.ColonyDamaged = Signal.new()
SettlementService.ColonyDestroyed = Signal.new()

type Live = { slot: number, model: Model?, look: string?, regen: number, lastDeposit: number, count: number, hold: boolean, themes: { string } }

local ATTR_POP, ATTR_CAP, ATTR_GROWTH = "PF_ColonyPopulation", "PF_ColonyCapacity", "PF_ColonyGrowth"

local live: { [Player]: Live } = {}
local warZones: { [number]: boolean } = {}
local root: Folder
local protectionProvider: (number, Player?) -> (boolean, boolean?) = function()
	return true, false -- no provider: every owner counts as protected
end
local attackGate: ((Player) -> (boolean, string?))? = nil

local function slotFolder(slot: number): Folder
	local name = "Slot_" .. slot
	local f = root:FindFirstChild(name) :: Folder?
	if not f then
		local nf = Instance.new("Folder")
		nf.Name = name
		nf.Parent = root
		f = nf
	end
	return f :: Folder
end

local function colonyOf(player: Player): any?
	local d = ProfileService:GetData(player)
	if not d then
		return nil
	end
	if type(d.colony) ~= "table" then
		d.colony = Rules.reconcile(d.colony)
	end
	return d.colony
end

-- Physical clearance: rays down onto the planet detail (boulders, craters) and the harvester. nil = nothing to test.
local function isFreeFn(slot: number, footprint: number): ((Vector3) -> boolean)?
	local include = {}
	local world = Workspace:FindFirstChild("PF_World")
	local detail = world and world:FindFirstChild("PlanetDetail")
	local d = detail and detail:FindFirstChild("Slot_" .. slot .. "_Detail")
	if d then
		table.insert(include, d)
	end
	local harvest = Workspace:FindFirstChild("PF_Harvest")
	local h = harvest and harvest:FindFirstChild("Harvester_" .. slot)
	if h then
		table.insert(include, h)
	end
	if #include == 0 then
		return nil
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = include
	local center = WorldLayout.getSlotCenter(slot)
	local R = WorldLayout.PLANET_RADIUS
	local r = footprint * 0.85
	return function(dir: Vector3): boolean
		local f = WorldLayout.frameFromUp(dir)
		for k = 0, 8 do
			local off = if k == 0 then Vector3.zero else Vector3.new(math.cos(k * math.pi / 4), 0, math.sin(k * math.pi / 4)) * r
			local top = center + dir * (R + 30) + f:VectorToWorldSpace(off)
			if Workspace:Raycast(top, -dir * 32, params) then
				return false
			end
		end
		return true
	end
end

local function labelInfo(player: Player, c: any): any
	local def = Config.get(c.stage)
	return {
		ownerName = player.DisplayName,
		stageName = if def then def.displayName else tostring(c.stage),
		population = math.floor(c.population or Rules.populationForStage(c.stage)),
		hp = c.hp,
		maxHp = c.maxHp,
	}
end

local function dnaOf(player: Player): any
	local d = ProfileService:GetData(player)
	return d and d.planet and d.planet.dna or {}
end

-- Attributes (owner HUD, colony model) + the planet's public settlement tag.
local function publish(player: Player)
	local L = live[player]
	local c = colonyOf(player)
	if not c then
		return
	end
	player:SetAttribute(Config.ATTR.STAGE, c.stage)
	player:SetAttribute(Config.ATTR.HP, math.floor(c.hp))
	player:SetAttribute(Config.ATTR.MAX_HP, math.floor(c.maxHp))
	local dna = dnaOf(player)
	local cap = Population.capacity(dna)
	player:SetAttribute(ATTR_POP, math.floor(c.population or 1))
	player:SetAttribute(ATTR_CAP, cap)
	player:SetAttribute(ATTR_GROWTH, if L and L.hold then 0 else math.floor(Population.growthPerSecond(c.population or 1, cap, dna) * 100 + 0.5) / 100)
	if L and L.model then
		L.model:SetAttribute("Stage", c.stage)
		L.model:SetAttribute("HP", math.floor(c.hp))
		L.model:SetAttribute("MaxHP", math.floor(c.maxHp))
		ColonyBuilder.updateLabel(L.model, labelInfo(player, c))
	end
	if L then
		PlanetVisualPublisher:PublishSettlement(L.slot, c.stage, math.floor(c.population or 1))
	end
end

-- (Re)build the colony's surface for its current stage look.
local function rebuild(player: Player)
	local L = live[player]
	local c = colonyOf(player)
	if not L or not c then
		return
	end
	if L.model then
		L.model:Destroy()
		L.model = nil
	end
	local look = Rules.visualTagForStage(c.stage)
	local want = Population.buildingCount(c.population or 1)
	local sites = Layout.growthSites(L.slot, want, isFreeFn(L.slot, Population.CELL * 0.4))
	local info = labelInfo(player, c)
	info.seed = player.UserId % 100000
	local dna = dnaOf(player)
	L.themes = {}
	for i = 1, #sites do
		L.themes[i] = Population.themeFor(dna, info.seed, i)
	end
	local m = ColonyBuilder.build(look, sites, info, L.themes)
	m.Name = "Colony_" .. player.UserId
	m:SetAttribute("OwnerUserId", player.UserId)
	m:SetAttribute("Slot", L.slot)
	m:SetAttribute("Look", look)
	m:SetAttribute("Buildings", #sites)
	CollectionService:AddTag(m, Config.TAG)
	m.Parent = slotFolder(L.slot)
	L.model = m
	L.look = look
	L.count = #sites
	if #sites < want then
		warn(string.format("[PF][Settlement] %s: only %d of %d buildings fit on slot %d", player.Name, #sites, want, L.slot))
	end
end

-- Population changed inside the same look: add / remove buildings at the end of the spiral (old ones never move).
local function grow(player: Player)
	local L = live[player]
	local c = colonyOf(player)
	if not L or not c or not L.model then
		return
	end
	local want = Population.buildingCount(c.population or 1)
	if want == L.count then
		return
	end
	if want < L.count then
		ColonyBuilder.removeAbove(L.model, want)
		L.count = want
	else
		local sites = Layout.growthSites(L.slot, want, isFreeFn(L.slot, Population.CELL * 0.4))
		local info = labelInfo(player, c)
		info.seed = player.UserId % 100000
		local dna = dnaOf(player)
		for i = L.count + 1, #sites do
			L.themes[i] = Population.themeFor(dna, info.seed, i)
		end
		ColonyBuilder.addBuildings(L.model, L.look or "barren", sites, L.count + 1, L.themes, info)
		L.count = #sites
	end
	L.model:SetAttribute("Buildings", L.count)
end

local function despawn(player: Player)
	local L = live[player]
	if not L then
		return
	end
	if L.model then
		L.model:Destroy()
	end
	PlanetVisualPublisher:PublishSettlement(L.slot, nil)
	live[player] = nil
end

local function spawnOn(player: Player, slot: number)
	local held = live[player] ~= nil and (live[player] :: Live).hold
	despawn(player)
	live[player] = { slot = slot, model = nil, look = nil, regen = 0, lastDeposit = os.clock(), count = 0, hold = held, themes = {} }
	rebuild(player)
	publish(player)
end

-- Retired placeable structures still in an old save: refund their build cost once, then drop the section.
local function refundLegacy(player: Player): (boolean, any?, number)
	local d = ProfileService:GetData(player)
	if not d or d.structures == nil then
		return false, nil, 0
	end
	local tx, n = Rules.legacyRefund(d.structures)
	if tx then
		local ok, code, applied = EconomyService:Transact(player, tx, "ColonyRefund", { overflow = "clamp" })
		if not ok then
			warn(string.format("[PF][Settlement] legacy refund for %s failed (%s); kept for the next session", player.Name, tostring(code)))
			return false, nil, n
		end
		d.structures = nil
		ProfileService:MarkChanged(player, "colony")
		print(string.format("[PF][Settlement] refunded %d retired structure(s) to %s", n, player.Name))
		return true, applied, n
	end
	d.structures = nil -- nothing standing to refund: just drop the retired section
	ProfileService:MarkChanged(player, "colony")
	return true, nil, 0
end

---------------------------------------------------------------- production

local function deposit(player: Player)
	local c = colonyOf(player)
	if not c then
		return
	end
	local tx = Rules.depositTx(c)
	if not tx then
		return
	end
	local ok = EconomyService:Transact(player, tx, "ColonyIncome", { overflow = "clamp" })
	if ok then
		Rules.takeDeposit(c, tx) -- whatever a full stack could not take is lost, as with harvesting
	end
end

local onPopulation: (Player, any, Live) -> () = function() end -- set below (needs changeStage)

local function tick(dt: number)
	for player, L in live do
		local c = colonyOf(player)
		if c and Config.get(c.stage) then
			local popBefore = math.floor(c.population or 1)
			if not L.hold then
				local dna = dnaOf(player)
				c.population = Population.step(c.population or 1, Population.capacity(dna), dna, dt)
			end
			onPopulation(player, c, L)
			-- republish when the head count changes, or the DNA changed what the planet allows (capacity shown at once)
			if math.floor(c.population or 1) ~= popBefore or player:GetAttribute(ATTR_CAP) ~= Population.capacity(dnaOf(player)) then
				publish(player)
			end
			Rules.accrue(c, Rules.productionForStage(c.stage), dt)
			local before = c.hp
			c.hp, L.regen = Rules.regen(c.hp, c.maxHp, L.regen, dt)
			if math.floor(c.hp) ~= math.floor(before) then
				publish(player)
			end
			if os.clock() - L.lastDeposit >= Config.DEPOSIT_INTERVAL then
				L.lastDeposit = os.clock()
				deposit(player)
			end
		end
	end
end

---------------------------------------------------------------- public API

function SettlementService:GetStage(player: Player): string
	local c = colonyOf(player)
	return if c then c.stage else Config.FIRST
end

-- 1-based position in SettlementStageConfig.ORDER (Lone Survivor = 1 ... Province = 7); 0 when not loaded / unknown.
function SettlementService:GetStageIndex(player: Player): number
	return Config.getStageIndex(self:GetStage(player)) or 0
end

function SettlementService:CanAdvance(player: Player): (boolean, string, { any })
	local d = ProfileService:GetData(player)
	if not d then
		return false, "NOT_READY", {}
	end
	colonyOf(player)
	return Rules.canAdvance(Rules.viewFromProfile(d), nil, os.time())
end

function SettlementService:GetProduction(player: Player): { [string]: number }
	return Rules.productionForStage(self:GetStage(player))
end

function SettlementService:GetPopulation(player: Player): number
	local c = colonyOf(player)
	return if c then math.floor(c.population or 1) else 1
end

function SettlementService:GetColony(player: Player): any?
	local c = colonyOf(player)
	if not c then
		return nil
	end
	local L = live[player]
	return {
		stage = c.stage,
		stageIndex = Config.getStageIndex(c.stage),
		stageNumber = Config.stageNumber(c.stage),
		population = math.floor(c.population or 1),
		capacity = Population.capacity(dnaOf(player)),
		growthPerSecond = if L and L.hold then 0 else Population.growthPerSecond(c.population or 1, Population.capacity(dnaOf(player)), dnaOf(player)),
		unlockedStage = Population.unlockedStage(dnaOf(player)),
		hold = L ~= nil and L.hold,
		production = Rules.productionForStage(c.stage),
		hp = c.hp,
		maxHp = c.maxHp,
		storedCredits = c.storedCredits,
		storedMaterials = table.clone(c.storedMaterials),
		slot = L and L.slot,
		buildings = L and L.model and L.model:GetAttribute("Buildings"),
		warZone = L ~= nil and warZones[L.slot] == true,
		protected = self:IsProtected(player),
	}
end

function SettlementService:IsProtected(player: Player): boolean
	local ok, protected = pcall(protectionProvider, player.UserId, player)
	return not ok or protected ~= false
end

function SettlementService:SetWarZone(slot: number, on: boolean)
	if not WorldLayout.isValidSlot(slot) then
		return
	end
	warZones[slot] = if on then true else nil
	slotFolder(slot):SetAttribute("WarZone", on == true)
end

function SettlementService:IsWarZone(slot: number): boolean
	return warZones[slot] == true
end

function SettlementService:SetProtectionProvider(fn: (number, Player?) -> (boolean, boolean?))
	protectionProvider = fn
end

-- fn(attacker) -> ok, code? : may this player attack at all (ProtectionService: newbies may not -> "ATTACKER_NEWBIE")
function SettlementService:SetAttackGate(fn: ((Player) -> (boolean, string?))?)
	attackGate = fn
end

local function changeStage(player: Player, c: any, to: string, reason: string)
	local from = c.stage
	c.stage = to
	c.hp = c.maxHp
	ProfileService:MarkChanged(player, "colony")
	if live[player] then
		local L = live[player] :: Live
		L.regen = 0
		if L.look ~= Rules.visualTagForStage(to) or not L.model then
			rebuild(player)
		else
			grow(player)
		end
	end
	publish(player)
	if from ~= to then
		SettlementService.StageChanged:Fire(player, from, to, reason)
	end
end

-- Every tick after the population step: a band crossed -> the stage follows; else the surface follows the count.
onPopulation = function(player: Player, c: any, L: Live)
	local stage = Population.stageFor(c.population or 1)
	if stage ~= c.stage then
		local hp = c.hp
		changeStage(player, c, stage, "population")
		c.hp = hp -- growing / shrinking does not heal the colony
		publish(player)
	else
		local before = L.count
		grow(player)
		if L.count ~= before then
			ProfileService:MarkChanged(player, "colony")
		end
	end
end

-- God-Creator view (2026-12-12): stages follow the population automatically; the paid advance is retired. Kept for
-- the remote / dev command contract: answers AUTOMATIC with the population picture.
function SettlementService:Advance(player: Player): (boolean, string, any?)
	local d = ProfileService:GetData(player)
	if not d then
		return false, "NOT_READY", nil
	end
	if Population.AUTOMATIC ~= false then
		local c = colonyOf(player) :: any
		local nxt, target = Population.progressToNext(c.population or 1)
		return false, "AUTOMATIC", { population = math.floor(c.population or 1), next = nxt, nextAt = target, capacity = Population.capacity(dnaOf(player)) }
	end
	local c = colonyOf(player) :: any
	local ok, code, unmet = Rules.canAdvance(Rules.viewFromProfile(d), c.stage, os.time())
	if not ok then
		return false, code, if #unmet > 0 then { unmet = unmet } else nil
	end
	local nxt = Config.getNextStage(c.stage) :: any
	local tx = Rules.costTx(Rules.advanceCost(nil, c.stage))
	if next(tx) then
		local okPay, payCode = EconomyService:Transact(player, tx, "ColonyAdvance", { overflow = "reject" })
		if not okPay then
			return false, payCode, nil
		end
	end
	-- same thread, no yield since the transaction: the payment and the stage are atomic
	local from = c.stage
	changeStage(player, c, nxt.id, "advance")
	return true, "OK", { from = from, to = nxt.id, stageIndex = Config.getStageIndex(nxt.id), population = nxt.population }
end

-- Dev / tests: jump to any stage (no cost, no DNA check).
function SettlementService:SetStage(player: Player, stageId: any, reason: string?): (boolean, string)
	local c = colonyOf(player)
	if not c then
		return false, "NOT_READY"
	end
	if not Config.get(stageId) then
		return false, "UNKNOWN_STAGE"
	end
	-- population jumps to the stage's band and HOLDS there this session (so a dev / test stage isn't pulled back by
	-- low DNA); :SetHold(player, false) / dev command colonygrow lets it grow again
	c.population = math.max(1, Population.bandLow(stageId))
	if live[player] then
		(live[player] :: Live).hold = true
	end
	changeStage(player, c, stageId, reason or "dev")
	return true, "OK"
end

-- Dev / tests: set the population (stage follows) and optionally hold it.
function SettlementService:SetPopulation(player: Player, value: any, hold: boolean?): (boolean, string)
	local c = colonyOf(player)
	local v = tonumber(value)
	if not c then
		return false, "NOT_READY"
	end
	if not v or v ~= v or v < 1 or v > Population.MAX then
		return false, "INVALID_AMOUNT"
	end
	c.population = v
	local L = live[player]
	if L then
		L.hold = hold == true
		onPopulation(player, c, L)
	else
		c.stage = Population.stageFor(v)
	end
	ProfileService:MarkChanged(player, "colony")
	publish(player)
	return true, "OK"
end

function SettlementService:SetHold(player: Player, on: boolean): boolean
	local L = live[player]
	if not L then
		return false
	end
	L.hold = on == true
	publish(player)
	return true
end

local function ownerOf(owner: any): Player?
	if typeof(owner) == "Instance" and owner:IsA("Player") then
		return if owner.Parent then owner else nil
	elseif type(owner) == "number" then
		return Players:GetPlayerByUserId(owner)
	end
	return nil
end

-- attacker = nil: environment / dev damage (still only in a war zone or without protection).
function SettlementService:DamageColony(attacker: Player?, owner: any, amount: any, source: string?): (boolean, string, any?)
	local p = ownerOf(owner)
	local c = p and colonyOf(p)
	local L = p and live[p]
	if not p or not c or not L then
		return false, "NOT_FOUND", nil
	end
	if not RemoteGuard.isPositiveInt(amount, Config.MAX_DAMAGE_PER_HIT) then
		return false, "INVALID_AMOUNT", nil
	end
	local okProt, protected, absolute = pcall(protectionProvider, p.UserId, p)
	local blocked: string? = nil
	if attacker and attackGate then
		local okGate, allowed, why = pcall(attackGate, attacker)
		if not okGate then
			blocked = "NOT_ALLOWED"
		elseif allowed == false then
			blocked = if type(why) == "string" then why else "NOT_ALLOWED"
		end
	end
	local okDmg, code = Rules.damageCheck({
		attackerId = attacker and attacker.UserId,
		ownerId = p.UserId,
		warZone = warZones[L.slot] == true,
		protected = if okProt then protected ~= false else true,
		absolute = okProt and absolute == true,
		attackerBlocked = blocked,
		hp = c.hp,
	})
	if not okDmg then
		return false, code, nil
	end
	local hp, destroyed = Rules.applyDamage(c.hp, amount :: number)
	local info: any = { ownerUserId = p.UserId, slot = L.slot, stage = c.stage, hp = hp, maxHp = c.maxHp, destroyed = destroyed, source = source }
	if not destroyed then
		c.hp = hp
		ProfileService:MarkChanged(p, "colony")
		publish(p)
		self.ColonyDamaged:Fire(p.UserId, info)
		return true, "OK", info
	end
	-- fallen: the owner loses everything stored and one stage; the raider gets the reward
	local from = c.stage
	local reward = if attacker then Rules.raidReward(from, c) else nil
	c.storedCredits = 0
	c.storedMaterials = {}
	c.population = Population.afterRaid(c.population or 1)
	local to = Population.stageFor(c.population)
	changeStage(p, c, to, "raid")
	local granted = nil
	if attacker and reward and ProfileService:GetData(attacker) then
		local okR, _, applied = EconomyService:Transact(attacker, reward, "ColonyRaid", { overflow = "clamp" })
		granted = if okR then applied else nil
	end
	info.newStage = to
	info.hp = c.hp
	info.reward = granted
	self.ColonyDamaged:Fire(p.UserId, info)
	self.ColonyDestroyed:Fire(p.UserId, info, attacker)
	return true, "OK", info
end

-- Environment damage to a player's colony (no raider).
function SettlementService:DamageStructure(player: Player, amount: number): (boolean, string)
	local ok, code = self:DamageColony(nil, player, amount, "environment")
	return ok, code
end

---------------------------------------------------------------- lifecycle

function SettlementService:Init()
	root = (Workspace:FindFirstChild("PF_Colonies") :: Folder?) or Instance.new("Folder")
	root.Name = "PF_Colonies"
	root.Parent = Workspace
	ProfileService.ProfileLoaded:Connect(function(player: Player, slot: number?)
		local d = ProfileService:GetData(player)
		if not d then
			return
		end
		d.colony = Rules.reconcile(d.colony)
		refundLegacy(player)
		local s = slot or PlanetSlotService:GetSlot(player)
		if s and WorldLayout.isActiveSlot(s) then
			spawnOn(player, s)
		else
			publish(player)
		end
	end)
	PlanetSlotService.SlotReleased:Connect(function(player: Player, slot: number)
		despawn(player)
		SettlementService:SetWarZone(slot, false)
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		despawn(player)
	end)
end

function SettlementService:Start()
	RemoteGuard.bind(Config.REMOTE, function(player: Player, p: any)
		if p.action ~= "advance" then
			return false, "INVALID_PAYLOAD"
		end
		return SettlementService:Advance(player)
	end)
	task.spawn(function()
		local last = os.clock()
		while true do
			task.wait(Config.TICK)
			local t = os.clock()
			local ok, err = pcall(tick, t - last)
			last = t
			if not ok then
				warn("[PF][Settlement] tick error: " .. tostring(err))
			end
		end
	end)
	if RunService:IsStudio() then
		local hook = (ServerStorage:FindFirstChild("PF_SettlementHook") :: BindableFunction?) or Instance.new("BindableFunction")
		hook.Name = "PF_SettlementHook"
		hook.Archivable = false;
		(hook :: BindableFunction).OnInvoke = function(cmd: string, a: any, b: any, c: any)
			if cmd == "state" then
				local col = SettlementService:GetColony(a)
				local dd = ProfileService:GetData(a)
				return { colony = col, saved = dd and HttpService:JSONEncode(dd.colony), legacy = dd and dd.structures ~= nil, warZones = warZones }
			elseif cmd == "setStage" then
				return table.pack(SettlementService:SetStage(a, b, "test"))
			elseif cmd == "damage" then -- (attacker?, owner, amount)
				return table.pack(SettlementService:DamageColony(a, b, c, "test"))
			elseif cmd == "tick" then -- simulate `a` seconds of production / regen at once
				return pcall(tick, tonumber(a) or 1)
			elseif cmd == "deposit" then
				deposit(a)
				return true
			elseif cmd == "legacy" then -- (player, structures table): plant a retired section and refund it
				local dd = ProfileService:GetData(a)
				if not dd then
					return nil
				end
				dd.structures = b
				return table.pack(refundLegacy(a))
			elseif cmd == "warzone" then
				SettlementService:SetWarZone(a, b == true)
				return true
			elseif cmd == "population" then -- (player, value, hold?)
				return table.pack(SettlementService:SetPopulation(a, b, c == true))
			elseif cmd == "hold" then
				return SettlementService:SetHold(a, b == true)
			elseif cmd == "setHp" then
				local col = colonyOf(a)
				if col then
					col.hp = math.clamp(tonumber(b) or col.maxHp, 0, col.maxHp)
					publish(a)
				end
				return col ~= nil
			elseif cmd == "reload" then -- JSON round trip of the saved section (what the DataStore keeps) + rebuild
				local dd = ProfileService:GetData(a)
				local slot = PlanetSlotService:GetSlot(a)
				if not dd or not slot then
					return nil
				end
				local raw = HttpService:JSONEncode(dd.colony)
				dd.colony = Rules.reconcile(HttpService:JSONDecode(raw))
				spawnOn(a, slot)
				return raw
			end
			return nil
		end
		hook.Parent = ServerStorage
	end
end

return SettlementService
