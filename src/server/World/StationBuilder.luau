--!strict
-- StationBuilder — owner: Developer A. Builds THE FORGE, the shared social hub, from primitives only
-- (no toolbox assets). Deterministic; ~750 parts (budget 800); ModelStreamingMode Persistent so the hub is always
-- visible. Animated pieces (reactor rings, hologram planets, lab globe, meteor sample) are tagged with
-- the attribute PFSpin = <rad/s> and spun on the CLIENT (StationFX), never on the server.
-- 2026-11-27 hub rework (planet-first spawn): players spawn on their own planets; THE FORGE is where they meet.
--   * spaceship hangar look: NO Neon anywhere (steel / gunmetal / diamond-plate, painted floor markings),
--     hangar frame of light masts + overhead truss with warm floodlights (SpotLights), dim hub grade on the client
--   * social points: COSMIC STORE (shop), RIFT CREW board + muster ring at the portal, PLANET REGISTRY board +
--     owner labels on the hologram. Board texts are written live by HubService (server); geometry/collision of
--     deck, docks and pads is unchanged.
--
-- Layout (angles measured like WorldLayout slots: 0 deg = +X, counter-clockwise towards +Z):
--   centre      : fusion reactor
--   r 20..64    : 8 floor guide lines (one per dock, slot colour)
--   r ~56       : districts at 22.5 (Planet Lab), 112.5 (Meteor Terminal), 157.5 (Hologram),
--                 202.5 (Rift Portal), 292.5 (Cosmetic Shop); directory pylons at 67.5/247.5/337.5
--   r 80..116   : 8 docking sectors at the slot angles, warp pad at r = 106
--   r 79.5      : hangar frame (8 light masts between the docks + overhead truss ring)
--   below deck  : stepped hull with steel bands and fins (silhouette)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local WorldLayout = require(ReplicatedStorage.PF_Shared.Config.WorldLayout)
local VisualStyle = require(ReplicatedStorage.PF_Shared.Config.VisualStyle)

local C = VisualStyle.Color
local StationBuilder = {}

-- Hangar palette (hub rework 2026-11-27). Slot colours stay for way-finding, as paint instead of light.
local H = {
	Steel = Color3.fromRGB(122, 128, 136),
	SteelLight = Color3.fromRGB(170, 174, 180),
	Gunmetal = Color3.fromRGB(50, 54, 61),
	Plate = Color3.fromRGB(84, 88, 96), -- deck plating
	Paint = Color3.fromRGB(214, 216, 218), -- white floor paint
	Hazard = Color3.fromRGB(226, 178, 52), -- safety yellow
	Lamp = Color3.fromRGB(255, 236, 212), -- warm-white fixtures
	Core = Color3.fromRGB(255, 176, 104), -- drive core glow (ForceField, not Neon)
	Screen = Color3.fromRGB(46, 76, 92), -- unlit console glass
}
StationBuilder.Palette = H

local CENTER = WorldLayout.STATION_CENTER
local TOP = WorldLayout.getDeckTop()
local PLAZA_R = WorldLayout.STATION_DECK_SIZE.X / 2
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2) -- turns a Cylinder's X axis to world Y

----------------------------------------------------------------------------------------------------
-- primitives

local function part(parent: Instance, props: { [string]: any }): BasePart
	local cls = props.ClassName or "Part"
	local p = Instance.new(cls) :: BasePart
	p.Anchored = true
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.Metal
	for k, v in props do
		if k ~= "ClassName" then
			(p :: any)[k] = v
		end
	end
	p.Parent = parent
	return p
end

-- decorative: no collision, not hit by the ground probe, no shadows
local function deco(parent: Instance, props: { [string]: any }): BasePart
	props.CanCollide = false
	props.CanQuery = false
	if props.CastShadow == nil then
		props.CastShadow = false
	end
	return part(parent, props)
end

-- decorative trim (was neon() before the hub rework): metal unless a material is given
local function trim(parent: Instance, props: { [string]: any }): BasePart
	if props.Material == nil then
		props.Material = Enum.Material.Metal
	end
	return deco(parent, props)
end

-- painted floor / wall marking in a given colour (flat, matte)
local function paint(parent: Instance, props: { [string]: any }): BasePart
	props.Material = Enum.Material.SmoothPlastic
	return deco(parent, props)
end

-- vertical disc (Cylinder) centred at `pos`
local function disc(parent: Instance, pos: Vector3, diameter: number, thickness: number, props: { [string]: any }, solid: boolean?): BasePart
	props.Shape = Enum.PartType.Cylinder
	props.Size = Vector3.new(thickness, diameter, diameter)
	props.CFrame = CFrame.new(pos) * UPRIGHT
	if solid then
		return part(parent, props)
	end
	return deco(parent, props)
end

local function model(parent: Instance, name: string): Model
	local m = Instance.new("Model")
	m.Name = name
	m.Parent = parent
	return m
end

-- ring of tangent blocks around `cf`'s Y axis (cf defines centre + ring plane = local XZ)
local function ring(parent: Instance, cf: CFrame, radius: number, count: number, segSize: Vector3, props: { [string]: any }, solid: boolean?)
	for i = 1, count do
		local a = (i / count) * math.pi * 2
		local p = table.clone(props)
		p.Size = Vector3.new(segSize.X, segSize.Y, 2 * math.pi * radius / count * 1.04)
		p.CFrame = cf * CFrame.Angles(0, a, 0) * CFrame.new(radius, 0, 0)
		if solid then
			part(parent, p)
		else
			deco(parent, p)
		end
	end
end

local function polar(r: number, angleDeg: number, y: number): Vector3
	local a = math.rad(angleDeg)
	return Vector3.new(CENTER.X + math.cos(a) * r, y, CENTER.Z + math.sin(a) * r)
end

-- CFrame at polar position whose LookVector points at the reactor (front faces the plaza centre)
local function facingCenter(r: number, angleDeg: number, y: number): CFrame
	local pos = polar(r, angleDeg, y)
	return CFrame.lookAt(pos, Vector3.new(CENTER.X, y, CENTER.Z))
