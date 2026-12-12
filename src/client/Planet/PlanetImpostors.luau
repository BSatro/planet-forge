--!strict
-- PlanetImpostors — Space Rebuild 2.0 (2026-11-30). Cheap far representation of the 8 planets.
-- WHY: the engine stops drawing world geometry beyond a quality-dependent distance from Camera.Focus (measured in
-- Play, Studio 2026-11-30: ~500 studs at low/Automatic levels, unlimited at Level 21), but BillboardGuis are never
-- distance-culled. From the Forge Station / another planet the planets are 780-2250 studs away, so on low quality
-- players saw only the planet NAME labels floating over empty space (audit D3 / L5).
-- WHAT: one BillboardGui disc per planet. The only Part is an invisible 1-stud anchor (no collision, query, touch or
-- shadow). The disc is shaded from the real key light (Lighting:GetSunDirection) and tinted from the live Core colour
-- (PlanetVisualController recolours it per branch/stage) plus the planet's atmosphere colour (PlanetDecorator's
-- Far_<slot>.Atmosphere) - so it always shows the planet's actual saved state; a barren planet stays barren.
-- HIDING / NO POPPING: the disc sits on the camera->planet ray BACK radii behind the planet centre, scaled so it
-- covers DISC of the planet's silhouette. Whenever the real planet is drawn, its surface is nearer than every disc
-- pixel and the depth test hides the disc: no double sphere, no visible switch when the engine starts or stops
-- drawing the planet. Within NEAR_SURFACE studs of a planet's surface the disc is disabled.
-- Cost: 8 anchors moved with one BulkMoveTo per frame, shading refreshed SHADE_HZ times a second.

local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local PlanetImpostors = {}

local BACK = 0.9 -- disc plane, in planet radii behind the centre (along the view ray)
local DISC = 0.985 -- disc radius / planet radius (stays inside the sphere's silhouette)
local NEAR_SURFACE = 300 -- studs from the planet surface below which the real planet is always drawn
local SHADE_INTERVAL = 0.2
local BARREN_RIM = Color3.fromRGB(150, 160, 215)

type Item = {
	model: Model,
	core: BasePart,
	slot: number,
	anchor: Part,
	gui: BillboardGui,
	grad: UIGradient,
	rim: UIStroke,
	rimGrad: UIGradient,
	size: number,
	on: boolean,
}

local items: { [Model]: Item } = {}
local folder: Folder? = nil
local started = false
local moveParts: { BasePart } = {}
local moveCFs: { CFrame } = {}
local shadeAcc = SHADE_INTERVAL

local function corner(p: Instance)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0.5, 0)
	c.Parent = p
end

local function build(model: Model): Item?
	local core = model:FindFirstChild("Core")
	local slot = model:GetAttribute("PFSlot")
	if not core or not core:IsA("BasePart") or type(slot) ~= "number" or not folder then
		return nil
	end
	local anchor = Instance.new("Part")
	anchor.Name = "Impostor_" .. model.Name
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.Massless = true
	anchor.Transparency = 1
	anchor.Size = Vector3.one
	anchor.CFrame = CFrame.new(core.Position)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Disc"
	gui.Adornee = anchor
	gui.AlwaysOnTop = false -- depth-tested: hidden behind the real planet whenever that is drawn
	gui.LightInfluence = 0
	gui.MaxDistance = math.huge
	gui.Active = false
	gui.Enabled = false
	gui.ClipsDescendants = false
	local disc = Instance.new("Frame")
	disc.Name = "Body"
	disc.Size = UDim2.fromScale(1, 1)
	disc.BorderSizePixel = 0
	disc.BackgroundColor3 = Color3.new(1, 1, 1)
	disc.Active = false
	corner(disc)
	local grad = Instance.new("UIGradient")
	grad.Parent = disc
	disc.Parent = gui
	local rimFrame = Instance.new("Frame")
	rimFrame.Name = "Rim"
	rimFrame.Size = UDim2.fromScale(1, 1)
	rimFrame.BackgroundTransparency = 1
	rimFrame.Active = false
	corner(rimFrame)
	local rim = Instance.new("UIStroke")
	rim.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	rim.Thickness = 1.6
	rim.Parent = rimFrame
	local rimGrad = Instance.new("UIGradient")
	rimGrad.Parent = rim
	rimFrame.Parent = gui
	gui.Parent = anchor
	anchor.Parent = folder
	return { model = model, core = core, slot = slot, anchor = anchor, gui = gui, grad = grad, rim = rim, rimGrad = rimGrad, size = 0, on = false }
end

local function atmosphereColor(slot: number): Color3?
	local fx = Workspace:FindFirstChild("PF_ClientFX")
	local pv = fx and fx:FindFirstChild("PlanetVisuals")
	local far = pv and pv:FindFirstChild("Far_" .. slot)
	local atmo = far and far:FindFirstChild("Atmosphere")
	if atmo and atmo:IsA("BasePart") then
		return atmo.Color
	end
	return nil
end

local function scaled(c: Color3, k: number, add: Color3?): Color3
	local a = add or Color3.new()
	return Color3.new(math.clamp(c.R * k + a.R, 0, 1), math.clamp(c.G * k + a.G, 0, 1), math.clamp(c.B * k + a.B, 0, 1))
