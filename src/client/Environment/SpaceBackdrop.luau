--!strict
-- SpaceBackdrop — owner: Developer A. CLIENT-ONLY deep-space enhancement layer (never replicated).
--
-- BASE LAYER (not this module): the sky preset from PF_Shared.Config.SpaceSkyConfig, applied by SkyActivator -
-- the PLANET FORGE skybox (nebulae, galactic band, star field, ringed gas giant and key-light star painted into six
-- seamless faces) or, until/unless those load, the native night sky (StarCount 5000).
-- THIS MODULE adds the same geometry in both sky modes (nothing depends on ClockTime or the sky mode):
--   * Asteroid belt: ~40 low-poly rock MeshParts (4 reusable meshes from PF_Assets.Meshes.Asteroids, Creator Store
--     ids in their PFSourceAsset attribute) in 9 natural clumps, 1550-1950 studs from the station, beyond every
--     planet (orbit 1100 + R 160) so decoration never mixes with capturable meteors. Dull basalt/slate tones, no
--     markers, CanCollide/CanQuery/CanTouch/CastShadow off. Rocks further than HIDE_DISTANCE from the camera are
--     hidden locally (2 Hz check); the engine's own quality culling still applies on low graphics settings.
--     Falls back to ellipsoid Parts if the mesh templates are missing.
--   * Cosmic dust: one ParticleEmitter volume following the camera (~120 particles alive).
--   * Shooting stars: ONE reused trail object, one streak every 7-16 s.
--   * Parallax damping: the belt follows the camera at FOLLOW = 0.35 (moved only when the offset changes > 2 studs).
-- History: 2026-11-27 the Neon "nebula" spheres / galaxy discs were deleted (hard-edged circles). 2026-11-30 (Space
-- Rebuild 2.0) the 124-part primitive gas giant and the silhouette world were deleted: the gas giant now lives in
-- the skybox (cheaper, smooth, and - unlike geometry 1400+ studs away - never culled on low graphics quality).
-- Do not bring back primitive Neon spheres or flat cylinders as scenery.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local WorldLayout = require(ReplicatedStorage.PF_Shared.Config.WorldLayout)
local VisualStyle = require(ReplicatedStorage.PF_Shared.Config.VisualStyle)

local SpaceBackdrop = {}

local CENTER = WorldLayout.STATION_CENTER
local SPARKLE = VisualStyle.Texture.Sparkle

local CLUMPS = 9
local BELT_R = { 1600, 1860 } -- clump centre radius from the station (planets end at 1100 + 160)
local HIDE_DISTANCE = 2600
local FOLLOW = 0.35

local root: Folder? = nil
local dustPart: Part? = nil
local rocks: { BasePart } = {}
local rockBase: { CFrame } = {}
local rockBuf: { CFrame } = {}
local lastFollow = Vector3.new(math.huge, 0, 0)
local conns: { RBXScriptConnection } = {}
local stats = { rocks = 0, meshRocks = 0, hidden = 0 }

local function newPart(parent: Instance, props: { [string]: any }): BasePart
	local p = Instance.new(props.ClassName or "Part") :: BasePart
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		if k ~= "ClassName" then
			(p :: any)[k] = v
		end
	end
	p.Parent = parent
	return p
end

local function templates(): { MeshPart }
	local list: { MeshPart } = {}
	local assets = ReplicatedStorage:FindFirstChild("PF_Assets")
	local meshes = assets and assets:FindFirstChild("Meshes")
	local folder = meshes and meshes:FindFirstChild("Asteroids")
	if folder then
		for _, t in folder:GetChildren() do
			if t:IsA("MeshPart") then
				table.insert(list, t)
			end
		end
	end
	table.sort(list, function(a, b)
		return a.Name < b.Name
	end)
	return list
end

local ROCK_TONES = { Color3.fromRGB(70, 64, 78), Color3.fromRGB(82, 74, 84), Color3.fromRGB(60, 58, 72), Color3.fromRGB(88, 80, 86), Color3.fromRGB(66, 62, 70) }

