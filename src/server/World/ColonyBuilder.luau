--!strict
-- ColonyBuilder — owner: Gameplay (Settlement Progression, 2026-12-09). Builds the surface look of a colony from simple
-- parts (no toolbox assets), one model per stage look (SettlementStageConfig visualTag), on the sites
-- SettlementLayout.sites gives (first site = the landmark). Replaces World/StructureBuilder. Server-side; the model
-- replicates (ModelStreamingMode Atomic: streams in near players).
--   build(look, sites, info, themes?) -> Model   info = { ownerName, stageName, population, hp, maxHp, seed }
--   addBuildings(model, look, sites, from, themes, info) / removeAbove(model, keep)   the colony grows / shrinks
--   updateLabel(model, info)               the landmark's label: "<OWNER>'S <STAGE>", population, HP bar
-- God-Creator view (2026-12-12): every building is TINY (PopulationConfig.BUILDING_SCALE, at most BUILDING_MAX
-- studs) on a small planet, one per sqrt(population), and a share of them are DNA theme structures instead of homes:
-- water (pond + fishing hut on stilts), life (grove, farm), energy (crystal spires), heat (basalt forge, lava).
-- Looks: barren (survivor shelter + campfire) -> hamlet (tents around a fire) -> village (round huts, fields, a well)
-- -> town (brick houses, market stalls, a garrison tower) -> city (towers, factories, a spaceport) -> metropolis
-- (arcologies, an orbital tether) -> province (towers and arcologies around a capital spire).
-- Every part is Anchored, CanTouch false; bodies collide and are queryable (future raids raycast them); glow,
-- fire and tether parts do not.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Population = require(ReplicatedStorage.PF_Shared.Config.PopulationConfig)

local ColonyBuilder = {}

local rgb = Color3.fromRGB
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2) -- cylinder axis (X) -> up

local C = {
	wood = rgb(124, 88, 58),
	woodDark = rgb(82, 58, 40),
	canvas = rgb(198, 182, 146),
	thatch = rgb(178, 146, 86),
	stone = rgb(138, 134, 126),
	brick = rgb(150, 84, 66),
	plaster = rgb(214, 204, 186),
	roof = rgb(146, 62, 52),
	grass = rgb(92, 150, 72),
	metal = rgb(58, 64, 82),
	dark = rgb(34, 38, 52),
	concrete = rgb(150, 156, 168),
	glass = rgb(120, 170, 210),
	cyan = rgb(80, 230, 255),
	violet = rgb(170, 110, 255),
	gold = rgb(240, 196, 84),
	fire = rgb(255, 146, 48),
	water = rgb(70, 140, 210),
}
local AWNINGS = { rgb(220, 70, 70), rgb(70, 140, 230), rgb(240, 190, 60), rgb(90, 190, 110) }

local function part(model: Instance, props: { [string]: any }, solid: boolean): BasePart
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = solid
	p.CanQuery = solid
	p.CanTouch = false
	p.CastShadow = solid
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Parent = model
	return p
end

local function box(m: Instance, cf: CFrame, size: Vector3, color: Color3, material: Enum.Material?, name: string?): BasePart
	return part(m, { Name = name or "Body", Size = size, CFrame = cf, Color = color, Material = material or Enum.Material.SmoothPlastic }, true)
end

local function cyl(m: Instance, cf: CFrame, height: number, diameter: number, color: Color3, material: Enum.Material?, solid: boolean?): BasePart
	return part(m, { Name = "Body", Shape = Enum.PartType.Cylinder, Size = Vector3.new(height, diameter, diameter), CFrame = cf * UPRIGHT, Color = color, Material = material or Enum.Material.SmoothPlastic }, solid ~= false)
end

local function glow(m: Instance, cf: CFrame, size: Vector3, color: Color3, shape: Enum.PartType?): BasePart
	return part(m, { Name = "Glow", Shape = shape or Enum.PartType.Block, Size = size, CFrame = cf, Color = color, Material = Enum.Material.Neon }, false)
end

local function light(parent: BasePart, color: Color3, range: number, brightness: number?)
	local l = Instance.new("PointLight")
	l.Color = color
	l.Range = range
	l.Brightness = brightness or 1.4
	l.Shadows = false
	l.Parent = parent
end

