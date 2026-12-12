--!strict
-- PopulationConfig — owner: Gameplay (God-Creator view, 2026-12-12). Pure: the colony's POPULATION, which now drives
-- the settlement stage (SettlementStageConfig) automatically — no Advance button, no cost.
--   * Population grows over time (owner online) towards a CAPACITY set by the planet's DNA: the highest stage whose
--     minDna the planet meets (SettlementStageConfig — the same DNA gates as before), filled further by Life + Water
--     inside that stage's band. Logistic growth (fast while small, slowing near capacity); above capacity (DNA fell)
--     it shrinks slowly.
--   * Stage = the band the population is in: 0-10 Lone Survivor, 11-50 Hamlet, 51-200 Village, 201-1000 Town,
--     1001-5000 City, 5001-20000 Metropolis, 20001+ Province.
--   * Buildings: one per sqrt(population) (capped), placed in a fixed spiral so new ones are added as people arrive;
--     each is a home of the stage's look or, by DNA, a theme structure (water / life / energy / heat).
--   stageFor(p) / bandLow(id) / bandTop(id) / capacity(dna) / rate(dna) / step(p, cap, dna, dt) / buildingCount(p)
--   / themeWeights(dna) / themeFor(dna, seed, index) / afterRaid(p) / progressToNext(p)

local Shared = script.Parent.Parent
local StageConfig = require(Shared.Config.SettlementStageConfig)

local PopulationConfig = {}

-- Lower bound of each stage's band, in stage order (SettlementStageConfig.ORDER).
PopulationConfig.THRESHOLDS = {
	LoneSurvivor = 0,
	Hamlet = 11,
	Village = 51,
	Town = 201,
	City = 1001,
	Metropolis = 5001,
	Province = 20001,
} :: { [string]: number }
PopulationConfig.MAX = 50000 -- Province band top
PopulationConfig.AUTOMATIC = true -- stages follow the population; false would bring back the paid Advance (SettlementService)

-- Growth (per second, owner online): dP = RATE x (0.4 + 0.6 x Life/100) x (P + 1) x (1 - P / capacity)
PopulationConfig.BASE_RATE = 0.02 -- 1 -> 20 000 in about 9 minutes at Life 100 (logistic)
PopulationConfig.DECLINE_RATE = 0.01 -- above capacity: lose 1 % of the excess per second ...
PopulationConfig.DECLINE_MIN = 0.05 -- ... but at least this many people per second
PopulationConfig.BAND_FILL_MIN = 0.25 -- share of a band filled by an unlocked stage at Life + Water 0

-- Buildings
PopulationConfig.BUILDINGS_PER_SQRT = 1.0 -- count = round(sqrt(P) x this)
PopulationConfig.MAX_BUILDINGS = 200
PopulationConfig.CELL = 1.15 -- studs between building cells on the surface
PopulationConfig.THEME_SHARE = 0.4 -- share of buildings that are DNA theme structures instead of homes
PopulationConfig.THEMES = { "water", "life", "energy", "heat" }
PopulationConfig.THEME_DNA = { water = "Water", life = "Life", energy = "CosmicEnergy", heat = "Temperature" }
PopulationConfig.BUILDING_SCALE = 0.16 -- authored part models are built at full size, then scaled by this ...
PopulationConfig.BUILDING_MAX = 1.0 -- ... and capped so no building is taller / wider than this (brief: "buildings max 1 stud")
PopulationConfig.LANDMARK_MAX = 1.0 -- the landmark too (it stands out by its light and label, not by size)

local function bandIndex(id: string): number?
	return StageConfig.getStageIndex(id)
end

function PopulationConfig.bandLow(id: string): number
	return PopulationConfig.THRESHOLDS[id] or 0
end

function PopulationConfig.bandTop(id: string): number
	local i = bandIndex(id)
	local nextId = i and StageConfig.ORDER[i + 1]
	return if nextId then PopulationConfig.THRESHOLDS[nextId] - 1 else PopulationConfig.MAX
end

-- Stage id for a population (bands above).
function PopulationConfig.stageFor(p: number): string
	local best = StageConfig.FIRST
	for _, id in StageConfig.ORDER do
		if p >= PopulationConfig.THRESHOLDS[id] then
			best = id
		end
	end
	return best
end

local function dnaOf(dna: any, k: string): number
	local v = type(dna) == "table" and tonumber(dna[k]) or 0
	return math.clamp(v or 0, 0, 100)
end

