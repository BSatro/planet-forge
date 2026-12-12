--!strict
-- CreatorStationBuilder — owner: Gameplay (God-Creator view, 2026-12-12). The small orbital platform above each
-- planet that its owner spawns on and watches the planet from (WorldLayout.CREATOR_*). Parts only, all anchored.
--   build(slot) -> Model "Slot_n"   (WorldService parents it to Workspace.PF_CreatorStation)
-- Deck: a metal ring around a GLASS centre (the planet shows through the floor), a neon rim, a low glass railing,
-- two warp pads (SurfacePad -> the planet surface, ForgePad -> THE FORGE; CharacterService polls their positions),
-- a holo sign, fins and engine glows underneath (none under the glass), and a SpawnLocation "CreatorSpawn"
-- (Enabled, used as the owner's RespawnLocation; CharacterService places the character at getCreatorSpawn).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local WorldLayout = require(ReplicatedStorage.PF_Shared.Config.WorldLayout)
local VisualStyle = require(ReplicatedStorage.PF_Shared.Config.VisualStyle)

local CreatorStationBuilder = {}

local rgb = Color3.fromRGB
local METAL = rgb(64, 72, 92)
local METAL_DARK = rgb(36, 40, 54)
local CYAN = rgb(80, 230, 255)
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2)

local function part(parent: Instance, props: { [string]: any }, solid: boolean?): BasePart
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = solid ~= false
	p.CanQuery = solid ~= false
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.Metal
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Parent = parent
	return p
end

local function disc(parent: Instance, name: string, cf: CFrame, diameter: number, thickness: number, props: { [string]: any }, solid: boolean?): BasePart
	local p = part(parent, props, solid)
	p.Name = name
	p.Shape = Enum.PartType.Cylinder
	p.Size = Vector3.new(thickness, diameter, diameter)
	p.CFrame = cf * UPRIGHT
	return p
end

local function billboard(adornee: BasePart, title: string, sub: string, color: Color3, height: number)
	local bb = Instance.new("BillboardGui")
	bb.Name = "Label"
	bb.Size = UDim2.fromOffset(180, 40)
	bb.StudsOffsetWorldSpace = Vector3.new(0, height, 0)
	bb.MaxDistance = 90
	bb.LightInfluence = 0
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Size = UDim2.new(1, 0, 0, 22)
	t.Font = Enum.Font.GothamBold
	t.TextSize = 16
	t.TextColor3 = color
	t.TextStrokeTransparency = 0.4
	t.Text = title
	t.Parent = bb
	local s = Instance.new("TextLabel")
	s.BackgroundTransparency = 1
	s.Position = UDim2.fromOffset(0, 20)
	s.Size = UDim2.new(1, 0, 0, 16)
	s.Font = Enum.Font.Gotham
	s.TextSize = 12
	s.TextColor3 = rgb(200, 210, 230)
	s.TextStrokeTransparency = 0.5
	s.Text = sub
	s.Parent = bb
	bb.Parent = adornee
end

local function pad(m: Model, name: string, pos: Vector3, color: Color3, title: string, sub: string)
	local base = disc(m, name, CFrame.new(pos + Vector3.new(0, 0.12, 0)), 7, 0.3, { Material = Enum.Material.Neon, Color = color }, false)
	disc(m, name .. "Ring", CFrame.new(pos + Vector3.new(0, 0.06, 0)), 8.4, 0.2, { Material = Enum.Material.Neon, Color = VisualStyle.Color.Text, Transparency = 0.35 }, false)
	local e = Instance.new("ParticleEmitter")
	e.Texture = VisualStyle.Texture.Sparkle
	e.Color = ColorSequence.new(color)
	e.LightEmission = 1
	e.Rate = 5
	e.Lifetime = NumberRange.new(1, 1.6)
	e.Speed = NumberRange.new(2.5, 5)
	e.EmissionDirection = Enum.NormalId.Right -- cylinder axis = local X = world up here
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
	e.Parent = base
	billboard(base, title, sub, color, 5)
end

