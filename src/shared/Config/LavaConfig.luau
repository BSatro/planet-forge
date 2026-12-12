--!strict
-- LavaConfig — owner: Gameplay (God-Creator view, 2026-12-12). Pure: what the planet's Temperature DNA does to its
-- surface (server World/LavaBuilder builds it; LavaService rebuilds when it changes).
--   Temp  0-20  none            barren rock
--   Temp 21-40  cracks          thin glowing lines
--   Temp 41-60  pools           + lava pools
--   Temp 61-80  cones           + volcano cones (smoke)
--   Temp 81-100 massive         + massive volcanoes, lava rivers, ash clouds
-- Inside a tier every count and the volcano size grow with the temperature, so a hotter planet always looks hotter.
--   tierFor(temp) / features(temp) / volcanoScale(temp) / bucket(temp) / sites(slot, n, avoid)

local Shared = script.Parent.Parent
local WorldLayout = require(Shared.Config.WorldLayout)

local LavaConfig = {}

LavaConfig.TIERS = {
	{ id = "none", min = 0 },
	{ id = "cracks", min = 21 },
	{ id = "pools", min = 41 },
	{ id = "cones", min = 61 },
	{ id = "massive", min = 81 },
}
LavaConfig.BUCKET = 5 -- the surface is rebuilt when Temperature crosses a multiple of this (or a tier)
LavaConfig.COLONY_CLEAR_DEG = 24 -- lava never within this many degrees of the colony centre
LavaConfig.SITE_MIN_SEP_DEG = 9

local function clampTemp(t: any): number
	return math.clamp(tonumber(t) or 0, 0, 100)
end

function LavaConfig.tierFor(temp: any): string
	local t = clampTemp(temp)
	local id = "none"
	for _, tier in LavaConfig.TIERS do
		if t >= tier.min then
			id = tier.id
		end
	end
	return id
end

function LavaConfig.tierIndex(temp: any): number
	local t = clampTemp(temp)
	local idx = 1
	for i, tier in LavaConfig.TIERS do
		if t >= tier.min then
			idx = i
		end
	end
	return idx
end

-- Temperature rounded down to its bucket (rebuild key).
function LavaConfig.bucket(temp: any): number
	return math.floor(clampTemp(temp) / LavaConfig.BUCKET) * LavaConfig.BUCKET
end

local function grow(t: number, from: number, to: number, lo: number, hi: number): number
	if t < from then
		return 0
	end
	local k = math.clamp((t - from) / math.max(1, to - from), 0, 1)
	return math.floor(lo + (hi - lo) * k + 0.5)
end

-- Volcano size factor: 0 below 61, 1.0 at 61, 1.6 at 80, up to 2.6 at 100 (massive volcanoes).
function LavaConfig.volcanoScale(temp: any): number
	local t = clampTemp(temp)
	if t < 61 then
		return 0
	elseif t < 81 then
		return 1 + 0.6 * (t - 61) / 19
	end
	return 1.8 + 0.8 * (t - 81) / 19
end

-- What to build at this temperature.
function LavaConfig.features(temp: any): { cracks: number, pools: number, cones: number, massive: number, rivers: number, ash: boolean, tier: string, volcanoScale: number }
	local t = clampTemp(temp)
	return {
		tier = LavaConfig.tierFor(t),
		cracks = grow(t, 21, 100, 3, 14),
		pools = grow(t, 41, 100, 2, 7),
		cones = grow(t, 61, 100, 1, 4),
		massive = grow(t, 81, 100, 1, 2),
		rivers = grow(t, 81, 100, 2, 6),
		ash = t >= 81,
		volcanoScale = LavaConfig.volcanoScale(t),
	}
end

local function angleBetween(a: Vector3, b: Vector3): number
	return math.acos(math.clamp(a:Dot(b), -1, 1))
end

-- `n` deterministic surface directions (world space) for `slot`: a golden-angle spiral over the sphere, skipping
-- directions within `avoid[i].ang` radians of `avoid[i].dir` and too close to an earlier site. Same slot + n + avoid
-- -> same list, and the list for n is a prefix of the list for n + 1.
function LavaConfig.sites(slot: number, n: number, avoid: { { dir: Vector3, ang: number } }): { Vector3 }
	local out: { Vector3 } = {}
	local golden = math.pi * (3 - math.sqrt(5))
	local total = 160
	local offset = (slot * 0.618) % 1
	local sep = math.rad(LavaConfig.SITE_MIN_SEP_DEG)
	for i = 0, total - 1 do
		if #out >= n then
			break
		end
		local k = (i + offset) / total
		local y = 1 - 2 * k -- from the north pole down
		local r = math.sqrt(math.max(0, 1 - y * y))
		local a = i * golden + slot
		local dir = Vector3.new(math.cos(a) * r, y, math.sin(a) * r)
		local ok = true
		for _, z in avoid do
			if angleBetween(dir, z.dir) < z.ang then
				ok = false
				break
			end
		end
		if ok then
			for _, o in out do
				if angleBetween(dir, o) < sep then
					ok = false
					break
				end
			end
		end
		if ok then
			table.insert(out, dir)
		end
	end
	return out
end

LavaConfig.PLANET_RADIUS = WorldLayout.PLANET_RADIUS

return LavaConfig
