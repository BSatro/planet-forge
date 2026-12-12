--!strict
-- HoloPlanet — HYPERNOVA UI 4.0. A live, rotatable preview of the player's OWN planet inside one ViewportFrame,
-- rebuilt from the published planet state with the game's own pure builders (PlanetVisualProfile,
-- PlanetDecorator far layer, FormationArt landmarks/orbitals). Nothing is cloned from the live world and no
-- script runs inside the preview. Spec: HYPERNOVA_PLANET_PREVIEW_SPEC.md (Agent B).
-- Cost control: renders only while active (panel open + visible), camera updates at 30 Hz, particles /
-- beams / lights stripped, part budget capped, content released 30 s after the panel closes.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Prefs = require(script.Parent.Prefs)
local Shared = ReplicatedStorage:WaitForChild("PF_Shared")
local PlanetDir = script.Parent.Parent.Parent:WaitForChild("Planet")

local player = Players.LocalPlayer
local HoloPlanet = {}
HoloPlanet.__index = HoloPlanet

local EFF = { level = "reduced", density = 0.6, particles = false, props = false, fxTime = 0 }
local PART_BUDGET = 600
local IDLE_SPEED = 0.12 -- rad/s (about 7 deg/s)

local mods: any = nil
local function loadMods(): any
	if mods then
		return mods
	end
	local ok, m = pcall(function()
		return {
			Contract = require(Shared.Planet.PlanetVisualContract),
			Profile = require(Shared.Planet.PlanetVisualProfile),
			Registry = require(Shared.Evolution.FormationRegistry),
			Density = require(Shared.Planet.FormationDensity),
			Decorator = require(PlanetDir:WaitForChild("PlanetDecorator")),
			Art = require(PlanetDir:WaitForChild("FormationArt")),
		}
	end)
	if ok then
		mods = m
	end
	return mods
end

export type Holo = typeof(setmetatable({} :: any, HoloPlanet))

function HoloPlanet.new(parent: GuiObject): any
	local vp = Instance.new("ViewportFrame")
	vp.Name = "HoloPlanet"
	vp.Size = UDim2.fromScale(1, 1)
	vp.BackgroundTransparency = 1
	vp.Active = true
	-- warm key from the upper left of the view, dim blue fill: a readable day/night line (camera-relative, see _frame)
	vp.Ambient = Color3.fromRGB(38, 46, 72)
	vp.LightColor = Color3.fromRGB(255, 240, 214)
	vp.LightDirection = Vector3.new(-0.8, -0.35, -0.5)
	vp.ZIndex = parent.ZIndex
	local cam = Instance.new("Camera")
	cam.FieldOfView = 30
	cam.Parent = vp
	vp.CurrentCamera = cam
	vp.Parent = parent
	-- QA: a ViewportFrame does not sink clicks (they fell through to the panel scrim and closed the Lab), so
	-- dragging uses a transparent button laid over the hologram
	local surface = Instance.new("TextButton")
	surface.Name = "DragSurface"
	surface.Text = ""
	surface.AutoButtonColor = false
	surface.Selectable = false
	surface.BackgroundTransparency = 1
	surface.Size = UDim2.fromScale(1, 1)
	surface.ZIndex = parent.ZIndex + 3
	surface.Parent = parent
	local self = setmetatable({
		surface = surface,
		vp = vp,
		cam = cam,
		yaw = 0.6,
		pitch = math.rad(20),
		vel = 0,
		sig = "",
		root = nil :: Folder?,
		conn = nil :: RBXScriptConnection?,
		active = false,
		center = nil :: Vector3?,
		dist = 100,
		parts = 0,
		dragging = nil :: InputObject?,
		lastPos = Vector2.zero,
		pulse = 1,
		conns = {} :: { RBXScriptConnection },
		releaseAt = 0,
	}, HoloPlanet)
	-- drag to rotate (mouse / touch); yaw free, pitch clamped
	table.insert(self.conns, surface.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			self.dragging = input
			self.lastPos = Vector2.new(input.Position.X, input.Position.Y)
			self.vel = 0
		end
	end))
	table.insert(self.conns, UserInputService.InputChanged:Connect(function(input)
		local d = self.dragging
		if not d then
			return
		end
		if input == d or input.UserInputType == Enum.UserInputType.MouseMovement then
			local p = Vector2.new(input.Position.X, input.Position.Y)
			local delta = p - self.lastPos
			self.lastPos = p
			local dyaw = -delta.X * 0.012
			self.yaw += dyaw
			self.vel = dyaw * 30
			self.pitch = math.clamp(self.pitch + delta.Y * 0.008, math.rad(-10), math.rad(55))
			self:_frame()
		end
	end))
	table.insert(self.conns, UserInputService.InputEnded:Connect(function(input)
		if self.dragging and (input == self.dragging or input.UserInputType == Enum.UserInputType.MouseButton1) then
			self.dragging = nil
		end
	end))
	return self