local function buildAsteroids(parent: Folder, rng: Random)
	local m = Instance.new("Model")
	m.Name = "AsteroidBelt"
	local tpl = templates()
	for c = 1, CLUMPS do
		local a0 = (c / CLUMPS) * math.pi * 2 + rng:NextNumber(-0.2, 0.2)
		local r0 = rng:NextNumber(BELT_R[1], BELT_R[2])
		local y0 = rng:NextNumber(-150, 150) + math.sin(a0 * 2) * 80
		local n = rng:NextInteger(3, 6)
		for k = 1, n do
			local a = a0 + rng:NextNumber(-0.085, 0.085)
			local r = r0 + rng:NextNumber(-80, 80)
			local pos = CENTER + Vector3.new(math.cos(a) * r, y0 + rng:NextNumber(-55, 55), math.sin(a) * r)
			local s = if k == 1 and rng:NextNumber() < 0.6 then rng:NextNumber(36, 62) else rng:NextNumber(7, 24)
			local stretch = Vector3.new(rng:NextNumber(0.8, 1.25), rng:NextNumber(0.75, 1.1), rng:NextNumber(0.8, 1.2))
			local cf = CFrame.new(pos) * CFrame.Angles(rng:NextNumber(0, 6.28), rng:NextNumber(0, 6.28), rng:NextNumber(0, 6.28))
			local tone = ROCK_TONES[rng:NextInteger(1, #ROCK_TONES)]
			local material = if rng:NextNumber() < 0.6 then Enum.Material.Basalt else Enum.Material.Slate
			local p: BasePart
			if #tpl > 0 then
				local t = tpl[rng:NextInteger(1, #tpl)]
				local mp = t:Clone()
				local ext = mp.Size
				local k0 = s / math.max(ext.X, ext.Y, ext.Z)
				mp.Size = Vector3.new(ext.X * stretch.X, ext.Y * stretch.Y, ext.Z * stretch.Z) * k0
				mp.Anchored = true
				mp.CanCollide = false
				mp.CanQuery = false
				mp.CanTouch = false
				mp.CastShadow = false
				mp.Material = material
				mp.Color = tone
				mp.CFrame = cf
				mp.Name = "Asteroid"
				mp.Parent = m
				p = mp
				stats.meshRocks += 1
			else
				p = newPart(m, { Name = "Asteroid", Shape = Enum.PartType.Ball, Size = stretch * s, CFrame = cf, Material = material, Color = tone })
			end
			table.insert(rocks, p)
			table.insert(rockBase, p.CFrame)
		end
	end
	stats.rocks = #rocks
	m.Parent = parent
end

local function buildDust(parent: Folder)
	local p = newPart(parent, { Name = "DustVolume", Size = Vector3.new(160, 90, 160), Transparency = 1 }) :: Part
	local e = Instance.new("ParticleEmitter")
	e.Texture = SPARKLE
	e.Shape = Enum.ParticleEmitterShape.Box
	e.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward
	e.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	e.Rate = 10
	e.Lifetime = NumberRange.new(9, 14)
	e.Speed = NumberRange.new(0.3, 1.2)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.2, 0.32), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new(0.35)
	e.Color = ColorSequence.new(Color3.fromRGB(190, 170, 255), Color3.fromRGB(140, 230, 255))
	e.LightEmission = 1
	e.LockedToPart = false
	e.Parent = p
	dustPart = p
end

local function startShootingStars(parent: Folder, rng: Random)
	local star = newPart(parent, { Name = "ShootingStar", Size = Vector3.one, Transparency = 1 }) :: Part
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, 2.5, 0)
	a0.Parent = star
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -2.5, 0)
	a1.Parent = star
	local trail = Instance.new("Trail")
	trail.Attachment0, trail.Attachment1 = a0, a1
	trail.Lifetime = 0.55
	trail.LightEmission = 1
	trail.FaceCamera = true
	trail.Color = ColorSequence.new(Color3.new(1, 1, 1), VisualStyle.Color.Cyan)
	trail.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
	trail.WidthScale = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0) })
	trail.Enabled = false
	trail.Parent = star
	task.spawn(function()
		while star.Parent do
			task.wait(rng:NextNumber(7, 16))
			if not star.Parent then
				break
			end
			local dir = Vector3.new(rng:NextNumber(-1, 1), rng:NextNumber(0.1, 1), rng:NextNumber(-1, 1)).Unit
			local from = CENTER + dir * 1850
			local tangent = dir:Cross(Vector3.new(rng:NextNumber(-1, 1), rng:NextNumber(-1, 1), rng:NextNumber(-1, 1))).Unit
			local to = from + tangent * rng:NextNumber(500, 900) - dir * 120
			trail.Enabled = false
			star.CFrame = CFrame.lookAt(from, to)
			task.wait()
			trail.Enabled = true
			local tw = TweenService:Create(star, TweenInfo.new(rng:NextNumber(0.9, 1.4), Enum.EasingStyle.Linear), { CFrame = CFrame.lookAt(to, to + (to - from)) })
			tw:Play()
			tw.Completed:Wait()
			trail.Enabled = false
		end
	end)
end

function SpaceBackdrop.build()
	if root then
		return
	end
	local fx = Workspace:FindFirstChild("PF_ClientFX") or Instance.new("Folder")
	fx.Name = "PF_ClientFX"
	fx.Parent = Workspace
	local r = Instance.new("Folder")
	r.Name = "Backdrop"
	root = r
	local rng = Random.new(424242)
	buildAsteroids(r, rng)
	buildDust(r)
	r.Parent = fx
	startShootingStars(r, rng)
	local hideAcc = 0
	table.insert(conns, RunService.RenderStepped:Connect(function(dt)
		local camPos = Workspace.CurrentCamera.CFrame.Position
		local d = dustPart
		if d then
			d.CFrame = CFrame.new(camPos)
		end
		local offset = (camPos - CENTER) * FOLLOW
		if (offset - lastFollow).Magnitude > 2 then
			lastFollow = offset
			for i, base in rockBase do
				rockBuf[i] = base + offset
			end
			Workspace:BulkMoveTo(rocks, rockBuf, Enum.BulkMoveMode.FireCFrameChanged)
		end
		hideAcc += dt
		if hideAcc >= 0.5 then
			hideAcc = 0
			local hidden = 0
			for i, p in rocks do
				local far = ((rockBuf[i] or rockBase[i]).Position - camPos).Magnitude > HIDE_DISTANCE
				local ltm = if far then 1 else 0
				if p.LocalTransparencyModifier ~= ltm then
					p.LocalTransparencyModifier = ltm
				end
				if far then
					hidden += 1
				end
			end
			stats.hidden = hidden
		end
	end))
end

function SpaceBackdrop.destroy()
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
	if root then
		root:Destroy()
		root = nil
	end
	dustPart = nil
	table.clear(rocks)
	table.clear(rockBase)
	table.clear(rockBuf)
	lastFollow = Vector3.new(math.huge, 0, 0)
	stats.rocks, stats.meshRocks, stats.hidden = 0, 0, 0
end

function SpaceBackdrop.getRoot(): Folder?
	return root
end

function SpaceBackdrop.stats(): any
	return table.clone(stats)
end

return SpaceBackdrop
