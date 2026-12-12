--!strict
-- SettlementStageConfig — owner: Gameplay (Settlement Progression, 2026-12-09). Pure data: the colony growth ladder
-- that replaced the placeable economy structures (StructureConfig). A planet is one living colony that grows stage by
-- stage; its surface buildings are the result of that growth (SettlementService + World/ColonyBuilder).
--
-- Field meaning (as named): `minDna` = what the planet's DNA must reach to BE at this stage (so it gates advancing INTO
-- it), `costToAdvance` = what advancing FROM this stage to the next one costs. Lone Survivor -> Hamlet is therefore
-- free once the DNA allows it, and Province's cost is kept for a future stage 7 (nothing to advance to yet).
-- Resource keys: "Credits" is the currency, every other key is a material id (ItemCatalog.MATERIALS).
-- Indexes: STAGES is keyed by stage NUMBER 0..6; ORDER / getStageIndex are 1-based positions (getStageIndex("Hamlet")
-- = 2). getNextStage looks the next stage up by id, so the two numberings can't be mixed up.
local SettlementStageConfig = {}

SettlementStageConfig.STAGES = {
	[0] = {
		id = "LoneSurvivor",
		displayName = "Lone Survivor",
		description = "One soul on an empty rock.",
		minDna = { Life = 0, Water = 0, CosmicEnergy = 0 },
		generatePerSecond = { Credits = 0.1 },
		generateType = "Credits",
		costToAdvance = { Credits = 0, materials = {} },
		population = 1,
		visualTag = "barren",
		maxStructuresOnSurface = 1,
	},
	[1] = {
		id = "Hamlet",
		displayName = "Hamlet",
		description = "A few shelters and a fire.",
		minDna = { Life = 10, Water = 5 },
		generatePerSecond = { Credits = 0.5, IceMatter = 0.05 },
		generateType = "Mixed",
		costToAdvance = { Credits = 500, materials = { IceMatter = 20 } },
		population = 12,
		visualTag = "hamlet",
		maxStructuresOnSurface = 4,
	},
	[2] = {
		id = "Village",
		displayName = "Village",
		description = "Huts, fields, a well.",
		minDna = { Life = 30, Water = 20 },
		generatePerSecond = { Credits = 1.5, BioEssence = 0.1 },
		generateType = "Mixed",
		costToAdvance = { Credits = 2000, materials = { BioEssence = 10, CrystalFragments = 5 } },
		population = 60,
		visualTag = "village",
		maxStructuresOnSurface = 9,
	},
	[3] = {
		id = "Town",
		displayName = "Town",
		description = "Streets, markets, a garrison.",
		minDna = { Life = 60, Water = 45, CosmicEnergy = 10 },
		generatePerSecond = { Credits = 4.0, CrystalFragments = 0.2 },
		generateType = "Mixed",
		costToAdvance = { Credits = 8000, materials = { CrystalFragments = 40, PlasmaMatter = 10 } },
		population = 300,
		visualTag = "town",
		maxStructuresOnSurface = 16,
	},
	[4] = {
		id = "City",
		displayName = "City",
		description = "Towers, factories, spaceport.",
		minDna = { Life = 90, Water = 70, CosmicEnergy = 40 },
		generatePerSecond = { Credits = 10.0, PlasmaMatter = 0.4 },
		generateType = "Mixed",
		costToAdvance = { Credits = 25000, materials = { PlasmaMatter = 80, CosmicCatalyst = 2 } },
		population = 1500,
		visualTag = "city",
		maxStructuresOnSurface = 25,
	},
	[5] = {
		id = "Metropolis",
		displayName = "Metropolis",
		description = "Arcologies, orbital tether, millions.",
		minDna = { Life = 100, Water = 100, CosmicEnergy = 80 },
		generatePerSecond = { Credits = 25.0, CosmicCatalyst = 0.05 },
		generateType = "Mixed",
		costToAdvance = { Credits = 100000, materials = { CosmicCatalyst = 20 } },
		population = 8000,
		visualTag = "metropolis",
		maxStructuresOnSurface = 36,
	},
	[6] = {
		id = "Province",
		displayName = "Province",
		description = "Multiple cities under one banner.",
		minDna = { Life = 100, Water = 100, CosmicEnergy = 100 },
		generatePerSecond = { Credits = 50.0, CosmicCatalyst = 0.1 },
		generateType = "Mixed",
		costToAdvance = { Credits = 500000, materials = { CosmicCatalyst = 100 } }, -- reserved for a future stage 7
		population = 40000,
		visualTag = "province",
		maxStructuresOnSurface = 49,
	},
}

SettlementStageConfig.ORDER = { "LoneSurvivor", "Hamlet", "Village", "Town", "City", "Metropolis", "Province" }
SettlementStageConfig.FIRST = "LoneSurvivor"