-- Highest stage whose minDna the planet meets (Lone Survivor always).
function PopulationConfig.unlockedStage(dna: any): string
	local best = StageConfig.FIRST
	for _, id in StageConfig.ORDER do
		local def = StageConfig.get(id)
		local ok = true
		for param, need in (def and def.minDna) or {} do
			if dnaOf(dna, param) < need then
				ok = false
				break
			end
		end
		if ok then
			best = id
		else
			break -- stages are cumulative: a gap stops the ladder
		end
	end
	return best
end

-- Carrying capacity: inside the unlocked stage's band, filled by Life + Water (at least BAND_FILL_MIN of it).
function PopulationConfig.capacity(dna: any): number
	local id = PopulationConfig.unlockedStage(dna)
	local lo, hi = PopulationConfig.bandLow(id), PopulationConfig.bandTop(id)
	local fill = PopulationConfig.BAND_FILL_MIN + (1 - PopulationConfig.BAND_FILL_MIN) * (dnaOf(dna, "Life") + dnaOf(dna, "Water")) / 200
	return math.max(1, math.floor(lo + (hi - lo) * fill))
end

function PopulationConfig.rate(dna: any): number
	return PopulationConfig.BASE_RATE * (0.4 + 0.6 * dnaOf(dna, "Life") / 100)
end

-- One growth step. Returns the new population (never below 1, never above MAX).
function PopulationConfig.step(p: number, cap: number, dna: any, dt: number): number
	p = tonumber(p) or 1
	if p ~= p then
		p = 1 -- NaN guard (corrupt save)
	end
	p = math.clamp(p, 1, PopulationConfig.MAX)
	cap = math.clamp(cap, 1, PopulationConfig.MAX)
	if p < cap then
		local dp = PopulationConfig.rate(dna) * (p + 1) * (1 - p / cap) * dt
		return math.min(cap, p + math.max(dp, 0))
	elseif p > cap then
		local dp = math.max(PopulationConfig.DECLINE_MIN, PopulationConfig.DECLINE_RATE * (p - cap)) * dt
		return math.max(cap, p - dp)
	end
	return p
end

-- People per second right now (positive = growing).
function PopulationConfig.growthPerSecond(p: number, cap: number, dna: any): number
	return PopulationConfig.step(p, cap, dna, 1) - math.clamp(p, 1, PopulationConfig.MAX)
end

function PopulationConfig.buildingCount(p: number): number
	local n = math.floor(math.sqrt(math.max(1, p)) * PopulationConfig.BUILDINGS_PER_SQRT + 0.5)
	return math.clamp(n, 1, PopulationConfig.MAX_BUILDINGS)
end

-- Weights of the four themes from the DNA (each at least 5 so every theme can appear).
function PopulationConfig.themeWeights(dna: any): { [string]: number }
	local w = {}
	for _, t in PopulationConfig.THEMES do
		w[t] = 5 + dnaOf(dna, PopulationConfig.THEME_DNA[t])
	end
	return w
end

-- Deterministic 0..1 hash of (seed, index, salt).
local function hash01(seed: number, index: number, salt: number): number
	local x = math.sin(seed * 12.9898 + index * 78.233 + salt * 37.719) * 43758.5453
	return x - math.floor(x)
end
PopulationConfig.hash01 = hash01

-- "home" or a theme for building `index` (index 1 = the landmark = always "home"). Stable while DNA is stable.
function PopulationConfig.themeFor(dna: any, seed: number, index: number): string
	if index <= 1 or hash01(seed, index, 1) >= PopulationConfig.THEME_SHARE then
		return "home"
	end
	local w = PopulationConfig.themeWeights(dna)
	local total = 0
	for _, t in PopulationConfig.THEMES do
		total += w[t]
	end
	local r = hash01(seed, index, 2) * total
	for _, t in PopulationConfig.THEMES do
		r -= w[t]
		if r < 0 then
			return t
		end
	end
	return "life"
end

-- Population after the colony falls in a raid: just below its stage's band (one stage down); Lone Survivor halves.
function PopulationConfig.afterRaid(p: number): number
	local id = PopulationConfig.stageFor(p)
	local lo = PopulationConfig.bandLow(id)
	if lo <= 0 then
		return math.max(1, math.floor(p / 2))
	end
	return math.max(1, lo - 1)
end

-- Next stage threshold and 0..1 progress inside the current band (nil next at Province).
function PopulationConfig.progressToNext(p: number): (string?, number?, number)
	local id = PopulationConfig.stageFor(p)
	local nxt = StageConfig.getNextStage(id)
	if not nxt then
		return nil, nil, 1
	end
	local lo, target = PopulationConfig.bandLow(id), PopulationConfig.THRESHOLDS[nxt.id]
	return nxt.id, target, math.clamp((p - lo) / math.max(1, target - lo), 0, 1)
end

return PopulationConfig