function CreatorStationBuilder.build(slot: number): Model
	local m = Instance.new("Model")
	m.Name = "Slot_" .. slot
	m.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	m:SetAttribute("PFSlot", slot)
	local accent = VisualStyle.slotColor(slot)
	local top = WorldLayout.getCreatorDeckCenter(slot)
	local R = WorldLayout.CREATOR_DECK_RADIUS
	local G = WorldLayout.CREATOR_GLASS_RADIUS
	local T = 1.2 -- deck thickness
	local deckCf = CFrame.new(top - Vector3.new(0, T / 2, 0))

	-- glass centre (walkable, see-through) + neon ring around it
	disc(m, "Glass", deckCf, G * 2 + 1, T * 0.6, { Material = Enum.Material.Glass, Color = rgb(150, 200, 255), Transparency = 0.82, Reflectance = 0.05 })
	disc(m, "GlassRing", deckCf * CFrame.new(0, T / 2 + 0.03, 0), G * 2 + 0.6, 0.08, { Material = Enum.Material.Neon, Color = CYAN, Transparency = 0.2 }, false)

	-- metal ring: 32 radial plates from the glass edge to the rim (overlapping at the inside)
	local n = 32
	local len = R - G
	local width = 2 * math.pi * R / n + 0.2
	for i = 0, n - 1 do
		local a = i * 2 * math.pi / n
		local cf = deckCf * CFrame.Angles(0, -a, 0) * CFrame.new(G + len / 2, 0, 0)
		local plate = part(m, { Name = "Deck", Size = Vector3.new(len, T, width), CFrame = cf, Color = if i % 2 == 0 then METAL else rgb(70, 78, 100) })
		plate.Material = Enum.Material.DiamondPlate
	end
	-- neon rim + glass railing (posts every 30 degrees)
	for i = 0, n - 1 do
		local a = (i + 0.5) * 2 * math.pi / n
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		local chord = 2 * R * math.sin(math.pi / n) + 0.15
		local look = CFrame.lookAt(top + dir * (R - 0.2), top + dir * (R - 0.2) + dir:Cross(Vector3.yAxis))
		part(m, { Name = "Rim", Size = Vector3.new(0.35, 0.3, chord), CFrame = look * CFrame.new(0, 0.15, 0), Material = Enum.Material.Neon, Color = accent }, false)
		part(m, { Name = "Railing", Size = Vector3.new(0.25, 2.6, chord), CFrame = look * CFrame.new(0, 1.5, 0), Material = Enum.Material.Glass, Color = rgb(140, 190, 255), Transparency = 0.7 })
		if i % 4 == 0 then
			part(m, { Name = "Post", Size = Vector3.new(0.5, 3.2, 0.5), CFrame = look * CFrame.new(0, 1.6, 0), Color = METAL_DARK })
		end
	end
	-- underside: fins + engine glows on the outer ring only (the glass centre stays clear)
	for i = 0, 3 do
		local a = i * math.pi / 2 + math.pi / 4
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		local base = top + dir * (R - 5) - Vector3.new(0, T + 2.2, 0)
		local cf = CFrame.lookAt(base, base + dir)
		part(m, { Name = "Fin", Size = Vector3.new(0.8, 4.4, 7), CFrame = cf, Color = METAL_DARK })
		local glow = disc(m, "Engine", CFrame.new(base - Vector3.new(0, 2.4, 0)), 2.2, 0.4, { Material = Enum.Material.Neon, Color = accent }, false)
		local l = Instance.new("PointLight")
		l.Color = accent
		l.Range = 12
		l.Brightness = 1.2
		l.Parent = glow
	end
	-- holo sign above the far side
	local fwd = Vector3.new((WorldLayout.STATION_CENTER - WorldLayout.getSlotCenter(slot)).X, 0, (WorldLayout.STATION_CENTER - WorldLayout.getSlotCenter(slot)).Z).Unit
	local signBase = part(m, { Name = "SignPost", Size = Vector3.new(0.6, 6, 0.6), CFrame = CFrame.new(top - fwd * (R - 2.5) + Vector3.new(0, 3, 0)), Color = METAL_DARK })
	billboard(signBase, string.format("CREATOR STATION · PLANET %02d", slot), "Your world turns below", accent, 4.5)

	-- pads
	pad(m, "SurfacePad", WorldLayout.getCreatorPadPosition(slot, "surface"), accent, "PLANET SURFACE", "Walk on your world")
	pad(m, "ForgePad", WorldLayout.getCreatorPadPosition(slot, "forge"), CYAN, "THE FORGE", "Social hub station")

	-- spawn (see header)
	local sp = Instance.new("SpawnLocation")
	sp.Name = "CreatorSpawn"
	sp.Anchored = true
	sp.CanCollide = false
	sp.CanQuery = false
	sp.CanTouch = false
	sp.CastShadow = false
	sp.Enabled = true
	sp.Neutral = true
	sp.Duration = 0
	sp.Transparency = 1
	sp.Size = Vector3.new(4, 0.2, 4)
	sp.CFrame = WorldLayout.getCreatorSpawn(slot) * CFrame.new(0, -3.4, 0)
	sp:SetAttribute("PFSpawnFor", slot)
	sp.Parent = m

	local l = Instance.new("PointLight")
	l.Color = rgb(190, 215, 255)
	l.Range = 28
	l.Brightness = 0.8
	l.Parent = signBase
	m.PrimaryPart = m:FindFirstChild("Glass") :: BasePart
	return m
end

return CreatorStationBuilder