local byId: { [string]: any } = {}
local numberOf: { [string]: number } = {}
for n, def in SettlementStageConfig.STAGES do
	byId[def.id] = def
	numberOf[def.id] = n
end

-- 1-based position in ORDER (LoneSurvivor = 1 ... Province = 7), nil for an unknown id.
function SettlementStageConfig.getStageIndex(id: string): number?
	for i, name in SettlementStageConfig.ORDER do
		if name == id then
			return i
		end
	end
	return nil
end

-- Stage NUMBER (the STAGES key): LoneSurvivor = 0 ... Province = 6.
function SettlementStageConfig.stageNumber(id: any): number?
	return if type(id) == "string" then numberOf[id] else nil
end

function SettlementStageConfig.get(id: any): any?
	return if type(id) == "string" then byId[id] else nil
end

-- The stage after `currentId`, nil at the last stage or for an unknown id. (Looked up by id: STAGES is keyed 0..6
-- while getStageIndex is 1-based, so STAGES[idx + 1] would skip a stage.)
function SettlementStageConfig.getNextStage(currentId: string): any?
	local idx = SettlementStageConfig.getStageIndex(currentId)
	if not idx or idx >= #SettlementStageConfig.ORDER then
		return nil
	end
	return byId[SettlementStageConfig.ORDER[idx + 1]]
end

function SettlementStageConfig.getPreviousStage(currentId: string): any?
	local idx = SettlementStageConfig.getStageIndex(currentId)
	if not idx or idx <= 1 then
		return nil
	end
	return byId[SettlementStageConfig.ORDER[idx - 1]]
end

---------------------------------------------------------------- tuning

SettlementStageConfig.TICK = 1 -- seconds between production ticks (owner online)
SettlementStageConfig.DEPOSIT_INTERVAL = 10 -- seconds between deposits of the whole units produced
SettlementStageConfig.STORE_CAP_SECONDS = 600 -- undeposited output is capped at this many seconds of production
SettlementStageConfig.MAX_HP = 100
SettlementStageConfig.HP_REGEN_PER_SECOND = 0.05 -- while the owner is online: 0 -> 100 HP in ~33 min
SettlementStageConfig.MAX_DAMAGE_PER_HIT = 1000
SettlementStageConfig.ON_DESTROYED = "drop" -- HP 0: "drop" one stage (Lone Survivor stays) | "reset" to Lone Survivor
SettlementStageConfig.RAID_COST_SHARE = 0.1 -- raider's share of the Credits it cost to reach the lost stage

---------------------------------------------------------------- surface layout (World/ColonyBuilder)

-- Colony centre: station-relative direction this far from the north pole, on the far side from the station (the
-- pole holds the return pad, the spawn and the Gravity Harvester). 42 since the planets shrank to R = 50 (God-Creator
-- view, 2026-12-12): the pole's keep-clear zones are fixed in studs, so they cover more degrees of a small planet.
SettlementStageConfig.COLONY_POLAR_DEG = 42
-- Grid of buildings per look: spacing between cell centres and the footprint radius kept clear (studs).
SettlementStageConfig.LAYOUT = {
	barren = { spacing = 10, footprint = 4 },
	hamlet = { spacing = 8, footprint = 3.2 },
	village = { spacing = 8, footprint = 3.4 },
	town = { spacing = 9, footprint = 3.8 },
	city = { spacing = 10, footprint = 4.2 },
	metropolis = { spacing = 10, footprint = 4.4 },
	province = { spacing = 9.5, footprint = 4.2 },
} :: { [string]: { spacing: number, footprint: number } }

---------------------------------------------------------------- names

SettlementStageConfig.REMOTE = "Settlement_Request" -- {requestId, action = "advance"} -> Action_Result
SettlementStageConfig.TAG = "Colony" -- CollectionService tag of the colony model
-- Player attributes (owner's own HUD)
SettlementStageConfig.ATTR = { STAGE = "PF_ColonyStage", HP = "PF_ColonyHp", MAX_HP = "PF_ColonyMaxHp" }
-- Planet slot model attributes (Workspace.PF_World.Planets.Slot_n, written by PlanetVisualPublisher, public)
SettlementStageConfig.PLANET_ATTR = { STAGE = "PF_SettlementStage", TAG = "PF_SettlementTag", POPULATION = "PF_SettlementPopulation" }

-- One-time refund of the retired placeable structures still saved in old profiles (profile.structures, 2026-12-03 to
-- 2026-12-08 builds): their full build cost, per standing structure.
SettlementStageConfig.LEGACY_STRUCTURE_REFUND = {
	CreditGenerator = { credits = 400, materials = { IceMatter = 10, MagmaMatter = 10 } },
	MaterialExtractor = { credits = 600, materials = { PlasmaMatter = 15, CrystalFragments = 5 } },
	ShieldProjector = { credits = 1500, materials = { PlasmaMatter = 20, CrystalFragments = 20 } },
}

return SettlementStageConfig