end

-- gamepad right stick / programmatic rotation (radians)
function HoloPlanet:nudge(dyaw: number, dpitch: number?)
	self.yaw += dyaw
	self.pitch = math.clamp(self.pitch + (dpitch or 0), math.rad(-10), math.rad(55))
	self:_frame()
end

function HoloPlanet:_frame()
	local c = self.center
	if not c then
		return
	end
	local dir = CFrame.Angles(0, self.yaw, 0) * CFrame.Angles(-self.pitch, 0, 0) * Vector3.new(0, 0, 1)
	local dist = self.dist / self.pulse
	local cf = CFrame.lookAt(c + dir * dist, c)
	self.cam.CFrame = cf
	-- keep the key light fixed relative to the viewer (upper-left, slightly in front) so the planet turns
	-- under the light like a real globe instead of the light spinning with the camera
	self.vp.LightDirection = cf:VectorToWorldSpace(Vector3.new(0.75, -0.55, -0.45)).Unit
end

-- brief zoom pulse (REACT confirmed): planet appears to swell to `scale` and settle
function HoloPlanet:pulseOnce(scale: number?)
	if Prefs.reducedMotion() then
		return
	end
	local s = scale or 1.04
	local t0 = os.clock()
	task.spawn(function()
		while os.clock() - t0 < 0.35 do
			local t = (os.clock() - t0) / 0.35
			self.pulse = 1 + (s - 1) * math.sin(t * math.pi)
			self:_frame()
			task.wait()
		end
		self.pulse = 1
		self:_frame()
	end)
end

local function signature(spec: any, slot: number): string
	local counts = {}
	for id, n in spec.formationCounts or {} do
		table.insert(counts, tostring(id) .. "=" .. tostring(n))
	end
	table.sort(counts)
	return table.concat({ tostring(slot), tostring(spec.themeLabel), tostring(spec.theme), tostring(spec.stage), tostring(spec.clouds), tostring(spec.rings), tostring(spec.polarCaps), table.concat(counts, ",") }, "|")
end