end

local function sign(p: BasePart, face: Enum.NormalId, title: string, subtitle: string?, accent: Color3, ppsOverride: number?)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Sign"
	gui.Face = face
	gui.LightInfluence = 0
	gui.Brightness = 1.6
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = ppsOverride or 32
	gui.MaxDistance = 320
	local bg = Instance.new("Frame")
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = Color3.fromRGB(10, 12, 24)
	bg.BackgroundTransparency = 0.15
	bg.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = accent
	stroke.Thickness = 3
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = bg
	local t = Instance.new("TextLabel")
	t.Name = "Title"
	t.BackgroundTransparency = 1
	t.Size = UDim2.fromScale(0.92, if subtitle then 0.58 else 0.8)
	t.Position = UDim2.fromScale(0.04, if subtitle then 0.06 else 0.1)
	t.Font = Enum.Font.GothamBlack
	t.TextScaled = true
	t.TextColor3 = accent
	t.Text = title
	t.Parent = bg
	if subtitle then
		local s = Instance.new("TextLabel")
		s.Name = "Subtitle"
		s.BackgroundTransparency = 1
		s.Size = UDim2.fromScale(0.92, 0.3)
		s.Position = UDim2.fromScale(0.04, 0.64)
		s.Font = Enum.Font.GothamMedium
		s.TextScaled = true
		s.TextColor3 = C.Text
		s.Text = subtitle
		s.Parent = bg
	end
	gui.Parent = p
end

local function light(parent: BasePart, color: Color3, range: number, brightness: number)
	local l = Instance.new("PointLight")
	l.Color = color
	l.Range = range
	l.Brightness = brightness
	l.Shadows = false
	l.Parent = parent
end

local function sparkles(parent: BasePart, color: Color3, rate: number, speed: number, size: number)
	local e = Instance.new("ParticleEmitter")
	e.Texture = VisualStyle.Texture.Sparkle
	e.Color = ColorSequence.new(color)
	e.LightEmission = 1
	e.Rate = rate
	e.Lifetime = NumberRange.new(1.2, 2.2)
	e.Speed = NumberRange.new(speed * 0.6, speed)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, size), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
	e.SpreadAngle = Vector2.new(12, 12)
	e.Parent = parent
	return e
end

-- Live screen for HubService: a board part with a SurfaceGui "Board" whose Frame "Body" holds named labels.
local function screenPart(parent: Instance, name: string, cf: CFrame, size: Vector2, pps: number, accent: Color3): (BasePart, Frame)
	local p = part(parent, { Name = name, Size = Vector3.new(size.X, size.Y, 0.5), CFrame = cf, Color = H.Gunmetal, CanQuery = false })
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Board"
	gui.Face = Enum.NormalId.Front
	gui.LightInfluence = 0
	gui.Brightness = 1.4
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = pps
	gui.MaxDistance = 260
	local body = Instance.new("Frame")
	body.Name = "Body"
	body.Size = UDim2.fromScale(1, 1)
	body.BackgroundColor3 = Color3.fromRGB(14, 16, 20)
	body.BackgroundTransparency = 0.08
	body.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = accent
	stroke.Thickness = 3
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = body
	gui.Parent = p
	return p, body
end

local function label(parent: Instance, name: string, text: string, pos: UDim2, size: UDim2, color: Color3, font: Enum.Font, props: { [string]: any }?): TextLabel
	local t = Instance.new("TextLabel")
	t.Name = name
	t.BackgroundTransparency = 1
	t.Position = pos
	t.Size = size
	t.Font = font
	t.TextColor3 = color
	t.Text = text
	t.TextScaled = true
	t.TextXAlignment = Enum.TextXAlignment.Left
	if props then
		for k, v in props do
			(t :: any)[k] = v
		end
	end
	t.Parent = parent
	return t
end

----------------------------------------------------------------------------------------------------
-- sections

local function buildPlaza(root: Model)
	local m = model(root, "Plaza")
	local deck = disc(m, CENTER, PLAZA_R * 2, WorldLayout.STATION_DECK_SIZE.Y, { Name = "Deck", Color = H.Plate, Material = Enum.Material.DiamondPlate }, true)
	deck.CanQuery = true
	-- steel edge band around the deck rim
	disc(m, CENTER + Vector3.new(0, 1.2, 0), PLAZA_R * 2 + 1.2, 1.2, { Name = "RimBand", Color = H.SteelLight, Material = Enum.Material.Metal })
	-- inner inlay framed by a painted safety ring (yellow disc underneath a slightly smaller inlay disc)
	disc(m, Vector3.new(CENTER.X, TOP + 0.08, CENTER.Z), 132, 0.16, { Name = "InlayRing", Color = H.Hazard, Material = Enum.Material.SmoothPlastic })
	disc(m, Vector3.new(CENTER.X, TOP + 0.12, CENTER.Z), 130, 0.2, { Name = "Inlay", Color = H.Gunmetal, Material = Enum.Material.SmoothPlastic })
	disc(m, Vector3.new(CENTER.X, TOP + 0.2, CENTER.Z), 36, 0.16, { Name = "ReactorRing", Color = H.Paint, Material = Enum.Material.SmoothPlastic })
	disc(m, Vector3.new(CENTER.X, TOP + 0.24, CENTER.Z), 34, 0.2, { Name = "ReactorInlay", Color = H.Steel, Material = Enum.Material.Metal })

	-- painted floor guide lines: reactor -> each dock, in that slot's colour
	for slot = 1, WorldLayout.SLOT_COUNT do
		local a = (slot - 1) * 360 / WorldLayout.SLOT_COUNT
		local mid = polar(52, a, TOP + 0.12)
		paint(m, {
			Name = "Guide_" .. slot,
			Size = Vector3.new(0.9, 0.4, 64),
			CFrame = CFrame.lookAt(mid, polar(100, a, TOP + 0.12)),
			Color = VisualStyle.slotColor(slot),
		})
	end

	-- perimeter railing (glass + steel handrail), open where docks attach
	local rail = model(m, "Railing")
	local segs = 72
	for i = 1, segs do
		local aDeg = (i - 0.5) * 360 / segs
		local nearDock = false
		for slot = 1, WorldLayout.SLOT_COUNT do
			local d = math.abs(((aDeg - (slot - 1) * 45) + 180) % 360 - 180)
			if d < 7 then
				nearDock = true
			end
		end
		if not nearDock then
			local len = 2 * math.pi * (PLAZA_R - 0.8) / segs * 1.02
			local cf = CFrame.lookAt(polar(PLAZA_R - 0.8, aDeg, TOP + 1.4), Vector3.new(CENTER.X, TOP + 1.4, CENTER.Z))
			part(rail, { Name = "Glass", Size = Vector3.new(len, 2.8, 0.4), CFrame = cf, Material = Enum.Material.Glass, Color = C.Glass, Transparency = 0.55, CastShadow = false, CanQuery = false })
			trim(rail, { Name = "Cap", Size = Vector3.new(len, 0.25, 0.5), CFrame = cf * CFrame.new(0, 1.5, 0), Color = H.SteelLight })
		end
	end

	-- hub spawn pad: fallback only (players spawn on their own planets; CharacterService places precisely)
	local spawnCf = WorldLayout.getStationSpawn()
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "PF_StationSpawn"
	spawn.Anchored = true
	spawn.CanCollide = false
	spawn.CanQuery = false
	spawn.CanTouch = false
	spawn.Size = Vector3.new(7, 0.3, 7)
	spawn.CFrame = CFrame.new(spawnCf.Position.X, TOP + 0.3, spawnCf.Position.Z)
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Material = Enum.Material.SmoothPlastic
	spawn.Color = H.Steel
	spawn.Transparency = 1 -- only the painted ring marks the spawn
	spawn.TopSurface = Enum.SurfaceType.Smooth
	spawn.Parent = m
	disc(m, Vector3.new(spawnCf.Position.X, TOP + 0.28, spawnCf.Position.Z), 9, 0.12, { Name = "SpawnRing", Color = H.Paint, Material = Enum.Material.SmoothPlastic })
