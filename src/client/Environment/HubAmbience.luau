--!strict
-- HubAmbience — owner: Developer A. Hangar grade for THE FORGE social hub (2026-11-27 hub rework).
-- While the camera is inside the hub (HubRules.isInHub) a dedicated ColorCorrectionEffect, Lighting.PF_HubGrade,
-- fades in: neutral-warm tint, less saturation, slightly dimmer, a touch more contrast, so the hub reads as a
-- lit hangar instead of violet night. Planets keep the night look. It never writes Lighting properties (world
-- events and rifts own those through EventFx / RiftHud), so it composes with them. Reduced motion: instant switch.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local HubRules = require(ReplicatedStorage.PF_Shared.Hub.HubRules)

local HubAmbience = {}

HubAmbience.GRADE = {
	Brightness = -0.04,
	Contrast = 0.06,
	Saturation = -0.22,
	TintColor = Color3.fromRGB(255, 244, 232),
}
local NEUTRAL = { Brightness = 0, Contrast = 0, Saturation = 0, TintColor = Color3.new(1, 1, 1) }
local FADE = 0.8
local POLL = 0.25

local started = false
local inside = false
local tween: Tween? = nil

local function reducedMotion(): boolean
	local ok, v = pcall(function()
		local Prefs = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("Kit"):WaitForChild("Prefs") :: ModuleScript) :: any
		return Prefs.reducedMotion()
	end)
	return ok and v == true
end

local function grade(): ColorCorrectionEffect
	local cc = Lighting:FindFirstChild("PF_HubGrade")
	if cc and cc:IsA("ColorCorrectionEffect") then
		return cc
	end
	local n = Instance.new("ColorCorrectionEffect")
	n.Name = "PF_HubGrade"
	n.Enabled = false
	for k, v in NEUTRAL do
		(n :: any)[k] = v
	end
	n.Parent = Lighting
	return n
end

local function apply(on: boolean)
	local cc = grade()
	if tween then
		tween:Cancel()
		tween = nil
	end
	local target = if on then HubAmbience.GRADE else NEUTRAL
	cc.Enabled = true
	if reducedMotion() then
		for k, v in target do
			(cc :: any)[k] = v
		end
		cc.Enabled = on
		return
	end
	local tw = TweenService:Create(cc, TweenInfo.new(FADE, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), target)
	tween = tw
	tw.Completed:Connect(function(state)
		if state == Enum.PlaybackState.Completed and not on and tween == tw then
			cc.Enabled = false -- fully neutral: switch off
		end
	end)
	tw:Play()
end

function HubAmbience.isInside(): boolean
	return inside
end

function HubAmbience.init()
	if started then
		return
	end
	started = true
	grade()
	local acc = POLL
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < POLL then
			return
		end
		acc = 0
		local cam = Workspace.CurrentCamera
		if not cam then
			return
		end
		local now = HubRules.isInHub(cam.CFrame.Position)
		if now ~= inside then
			inside = now
			apply(now)
		end
	end)
end

return HubAmbience
