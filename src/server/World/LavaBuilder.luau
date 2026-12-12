--!strict
-- LavaBuilder — owner: Gameplay (God-Creator view, 2026-12-12). The planet's volcanism from its Temperature DNA
-- (PF_Shared.Config.LavaConfig): glowing cracks -> lava pools -> volcano cones with smoke -> massive volcanoes with lava
-- rivers and ash clouds. Small, anchored parts only (a tiny planet seen from orbit), placed away from the north pole's
-- keep-clear zones and the colony.
--   build(slot, temperature, avoid) -> Model "Lava"   avoid = { { dir, ang } } (SettlementLayout.blockedZones + colony)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local WorldLayout = require(ReplicatedStorage.PF_Shared.Config.WorldLayout)
local LavaConfig = require(ReplicatedStorage.PF_Shared.Config.LavaConfig)

local LavaBuilder = {}

local rgb = Color3.fromRGB
local LAVA = rgb(255, 96, 24)
local LAVA_HOT = rgb(255, 170, 60)
local BASALT = rgb(46, 38, 38)
local BASALT_2 = rgb(66, 52, 48)
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2)
local SMOKE = "rbxasset://textures/particles/smoke_main.dds"

local function part(parent: Instance, props: { [string]: any }): BasePart
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Parent = parent
	return p
end

-- Frame on the sphere at `dir` (UpVector = normal), lifted `lift` studs, rotated `twist` about the normal.
local function surface(center: Vector3, R: number, dir: Vector3, lift: number, twist: number?): CFrame
	return CFrame.new(center + dir * (R + lift)) * WorldLayout.frameFromUp(dir, twist or 0)
end

local function disc(parent: Instance, cf: CFrame, diameter: number, height: number, color: Color3, material: Enum.Material, name: string): BasePart
	return part(parent, { Name = name, Shape = Enum.PartType.Cylinder, Size = Vector3.new(height, diameter, diameter), CFrame = cf * UPRIGHT, Color = color, Material = material })
end

local function emitter(parent: BasePart, color: Color3, size: number, rate: number, speed: number, life: number)
	local e = Instance.new("ParticleEmitter")
	e.Texture = SMOKE
	e.Color = ColorSequence.new(color)
	e.LightEmission = 0
	e.Rate = rate
	e.Lifetime = NumberRange.new(life * 0.7, life)
	e.Speed = NumberRange.new(speed * 0.6, speed)
	e.SpreadAngle = Vector2.new(18, 18)
	e.EmissionDirection = Enum.NormalId.Right -- cylinder axis (local X) = surface normal
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, size * 0.4), NumberSequenceKeypoint.new(1, size) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 1) })
	e.Parent = parent
end

-- Walk along the surface from dir: `n` segments of length `len`, turning a little each step. Returns the points.
local function walk(rng: Random, R: number, dir: Vector3, n: number, len: number): { Vector3 }
	local pts = { dir }
	local f = WorldLayout.frameFromUp(dir, rng:NextNumber(0, math.pi * 2))
	local t = f.RightVector
	local d = dir
	for _ = 1, n do
		local turn = rng:NextNumber(-0.5, 0.5)
		t = (t * math.cos(turn) + d:Cross(t) * math.sin(turn)).Unit
		local nd = (d * R + t * len).Unit
		t = (t - nd * t:Dot(nd)).Unit
		d = nd
		table.insert(pts, d)
	end
	return pts
end

local function segment(parent: Instance, center: Vector3, R: number, a: Vector3, b: Vector3, width: number, lift: number, color: Color3, glow: boolean)
	local pa, pb = center + a * (R + lift), center + b * (R + lift)
	local mid = (pa + pb) / 2
	local up = (a + b).Unit
	local len = (pb - pa).Magnitude
	if len < 1e-3 then
		return
	end
	local cf = CFrame.lookAt(mid, pb, up)
	part(parent, { Name = if glow then "Lava" else "Rock", Size = Vector3.new(width, width * 0.5, len + width * 0.6), CFrame = cf, Color = color, Material = if glow then Enum.Material.Neon else Enum.Material.Basalt })
end

local function crack(m: Model, rng: Random, center: Vector3, R: number, dir: Vector3, k: number)
	local pts = walk(rng, R, dir, rng:NextInteger(3, 5), rng:NextNumber(0.8, 1.3))
	for i = 1, #pts - 1 do
		segment(m, center, R, pts[i], pts[i + 1], 0.3, 0.02, BASALT, false)
		segment(m, center, R, pts[i], pts[i + 1], 0.12 + 0.04 * k, 0.07, if i % 2 == 0 then LAVA else LAVA_HOT, true)
	end
end

local function pool(m: Model, rng: Random, center: Vector3, R: number, dir: Vector3, withLight: boolean)
	local d = rng:NextNumber(1.2, 2.2)
	disc(m, surface(center, R, dir, 0.06), d + 0.6, 0.18, BASALT_2, Enum.Material.Basalt, "PoolRim")
	local lava = disc(m, surface(center, R, dir, 0.12), d, 0.1, LAVA, Enum.Material.Neon, "Pool")
	if withLight then
		local l = Instance.new("PointLight")
		l.Color = LAVA
		l.Range = 6
		l.Brightness = 1.4
		l.Parent = lava
	end
end