end

local function buildReactor(root: Model)
	local m = model(root, "Reactor")
	local base = disc(m, Vector3.new(CENTER.X, TOP + 2, CENTER.Z), 26, 4, { Name = "Pedestal", Color = H.Gunmetal }, true)
	base.CanQuery = true
	disc(m, Vector3.new(CENTER.X, TOP + 2.4, CENTER.Z), 26.8, 0.6, { Name = "PedestalBand", Color = H.Hazard, Material = Enum.Material.SmoothPlastic })
	disc(m, Vector3.new(CENTER.X, TOP + 6, CENTER.Z), 18, 4, { Name = "Tier", Color = H.Steel }, true)
	part(m, { Name = "Column", Shape = Enum.PartType.Cylinder, Size = Vector3.new(40, 7, 7), CFrame = CFrame.new(CENTER.X, TOP + 28, CENTER.Z) * UPRIGHT, Material = Enum.Material.Glass, Color = Color3.fromRGB(150, 168, 186), Transparency = 0.5, CastShadow = false })
	local corePos = Vector3.new(CENTER.X, TOP + 28, CENTER.Z)
	-- drive core: shimmering ForceField sphere lit from inside (no Neon)
	local core = trim(m, { Name = "Core", Shape = Enum.PartType.Ball, Size = Vector3.one * 16, CFrame = CFrame.new(corePos), Material = Enum.Material.ForceField, Color = H.Core })
	light(core, H.Core, 56, 2.2)
	deco(m, { Name = "Shell", Shape = Enum.PartType.Ball, Size = Vector3.one * 22, CFrame = CFrame.new(corePos), Material = Enum.Material.ForceField, Color = Color3.fromRGB(196, 206, 218) })

	-- containment rings: machined steel (client spins them via PFSpin)
	local ringDefs = {
		{ r = 14.5, tilt = CFrame.Angles(math.rad(18), 0, 0), color = H.SteelLight, spin = 0.6 },
		{ r = 17, tilt = CFrame.Angles(0, 0, math.rad(-24)), color = H.Steel, spin = -0.45 },
		{ r = 19.5, tilt = CFrame.Angles(math.rad(-10), 0, math.rad(12)), color = H.Gunmetal, spin = 0.3 },
	}
	for i, d in ringDefs do
		local rm = model(m, "Ring" .. i)
		ring(rm, CFrame.new(corePos) * d.tilt, d.r, 26, Vector3.new(1.1, 0.7, 0), { Material = Enum.Material.Metal, Color = d.color })
		rm:SetAttribute("PFSpin", d.spin)
		rm:SetAttribute("PFSpinAxis", (CFrame.new() * d.tilt).UpVector)
	end

	-- cage pylons + top cap + spire
	for k = 0, 3 do
		local a = 45 + k * 90
		local p = part(m, { Name = "Pylon", Size = Vector3.new(1.6, 42, 1.6), CFrame = CFrame.new(polar(10.5, a, TOP + 29)), Color = H.Steel })
		trim(m, { Name = "PylonStrip", Size = Vector3.new(0.3, 38, 0.3), CFrame = p.CFrame * CFrame.new(0, 0, 0) * CFrame.new((CENTER - p.Position).Unit * 0.9), Color = H.Gunmetal })
		-- energy beam from pylon to core
		local a0 = Instance.new("Attachment")
		a0.Position = Vector3.new(0, -4, 0)
		a0.Parent = p
		local a1 = Instance.new("Attachment")
		a1.Parent = core
		local b = Instance.new("Beam")
		b.Attachment0, b.Attachment1 = a0, a1
		b.Color = ColorSequence.new(H.Lamp, H.Core)
		b.LightEmission = 0.4
		b.Width0, b.Width1 = 0.3, 1.1
		b.Transparency = NumberSequence.new(0.6)
		b.FaceCamera = true
		b.Parent = p
	end
	disc(m, Vector3.new(CENTER.X, TOP + 51, CENTER.Z), 26, 2.4, { Name = "Cap", Color = H.Gunmetal }, true)
	disc(m, Vector3.new(CENTER.X, TOP + 51, CENTER.Z), 26.8, 0.5, { Name = "CapBand", Color = H.SteelLight, Material = Enum.Material.Metal })
	part(m, { Name = "Spire", Shape = Enum.PartType.Cylinder, Size = Vector3.new(26, 1.4, 1.4), CFrame = CFrame.new(CENTER.X, TOP + 65, CENTER.Z) * UPRIGHT, Color = H.Steel })
	-- red navigation beacon (glass lens)
	trim(m, { Name = "SpireTip", Shape = Enum.PartType.Ball, Size = Vector3.one * 3, CFrame = CFrame.new(CENTER.X, TOP + 78.5, CENTER.Z), Material = Enum.Material.Glass, Color = Color3.fromRGB(230, 60, 52) })
