--!strict
-- SettlementLayout — owner: Gameplay (Settlement Progression, 2026-12-09). Pure geometry for the colony's surface
-- buildings (World/ColonyBuilder): where on the planet each of a stage's maxStructuresOnSurface buildings stands.
-- No Instance access (an optional isFree(dir) callback lets the server test physical rocks).
--
-- The colony is a square grid of cells (SettlementStageConfig.LAYOUT[visualTag].spacing) centred COLONY_POLAR_DEG from
-- the north pole on the far side from the station, laid out in the planet's STATION-RELATIVE frame (local +X = away
-- from the station, +Y = north pole; the frame the formation renderer uses), so every slot's colony looks the same.
-- Cells inside the zones the formation renderer keeps clear (return pad, spawn, Gravity Harvester + corridor) or on
-- rocks are skipped and replaced by cells of the next rings, nearest first.

local Shared = script.Parent.Parent
local Config = require(Shared.Config.SettlementStageConfig)
local WorldLayout = require(Shared.Config.WorldLayout)
local HarvestLayout = require(Shared.Harvest.HarvestLayout)
local Profile = require(Shared.Planet.PlanetVisualProfile)
local Density = require(Shared.Planet.FormationDensity)
local Population = require(Shared.Config.PopulationConfig)

local SettlementLayout = {}

local EXTRA_RINGS = 3 -- backup rings of cells around the stage's own grid

local function angleBetween(a: Vector3, b: Vector3): number
	return math.acos(math.clamp(a:Dot(b), -1, 1))
end

---------------------------------------------------------------- frames

-- Azimuth of the planet around the station (radians, atan2(z, x)).
function SettlementLayout.slotYaw(slot: number): number
	local c = WorldLayout.getSlotCenter(slot)
	local st = WorldLayout.STATION_CENTER
	return math.atan2(c.Z - st.Z, c.X - st.X)
end

local function frame(slot: number): CFrame
	return CFrame.Angles(0, -SettlementLayout.slotYaw(slot), 0)
end

function SettlementLayout.toWorldDir(slot: number, localDir: Vector3): Vector3
	return frame(slot):VectorToWorldSpace(localDir).Unit
end

function SettlementLayout.toLocalDir(slot: number, worldDir: Vector3): Vector3
	return frame(slot):VectorToObjectSpace(worldDir).Unit
end

-- Colony centre in the station-relative frame.
function SettlementLayout.centerLocalDir(): Vector3
	local p = math.rad(Config.COLONY_POLAR_DEG)
	return Vector3.new(math.sin(p), math.cos(p), 0)
end

---------------------------------------------------------------- clearance

-- Zones kept clear (world directions): the formation renderer's rules (FormationArt.blockedFor /
-- PlanetDecorator.buildBlocked) — north-pole return pad, spawn point, Gravity Harvester + the walking corridor between
-- spawn and harvester. Sizes are authored in studs on the R = 96 reference planet.
function SettlementLayout.blockedZones(slot: number, spawnPos: Vector3?): { { dir: Vector3, ang: number } }
	local R = WorldLayout.PLANET_RADIUS
	local center = WorldLayout.getSlotCenter(slot)
	local out = {}
	local function block(d: Vector3, refDeg: number)
		table.insert(out, { dir = d.Unit, ang = math.rad(refDeg) * Density.REFERENCE_RADIUS / R })
	end
	block(Vector3.yAxis, math.max(14, (Profile.VISUAL.POLAR_EXCLUSION_DEG or 0) * 0.6))
	local sp = spawnPos or WorldLayout.getPlanetSpawn(slot).Position
	local spawnDir = (sp - center).Unit
	block(spawnDir, 7)
	local hDir = (HarvestLayout.getBaseCFrame(slot).Position - center).Unit
	block(hDir, 16)
	for i = 1, 5 do
		block(spawnDir:Lerp(hDir, i / 6), 4)
	end
	return out
end

-- Angular radius of a building footprint (+ 1 stud margin) on the planet.
function SettlementLayout.footprintAng(footprint: number): number
	return (footprint + 1) / WorldLayout.PLANET_RADIUS
end

-- Smallest margin (radians) between this footprint and every blocked zone; >= 0 = clear.
function SettlementLayout.clearance(dir: Vector3, ang: number, blocked: { any }): number
	local clear = math.huge
	for _, b in blocked do
		clear = math.min(clear, angleBetween(dir, b.dir) - (b.ang + ang))
	end
	return clear
end

---------------------------------------------------------------- sites

export type Site = { dir: Vector3, cf: CFrame, index: number, landmark: boolean, col: number, row: number }

-- Cells of an n x n grid (offsets in cell units, centred: half-integers for even n) plus EXTRA_RINGS rings around it,
-- ordered: the stage's own grid first (nearest the centre first), then the rings (nearest first). Deterministic.
function SettlementLayout.cells(n: number): { { x: number, z: number, own: boolean } }
	local half = (n - 1) / 2
	local out = {}
	local span = n + 2 * EXTRA_RINGS
	local h2 = (span - 1) / 2
	for i = 0, span - 1 do
		for j = 0, span - 1 do
			local x, z = i - h2, j - h2
			table.insert(out, { x = x, z = z, own = math.abs(x) <= half + 1e-6 and math.abs(z) <= half + 1e-6 })
		end
	end
	table.sort(out, function(a, b)
		if a.own ~= b.own then
			return a.own
		end
		local da, db = a.x * a.x + a.z * a.z, b.x * b.x + b.z * b.z
		if math.abs(da - db) > 1e-6 then
			return da < db
		end
		local aa, ab = math.atan2(a.z, a.x), math.atan2(b.z, b.x)
		if math.abs(aa - ab) > 1e-6 then
			return aa < ab
		end
		return a.x < b.x
	end)
	return out