-- (Re)build the preview of the local player's planet. Returns false when it cannot (caller shows the image).
function HoloPlanet:setPlanet(slot: number?): boolean
	local m = loadMods()
	if not m or not slot then
		return false
	end
	local world = Workspace:FindFirstChild("PF_World")
	local planets = world and world:FindFirstChild("Planets")
	local slotModel = planets and planets:FindFirstChild("Slot_" .. slot)
	local core = slotModel and slotModel:FindFirstChild("Core")
	if not (slotModel and core and core:IsA("BasePart")) then
		return false
	end
	local okSpec, spec = pcall(function()
		return m.Profile.build(m.Contract.fromInstance(slot, slotModel))
	end)
	if not okSpec or type(spec) ~= "table" then
		return false
	end
	local sig = signature(spec, slot)
	if sig == self.sig and self.root then
		return true
	end
	local R = (slotModel:GetAttribute("PFRadius") :: number?) or core.Size.X / 2
	local root = Instance.new("Folder")
	root.Name = "Planet"
	local template = ReplicatedStorage:FindFirstChild("PF_Assets")
	template = template and template:FindFirstChild("Meshes")
	template = template and template:FindFirstChild("PlanetSkinSphere")
	local body: BasePart
	if template and template:IsA("BasePart") then
		body = template:Clone()
	else
		local ball = Instance.new("Part")
		ball.Shape = Enum.PartType.Ball
		body = ball
	end
	body.Anchored = true
	body.Size = Vector3.one * 2 * R
	body.CFrame = core.CFrame
	body.Material = if spec.surface and spec.surface.material then spec.surface.material else core.Material
	body.Color = if spec.stage == 0 or not (spec.surface and spec.surface.color) then core.Color else spec.surface.color
	body.Parent = root
	local planet: any = { seed = spec.seed, slot = slot, center = core.Position, R = R, theme = spec.theme, quality = EFF.level }
	local ownsLandmark = false
	pcall(function()
		planet.blocked = m.Art.blockedFor(slot, planet.center, nil, R)
		local plan = m.Art.sitePlan(planet)
		for id, n in spec.formationCounts or {} do
			local def = m.Registry.get(id)
			if def and def.landmark and m.Registry.isActive(id, spec.branch) and type(n) == "number" and n > 0 then
				for i, e in m.Density.layout(def, n, spec.dna) do
					local okB, inst = pcall(m.Art.build, planet, def, i, plan[id .. "#" .. i], { elements = e.elements, level = e.level })
					if okB and inst and inst.model then
						inst.model.Parent = root
						ownsLandmark = true
					end
				end
			end
		end
	end)
	spec.externalFormations = true
	spec.externalOrbitals = spec.stage >= 3
	spec.ownedLandmark = ownsLandmark
	local okD, built = pcall(m.Decorator.build, slotModel, spec, EFF, root)
	if okD and type(built) == "table" and built.near then
		built.near:Destroy()
	end
	if spec.stage >= 3 then
		pcall(function()
			local orb = m.Art.orbitals(planet, spec.theme, spec.stage)
			if orb and orb.model then
				orb.model.Parent = root
			end
		end)
	end
	local parts = 0
	for _, d in root:GetDescendants() do
		if d:IsA("ParticleEmitter") or d:IsA("Beam") or d:IsA("Light") or d:IsA("Trail") or d:IsA("Script") or d:IsA("LocalScript") or d:IsA("Sound") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			parts += 1
			d.Anchored = true
			d.CastShadow = false
		end
	end
	-- budget guard: drop the smallest decorative parts first if a mature planet exceeds the cap
	if parts > PART_BUDGET then
		local list = {}
		for _, d in root:GetDescendants() do
			if d:IsA("BasePart") and d ~= body then
				table.insert(list, d)
			end
		end
		table.sort(list, function(a, b)
			return a.Size.Magnitude < b.Size.Magnitude
		end)
		for i = 1, parts - PART_BUDGET do
			list[i]:Destroy()
		end
		parts = PART_BUDGET
	end
	if self.root then
		self.root:Destroy()
	end
	root.Parent = self.vp
	self.root = root
	self.sig = sig
	self.parts = parts
	self.center = core.Position
	local framed = R * (if spec.stage >= 3 then 1.85 else 1.12)
	self.dist = framed / math.sin(math.rad(15))
	self:_frame()
	return true
end

function HoloPlanet:setActive(on: boolean)
	self.active = on
	if self.conn then
		self.conn:Disconnect()
		self.conn = nil
	end
	if not on then
		-- release the preview content after 30 s closed (rebuilt on next open)
		local stamp = os.clock()
		self.releaseAt = stamp
		task.delay(30, function()
			if not self.active and self.releaseAt == stamp and self.root then
				self.root:Destroy()
				self.root = nil
				self.sig = ""
			end
		end)
		return
	end
	local acc = 0
	self.conn = RunService.RenderStepped:Connect(function(dt)
		acc += dt
		if acc < 1 / 30 then
			return
		end
		if not self.vp.Visible then
			acc = 0
			return
		end
		if not self.dragging then
			if math.abs(self.vel) > 0.001 then
				-- drag inertia (decays in ~0.6 s)
				self.yaw += self.vel * acc
				self.vel *= math.max(0, 1 - acc / 0.6 * 3)
			elseif not Prefs.reducedMotion() then
				self.yaw += acc * IDLE_SPEED
			end
		end
		acc = 0
		self:_frame()
	end)
	self:_frame()
end

function HoloPlanet:setVisible(on: boolean)
	self.vp.Visible = on
	self.surface.Visible = on
end

function HoloPlanet:destroy()
	self:setActive(false)
	for _, c in self.conns do
		c:Disconnect()
	end
	self.vp:Destroy()
	self.surface:Destroy()
end

return HoloPlanet