end

local function buildHull(root: Model)
	local m = model(root, "Hull")
	local tiers = {
		{ d = 150, h = 8, y = -7, band = H.SteelLight },
		{ d = 118, h = 12, y = -17, band = H.Steel },
		{ d = 80, h = 16, y = -31, band = H.SteelLight },
		{ d = 44, h = 22, y = -50, band = H.Steel },
	}
	for i, t in tiers do
		local p = disc(m, CENTER + Vector3.new(0, t.y, 0), t.d, t.h, { Name = "Tier" .. i, Color = if i % 2 == 1 then H.Gunmetal else H.Steel }, true)
		p.CanQuery = false
		disc(m, CENTER + Vector3.new(0, t.y, 0), t.d + 1, 1, { Name = "Band" .. i, Color = t.band, Material = Enum.Material.Metal })
	end
	-- engine exhaust glow (ForceField, not Neon)
	local tip = trim(m, { Name = "Exhaust", Shape = Enum.PartType.Ball, Size = Vector3.one * 20, CFrame = CFrame.new(CENTER + Vector3.new(0, -62, 0)), Material = Enum.Material.ForceField, Color = H.Core })
	light(tip, H.Core, 50, 1.6)
	-- fins between the docks
	for k = 0, 7 do
		local a = 22.5 + k * 45
		local pos = polar(62, a, CENTER.Y - 20)
		local cf = CFrame.lookAt(pos, Vector3.new(CENTER.X, pos.Y, CENTER.Z))
		part(m, { ClassName = "WedgePart", Name = "Fin", Size = Vector3.new(2, 28, 44), CFrame = cf * CFrame.Angles(0, math.pi, 0) * CFrame.Angles(math.pi, 0, 0), Color = H.Steel, CanQuery = false })
		trim(m, { Name = "FinLight", Size = Vector3.new(0.4, 0.4, 30), CFrame = cf * CFrame.new(0, -12, 0) * CFrame.Angles(math.rad(-18), 0, 0), Color = H.Gunmetal })
	end
end

local function buildDock(root: Instance, slot: number)
	local m = model(root, "Dock_" .. slot)
	m:SetAttribute("PFSlot", slot)
	local color = VisualStyle.slotColor(slot)
	local a = math.deg(WorldLayout.getSlotAngle(slot))
	local base = CFrame.lookAt(Vector3.new(CENTER.X, TOP, CENTER.Z), polar(10, a, TOP)) -- LookVector = outward
	local function at(r: number, x: number, y: number): CFrame
		return base * CFrame.new(x, y, -r)
	end
	local bridge = part(m, { Name = "Bridge", Size = Vector3.new(16, 6, 38), CFrame = at(97, 0, -3), Color = H.Plate, Material = Enum.Material.DiamondPlate })
	bridge.CanQuery = true
	for _, x in { -7.7, 7.7 } do
		paint(m, { Name = "EdgeLight", Size = Vector3.new(0.4, 0.3, 36), CFrame = at(98, x, 0.15), Color = color })
		part(m, { Name = "Rail", Size = Vector3.new(0.4, 2.8, 30), CFrame = at(99, x * 1.06, 1.4), Material = Enum.Material.Glass, Color = C.Glass, Transparency = 0.55, CastShadow = false, CanQuery = false })
		trim(m, { Name = "RailCap", Size = Vector3.new(0.5, 0.25, 30), CFrame = at(99, x * 1.06, 2.9), Color = H.SteelLight })
		part(m, { Name = "GatePillar", Size = Vector3.new(2, 16, 2), CFrame = at(113, x * 0.92, 8), Color = H.Steel, CanQuery = false })
		paint(m, { Name = "GatePillarLight", Size = Vector3.new(0.4, 14, 0.4), CFrame = at(113, x * 0.92 - math.sign(x) * 1.1, 8), Color = color })
	end
	local beam = part(m, { Name = "GateBeam", Size = Vector3.new(17, 3.2, 2.2), CFrame = at(113, 0, 17.4), Color = H.Gunmetal, CanQuery = false })
	sign(beam, Enum.NormalId.Back, string.format("PLANET %02d", slot), "UNCLAIMED", color, 24)
	trim(m, { Name = "GateBeamLight", Size = Vector3.new(15, 0.3, 0.3), CFrame = at(112, 0, 15.6), Color = H.SteelLight })
	local padPos = WorldLayout.getStationPadPosition(slot)
	local pad = disc(m, padPos + Vector3.new(0, 0.12, 0), 10, 0.2, { Name = "WarpPad", Color = color, Material = Enum.Material.SmoothPlastic, Transparency = 0.1 })
	pad:SetAttribute("PFWarpTarget", slot)
	disc(m, padPos + Vector3.new(0, 0.08, 0), 11.5, 0.12, { Name = "WarpPadRing", Color = H.Hazard, Material = Enum.Material.SmoothPlastic })
	sparkles(pad :: BasePart, color, 5, 6, 0.8)
end

local function districtFloor(m: Model, cf: CFrame, diameter: number, accent: Color3)
	local f = disc(m, cf.Position + Vector3.new(0, 0.3 - (cf.Position.Y - TOP), 0), diameter, 0.6, { Name = "Floor", Color = H.Gunmetal, Material = Enum.Material.SmoothPlastic }, true)
	f.CanQuery = true
	disc(m, Vector3.new(cf.Position.X, TOP + 0.25, cf.Position.Z), diameter + 0.8, 0.4, { Name = "FloorRing", Color = accent, Material = Enum.Material.SmoothPlastic })
