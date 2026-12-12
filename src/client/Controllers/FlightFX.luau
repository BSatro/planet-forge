--!strict
-- FlightFX — owner: Gameplay (Astronaut flight, 2026-12-03). Thruster visuals only (no physics, no remotes).
--   * attach(character) builds two nozzles on the back of the root with flame emitters (main exhaust backwards, lift
--     exhaust downwards), a boost smoke trail and a small light; handle:set(back, down, boosting) drives them
--     (0..1 each; zero = no emission, so coasting shows no flame)
--   * init() also shows flames for OTHER flying players (player attribute PF_Flying): their thrust is estimated from
--     the replicated motion of their root (client-only effect, nothing replicates from here)
-- Flame colour: FlightConfig.THRUSTER_FLAME_COLOR. Built-in particle texture only (no asset downloads).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local FlightConfig = require(ReplicatedStorage.PF_Shared.Config.FlightConfig)

local FlightFX = {}

export type Handle = { set: (back: number, down: number, boosting: boolean) -> (), destroy: () -> () }

local FLAME_RATE = 140
local LIFT_RATE = 90

local function flameEmitter(name: string, dir: Enum.NormalId, parent: Attachment): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = name
	e.Enabled = true
	e.Rate = 0
	e.EmissionDirection = dir
	e.Lifetime = NumberRange.new(0.12, 0.24)
	e.Speed = NumberRange.new(16, 24)
	e.SpreadAngle = Vector2.new(9, 9)
	e.LightEmission = 1
	e.LightInfluence = 0
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 0.08) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.05), NumberSequenceKeypoint.new(0.7, 0.45), NumberSequenceKeypoint.new(1, 1) })
	e.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, FlightConfig.THRUSTER_CORE_COLOR),
		ColorSequenceKeypoint.new(0.25, FlightConfig.THRUSTER_FLAME_COLOR),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(120, 40, 20)),
	})
	e.Parent = parent
	return e
end

local function smokeEmitter(parent: Attachment): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = "BoostSmoke"
	e.Rate = 0
	e.EmissionDirection = Enum.NormalId.Back
	e.Lifetime = NumberRange.new(0.8, 1.4)
	e.Speed = NumberRange.new(6, 10)
	e.SpreadAngle = Vector2.new(14, 14)
	e.LightEmission = 0
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 2.2) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 1) })
	e.Color = ColorSequence.new(Color3.fromRGB(170, 175, 190))
	e.Parent = parent
	return e
end

function FlightFX.attach(character: Model): Handle?
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return nil
	end
	local made: { Instance } = {}
	local emitters: { back: { ParticleEmitter }, down: { ParticleEmitter }, smoke: { ParticleEmitter } } = { back = {}, down = {}, smoke = {} }
	local off = FlightConfig.BACKPACK_OFFSET
	for i, side in { -0.45, 0.45 } do
		local a = Instance.new("Attachment")
		a.Name = "PF_FlightNozzle" .. i
		a.CFrame = CFrame.new(off + Vector3.new(side, -0.45, 0.15))
		a.Parent = root
		table.insert(made, a)
		table.insert(emitters.back, flameEmitter("FlameBack", Enum.NormalId.Back, a))
		table.insert(emitters.down, flameEmitter("FlameDown", Enum.NormalId.Bottom, a))
		table.insert(emitters.smoke, smokeEmitter(a))
	end
	local lightAtt = Instance.new("Attachment")
	lightAtt.Name = "PF_FlightGlow"
	lightAtt.CFrame = CFrame.new(off + Vector3.new(0, -0.6, 0.4))
	lightAtt.Parent = root
	table.insert(made, lightAtt)
	local light = Instance.new("PointLight")
	light.Color = FlightConfig.THRUSTER_FLAME_COLOR
	light.Range = 10
	light.Brightness = 0
	light.Shadows = false
	light.Parent = lightAtt

	local handle: Handle = {
		set = function(back: number, down: number, boosting: boolean)
			back, down = math.clamp(back, 0, 1), math.clamp(down, 0, 1)
			local big = if boosting then 1.6 else 1
			for _, e in emitters.back do
				e.Rate = back * FLAME_RATE * big
				e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55 * big), NumberSequenceKeypoint.new(1, 0.08) })
			end
			for _, e in emitters.down do
				e.Rate = down * LIFT_RATE * big
			end
			for _, e in emitters.smoke do
				e.Rate = if boosting and back > 0.05 then 30 else 0
			end
			light.Brightness = math.max(back, down) * (if boosting then 3 else 1.6)
		end,
		destroy = function()
			for _, inst in made do
				inst:Destroy()
			end
			table.clear(made)
		end,
	}
	return handle
end

-- Flames for other flying players (estimated thrust from their replicated motion).
local others: { [Player]: { handle: Handle, char: Model, lastVel: Vector3, level: number } } = {}

local function dropOther(p: Player)
	local o = others[p]
	if o then
		o.handle.destroy()
		others[p] = nil
	end
end

function FlightFX.init()
	local localPlayer = Players.LocalPlayer
	RunService.Heartbeat:Connect(function(dt)
		for _, p in Players:GetPlayers() do
			if p == localPlayer then
				continue
			end
			local on = p:GetAttribute("PF_Flying") == true
			local c = p.Character
			local o = others[p]
			if not on or not c or (o and o.char ~= c) then
				dropOther(p)
				if not on or not c then
					continue
				end
				o = nil
			end
			local root = (c :: Model):FindFirstChild("HumanoidRootPart") :: BasePart?
			if not root then
				continue
			end
			if not o then
				local h = FlightFX.attach(c :: Model)
				if not h then
					continue
				end
				o = { handle = h, char = c :: Model, lastVel = root.AssemblyLinearVelocity, level = 0 }
				others[p] = o
			end
			local oo = o :: any
			local v = root.AssemblyLinearVelocity
			local accel = (v - oo.lastVel).Magnitude / math.max(dt, 1 / 240)
			oo.lastVel = v
			local target = math.clamp((accel - 4) / 30, 0, 1)
			oo.level += (target - oo.level) * math.min(1, dt * 8)
			local boostUntil = p:GetAttribute("PF_FlightBoostUntil")
			local boosting = type(boostUntil) == "number" and Workspace:GetServerTimeNow() < boostUntil
			oo.handle.set(oo.level, 0, boosting)
		end
		for p in others do
			if p.Parent == nil then
				dropOther(p)
			end
		end
	end)
	Players.PlayerRemoving:Connect(dropOther)
end

return FlightFX