-- Gable roof from two tilted slabs over a w (x) by d (z) footprint whose walls end at y = top.
local function gable(m: Instance, cf: CFrame, w: number, d: number, top: number, pitchDeg: number, color: Color3, material: Enum.Material?)
	local a = d / 2 + 0.35
	local th = math.rad(pitchDeg)
	local len = a / math.cos(th)
	local y = top + (a / 2) * math.tan(th) + 0.1
	box(m, cf * CFrame.new(0, y, -a / 2) * CFrame.Angles(-th, 0, 0), Vector3.new(w + 0.6, 0.35, len), color, material, "Roof")
	box(m, cf * CFrame.new(0, y, a / 2) * CFrame.Angles(th, 0, 0), Vector3.new(w + 0.6, 0.35, len), color, material, "Roof")
end

-- Cone roof from stacked discs over a round wall of diameter d ending at y = top.
local function cone(m: Instance, cf: CFrame, d: number, top: number, color: Color3)
	local steps = 4
	for k = 0, steps - 1 do
		local f = 1 - k / steps
		cyl(m, cf * CFrame.new(0, top + 0.3 + k * 0.55, 0), 0.55, (d + 0.8) * f + 0.4, color, Enum.Material.Fabric)
	end
end

local function campfire(m: Instance, cf: CFrame, ring: number)
	for k = 0, 5 do
		local a = k * math.pi / 3
		part(m, { Name = "Stone", Shape = Enum.PartType.Ball, Size = Vector3.one * 0.9, CFrame = cf * CFrame.new(math.cos(a) * ring, 0.3, math.sin(a) * ring), Color = C.stone, Material = Enum.Material.Slate }, true)
	end
	for k = 0, 2 do
		box(m, cf * CFrame.Angles(0, k * math.pi / 3, 0) * CFrame.new(0, 0.35, 0), Vector3.new(0.4, 0.4, 2.2), C.woodDark, Enum.Material.Wood, "Log")
	end
	local f = glow(m, cf * CFrame.new(0, 0.9, 0), Vector3.one * 0.9, C.fire, Enum.PartType.Ball)
	f.Transparency = 0.15
	local fire = Instance.new("Fire")
	fire.Size = 2.5
	fire.Heat = 4
	fire.Color = C.fire
	fire.SecondaryColor = rgb(255, 220, 120)
	fire.Parent = f
	light(f, C.fire, 16, 1.8)
end

---------------------------------------------------------------- looks: landmark (i == 1) and the rest

local function barren(m: Model, cf: CFrame, i: number, _rng: Random)
	if i == 1 then
		part(m, { Name = "Pod", Shape = Enum.PartType.Ball, Size = Vector3.one * 6, CFrame = cf * CFrame.new(0, 0.4, 0), Color = C.metal, Material = Enum.Material.Metal }, true)
		glow(m, cf * CFrame.new(0, 1.6, -2.75) * CFrame.Angles(math.rad(-20), 0, 0), Vector3.new(1.6, 1.2, 0.2), C.cyan)
		cyl(m, cf * CFrame.new(1.8, 3.8, 1.2), 4.2, 0.18, C.dark, Enum.Material.Metal, false)
		light(glow(m, cf * CFrame.new(1.8, 6, 1.2), Vector3.one * 0.45, C.cyan, Enum.PartType.Ball), C.cyan, 10)
		campfire(m, cf * CFrame.new(-1.2, 0, -5.2), 1.1)
	else
		box(m, cf * CFrame.new(0, 0.6, 0), Vector3.new(2.2, 1.2, 1.6), C.metal, Enum.Material.Metal, "Crate")
	end
end

local function hamlet(m: Model, cf: CFrame, i: number, rng: Random)
	if i == 1 then
		campfire(m, cf, 1.6)
		for k = 0, 1 do
			box(m, cf * CFrame.Angles(0, k * math.pi, 0) * CFrame.new(0, 0.3, 2.6), Vector3.new(2.6, 0.5, 0.6), C.wood, Enum.Material.Wood, "Bench")
		end
		return
	end
	local w, d = 3.2 + rng:NextNumber() * 0.6, 3.4
	box(m, cf * CFrame.new(0, 0.9, 0), Vector3.new(w, 1.8, d), C.wood, Enum.Material.WoodPlanks, "Walls")
	box(m, cf * CFrame.new(0, 0.8, -d / 2 - 0.01), Vector3.new(0.9, 1.4, 0.1), C.woodDark, Enum.Material.Wood, "Door")
	gable(m, cf, w, d, 1.8, 38, C.canvas, Enum.Material.Fabric)