end

local function signPost(m: Model, cf: CFrame, title: string, subtitle: string, accent: Color3)
	local board = part(m, { Name = "SignBoard", Size = Vector3.new(13, 3.2, 0.5), CFrame = cf, Color = H.Gunmetal, CanQuery = false })
	sign(board, Enum.NormalId.Front, title, subtitle, accent)
	for _, x in { -5.5, 5.5 } do
		part(m, { Name = "SignLeg", Size = Vector3.new(0.5, cf.Position.Y - TOP, 0.5), CFrame = cf * CFrame.new(x, -(cf.Position.Y - TOP) / 2 - 1.6, 0.4), Color = H.Steel, CanQuery = false })
	end
end

local function buildPlanetLab(root: Instance)
	local m = model(root, "PlanetLab")
	local cf = facingCenter(58, 22.5, TOP)
	districtFloor(m, cf, 26, C.Cyan)
	part(m, { Name = "Dome", Shape = Enum.PartType.Ball, Size = Vector3.one * 22, CFrame = cf, Material = Enum.Material.Glass, Color = C.Glass, Transparency = 0.6, CastShadow = false })
	for k = 0, 5 do
		local ribCf = cf * CFrame.Angles(0, k * math.pi / 6, 0)
		ring(m, ribCf * CFrame.Angles(0, 0, math.pi / 2), 11.1, 14, Vector3.new(0.35, 0.35, 0), { Material = Enum.Material.Metal, Color = H.SteelLight })
	end
	disc(m, cf.Position + Vector3.new(0, 1.8, 0), 5, 3, { Name = "Pedestal", Color = H.Gunmetal }, true)
	local globe = model(m, "Globe")
	part(globe, { Name = "Planet", Shape = Enum.PartType.Ball, Size = Vector3.one * 6, CFrame = cf + Vector3.new(0, 7, 0), Material = Enum.Material.Rock, Color = C.RockBase, CanQuery = false })
	ring(globe, (cf + Vector3.new(0, 7, 0)) * CFrame.Angles(math.rad(20), 0, 0), 4.6, 18, Vector3.new(0.25, 0.25, 0), { Material = Enum.Material.Metal, Color = H.SteelLight })
	globe:SetAttribute("PFSpin", 0.35)
	globe:SetAttribute("PFSpinAxis", Vector3.yAxis)
	light(m:FindFirstChild("Pedestal") :: BasePart, C.Cyan, 22, 1.1)
	signPost(m, cf * CFrame.new(0, 4.6, -14), "DNA LAB", "Evolve your planet · open the DNA LAB from your HUD", C.Cyan)
end

local function buildMeteorTerminal(root: Instance)
	local m = model(root, "MeteorTerminal")
	local cf = facingCenter(58, 112.5, TOP)
	districtFloor(m, cf, 24, Color3.fromRGB(255, 160, 70))
	-- containment frame
	local frameCf = cf * CFrame.new(0, 0, 3)
	for _, o in { Vector3.new(-4, 0, -4), Vector3.new(4, 0, -4), Vector3.new(-4, 0, 4), Vector3.new(4, 0, 4) } do
		part(m, { Name = "FramePost", Size = Vector3.new(0.9, 12, 0.9), CFrame = frameCf * CFrame.new(o + Vector3.new(0, 6.6, 0)), Color = H.Steel })
		paint(m, { Name = "FrameLight", Size = Vector3.new(0.25, 10, 0.25), CFrame = frameCf * CFrame.new(o * 0.9 + Vector3.new(0, 6.6, 0)), Color = H.Hazard })
	end
	part(m, { Name = "FrameTop", Size = Vector3.new(9.8, 0.8, 9.8), CFrame = frameCf * CFrame.new(0, 12.6, 0), Color = H.Gunmetal, CanQuery = false })
	local sample = model(m, "MeteorSample")
	local mc = frameCf * CFrame.new(0, 6.5, 0)
	for i, s in { Vector3.new(4, 3.4, 3.6), Vector3.new(3, 3, 3.2), Vector3.new(2.6, 2.4, 2.8), Vector3.new(2.2, 2, 2.4) } do
		local off = CFrame.Angles(i * 0.9, i * 1.7, i * 0.6) * CFrame.new(i * 0.25, 0, -i * 0.2)
		part(sample, { Name = "Rock", Size = s, CFrame = mc * off, Material = Enum.Material.Basalt, Color = Color3.fromRGB(58, 52, 50), CanCollide = false, CanQuery = false })
	end
	trim(sample, { Name = "Vein", Size = Vector3.new(0.25, 3.6, 0.25), CFrame = mc * CFrame.Angles(0.4, 0, 0.7), Material = Enum.Material.Glass, Color = Color3.fromRGB(255, 150, 60) })
	trim(sample, { Name = "Vein", Size = Vector3.new(0.25, 3, 0.25), CFrame = mc * CFrame.Angles(-0.6, 0.8, 0.2) * CFrame.new(0.6, 0, 0), Material = Enum.Material.Glass, Color = C.Cyan })
	sample:SetAttribute("PFSpin", 0.25)
	sample:SetAttribute("PFSpinAxis", Vector3.new(0.2, 1, 0.1).Unit)
	-- consoles
	for _, x in { -6.5, 6.5 } do
		local desk = part(m, { Name = "Console", Size = Vector3.new(4.5, 3.2, 2.4), CFrame = cf * CFrame.new(x, 1.9, -6.5) * CFrame.Angles(0, math.rad(x > 0 and 20 or -20), 0), Color = H.Steel })
		trim(m, { Name = "Screen", Size = Vector3.new(3.8, 0.12, 1.8), CFrame = desk.CFrame * CFrame.new(0, 1.65, 0) * CFrame.Angles(math.rad(-20), 0, 0), Material = Enum.Material.Glass, Color = H.Screen, Transparency = 0.1 })
	end
	light(m:FindFirstChild("FrameTop") :: BasePart, Color3.fromRGB(255, 196, 140), 22, 1.2)
	signPost(m, cf * CFrame.new(0, 4.6, -12.5), "METEOR RESEARCH", "Sample analysis terminal", Color3.fromRGB(255, 170, 80))