end

-- Grid size for a building count (1, 4, 9 ... 49 are squares; anything else rounds up).
function SettlementLayout.gridSize(count: number): number
	return math.max(1, math.ceil(math.sqrt(math.max(1, count)) - 1e-9))
end

-- The surface sites of `count` buildings with the given look (SettlementStageConfig.LAYOUT key) on `slot`.
-- Site.cf: position on the sphere, UpVector = surface normal, RightVector along the grid rows. The first site is the
-- landmark (the clear cell nearest the centre). isFree(dir) -> false skips a cell (rocks); spawnPos overrides the
-- slot's spawn point.
function SettlementLayout.sites(slot: number, count: number, look: string, isFree: ((Vector3) -> boolean)?, spawnPos: Vector3?): { Site }
	local L = Config.LAYOUT[look] or Config.LAYOUT.barren
	local R = WorldLayout.PLANET_RADIUS
	local center = WorldLayout.getSlotCenter(slot)
	local cL = SettlementLayout.centerLocalDir()
	local eL = Vector3.new(0, 0, 1)
	local nL = eL:Cross(cL).Unit
	local c = SettlementLayout.toWorldDir(slot, cL)
	local e = SettlementLayout.toWorldDir(slot, eL)
	local nn = SettlementLayout.toWorldDir(slot, nL)
	local blocked = SettlementLayout.blockedZones(slot, spawnPos)
	local ang = SettlementLayout.footprintAng(L.footprint)
	local n = SettlementLayout.gridSize(count)
	local out: { Site } = {}
	for _, cell in SettlementLayout.cells(n) do
		if #out >= count then
			break
		end
		local dir = (c * R + e * (cell.x * L.spacing) + nn * (cell.z * L.spacing)).Unit
		if SettlementLayout.clearance(dir, ang, blocked) >= 0 and (isFree == nil or isFree(dir)) then
			local right = e - dir * e:Dot(dir)
			right = if right.Magnitude > 1e-4 then right.Unit else WorldLayout.frameFromUp(dir).RightVector
			local cf = CFrame.fromMatrix(center + dir * R, right, dir) -- Z = right x up (right-handed)
			table.insert(out, { dir = dir, cf = cf, index = #out + 1, landmark = #out == 0, col = cell.x, row = cell.z })
		end
	end
	return out
end

---------------------------------------------------------------- growth sites (God-Creator view, 2026-12-12)

-- Cells of a square spiral of `span` x `span` (integer offsets), nearest the centre first. Deterministic.
local spiralCache: { [number]: { { x: number, z: number } } } = {}
local function spiral(span: number): { { x: number, z: number } }
	local cached = spiralCache[span]
	if cached then
		return cached
	end
	local h = (span - 1) / 2
	local out = {}
	for i = 0, span - 1 do
		for j = 0, span - 1 do
			table.insert(out, { x = i - h, z = j - h })
		end
	end
	table.sort(out, function(a, b)
		local da, db = a.x * a.x + a.z * a.z, b.x * b.x + b.z * b.z
		if math.abs(da - db) > 1e-6 then
			return da < db
		end
		local aa, ab = math.atan2(a.z, a.x), math.atan2(b.z, b.x)
		if math.abs(aa - ab) > 1e-6 then
			return aa < ab
		end
		return a.x < b.x
	end)
	spiralCache[span] = out
	return out
end

SettlementLayout.GROWTH_SPAN = 25 -- 25 x 25 cells: room for MAX_BUILDINGS (200) after skipped cells

-- Sites for a colony that GROWS (PopulationConfig): `count` buildings on a fixed spiral of PopulationConfig.CELL
-- spacing around the colony centre. The list for n is always a prefix of the list for n + 1 (same slot / isFree),
-- so new buildings are added without moving the old ones. Same clearance rules as sites(); isFree(dir) skips rocks.
function SettlementLayout.growthSites(slot: number, count: number, isFree: ((Vector3) -> boolean)?, spawnPos: Vector3?): { Site }
	local R = WorldLayout.PLANET_RADIUS
	local center = WorldLayout.getSlotCenter(slot)
	local cL = SettlementLayout.centerLocalDir()
	local eL = Vector3.new(0, 0, 1)
	local nL = eL:Cross(cL).Unit
	local c = SettlementLayout.toWorldDir(slot, cL)
	local e = SettlementLayout.toWorldDir(slot, eL)
	local nn = SettlementLayout.toWorldDir(slot, nL)
	local blocked = SettlementLayout.blockedZones(slot, spawnPos)
	local cell = Population.CELL
	local ang = SettlementLayout.footprintAng(cell * 0.35)
	local out: { Site } = {}
	for _, cc in spiral(SettlementLayout.GROWTH_SPAN) do
		if #out >= count then
			break
		end
		local dir = (c * R + e * (cc.x * cell) + nn * (cc.z * cell)).Unit
		if SettlementLayout.clearance(dir, ang, blocked) >= 0 and (isFree == nil or isFree(dir)) then
			local right = e - dir * e:Dot(dir)
			right = if right.Magnitude > 1e-4 then right.Unit else WorldLayout.frameFromUp(dir).RightVector
			local cf = CFrame.fromMatrix(center + dir * R, right, dir)
			table.insert(out, { dir = dir, cf = cf, index = #out + 1, landmark = #out == 0, col = cc.x, row = cc.z })
		end
	end
	return out
end

return SettlementLayout