end

local function village(m: Model, cf: CFrame, i: number, rng: Random)
	if i == 1 then
		cyl(m, cf * CFrame.new(0, 0.8, 0), 1.6, 4, C.stone, Enum.Material.Cobblestone)
		local water = cyl(m, cf * CFrame.new(0, 1.55, 0), 0.1, 3.2, C.water, Enum.Material.Glass, false)
		water.Transparency = 0.2
		for k = -1, 1, 2 do
			box(m, cf * CFrame.new(k * 1.7, 2.6, 0), Vector3.new(0.3, 2.2, 0.3), C.woodDark, Enum.Material.Wood, "Post")
		end
		gable(m, cf, 3.9, 2.4, 3.6, 30, C.thatch, Enum.Material.Fabric)
		return
	end
	if i % 4 == 0 then -- a field
		box(m, cf * CFrame.new(0, 0.15, 0), Vector3.new(6, 0.3, 6), C.grass, Enum.Material.Grass, "Field")
		for k = -2, 2 do
			box(m, cf * CFrame.new(k * 1.1, 0.45, 0), Vector3.new(0.35, 0.35, 5.2), rgb(110, 170, 80), Enum.Material.Grass, "Row")
		end
		return
	end
	local d = 4 + rng:NextNumber() * 0.6
	cyl(m, cf * CFrame.new(0, 1.3, 0), 2.6, d, C.plaster, Enum.Material.Plaster)
	box(m, cf * CFrame.new(0, 0.9, -d / 2 - 0.02), Vector3.new(0.9, 1.6, 0.2), C.woodDark, Enum.Material.Wood, "Door")
	cone(m, cf, d, 2.6, C.thatch)
end