end

local function buildHologram(root: Instance)
	local m = model(root, "PlanetHologram")
	local cf = facingCenter(56, 157.5, TOP)
	disc(m, cf.Position + Vector3.new(0, 0.9, 0), 13, 1.8, { Name = "Projector", Color = H.Gunmetal }, true)
	disc(m, cf.Position + Vector3.new(0, 1.85, 0), 9, 0.15, { Name = "Emitter", Color = H.SteelLight, Material = Enum.Material.Metal })
	local holoCenter = cf.Position + Vector3.new(0, 10, 0)
	local star = trim(m, { Name = "HoloStar", Shape = Enum.PartType.Ball, Size = Vector3.one * 2.6, CFrame = CFrame.new(holoCenter), Material = Enum.Material.ForceField, Color = H.Core })
	light(star, C.Cyan, 20, 1.1)
	-- projection cone (beam)
	local a0 = Instance.new("Attachment")
	a0.Parent = m:FindFirstChild("Emitter") :: BasePart
	local a1 = Instance.new("Attachment")
	a1.Parent = star
	local b = Instance.new("Beam")
	b.Attachment0, b.Attachment1 = a0, a1
	b.Width0, b.Width1 = 8, 16
	b.Color = ColorSequence.new(C.Cyan)
	b.LightEmission = 1
	b.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.75), NumberSequenceKeypoint.new(1, 0.97) })
	b.FaceCamera = true
	b.Parent = star
	local orbit = model(m, "HoloPlanets")
	ring(orbit, CFrame.new(holoCenter), 6, 28, Vector3.new(0.12, 0.12, 0), { Material = Enum.Material.ForceField, Color = C.Cyan, Transparency = 0.3 })
	for slot = 1, WorldLayout.SLOT_COUNT do
		local ang = WorldLayout.getSlotAngle(slot)
		local p = deco(orbit, { Name = "Holo_" .. slot, Shape = Enum.PartType.Ball, Size = Vector3.one * 1.6, CFrame = CFrame.new(holoCenter + Vector3.new(math.cos(ang) * 6, 0, math.sin(ang) * 6)), Material = Enum.Material.ForceField, Color = VisualStyle.slotColor(slot) })
		p:SetAttribute("PFSlot", slot)
		-- owner tag (text written by HubService)
		local tag = Instance.new("BillboardGui")
		tag.Name = "OwnerTag"
		tag.Size = UDim2.fromOffset(120, 22)
		tag.StudsOffset = Vector3.new(0, 1.7, 0)
		tag.MaxDistance = 80
		tag.LightInfluence = 0
		local t = label(tag, "Text", string.format("%02d · open", slot), UDim2.fromScale(0, 0), UDim2.fromScale(1, 1), C.Text, Enum.Font.GothamBold, { TextXAlignment = Enum.TextXAlignment.Center, TextStrokeTransparency = 0.4 })
		t.TextColor3 = VisualStyle.slotColor(slot):Lerp(Color3.new(1, 1, 1), 0.45)
		tag.Parent = p
	end
	orbit:SetAttribute("PFSpin", 0.12)
	orbit:SetAttribute("PFSpinAxis", Vector3.yAxis)

	-- PLANET REGISTRY: who owns each of the 8 worlds (rows written live by HubService)
	local boardCf = cf * CFrame.new(0, 5.6, 9.5)
	local _, body = screenPart(m, "RegistryBoard", boardCf, Vector2.new(13, 7.4), 40, C.Cyan)
	label(body, "Title", "PLANET REGISTRY", UDim2.fromScale(0.04, 0.03), UDim2.fromScale(0.92, 0.13), C.Cyan, Enum.Font.GothamBlack, { TextXAlignment = Enum.TextXAlignment.Center })
	for slot = 1, WorldLayout.SLOT_COUNT do
		local y = 0.19 + (slot - 1) * 0.1
		local row = Instance.new("Frame")
		row.Name = "Row_" .. slot
		row.BackgroundTransparency = 1
		row.Position = UDim2.fromScale(0.04, y)
		row.Size = UDim2.fromScale(0.92, 0.088)
		row.Parent = body
		local sw = Instance.new("Frame")
		sw.Name = "Swatch"
		sw.BorderSizePixel = 0
		sw.BackgroundColor3 = VisualStyle.slotColor(slot)
		sw.Position = UDim2.fromScale(0, 0.15)
		sw.Size = UDim2.fromScale(0.025, 0.7)
		sw.Parent = row
		label(row, "Planet", string.format("PLANET %02d", slot), UDim2.fromScale(0.05, 0), UDim2.fromScale(0.3, 1), C.Text, Enum.Font.GothamBold)
		label(row, "Owner", "open", UDim2.fromScale(0.38, 0), UDim2.fromScale(0.62, 1), H.SteelLight, Enum.Font.GothamMedium)
	end
	for _, x in { -5.5, 5.5 } do
		part(m, { Name = "BoardLeg", Size = Vector3.new(0.5, 1.9, 0.5), CFrame = boardCf * CFrame.new(x, -4.65, 0.4), Color = H.Steel, CanQuery = false })
	end
end

