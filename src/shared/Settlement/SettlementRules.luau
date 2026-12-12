--!strict
-- SettlementRules — owner: Gameplay (Settlement Progression, 2026-12-09). Pure rules for the colony ladder
-- (SettlementStageConfig), shared by the server SettlementService, the client SettlementPanel and the tests.
-- No Instances, no clock (callers pass `now`).
--
-- A "view" is { dna = { [param]: number }, credits = number, materials = { [id]: number }, stage = stageId }
-- (viewFromProfile builds one from a profile). Advancing FROM stage S to the next stage N needs N.minDna (the planet's
-- DNA, 0..100) and costs S.costToAdvance (Credits + materials).
-- Saved shape (profile.colony, additive, no schema bump):
--   { stage = stageId, hp = int, maxHp = int, storedCredits = number, storedMaterials = { [materialId]: number } }
--   (stored* = produced but not yet deposited, fractional)

local Shared = script.Parent.Parent
local Config = require(Shared.Config.SettlementStageConfig)
local ItemCatalog = require(Shared.Config.ItemCatalog)
local PlanetConfig = require(Shared.Config.PlanetConfig)

local SettlementRules = {}

SettlementRules.CURRENCY = "Credits"

local function isFinite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function num(v: any): number
	return if isFinite(v) then v else 0
end

function SettlementRules.isMaterial(id: any): boolean
	return type(id) == "string" and id ~= SettlementRules.CURRENCY and ItemCatalog.MATERIALS[id] ~= nil
end

-- Material ids in ItemCatalog order (then by id): deterministic display and transaction order.
function SettlementRules.sortedMaterials(map: { [string]: any }): { string }
	local ids = {}
	for id in map do
		if SettlementRules.isMaterial(id) then
			table.insert(ids, id)
		end
	end
	table.sort(ids, function(a, b)
		local da, db = ItemCatalog.MATERIALS[a], ItemCatalog.MATERIALS[b]
		local oa, ob = (da and da.order) or 99, (db and db.order) or 99
		if oa ~= ob then
			return oa < ob
		end
		return a < b
	end)
	return ids
end

function SettlementRules.viewFromProfile(d: any): any
	local colony = if type(d) == "table" and type(d.colony) == "table" then d.colony else {}
	return {
		dna = (type(d) == "table" and type(d.planet) == "table" and d.planet.dna) or {},
		credits = (type(d) == "table" and type(d.currencies) == "table" and d.currencies.Credits) or 0,
		materials = (type(d) == "table" and d.materials) or {},
		stage = colony.stage or Config.FIRST,
	}
end

---------------------------------------------------------------- per stage

function SettlementRules.productionForStage(stageId: any): { [string]: number }
	local def = Config.get(stageId)
	local out = {}
	if def then
		for id, rate in def.generatePerSecond do
			if isFinite(rate) and rate > 0 and (id == SettlementRules.CURRENCY or SettlementRules.isMaterial(id)) then
				out[id] = rate
			end
		end
	end
	return out
end

function SettlementRules.populationForStage(stageId: any): number
	local def = Config.get(stageId)
	return if def then def.population else 0
end

function SettlementRules.visualTagForStage(stageId: any): string
	local def = Config.get(stageId)
	return if def then def.visualTag else "barren"
end

function SettlementRules.maxStructuresForStage(stageId: any): number
	local def = Config.get(stageId)
	return if def then def.maxStructuresOnSurface else 1
end

---------------------------------------------------------------- advancing