end

-- calibrated against the real planets in Play (PRIMARY preset, Level 21 vs Level 01, 2026-11-30): lit limb ~1.05x the
-- Core colour, night side = Core colour x (0.22 + 0.55 x OutdoorAmbient). Planets with an atmosphere (stage >= 2) get
-- a faint atmosphere tint and a full-limb glow like the real ForceField shell (brighter on the lit side).
local function shade(it: Item, sun: Vector3, cam: CFrame)
	local core = it.core
	local V = cam.Position - core.Position
	if V.Magnitude < 1e-3 then
		return
	end
	local cosphi = sun:Dot(V.Unit)
	local sx, sy = sun:Dot(cam.RightVector), sun:Dot(cam.UpVector)
	local rot = if sx * sx + sy * sy > 1e-6 then math.deg(math.atan2(-sy, sx)) else 0
	local t = math.clamp((1 - cosphi) * 0.5, 0.02, 0.97)
	local atmo = atmosphereColor(it.slot)
	local base = if atmo then core.Color:Lerp(atmo, 0.15) else core.Color
	local amb = Lighting.OutdoorAmbient
	local dark = Color3.new(base.R * (0.22 + amb.R * 0.55), base.G * (0.22 + amb.G * 0.55), base.B * (0.22 + amb.B * 0.55))
	local lit = scaled(base, 1.05)
	local mid = lit:Lerp(dark, 0.45)
	it.grad.Rotation = rot
	it.grad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, dark),
		ColorSequenceKeypoint.new(math.max(0.001, t - 0.05), dark),
		ColorSequenceKeypoint.new(math.min(0.998, t + 0.1), mid),
		ColorSequenceKeypoint.new(1, lit),
	})
	it.rim.Color = atmo or BARREN_RIM
	it.rim.Transparency = if atmo then 0.2 else 0.55
	it.rim.Thickness = if atmo then 2.2 else 1.6
	local darkRim = if atmo then 0.55 else 1
	it.rimGrad.Rotation = rot
	it.rimGrad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, darkRim),
		NumberSequenceKeypoint.new(math.max(0.001, t - 0.02), darkRim),
		NumberSequenceKeypoint.new(math.min(0.999, t + 0.2), 0.2),
		NumberSequenceKeypoint.new(1, 0),
	})
end

local function step(dt: number)
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end
	local cf = cam.CFrame
	local camPos = cf.Position
	shadeAcc += dt
	local doShade = shadeAcc >= SHADE_INTERVAL
	if doShade then
		shadeAcc = 0
	end
	-- key light: the sun while it is up (PRIMARY sky preset), the moon at night (FALLBACK preset, ClockTime 20.5)
	local sun = Vector3.zero
	if doShade then
		sun = Lighting:GetSunDirection()
		if sun.Y < 0 then
			sun = Lighting:GetMoonDirection()
		end
	end
	table.clear(moveParts)
	table.clear(moveCFs)
	for model, it in items do
		local core = it.core
		if not core.Parent then
			continue
		end
		local pos = core.Position
		local R = core.Size.X * 0.5
		local toP = pos - camPos
		local d = toP.Magnitude
		local on = d - R > NEAR_SURFACE
		if on ~= it.on then
			it.on = on
			it.gui.Enabled = on
		end
		if on then
			local back = BACK * R
			table.insert(moveParts, it.anchor)
			table.insert(moveCFs, CFrame.new(pos + toP * (back / d)))
			local s = 2 * R * DISC * (d + back) / d
			if math.abs(s - it.size) > s * 0.002 then
				it.size = s
				it.gui.Size = UDim2.fromScale(s, s)
			end
			if doShade then
				shade(it, sun, cf)
			end
		end
	end
	if #moveParts > 0 then
		Workspace:BulkMoveTo(moveParts, moveCFs, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

local function watch(model: Instance)
	if not model:IsA("Model") or items[model] then
		return
	end
	local it = build(model)
	if not it then
		return
	end
	items[model] = it
	model.AncestryChanged:Connect(function(_, p)
		if p == nil and items[model] == it then
			items[model] = nil
			it.anchor:Destroy()
		end
	end)
end

function PlanetImpostors.stats(): any
	local n, shown = 0, 0
	for _, it in items do
		n += 1
		if it.on then
			shown += 1
		end
	end
	return { planets = n, shown = shown }
end

function PlanetImpostors.init()
	if started then
		return
	end
	started = true
	local fx = Workspace:FindFirstChild("PF_ClientFX") or Instance.new("Folder")
	fx.Name = "PF_ClientFX"
	fx.Parent = Workspace
	local f = Instance.new("Folder")
	f.Name = "PlanetImpostors"
	f.Parent = fx
	folder = f
	task.spawn(function()
		local world = Workspace:WaitForChild("PF_World", 30)
		local planets = world and world:WaitForChild("Planets", 30)
		if not planets then
			warn("[PF] PlanetImpostors: no planets folder")
			return
		end
		planets.ChildAdded:Connect(function(m)
			task.defer(watch, m)
		end)
		for _, m in planets:GetChildren() do
			watch(m)
		end
		RunService.RenderStepped:Connect(step)
	end)
end

return PlanetImpostors
