--!strict
-- FlightHud — owner: Gameplay (Flight System 2026-12-02; boost meter 2026-12-03, replacing JetpackHud; recharge
-- after the cooldown 2026-12-03 evening).
-- Presentation for Controllers.FlightController (no physics, no remotes):
--   * boost panel (bottom centre) while flying: "FLYING" status line (boost ready [Shift] / time left / cooldown /
--     charging, land hint) + boost meter bar with %: white when full, yellow when low, red when empty. After landing
--     it stays until the meter has recharged, then hides
--   * touch FLY / LAND button directly above the SPRINT button (touch SPRINT = boost while flying); hidden while a
--     panel is open (Galactic UI 3.0 QA D6)
--   * FlightController notices as toasts, and a one-time "press F to fly" hint per session
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local UIRoot = require(script.Parent.UIRoot)
local Theme = require(script.Parent.Kit.Theme)
local C = require(script.Parent.Kit.Components)
local FlightController = require(script.Parent.Parent.Controllers.FlightController)
local FlightConfig = require(ReplicatedStorage.PF_Shared.Config.FlightConfig)

local Col, Sp, S, F = Theme.Color, Theme.Space, Theme.Size, Theme.Font
local FlightHud = {}

local panel: Frame? = nil
local statusText: TextLabel? = nil
local meterText: TextLabel? = nil
local bar: any = nil
local flyBtn: TextButton? = nil
local flyLabel: TextLabel? = nil
local lastTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local hinted = false
local lastColor: Color3? = nil
local lastFrac = -1

local function isTouch(): boolean
	return UserInputService.TouchEnabled and lastTouch
end

-- white when full, yellow when low, red when empty (FlightConfig.BOOST_METER_LOW / BOOST_METER_EMPTY)
function FlightHud.meterColor(m: number): Color3
	if m <= FlightConfig.BOOST_METER_EMPTY then
		return Col.Danger
	elseif m < FlightConfig.BOOST_METER_LOW then
		return Col.Warn
	end
	return Col.Text
end

local function status(st: any): string
	if not st.flying then
		return "<font color=\"#9EADC7\">BOOST RECHARGING</font>"
	end
	local t = Workspace:GetServerTimeNow()
	local touch = isTouch()
	local boost
	if st.boosting then
		boost = string.format("<font color=\"#FFCC69\">BOOST %.1fs</font>", math.max(0, st.boostUntil - t))
	elseif t < st.boostReadyAt then
		boost = string.format("COOLDOWN %ds", math.ceil(st.boostReadyAt - t))
	elseif st.meter < FlightConfig.BOOST_MIN_METER then
		boost = "<font color=\"#FF687A\">BOOST CHARGING</font>"
	else
		boost = if touch then "BOOST READY (SPRINT)" else "BOOST READY [Shift]"
	end
	local land = if st.landing then "LANDING…" elseif touch then "LAND (button)" else "LAND [F]"
	return string.format("<font color=\"#47DFFF\">FLYING</font>  ·  %s  ·  %s", boost, land)
end

local function placeButton()
	local b = flyBtn
	if not b then
		return
	end
	local gui = UIRoot.gui()
	local sprint = gui:FindFirstChild("PF_SprintButton") :: GuiObject?
	local size = 56
	local center: Vector2
	if sprint and sprint.Visible and sprint.AbsoluteSize.X > 0 then
		size = sprint.AbsoluteSize.X
		center = sprint.AbsolutePosition - gui.AbsolutePosition + Vector2.new(sprint.AbsoluteSize.X * 0.5, -10)
	else
		local vp = gui.AbsoluteSize
		center = if math.min(vp.X, vp.Y) <= 500 then Vector2.new(vp.X - 60, vp.Y - 150) else Vector2.new(vp.X - 110, vp.Y - 290)
	end
	b.Size = UDim2.fromOffset(size, size)
	b.AnchorPoint = Vector2.new(0.5, 1)
	b.Position = UDim2.fromOffset(center.X, center.Y)
	if flyLabel then
		flyLabel.TextSize = math.max(10, math.floor(size * 0.22))
	end
end

local function refreshButton()
	local b = flyBtn
	if not b then
		return
	end
	local on = FlightController.isFlying()
	local ok, touchControls = pcall(function()
		return GuiService.TouchControlsEnabled
	end)
	-- Galactic UI 3.0 (QA D6): hidden while a panel is open (it sits outside the Canvas, above every layer)
	b.Visible = isTouch() and UIRoot.hudVisible() and UIRoot.current() == nil and (not ok or touchControls ~= false) and Players.LocalPlayer.Character ~= nil
	b.BackgroundColor3 = if on then Col.Cyan else Col.Navy
	if flyLabel then
		flyLabel.Text = if on then "LAND" else "FLY"
		flyLabel.TextColor3 = if on then Col.Void else Col.Text
	end
	if b.Visible then
		placeButton()
	end