-- Cost of advancing FROM `stageId` (default: the view's stage): { credits, materials = { [id]: n } }.
function SettlementRules.advanceCost(view: any, stageId: any): { credits: number, materials: { [string]: number } }
	local def = Config.get(stageId or (type(view) == "table" and view.stage))
	local c = def and def.costToAdvance
	local mats = {}
	if c and type(c.materials) == "table" then
		for id, n in c.materials do
			if isFinite(n) and n > 0 then
				mats[id] = n
			end
		end
	end
	return { credits = (c and num(c.Credits)) or 0, materials = mats }
end

-- Credits it cost to reach `stageId` (what advancing from the stage before it cost); 0 for the first stage.
function SettlementRules.entryCredits(stageId: any): number
	local prev = Config.getPreviousStage(stageId)
	return if prev then SettlementRules.advanceCost(nil, prev.id).credits else 0
end

-- EconomyService:Transact spend (negative deltas); an empty table when the step is free.
function SettlementRules.costTx(cost: any): any
	local tx: any = {}
	if cost.credits > 0 then
		tx.currencies = { Credits = -cost.credits }
	end
	for _, id in SettlementRules.sortedMaterials(cost.materials) do
		tx.materials = tx.materials or {}
		tx.materials[id] = -cost.materials[id]
	end
	return tx
end

-- ok, code, unmet. Codes (first that applies): UNKNOWN_STAGE, MAX_STAGE, DNA_LOW, INSUFFICIENT_FUNDS, OK.
-- unmet = every missing requirement: { kind = "dna" | "currency" | "material", id, have, need }.
-- `_now` is accepted for callers that pass a clock (nothing here is time based yet).
function SettlementRules.canAdvance(view: any, stageId: any, _now: number?): (boolean, string, { any })
	local id = stageId or (type(view) == "table" and view.stage)
	if not Config.get(id) then
		return false, "UNKNOWN_STAGE", {}
	end
	local nxt = Config.getNextStage(id)
	if not nxt then
		return false, "MAX_STAGE", {}
	end
	local unmet = {}
	local dnaLow, short = false, false
	local dna = (type(view) == "table" and type(view.dna) == "table" and view.dna) or {}
	for _, param in PlanetConfig.DNA_ORDER do
		local need = nxt.minDna[param]
		if isFinite(need) and need > 0 then
			local have = num(dna[param])
			if have < need then
				table.insert(unmet, { kind = "dna", id = param, have = have, need = need })
				dnaLow = true
			end
		end
	end
	local cost = SettlementRules.advanceCost(nil, id)
	local credits = num(type(view) == "table" and view.credits)
	if credits < cost.credits then
		table.insert(unmet, { kind = "currency", id = SettlementRules.CURRENCY, have = credits, need = cost.credits })
		short = true
	end
	local mats = (type(view) == "table" and type(view.materials) == "table" and view.materials) or {}
	for _, mid in SettlementRules.sortedMaterials(cost.materials) do
		local have, need = num(mats[mid]), cost.materials[mid]
		if have < need then
			table.insert(unmet, { kind = "material", id = mid, have = have, need = need })
			short = true
		end
	end
	if dnaLow then
		return false, "DNA_LOW", unmet
	elseif short then
		return false, "INSUFFICIENT_FUNDS", unmet
	end
	return true, "OK", unmet
end

-- 0..1 towards the next stage: the mean of min(have / need, 1) over every DNA and cost requirement (1 when nothing is
-- required; 1 at the last stage).
function SettlementRules.progress(view: any, stageId: any): number
	local id = stageId or (type(view) == "table" and view.stage)
	local nxt = Config.getNextStage(id)
	if not Config.get(id) then
		return 0
	elseif not nxt then
		return 1
	end
	local sum, n = 0, 0
	local function add(have: number, need: number)
		if need > 0 then
			sum += math.clamp(have / need, 0, 1)
			n += 1
		end
	end
	local dna = (type(view) == "table" and type(view.dna) == "table" and view.dna) or {}
	for _, param in PlanetConfig.DNA_ORDER do
		local need = nxt.minDna[param]
		if isFinite(need) then
			add(num(dna[param]), need)
		end
	end
	local cost = SettlementRules.advanceCost(nil, id)
	add(num(type(view) == "table" and view.credits), cost.credits)
	local mats = (type(view) == "table" and type(view.materials) == "table" and view.materials) or {}
	for mid, need in cost.materials do
		add(num(mats[mid]), need)
	end
	return if n == 0 then 1 else sum / n
end

---------------------------------------------------------------- production

-- Adds `dt` seconds of `production` to the colony's store (in place), each resource capped at
-- STORE_CAP_SECONDS of its own rate.
function SettlementRules.accrue(colony: any, production: { [string]: number }, dt: number)
	if not isFinite(dt) or dt <= 0 then
		return
	end
	for id, rate in production do
		local cap = rate * Config.STORE_CAP_SECONDS
		if id == SettlementRules.CURRENCY then
			colony.storedCredits = math.min(cap, num(colony.storedCredits) + rate * dt)
		else
			colony.storedMaterials = colony.storedMaterials or {}
			colony.storedMaterials[id] = math.min(cap, num(colony.storedMaterials[id]) + rate * dt)
		end
	end
end

-- The whole units that can be deposited now as an EconomyService grant (nil when there is nothing whole yet).
function SettlementRules.depositTx(colony: any): any?
	local tx: any = {}
	local credits = math.floor(num(colony.storedCredits) + 1e-9)
	if credits > 0 then
		tx.currencies = { Credits = credits }
	end
	for _, id in SettlementRules.sortedMaterials(colony.storedMaterials or {}) do
		local whole = math.floor(num(colony.storedMaterials[id]) + 1e-9)
		if whole > 0 then
			tx.materials = tx.materials or {}
			tx.materials[id] = whole
		end
	end
	return if next(tx) then tx else nil
end

-- Removes a deposited grant from the store (in place; never below 0).
function SettlementRules.takeDeposit(colony: any, tx: any)
	if tx.currencies and tx.currencies.Credits then
		colony.storedCredits = math.max(0, num(colony.storedCredits) - tx.currencies.Credits)
	end
	for id, n in tx.materials or {} do
		if colony.storedMaterials then
			colony.storedMaterials[id] = math.max(0, num(colony.storedMaterials[id]) - n)
		end
	end
end

-- HP regeneration: returns the new hp and the fractional carry.
function SettlementRules.regen(hp: number, maxHp: number, carry: number, dt: number): (number, number)
	if hp >= maxHp then
		return maxHp, 0
	end
	carry += Config.HP_REGEN_PER_SECOND * math.max(0, dt)
	local whole = math.floor(carry)
	if whole > 0 then
		hp = math.min(maxHp, hp + whole)
		carry -= whole
	end
	return hp, carry
end

---------------------------------------------------------------- raids

-- ctx = { attackerId: number? (nil = environment / dev), ownerId: number, warZone: boolean, protected: boolean,
-- absolute: boolean? (the owner is a newbie: protected even in a war zone), attackerBlocked: string? (the attacker may
-- not attack, e.g. "ATTACKER_NEWBIE"), hp: number }. Others may only damage a colony in a war zone or when its owner
-- has no active protection (ProtectionService; without a protection answer an owner counts as protected). An owner
-- never damages their own colony. Order (the same as ProtectionRules.damageCheck): DESTROYED, OWN_COLONY,
-- NEWBIE_PROTECTED, the attacker gate's code, PROTECTED, OK.
function SettlementRules.damageCheck(ctx: any): (boolean, string)
	if (ctx.hp or 0) <= 0 then
		return false, "DESTROYED"
	end
	if ctx.attackerId ~= nil and ctx.attackerId == ctx.ownerId then
		return false, "OWN_COLONY"
	end
	if ctx.absolute then
		return false, "NEWBIE_PROTECTED"
	end
	if type(ctx.attackerBlocked) == "string" then
		return false, ctx.attackerBlocked
	end
	if not ctx.warZone and ctx.protected ~= false then
		return false, "PROTECTED"
	end
	return true, "OK"
end

function SettlementRules.applyDamage(hp: number, amount: number): (number, boolean)
	local n = math.max(0, math.floor(hp - amount))
	return n, n <= 0
end

-- Stage after the colony's HP reaches 0: one stage down (Lone Survivor stays) or, with ON_DESTROYED = "reset",
-- back to Lone Survivor.
function SettlementRules.dropTarget(stageId: any): string
	if Config.ON_DESTROYED == "reset" then
		return Config.FIRST
	end
	local prev = Config.getPreviousStage(stageId)
	return if prev then prev.id elseif Config.get(stageId) then stageId else Config.FIRST
end

-- Raider's reward when a colony at `stageId` falls: everything stored (whole units) + RAID_COST_SHARE of the Credits
-- it cost to reach that stage (nothing for a stage that is not lost). nil when there is nothing to give.
function SettlementRules.raidReward(stageId: any, colony: any): any?
	local tx = SettlementRules.depositTx(colony) or {}
	local lost = SettlementRules.dropTarget(stageId) ~= stageId
	local share = if lost then math.floor(SettlementRules.entryCredits(stageId) * Config.RAID_COST_SHARE) else 0
	if share > 0 then
		tx.currencies = tx.currencies or {}
		tx.currencies.Credits = (tx.currencies.Credits or 0) + share
	end
	return if next(tx) then tx else nil
end

---------------------------------------------------------------- persistence

local function int(v: any, lo: number, hi: number, default: number): number
	if not isFinite(v) then
		return default
	end
	return math.clamp(math.floor(v), lo, hi)
end

-- Repairs profile.colony (returns a clean table). A valid-looking but unknown stage id is KEPT (a rolled-back future
-- stage never deletes player data; it produces nothing and can't advance until the stage exists again).
-- lazy: PopulationConfig requires SettlementStageConfig only, but keep the rules module's load order independent
local populationMod: any = nil
local function getPopulation(): any
	if not populationMod then
		populationMod = require(script.Parent.Parent.Config.PopulationConfig)
	end
	return populationMod
end

function SettlementRules.reconcile(saved: any): any
	local c = if type(saved) == "table" then saved else {}
	local stage = c.stage
	if not (Config.get(stage) or (type(stage) == "string" and ItemCatalog.isValidIdString(stage))) then
		stage = Config.FIRST
	end
	local maxHp = int(c.maxHp, 1, 1_000_000, Config.MAX_HP)
	local hp = int(c.hp, 0, maxHp, maxHp)
	if hp <= 0 then
		hp = maxHp -- a colony that fell was already moved down a stage; it restarts at full HP
	end
	local mats = {}
	if type(c.storedMaterials) == "table" then
		for id, v in c.storedMaterials do
			if SettlementRules.isMaterial(id) and isFinite(v) and v > 0 then
				mats[id] = v
			end
		end
	end
	local credits = if isFinite(c.storedCredits) and c.storedCredits > 0 then c.storedCredits else 0
	-- population (God-Creator view, 2026-12-12): drives the stage. Old saves without it start at their stage's band.
	local Population = getPopulation()
	local pop: number
	if isFinite(c.population) and c.population >= 1 then
		pop = math.min(c.population, Population.MAX)
	else
		pop = math.max(1, Population.bandLow(if Config.get(stage) then stage else Config.FIRST))
	end
	if Config.get(stage) then
		stage = Population.stageFor(pop) -- a known stage always matches its population
	end
	return { stage = stage, hp = hp, maxHp = maxHp, storedCredits = credits, storedMaterials = mats, population = pop }
end

-- One-time refund of the retired placeable structures (profile.structures of the 2026-12-03..08 builds): the build
-- cost of every structure that was still standing. Returns the grant (nil when there is nothing) and the count.
function SettlementRules.legacyRefund(structures: any): (any?, number)
	if type(structures) ~= "table" or type(structures.items) ~= "table" then
		return nil, 0
	end
	local credits, mats, n = 0, {}, 0
	for _, rec in structures.items do
		if type(rec) == "table" and type(rec.t) == "string" then
			local r = Config.LEGACY_STRUCTURE_REFUND[rec.t]
			local hp = tonumber(rec.hp)
			if r and (hp == nil or hp > 0) then
				n += 1
				credits += r.credits
				for id, k in r.materials do
					mats[id] = (mats[id] or 0) + k
				end
			end
		end
	end
	if n == 0 then
		return nil, 0
	end
	local tx: any = {}
	if credits > 0 then
		tx.currencies = { Credits = credits }
	end
	if next(mats) then
		tx.materials = mats
	end
	return tx, n
end

return SettlementRules