local function buildRiftPortal(root: Instance)
	local m = model(root, "RiftPortal")
	local cf = facingCenter(58, 202.5, TOP)
	disc(m, cf.Position + Vector3.new(0, 0.5, 0), 24, 1, { Name = "Step1", Color = H.Gunmetal, Material = Enum.Material.SmoothPlastic }, true).CanQuery = true
	disc(m, cf.Position + Vector3.new(0, 1.5, 0), 17, 1, { Name = "Step2", Color = H.Steel }, true).CanQuery = true
	disc(m, cf.Position + Vector3.new(0, 1.06, 0), 24.8, 0.3, { Name = "StepRing", Color = H.Hazard, Material = Enum.Material.SmoothPlastic })
	local ringCf = (cf + Vector3.new(0, 12.5, 0)) * CFrame.Angles(math.pi / 2, 0, 0) -- ring plane faces the plaza
	ring(m, ringCf, 9, 30, Vector3.new(1.6, 1.6, 0), { Material = Enum.Material.Metal, Color = H.SteelLight })
	ring(m, ringCf, 10.6, 30, Vector3.new(1.4, 2.4, 0), { Color = H.Gunmetal }, true)
	-- animated energy membrane (ForceField shimmer) instead of a flat neon disc
	local surface = deco(m, { Name = "RiftSurface", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 17, 17), CFrame = (cf + Vector3.new(0, 12.5, 0)) * CFrame.Angles(0, math.pi / 2, 0), Color = C.Magenta, Material = Enum.Material.ForceField, Transparency = 0 })
	local e = sparkles(surface, C.Magenta, 14, 2, 1.4)
	e.Shape = Enum.ParticleEmitterShape.Disc
	e.RotSpeed = NumberRange.new(-90, 90)
	light(surface, C.Magenta, 30, 2)
	for _, x in { -11.5, 11.5 } do
		part(m, { Name = "Support", Size = Vector3.new(2, 14, 3), CFrame = cf * CFrame.new(x, 7.8, 0), Color = H.Steel })
	end
	signPost(m, cf * CFrame.new(0, 4.6, -13.5), "COSMIC RIFT", "The Fractured Nebula · 1–8 explorers", C.Magenta)

	-- RIFT CREW board over the portal: who is in the hub + the forming crew (written live by HubService)
	local boardCf = cf * CFrame.new(0, 29.5, 0)
	local _, body = screenPart(m, "CrewBoard", boardCf, Vector2.new(17, 8.5), 32, C.Magenta)
	label(body, "Title", "RIFT CREW", UDim2.fromScale(0.04, 0.03), UDim2.fromScale(0.92, 0.17), C.Magenta, Enum.Font.GothamBlack, { TextXAlignment = Enum.TextXAlignment.Center })
	label(body, "Status", "Portal ready — step up to open a rift. Players in the hub can join you.", UDim2.fromScale(0.04, 0.22), UDim2.fromScale(0.92, 0.12), C.Text, Enum.Font.GothamMedium, { TextXAlignment = Enum.TextXAlignment.Center })
	label(body, "HubHeader", "IN THE HUB NOW", UDim2.fromScale(0.04, 0.38), UDim2.fromScale(0.44, 0.1), H.Hazard, Enum.Font.GothamBold)
	label(body, "HubList", "—", UDim2.fromScale(0.04, 0.5), UDim2.fromScale(0.44, 0.46), C.Text, Enum.Font.GothamMedium, { TextScaled = false, TextSize = 19, TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top })
	label(body, "CrewHeader", "CREW FORMING", UDim2.fromScale(0.52, 0.38), UDim2.fromScale(0.44, 0.1), C.Magenta, Enum.Font.GothamBold)
	label(body, "CrewList", "nobody yet", UDim2.fromScale(0.52, 0.5), UDim2.fromScale(0.44, 0.46), C.Text, Enum.Font.GothamMedium, { TextScaled = false, TextSize = 19, TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top })
	for _, x in { -6, 6 } do
		part(m, { Name = "BoardHanger", Size = Vector3.new(0.4, 2.4, 0.4), CFrame = boardCf * CFrame.new(x, -5.2, 0), Color = H.Steel, CanQuery = false })
	end

	-- muster point: painted ring on the plaza in front of the portal (where a crew gathers)
	local musterPos = (cf * CFrame.new(0, 0, -21.5)).Position
	disc(m, Vector3.new(musterPos.X, TOP + 0.27, musterPos.Z), 12, 0.14, { Name = "MusterRing", Color = H.Hazard, Material = Enum.Material.SmoothPlastic })
	disc(m, Vector3.new(musterPos.X, TOP + 0.29, musterPos.Z), 10.6, 0.16, { Name = "MusterFill", Color = H.Gunmetal, Material = Enum.Material.SmoothPlastic })
	local lp = Vector3.new(musterPos.X, TOP + 0.38, musterPos.Z)
	local outward = Vector3.new(lp.X - CENTER.X, 0, lp.Z - CENTER.Z).Unit
	local tag = deco(m, { Name = "MusterLabel", Size = Vector3.new(8.4, 0.05, 2.4), CFrame = CFrame.lookAt(lp, lp + outward), Material = Enum.Material.SmoothPlastic, Color = H.Gunmetal, Transparency = 1 })
	local g = Instance.new("SurfaceGui")
	g.Name = "Sign"
	g.Face = Enum.NormalId.Top
	g.LightInfluence = 0
	g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	g.PixelsPerStud = 30
	g.MaxDistance = 140
	label(g, "Title", "RIFT CREW · MEET HERE", UDim2.fromScale(0, 0.1), UDim2.fromScale(1, 0.8), H.Hazard, Enum.Font.GothamBlack, { TextXAlignment = Enum.TextXAlignment.Center })
	g.Parent = tag
end