end

local function update()
	local p, st_, mt = panel, statusText, meterText
	if not p or not st_ or not mt or not bar then
		return
	end
	local st = FlightController.getState()
	local show = UIRoot.hudVisible() and (st.flying or st.meter < FlightConfig.BOOST_METER_MAX - 0.005)
	p.Visible = show
	if not show then
		return
	end
	local frac = math.clamp(st.meter / FlightConfig.BOOST_METER_MAX, 0, 1)
	if math.abs(frac - lastFrac) > 0.002 then
		lastFrac = frac
		bar:set(frac)
	end
	local color = FlightHud.meterColor(frac)
	if color ~= lastColor then
		lastColor = color
		bar:setColor(color)
	end
	st_.Text = status(st)
	mt.Text = string.format("BOOST %d%%", math.floor(frac * 100 + 0.5))
	mt.TextColor3 = color
end

function FlightHud.init(_deps: any?)
	if panel then
		return
	end
	local p = C.glass({ name = "FlightBoost", variant = "panel", brackets = true, anchor = Vector2.new(0.5, 1), pos = UDim2.new(0.5, 0, 1, -88), dims = UDim2.fromOffset(440, 58), parent = UIRoot.layer("Hud") })
	p.Visible = false
	local inner = C.make("Frame", { Name = "Inner", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = p }, { C.pad(Sp.s, Sp.m, Sp.s, Sp.m), C.list(Enum.FillDirection.Vertical, 4) })
	local row = C.make("Frame", { Name = "Row", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 1, Parent = inner })
	local s1 = C.text({ text = "", size = S.Small, font = F.Bold, parent = row, dims = UDim2.new(1, -120, 1, 0) })
	s1.Name = "Status"
	s1.RichText = true
	s1.TextXAlignment = Enum.TextXAlignment.Left
	local m1 = C.text({ text = "", size = S.Small, font = F.Display, parent = row, dims = UDim2.new(0, 120, 1, 0) })
	m1.Name = "Meter"
	m1.AnchorPoint = Vector2.new(1, 0)
	m1.Position = UDim2.fromScale(1, 0)
	m1.TextXAlignment = Enum.TextXAlignment.Right
	bar = C.bar({ color = Col.Text, height = 9, parent = inner, order = 2 })
	panel, statusText, meterText = p, s1, m1

	local gui = UIRoot.gui()
	local b = Instance.new("TextButton")
	b.Name = "PF_FlyButton"
	b.Text = ""
	b.AutoButtonColor = false
	b.ZIndex = 6
	b.Visible = false
	b.BackgroundTransparency = 0.3
	b.BackgroundColor3 = Col.Navy
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = b
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = Col.Cyan
	stroke.Thickness = 2
	stroke.Parent = b
	local l = Instance.new("TextLabel")
	l.Name = "Label"
	l.BackgroundTransparency = 1
	l.Size = UDim2.fromScale(1, 1)
	l.Text = "FLY"
	l.FontFace = F.Display
	l.TextColor3 = Col.Text
	l.TextSize = 13
	l.ZIndex = 7
	l.Parent = b
	b.Parent = gui
	flyBtn, flyLabel = b, l
	b.Activated:Connect(function()
		FlightController.toggle()
	end)

	FlightController.Changed:Connect(function()
		hinted = true
		refreshButton()
		update()
	end)
	FlightController.Notice:Connect(function(text: string, kind: string?)
		UIRoot.toast(text, kind or "info", "travel")
	end)
	UIRoot.HudVisibilityChanged:Connect(function()
		refreshButton()
		update()
	end)
	if UIRoot.PanelChanged then
		UIRoot.PanelChanged:Connect(refreshButton)
	end
	UserInputService.LastInputTypeChanged:Connect(function(t)
		if t == Enum.UserInputType.Touch then
			lastTouch = true
		elseif t == Enum.UserInputType.Keyboard or t == Enum.UserInputType.MouseButton1 or t.Name:find("Gamepad") then
			lastTouch = false
		end
		refreshButton()
	end)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(refreshButton)
	Players.LocalPlayer.CharacterAdded:Connect(function()
		task.delay(1.2, refreshButton)
	end)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 0.1 then
			acc = 0
			update()
		end
	end)
	task.delay(40, function()
		if not hinted and not FlightController.isFlying() then
			hinted = true
			UIRoot.toast(if isTouch() then "New: tap FLY to fly between planets — SPRINT boosts." else "New: press F to fly — WASD thrust, Space / Ctrl up / down, Shift boost.", "info", "travel")
		end
	end)
	refreshButton()
	task.delay(1.5, refreshButton)
end

function FlightHud.testState(): any
	return { panel = panel and panel.Visible, status = statusText and statusText.Text, meter = meterText and meterText.Text, color = lastColor, button = flyBtn and flyBtn.Visible }
end

return FlightHud