-- A volcano cone of base diameter `base` and height `h`, crater glowing, smoke from the top; flows on big ones.
local function volcano(m: Model, rng: Random, center: Vector3, R: number, dir: Vector3, base: number, h: number, massive: boolean)
	local steps = if massive then 7 else 5
	for k = 0, steps - 1 do
		local f = 1 - k / steps
		local lift = (k + 0.5) * h / steps
		disc(m, surface(center, R, dir, lift), base * (0.22 + 0.78 * f), h / steps + 0.05, if k % 2 == 0 then BASALT else BASALT_2, Enum.Material.Basalt, "Cone")
	end
	local crater = disc(m, surface(center, R, dir, h + 0.03), base * 0.2, 0.12, LAVA_HOT, Enum.Material.Neon, "Crater")
	local l = Instance.new("PointLight")
	l.Color = LAVA
	l.Range = if massive then 12 else 7
	l.Brightness = 1.6
	l.Parent = crater
	emitter(crater, rgb(90, 86, 84), if massive then 2.2 else 1.2, if massive then 6 else 3, if massive then 2.2 else 1.4, if massive then 5 else 3.5)
	-- lava flows down the flanks
	local flows = if massive then 4 else 2
	local f0 = WorldLayout.frameFromUp(dir, rng:NextNumber(0, 6.28))
	for i = 1, flows do
		local a = i * 2 * math.pi / flows + rng:NextNumber(-0.3, 0.3)
		local t = (f0.RightVector * math.cos(a) + f0.LookVector * math.sin(a))
		local top = center + dir * (R + h * 0.92) + t * base * 0.1
		local foot = center + (dir * R + t * base * 0.55).Unit * (R + 0.08)
		local mid = (top + foot) / 2
		local cf = CFrame.lookAt(mid, foot, dir)
		part(m, { Name = "Flow", Size = Vector3.new(base * 0.06 + 0.08, 0.08, (foot - top).Magnitude), CFrame = cf, Color = LAVA, Material = Enum.Material.Neon })
	end
	if massive then
		-- ash cloud
		for i = 1, 3 do
			local off = WorldLayout.frameFromUp(dir, i * 2.1).RightVector * rng:NextNumber(0.5, 1.6)
			local p = part(m, { Name = "Ash", Shape = Enum.PartType.Ball, Size = Vector3.one * rng:NextNumber(1.6, 2.8), CFrame = CFrame.new(center + dir * (R + h + 2.2 + i * 0.6) + off), Color = rgb(60, 56, 58), Material = Enum.Material.SmoothPlastic, Transparency = 0.45 })
			if i == 1 then
				local e = Instance.new("ParticleEmitter")
				e.Texture = SMOKE
				e.Color = ColorSequence.new(rgb(40, 36, 38))
				e.Rate = 4
				e.Lifetime = NumberRange.new(4, 6)
				e.Speed = NumberRange.new(0.4, 0.9)
				e.SpreadAngle = Vector2.new(180, 180)
				e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 3) })
				e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 1) })
				e.Parent = p
			end
		end
	end
end

local function river(m: Model, rng: Random, center: Vector3, R: number, dir: Vector3)
	local pts = walk(rng, R, dir, rng:NextInteger(6, 9), rng:NextNumber(1.0, 1.5))
	for i = 1, #pts - 1 do
		segment(m, center, R, pts[i], pts[i + 1], 0.5, 0.03, BASALT, false)
		segment(m, center, R, pts[i], pts[i + 1], 0.32, 0.08, if i % 3 == 0 then LAVA_HOT else LAVA, true)
	end
end

function LavaBuilder.build(slot: number, temperature: number, avoid: { { dir: Vector3, ang: number } }): Model
	local m = Instance.new("Model")
	m.Name = "Lava"
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	local feat = LavaConfig.features(temperature)
	m:SetAttribute("Tier", feat.tier)
	m:SetAttribute("Temperature", LavaConfig.bucket(temperature))
	if feat.tier == "none" then
		return m
	end
	local center = WorldLayout.getSlotCenter(slot)
	local R = WorldLayout.PLANET_RADIUS
	local total = feat.massive + feat.cones + feat.pools + feat.cracks
	local sites = LavaConfig.sites(slot, total, avoid)
	local rng = Random.new(slot * 7717 + LavaConfig.bucket(temperature))
	local i = 0
	local function nextSite(): Vector3?
		i += 1
		return sites[i]
	end
	local vs = feat.volcanoScale
	local tierK = LavaConfig.tierIndex(temperature) - 1
	for _ = 1, feat.massive do
		local d = nextSite()
		if d then
			volcano(m, rng, center, R, d, 5.5 * vs, 3.6 * vs, true)
			for _ = 1, math.max(1, math.floor(feat.rivers / math.max(1, feat.massive))) do
				river(m, rng, center, R, (d * R + WorldLayout.frameFromUp(d, rng:NextNumber(0, 6.28)).RightVector * (2.8 * vs)).Unit)
			end
		end
	end
	for _ = 1, feat.cones do
		local d = nextSite()
		if d then
			volcano(m, rng, center, R, d, 3.2 * vs, 2.0 * vs, false)
		end
	end
	for k = 1, feat.pools do
		local d = nextSite()
		if d then
			pool(m, rng, center, R, d, k <= 2)
		end
	end
	for _ = 1, feat.cracks do
		local d = nextSite()
		if d then
			crack(m, rng, center, R, d, tierK)
		end
	end
	m:SetAttribute("Parts", #m:GetChildren())
	return m
end

return LavaBuilder