local function town(m: Model, cf: CFrame, i: number, rng: Random)
	if i == 1 then
		cyl(m, cf * CFrame.new(0, 7, 0), 14, 5.5, C.stone, Enum.Material.Cobblestone)
		for k = 0, 7 do
			local a = k * math.pi / 4
			box(m, cf * CFrame.new(math.cos(a) * 2.45, 14.5, math.sin(a) * 2.45) * CFrame.Angles(0, -a, 0), Vector3.new(0.9, 1, 0.9), C.stone, Enum.Material.Cobblestone, "Merlon")
		end
		cyl(m, cf * CFrame.new(0, 17, 0), 5, 0.2, C.woodDark, Enum.Material.Wood, false)
		glow(m, cf * CFrame.new(0.85, 18.8, 0), Vector3.new(1.6, 1, 0.1), C.violet)
		return
	end
	if i % 4 == 0 then -- a market stall
		box(m, cf * CFrame.new(0, 0.6, 0), Vector3.new(3.6, 1.2, 1.8), C.wood, Enum.Material.WoodPlanks, "Counter")
		for k = -1, 1, 2 do
			box(m, cf * CFrame.new(k * 1.6, 1.4, 1.0), Vector3.new(0.25, 2.8, 0.25), C.woodDark, Enum.Material.Wood, "Post")
		end
		box(m, cf * CFrame.new(0, 2.9, 0.3) * CFrame.Angles(math.rad(-14), 0, 0), Vector3.new(4.2, 0.2, 2.8), AWNINGS[(i // 4) % #AWNINGS + 1], Enum.Material.Fabric, "Awning")
		box(m, cf * CFrame.new(1.2, 1.45, 0), Vector3.new(0.7, 0.5, 0.7), C.thatch, Enum.Material.Wood, "Crate")
		return
	end
	local w, d = 4.4, 3.8
	local h = 3.6 + (if rng:NextNumber() < 0.5 then 1.6 else 0)
	box(m, cf * CFrame.new(0, h / 2, 0), Vector3.new(w, h, d), if i % 3 == 0 then C.plaster else C.brick, if i % 3 == 0 then Enum.Material.Plaster else Enum.Material.Brick, "Walls")
	box(m, cf * CFrame.new(0, 0.9, -d / 2 - 0.02), Vector3.new(0.9, 1.7, 0.1), C.woodDark, Enum.Material.Wood, "Door")
	gable(m, cf, w, d, h, 34, C.roof, Enum.Material.Slate)
	box(m, cf * CFrame.new(w / 2 - 0.8, h + 1.2, 0.6), Vector3.new(0.6, 1.6, 0.6), C.stone, Enum.Material.Brick, "Chimney")
end

local function tower(m: Model, cf: CFrame, h: number, w: number, band: Color3, material: Enum.Material?)
	box(m, cf * CFrame.new(0, h / 2, 0), Vector3.new(w, h, w), C.concrete, material or Enum.Material.Concrete, "Tower")
	local n = math.max(1, math.floor(h / 4))
	for k = 1, n do
		local b = glow(m, cf * CFrame.new(0, k * h / (n + 1), 0), Vector3.new(w + 0.12, 0.3, w + 0.12), band)
		b.Transparency = 0.25
	end
end

local function city(m: Model, cf: CFrame, i: number, rng: Random)
	if i == 1 then
		cyl(m, cf * CFrame.new(0, 0.3, 0), 0.6, 9, C.dark, Enum.Material.Metal)
		local ring = cyl(m, cf * CFrame.new(0, 0.65, 0), 0.12, 7.4, C.cyan, Enum.Material.Neon, false)
		light(ring, C.cyan, 14)
		box(m, cf * CFrame.new(3.6, 5, 3.6), Vector3.new(1.6, 10, 1.6), C.metal, Enum.Material.Metal, "ControlTower")
		local top = box(m, cf * CFrame.new(3.6, 10.6, 3.6), Vector3.new(2.6, 1.4, 2.6), C.glass, Enum.Material.Glass, "Cab")
		top.Transparency = 0.3
		box(m, cf * CFrame.new(0, 1.4, 0), Vector3.new(2.2, 1.4, 5.4), C.concrete, Enum.Material.Metal, "Shuttle")
		box(m, cf * CFrame.new(0, 1.2, 0.6), Vector3.new(5.6, 0.25, 2), C.metal, Enum.Material.Metal, "Wings")
		return
	end
	if i % 5 == 0 then -- a factory
		box(m, cf * CFrame.new(0, 2, 0), Vector3.new(6.4, 4, 5), C.metal, Enum.Material.CorrodedMetal, "Hall")
		for k = -1, 1, 2 do
			cyl(m, cf * CFrame.new(k * 1.6, 5.5, 1.2), 7, 1.1, C.dark, Enum.Material.Metal)
		end
		glow(m, cf * CFrame.new(0, 2.6, -2.52), Vector3.new(4.6, 0.5, 0.1), C.fire)
		return
	end
	tower(m, cf, 9 + math.floor(rng:NextNumber() * 13), 4.4, C.cyan, if i % 2 == 0 then Enum.Material.Glass else Enum.Material.Concrete)
end

local function arcology(m: Model, cf: CFrame, h: number, band: Color3)
	local tiers = { { w = 6, f = 0.45 }, { w = 4.6, f = 0.33 }, { w = 3.2, f = 0.22 } }
	local y = 0
	for _, t in tiers do
		local th = h * t.f
		box(m, cf * CFrame.new(0, y + th / 2, 0), Vector3.new(t.w, th, t.w), C.glass, Enum.Material.Glass, "Tier")
		local b = glow(m, cf * CFrame.new(0, y + th, 0), Vector3.new(t.w + 0.15, 0.35, t.w + 0.15), band)
		b.Transparency = 0.2
		y += th
	end
	cyl(m, cf * CFrame.new(0, y + 1.8, 0), 3.6, 0.3, band, Enum.Material.Neon, false)
end

local function metropolis(m: Model, cf: CFrame, i: number, rng: Random)
	if i == 1 then
		cyl(m, cf * CFrame.new(0, 0.6, 0), 1.2, 8, C.dark, Enum.Material.Metal)
		local tether = cyl(m, cf * CFrame.new(0, 31, 0), 60, 1.1, C.cyan, Enum.Material.Neon, false)
		light(tether, C.cyan, 24, 2)
		for k = 1, 3 do
			local r = cyl(m, cf * CFrame.new(0, k * 14, 0), 0.4, 3.4, C.violet, Enum.Material.Neon, false)
			r.Transparency = 0.2
		end
		return
	end
	arcology(m, cf, 16 + rng:NextNumber() * 16, if i % 2 == 0 then C.cyan else C.violet)
end

local function province(m: Model, cf: CFrame, i: number, rng: Random)
	if i == 1 then
		local h = 0
		for _, t in { { w = 7, h = 12 }, { w = 5.2, h = 12 }, { w = 3.6, h = 10 } } do
			box(m, cf * CFrame.new(0, h + t.h / 2, 0), Vector3.new(t.w, t.h, t.w), C.concrete, Enum.Material.Marble, "Tier")
			glow(m, cf * CFrame.new(0, h + t.h, 0), Vector3.new(t.w + 0.2, 0.4, t.w + 0.2), C.gold)
			h += t.h
		end
		local tip = cyl(m, cf * CFrame.new(0, h + 4, 0), 8, 0.6, C.gold, Enum.Material.Neon, false)
		light(tip, C.gold, 22, 2)
		cyl(m, cf * CFrame.new(2.6, h - 4, 0), 7, 0.2, C.dark, Enum.Material.Metal, false)
		glow(m, cf * CFrame.new(3.6, h - 1.6, 0), Vector3.new(2, 1.3, 0.1), C.violet)
		return
	end
	if i % 3 == 0 then
		arcology(m, cf, 14 + rng:NextNumber() * 12, C.gold)
	else
		tower(m, cf, 8 + math.floor(rng:NextNumber() * 16), 4.2, if i % 2 == 0 then C.gold else C.cyan, Enum.Material.Glass)
	end
end

local LOOKS: { [string]: (Model, CFrame, number, Random) -> () } = {
	barren = barren,
	hamlet = hamlet,
	village = village,
	town = town,
	city = city,
	metropolis = metropolis,
	province = province,
}

---------------------------------------------------------------- label

local function label(model: Model, cf: CFrame, height: number)
	local anchor = part(model, { Name = "LabelAnchor", Size = Vector3.one * 0.2, CFrame = cf * CFrame.new(0, height, 0), Transparency = 1 }, false)
	local bb = Instance.new("BillboardGui")
	bb.Name = "Label"
	bb.Adornee = anchor
	bb.Size = UDim2.fromOffset(220, 56)
	bb.MaxDistance = 650 -- readable from the Creator Station's god camera
	bb.LightInfluence = 0
	bb.ResetOnSpawn = false
	local t = Instance.new("TextLabel")
	t.Name = "Title"
	t.BackgroundTransparency = 1
	t.Size = UDim2.new(1, 0, 0, 20)
	t.Font = Enum.Font.GothamBold
	t.TextSize = 15
	t.TextColor3 = Color3.new(1, 1, 1)
	t.TextStrokeTransparency = 0.4
	t.Text = ""
	t.Parent = bb
	local s = Instance.new("TextLabel")
	s.Name = "Status"
	s.BackgroundTransparency = 1
	s.Position = UDim2.fromOffset(0, 19)
	s.Size = UDim2.new(1, 0, 0, 16)
	s.Font = Enum.Font.Gotham
	s.TextSize = 12
	s.TextColor3 = rgb(200, 210, 230)
	s.TextStrokeTransparency = 0.5
	s.Text = ""
	s.Parent = bb
	local bar = Instance.new("Frame")
	bar.Name = "HpBar"
	bar.Position = UDim2.new(0.18, 0, 0, 40)
	bar.Size = UDim2.new(0.64, 0, 0, 6)
	bar.BackgroundColor3 = rgb(20, 22, 30)
	bar.BorderSizePixel = 0
	bar.Parent = bb
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = rgb(110, 230, 140)
	fill.BorderSizePixel = 0
	fill.Parent = bar
	bb.Parent = anchor
end

local LABEL_HEIGHT = 3.2 -- studs above the landmark site (tiny colony, God-Creator view 2026-12-12)

local function formatInt(n: number): string
	local s = tostring(math.floor(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return if out:sub(1, 1) == "," then out:sub(2) else out
end

function ColonyBuilder.updateLabel(model: Model, info: any)
	local bb = model:FindFirstChild("Label", true)
	if not bb then
		return
	end
	local title = bb:FindFirstChild("Title") :: TextLabel?
	local status = bb:FindFirstChild("Status") :: TextLabel?
	local fill = bb:FindFirstChild("Fill", true) :: Frame?
	local maxHp = math.max(1, info.maxHp or 1)
	local frac = math.clamp((info.hp or 0) / maxHp, 0, 1)
	if title then
		title.Text = string.upper(string.format("%s's %s", info.ownerName or "?", info.stageName or "Colony"))
	end
	if status then
		status.Text = string.format("pop. %s  ·  HP %d / %d", formatInt(info.population or 0), math.floor(info.hp or 0), maxHp)
	end
	if fill then
		fill.Size = UDim2.fromScale(frac, 1)
		fill.BackgroundColor3 = if frac > 0.5 then rgb(110, 230, 140) elseif frac > 0.25 then rgb(255, 200, 70) else rgb(255, 90, 100)
	end
end

---------------------------------------------------------------- DNA theme structures (God-Creator view, 2026-12-12)
-- Authored at "full" size like the homes, then scaled down with them. big = Town or later (a richer version).

local function water(m: Model, cf: CFrame, _i: number, rng: Random, big: boolean)
	cyl(m, cf * CFrame.new(0, 0.05, 0), 0.12, 6.6, rgb(214, 196, 150), Enum.Material.Sand, false)
	local pond = cyl(m, cf * CFrame.new(0, 0.12, 0), 0.14, 5.6, C.water, Enum.Material.Glass, false)
	pond.Transparency = 0.15
	local hx = 1.7
	for _, o in { Vector3.new(-1, 0, -0.9), Vector3.new(1, 0, -0.9), Vector3.new(-1, 0, 0.9), Vector3.new(1, 0, 0.9) } do
		box(m, cf * CFrame.new(hx + o.X, 1.1, o.Z), Vector3.new(0.25, 2.2, 0.25), C.woodDark, Enum.Material.Wood, "Stilt")
	end
	box(m, cf * CFrame.new(hx, 2.3, 0), Vector3.new(2.8, 0.3, 2.4), C.wood, Enum.Material.WoodPlanks, "Platform")
	box(m, cf * CFrame.new(hx, 3.1, 0), Vector3.new(2, 1.3, 1.7), rgb(120, 170, 200), Enum.Material.WoodPlanks, "Walls")
	box(m, cf * CFrame.new(hx, 3.05, -0.86), Vector3.new(0.6, 0.9, 0.06), C.woodDark, Enum.Material.Wood, "Door")
	gable(m, cf * CFrame.new(hx, 0, 0), 2, 1.7, 3.75, 34, rgb(70, 110, 160), Enum.Material.Slate)
	box(m, cf * CFrame.new(-1.3, 0.3, 0.8) * CFrame.Angles(0, rng:NextNumber(0, 3), 0), Vector3.new(1.5, 0.35, 0.6), C.wood, Enum.Material.Wood, "Boat")
	if big then
		box(m, cf * CFrame.new(-0.4, 0.35, -1.6), Vector3.new(3.2, 0.15, 0.6), C.wood, Enum.Material.WoodPlanks, "Dock")
		local beacon = glow(m, cf * CFrame.new(-2, 1.4, -1.6), Vector3.new(0.35, 0.35, 0.35), C.cyan, Enum.PartType.Ball)
		box(m, cf * CFrame.new(-2, 0.6, -1.6), Vector3.new(0.2, 1.2, 0.2), C.stone, Enum.Material.Concrete, "Post")
		light(beacon, C.cyan, 8, 1)
	end
end

local function tree(m: Model, cf: CFrame, h: number, rng: Random)
	cyl(m, cf * CFrame.new(0, h / 2, 0), h, 0.42, rgb(98, 70, 48), Enum.Material.Wood)
	local greens = { rgb(74, 150, 72), rgb(58, 128, 64), rgb(96, 168, 80), rgb(44, 110, 70) }
	local g = greens[rng:NextInteger(1, #greens)]
	part(m, { Name = "Leaves", Shape = Enum.PartType.Ball, Size = Vector3.one * (h * 0.95), CFrame = cf * CFrame.new(0, h * 1.05, 0), Color = g, Material = Enum.Material.LeafyGrass }, true)
	part(m, { Name = "Leaves", Shape = Enum.PartType.Ball, Size = Vector3.one * (h * 0.65), CFrame = cf * CFrame.new(h * 0.15, h * 1.55, -h * 0.1), Color = g:Lerp(Color3.new(1, 1, 1), 0.08), Material = Enum.Material.LeafyGrass }, true)
end

local function life(m: Model, cf: CFrame, _i: number, rng: Random, big: boolean)
	local n = if big then 4 else 3
	for k = 1, n do
		local a = k * 2 * math.pi / n + rng:NextNumber(0, 0.6)
		local r = rng:NextNumber(0.9, 2.1)
		tree(m, cf * CFrame.new(math.cos(a) * r, 0, math.sin(a) * r), rng:NextNumber(1.8, 2.8), rng)
	end
	if big then
		box(m, cf * CFrame.new(0, 0.1, 2.6), Vector3.new(3.6, 0.2, 1.8), rgb(120, 92, 60), Enum.Material.Ground, "Field")
		for r = -1, 1 do
			box(m, cf * CFrame.new(r * 1.1, 0.3, 2.6), Vector3.new(0.4, 0.35, 1.6), rgb(214, 184, 82), Enum.Material.Grass, "Crop")
		end
	end
end

local function energy(m: Model, cf: CFrame, _i: number, rng: Random, big: boolean)
	cyl(m, cf * CFrame.new(0, 0.2, 0), 0.4, 3.2, C.dark, Enum.Material.Basalt)
	local tints = { rgb(170, 110, 255), rgb(120, 200, 255), rgb(220, 140, 255) }
	local n = if big then 5 else 3
	for k = 1, n do
		local a = k * 2 * math.pi / n + rng:NextNumber(0, 0.5)
		local r = if k == 1 then 0 else rng:NextNumber(0.6, 1.1)
		local h = (if k == 1 then 4.6 else rng:NextNumber(2, 3.4)) * (if big then 1.3 else 1)
		local tint = tints[rng:NextInteger(1, #tints)]
		local c = part(m, { Name = "Crystal", Size = Vector3.new(0.75, h, 0.75), CFrame = cf * CFrame.new(math.cos(a) * r, 0.4 + h / 2, math.sin(a) * r) * CFrame.Angles(rng:NextNumber(-0.2, 0.2), a, rng:NextNumber(-0.2, 0.2)) * CFrame.Angles(0, math.pi / 4, 0), Color = tint, Material = Enum.Material.Glass, Transparency = 0.15 }, true)
		glow(m, c.CFrame * CFrame.new(0, h / 2 + 0.2, 0) * CFrame.Angles(0, math.pi / 4, 0), Vector3.new(0.5, 0.5, 0.5), tint)
	end
	if big then
		local ring = cyl(m, cf * CFrame.new(0, 3.2, 0), 0.12, 3.4, C.violet, Enum.Material.Neon, false)
		ring.Transparency = 0.35
		light(ring, C.violet, 8, 1)
	end
end

local function heat(m: Model, cf: CFrame, _i: number, rng: Random, big: boolean)
	local lava = rgb(255, 110, 30)
	box(m, cf * CFrame.new(0, 0.9, 0), Vector3.new(2.6, 1.8, 2.4), rgb(52, 44, 44), Enum.Material.Basalt, "Forge")
	box(m, cf * CFrame.new(0, 2.0, 0), Vector3.new(2.9, 0.35, 2.7), rgb(80, 60, 52), Enum.Material.Slate, "Roof")
	box(m, cf * CFrame.new(0.8, 2.9, 0.6), Vector3.new(0.6, 2, 0.6), rgb(60, 50, 48), Enum.Material.Brick, "Chimney")
	glow(m, cf * CFrame.new(0, 0.9, -1.21), Vector3.new(1.2, 0.7, 0.06), lava)
	glow(m, cf * CFrame.new(0, 0.06, -2.4) * CFrame.Angles(0, rng:NextNumber(-0.3, 0.3), 0), Vector3.new(0.4, 0.1, 2.6), lava)
	if big then
		for k = 0, 3 do
			local f = 1 - k / 4
			cyl(m, cf * CFrame.new(-2.2, 0.35 + k * 0.6, 1.6), 0.6, 3 * f + 0.4, rgb(70, 52, 48), Enum.Material.Basalt)
		end
		light(glow(m, cf * CFrame.new(-2.2, 2.75, 1.6), Vector3.one * 0.6, lava, Enum.PartType.Ball), lava, 8, 1.2)
	end
end

local THEMES: { [string]: (Model, CFrame, number, Random, boolean) -> () } = { water = water, life = life, energy = energy, heat = heat }

---------------------------------------------------------------- build

local BIG_FROM = { town = true, city = true, metropolis = true, province = true }

-- One building on `site`, built at authored size then scaled about the site (Population.BUILDING_SCALE, capped at
-- BUILDING_MAX / LANDMARK_MAX studs). Fire is removed (its minimum size is huge at this scale) and only every
-- sixth building keeps a (shortened) light, for performance.
local function buildOne(look: string, theme: string, site: any, info: any): Model
	local b = Instance.new("Model")
	b.Name = string.format("Building_%03d", site.index)
	b:SetAttribute("Look", look)
	b:SetAttribute("Theme", theme)
	b:SetAttribute("Landmark", site.landmark == true)
	local rng = Random.new((tonumber(info.seed) or 0) * 131 + site.index * 977)
	local twist = if site.landmark then 0 else ((site.index * 7) % 4) * math.pi / 2
	local cf = site.cf * CFrame.Angles(0, twist, 0)
	local fn = THEMES[theme]
	if fn then
		fn(b, cf, site.index, rng, BIG_FROM[look] == true)
	else
		(LOOKS[look] or barren)(b, cf, site.index, rng)
	end
	local lights = {}
	for _, d in b:GetDescendants() do
		if d:IsA("Fire") then
			d:Destroy()
		elseif d:IsA("PointLight") then
			table.insert(lights, { l = d, range = d.Range })
		end
	end
	b.WorldPivot = site.cf
	local ext = b:GetExtentsSize()
	local maxDim = math.max(ext.X, ext.Y, ext.Z, 0.01)
	local cap = if site.landmark then Population.LANDMARK_MAX else Population.BUILDING_MAX
	-- 3 % headroom: Roblox clamps very thin parts to a minimum size, which can push the extents just past the cap
	local s = math.min(Population.BUILDING_SCALE, cap * 0.97 / maxDim)
	b:ScaleTo(s)
	local keepLight = site.landmark or site.index % 6 == 0
	for _, x in lights do
		if keepLight then
			x.l.Range = math.clamp(x.range * s * 2.5, 2, 8)
		else
			x.l:Destroy()
		end
	end
	b:SetAttribute("Scale", s)
	return b
end

-- Adds buildings for sites[from..#sites] to the colony model. themes[i] = "home" | theme (PopulationConfig.themeFor).
function ColonyBuilder.addBuildings(model: Model, look: string, sites: { any }, from: number, themes: { string }, info: any)
	for i = from, #sites do
		local site = sites[i]
		if site and not model:FindFirstChild(string.format("Building_%03d", site.index)) then
			buildOne(look, themes[i] or "home", site, info).Parent = model
		end
	end
	if not model.PrimaryPart then
		local first = model:FindFirstChild("Building_001")
		model.PrimaryPart = first and first:FindFirstChildWhichIsA("BasePart", true) :: BasePart?
	end
end

-- Removes buildings with index > keep (population fell).
function ColonyBuilder.removeAbove(model: Model, keep: number)
	for _, b in model:GetChildren() do
		local n = tonumber(string.match(b.Name, "^Building_(%d+)$"))
		if n and n > keep then
			b:Destroy()
		end
	end
end

-- sites: SettlementLayout.growthSites(...) (site.cf, site.index, site.landmark); themes as in addBuildings
-- (defaults to "home" everywhere). Deterministic for the same seed.
function ColonyBuilder.build(look: string, sites: { any }, info: any, themes: { string }?): Model
	local m = Instance.new("Model")
	m.Name = "Colony"
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	ColonyBuilder.addBuildings(m, look, sites, 1, themes or {}, info)
	if sites[1] then
		label(m, sites[1].cf, LABEL_HEIGHT)
	end
	ColonyBuilder.updateLabel(m, info)
	return m
end

return ColonyBuilder