local function buildShop(root: Instance)
	local m = model(root, "CosmeticShop")
	local cf = facingCenter(58, 292.5, TOP)
	districtFloor(m, cf, 24, C.Violet)
	for k = -2, 2 do
		local wcf = cf * CFrame.Angles(0, math.rad(k * 26), 0) * CFrame.new(0, 4.6, 10.5)
		part(m, { Name = "BackWall", Size = Vector3.new(5, 8.6, 0.6), CFrame = wcf, Material = Enum.Material.Glass, Color = Color3.fromRGB(150, 160, 176), Transparency = 0.35, CastShadow = false })
	end
	for _, k in { -2, 0, 2 } do
		part(m, { Name = "CanopyPost", Size = Vector3.new(0.7, 9, 0.7), CFrame = cf * CFrame.Angles(0, math.rad(k * 26), 0) * CFrame.new(0, 4.8, 10.9), Color = H.Steel, CanQuery = false })
	end
	disc(m, cf.Position + Vector3.new(0, 9.5, 0), 25, 0.8, { Name = "Canopy", Color = H.Gunmetal }, true).CanQuery = false
	disc(m, cf.Position + Vector3.new(0, 9.5, 0), 25.8, 0.3, { Name = "CanopyRim", Color = H.SteelLight, Material = Enum.Material.Metal })
	for i, x in { -6, 0, 6 } do
		local pc = cf * CFrame.new(x, 0, 3)
		disc(m, pc.Position + Vector3.new(0, 1.5, 0), 3, 3, { Name = "Display", Color = H.Steel }, true)
		disc(m, pc.Position + Vector3.new(0, 3.05, 0), 3.2, 0.12, { Name = "DisplayGlow", Color = C.Violet, Material = Enum.Material.Glass })
		local item = model(m, "Showcase" .. i)
		deco(item, { Name = "Placeholder", Shape = Enum.PartType.Ball, Size = Vector3.one * 1.8, CFrame = pc + Vector3.new(0, 4.8, 0), Material = Enum.Material.ForceField, Color = VisualStyle.slotColor(i * 2) })
		ring(item, (pc + Vector3.new(0, 4.8, 0)) * CFrame.Angles(0.4, 0, 0), 1.6, 12, Vector3.new(0.12, 0.12, 0), { Material = Enum.Material.Metal, Color = H.SteelLight })
		item:SetAttribute("PFSpin", 0.8)
		item:SetAttribute("PFSpinAxis", Vector3.yAxis)
	end
	light(m:FindFirstChild("Canopy") :: BasePart, H.Lamp, 24, 1.3)
	signPost(m, cf * CFrame.new(0, 4.6, -12.5), "COSMIC STORE", "Cosmetics & effects · step up to browse", C.Violet)
end

local function buildDirectory(root: Instance)
	local m = model(root, "Directory")
	for _, a in { 67.5, 247.5, 337.5 } do
		local cf = facingCenter(46, a, TOP + 5.2)
		local board = part(m, { Name = "Pylon", Size = Vector3.new(4.6, 10, 0.8), CFrame = cf, Color = H.Gunmetal, CanQuery = false })
		sign(board, Enum.NormalId.Front, "THE FORGE", "Social hub · store · rift crew · planet registry · docks 1-8", C.Cyan, 28)
		sign(board, Enum.NormalId.Back, "THE FORGE", "Social hub · store · rift crew · planet registry · docks 1-8", C.Cyan, 28)
		trim(m, { Name = "PylonEdge", Size = Vector3.new(4.8, 0.25, 1), CFrame = cf * CFrame.new(0, 5.1, 0), Color = H.SteelLight })
	end
end

-- hangar frame: 8 light masts between the docks, warm floodlights over the plaza, overhead truss ring
StationBuilder.MAST_RADIUS = 79.5
StationBuilder.MAST_HEIGHT = 26
local function buildHangarFrame(root: Instance)
	local m = model(root, "HangarFrame")
	local r, h = StationBuilder.MAST_RADIUS, StationBuilder.MAST_HEIGHT
	for k = 0, 7 do
		local a = 22.5 + k * 45
		local base = polar(r, a, TOP)
		local cf = CFrame.lookAt(base, Vector3.new(CENTER.X, TOP, CENTER.Z)) -- front faces the plaza centre
		part(m, { Name = "Mast", Size = Vector3.new(1.6, h, 1.6), CFrame = cf * CFrame.new(0, h / 2, 0), Color = H.Steel, CanQuery = false })
		part(m, { Name = "MastFoot", Size = Vector3.new(3, 0.6, 3), CFrame = cf * CFrame.new(0, 0.3, 0), Color = H.Gunmetal, CanQuery = false })
		trim(m, { Name = "MastStripe", Size = Vector3.new(1.7, 1.2, 1.7), CFrame = cf * CFrame.new(0, 3.2, 0), Material = Enum.Material.SmoothPlastic, Color = H.Hazard })
		local head = deco(m, { Name = "LampHead", Size = Vector3.new(3.2, 1.2, 2.2), CFrame = cf * CFrame.new(0, h - 1.4, -2.4) * CFrame.Angles(math.rad(28), 0, 0), Color = H.Gunmetal }) -- tilted towards the plaza
		local lens = deco(m, { Name = "LampLens", Size = Vector3.new(2.6, 0.12, 1.6), CFrame = head.CFrame * CFrame.new(0, -0.62, 0), Material = Enum.Material.SmoothPlastic, Color = H.Lamp })
		local spot = Instance.new("SpotLight")
		spot.Face = Enum.NormalId.Bottom
		spot.Angle = 80
		spot.Range = 52
		spot.Brightness = 1.4
		spot.Color = H.Lamp
		spot.Shadows = false
		spot.Parent = lens
	end
	-- 24-sided truss ring (one beam per 15 deg) keeps the station inside its 800-part budget
	ring(m, CFrame.new(CENTER.X, TOP + h + 0.6, CENTER.Z), r, 24, Vector3.new(1.4, 1.4, 0), { Name = "Truss", Material = Enum.Material.Metal, Color = H.Steel })
end

----------------------------------------------------------------------------------------------------

function StationBuilder.build(): Model
	local root = Instance.new("Model")
	root.Name = "Station"
	root:SetAttribute("PFName", "THE FORGE")
	root:SetAttribute("PFRole", "hub") -- social hub (players spawn on their own planets)
	buildPlaza(root)
	buildReactor(root)
	buildHull(root)
	buildHangarFrame(root)
	local docks = model(root, "Docks")
	for slot = 1, WorldLayout.SLOT_COUNT do
		buildDock(docks, slot)
	end
	local districts = model(root, "Districts")
	buildPlanetLab(districts)
	buildMeteorTerminal(districts)
	buildHologram(districts)
	buildRiftPortal(districts)
	buildShop(districts)
	buildDirectory(districts)
	root.PrimaryPart = (root:FindFirstChild("Plaza") :: Model):FindFirstChild("Deck") :: BasePart
	root.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	return root
end

return StationBuilder
