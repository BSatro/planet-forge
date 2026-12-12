--!strict
-- HarvestHUD — owner: Gameplay (Cosmic Core Hunt). All Cosmic Core Hunt screen UI.
--   PF_HarvestHUD (while operating): reticle (+ charge ring and pulse-emitter status beside it), target
--     markers (rarity, lock brackets, resonance ring, capture band, INBOUND / PHASED states), off-screen arrows,
--     harvester panel (energy, materials, captures, focus), notice line (new reaction / rare inbound), feedback
--     text, reward popups, tutorial panel, control hints, EXIT button, touch FIRE (hold / release) / NEXT.
--   PF_HarvestHint (while walking): onboarding banner + toasts.
-- Positions are viewport pixels (IgnoreGuiInset), matching Camera:WorldToViewportPoint.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GuiService = game:GetService("GuiService")

local VisualStyle = require(ReplicatedStorage.PF_Shared.Config.VisualStyle)
local Styles = require(script.Parent.MeteorStyles)

local HUD = {}
HUD.__index = HUD

local C = VisualStyle.Color
local GREEN = Color3.fromRGB(90, 255, 150)
local GOLD = Color3.fromRGB(255, 215, 90)
local RED = Color3.fromRGB(255, 90, 90)
local WHITE = Color3.new(1, 1, 1)
local MAX_MARKERS = 6
-- P0 2026-11-27 (edge-aware layout): emitter status block beside the reticle + margin to the safe area edge
local STATUS_W, STATUS_H, BAR_W, BAR_H = 230, 16, 92, 4
local EDGE = 8

-- Galactic UI 3.0/3.1: one tier symbol per rarity, used by every harvest surface (target marker, capture flash,
-- inbound notice) so rarity never relies on colour alone and always reads the same way
local RARITY_MARK = { COMMON = "●", UNCOMMON = "◆", RARE = "▲", EPIC = "★", LEGENDARY = "★★", MYTHIC = "★★★", SECRET = "★★★★" }
function HUD.rarityLabel(label: string?): string
	local rt = string.upper(label or "")
	return if RARITY_MARK[rt] then RARITY_MARK[rt] .. "  " .. rt else rt
end

local function new(className: string, props: { [string]: any }, parent: Instance?): any
	local i = Instance.new(className)
	for k, v in props do
		(i :: any)[k] = v
	end
	if parent then
		i.Parent = parent
	end
	return i
end

local function frame(parent: Instance, props: { [string]: any }): Frame
	props.BorderSizePixel = 0
	if props.BackgroundTransparency == nil then
		props.BackgroundTransparency = 1
	end
	return new("Frame", props, parent)
end

local function label(parent: Instance, props: { [string]: any }): TextLabel
	props.BackgroundTransparency = props.BackgroundTransparency or 1
	if props.Font == nil and props.FontFace == nil then
		props.FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold) -- Galactic UI 3.0 (was Gotham)
	end
	props.TextColor3 = props.TextColor3 or C.Text
	props.BorderSizePixel = 0
	return new("TextLabel", props, parent)
end

local function circle(parent: Instance, props: { [string]: any }, strokeColor: Color3, thickness: number): (Frame, UIStroke)
	local f = frame(parent, props)
	new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, f)
	local s = new("UIStroke", { Color = strokeColor, Thickness = thickness, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, f)
	return f, s
end

local function panelStyle(f: Frame)
	f.BackgroundColor3 = Color3.fromRGB(12, 16, 28)
	f.BackgroundTransparency = 0.25
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, f)
	new("UIStroke", { Color = C.Cyan, Thickness = 1.2, Transparency = 0.55 }, f)
end

local function button(parent: Instance, props: { [string]: any }, text: string, color: Color3, round: boolean): TextButton
	props.BackgroundColor3 = Color3.fromRGB(14, 20, 34)
	props.BackgroundTransparency = 0.15
	props.AutoButtonColor = true
	props.Text = text
	props.FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold)
	props.TextColor3 = color
	props.TextScaled = true
	props.BorderSizePixel = 0
	local b = new("TextButton", props, parent)
	new("UICorner", { CornerRadius = if round then UDim.new(0.5, 0) else UDim.new(0, 10) }, b)
	new("UIStroke", { Color = color, Thickness = 2.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, b)
	new("UIPadding", { PaddingTop = UDim.new(0.22, 0), PaddingBottom = UDim.new(0.22, 0), PaddingLeft = UDim.new(0.12, 0), PaddingRight = UDim.new(0.12, 0) }, b)
	return b
end

local function buildMarker(parent: Instance, index: number): any
	local root = frame(parent, { Name = "Marker" .. index, AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(60, 60), Visible = false, ZIndex = 2 })
	-- four corner brackets
	local brackets = {}
	for _, c in { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } } do
		local h = frame(root, { AnchorPoint = Vector2.new(c[1], c[2]), Position = UDim2.fromScale(c[1], c[2]), Size = UDim2.new(0.32, 0, 0, 3), BackgroundTransparency = 0, BackgroundColor3 = WHITE, ZIndex = 3 })
		local v = frame(root, { AnchorPoint = Vector2.new(c[1], c[2]), Position = UDim2.fromScale(c[1], c[2]), Size = UDim2.new(0, 3, 0.32, 0), BackgroundTransparency = 0, BackgroundColor3 = WHITE, ZIndex = 3 })
		table.insert(brackets, h)
		table.insert(brackets, v)
	end
	local band, bandStroke = circle(root, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(1, 1), ZIndex = 2 }, GREEN, 6)
	bandStroke.Transparency = 0.55
	bandStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	local perfect, perfectStroke = circle(root, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(1, 1), ZIndex = 2 }, GOLD, 2)
	perfectStroke.Transparency = 0.3
	local ring, ringStroke = circle(root, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(2, 2), ZIndex = 4 }, WHITE, 2.5)
	local name = label(root, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0, -8), Size = UDim2.fromOffset(200, 18), TextSize = 15, Text = "", TextStrokeTransparency = 0.4, ZIndex = 5 })
	local rarity = label(root, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0, -27), Size = UDim2.fromOffset(200, 14), TextSize = 12, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), Text = "", TextStrokeTransparency = 0.4, ZIndex = 5 })
	local state = label(root, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 1, 8), Size = UDim2.fromOffset(200, 18), TextSize = 15, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), Text = "", TextStrokeTransparency = 0.4, ZIndex = 5 })
	local barBack = frame(root, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 1, 4), Size = UDim2.new(0.9, 0, 0, 3), BackgroundTransparency = 0.5, BackgroundColor3 = Color3.new(0, 0, 0), ZIndex = 5 })
	local bar = frame(barBack, { Size = UDim2.fromScale(0, 1), BackgroundTransparency = 0, BackgroundColor3 = C.Cyan, ZIndex = 6 })
	return { root = root, brackets = brackets, band = band, bandStroke = bandStroke, perfect = perfect, perfectStroke = perfectStroke, ring = ring, ringStroke = ringStroke, name = name, rarity = rarity, state = state, barBack = barBack, bar = bar }
end

function HUD.new(playerGui: Instance)
	local self = setmetatable({}, HUD)
	self.onFire = function() end
	self.onFirePress = function() end
	self.onFireRelease = function() end
	self.onCycle = function() end
	self.onExit = function() end

	local gui = new("ScreenGui", { Name = "PF_HarvestHUD", ResetOnSpawn = false, IgnoreGuiInset = true, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 20, Enabled = false })
	self.gui = gui

	-- world-anchored layer (no UIScale: viewport pixels)
	local world = frame(gui, { Name = "World", Size = UDim2.fromScale(1, 1) })
	self.markers = {}
	for i = 1, MAX_MARKERS do
		table.insert(self.markers, buildMarker(world, i))
	end
	self.arrows = {}
	for i = 1, MAX_MARKERS do
		table.insert(self.arrows, label(world, { Name = "Arrow" .. i, AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(34, 34), Text = "▲", TextSize = 30, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), Visible = false, TextStrokeTransparency = 0.3, ZIndex = 6 }))
	end
	local ret = frame(world, { Name = "Reticle", AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(46, 46), ZIndex = 8 })
	local retRing, retStroke = circle(ret, { Size = UDim2.fromScale(1, 1), ZIndex = 8 }, WHITE, 2)
	local dot = frame(ret, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(6, 6), BackgroundTransparency = 0, BackgroundColor3 = WHITE, ZIndex = 9 })
	new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, dot)
	local ticks = {}
	for _, d in { { 0.5, -0.25, 2, 10 }, { 0.5, 1.25, 2, 10 }, { -0.25, 0.5, 10, 2 }, { 1.25, 0.5, 10, 2 } } do
		table.insert(ticks, frame(ret, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(d[1], d[2]), Size = UDim2.fromOffset(d[3], d[4]), BackgroundTransparency = 0, BackgroundColor3 = WHITE, ZIndex = 9 }))
	end
	-- charge ring grows inside the reticle; emitter status + reload / charge bar sit to its RIGHT so they never
	-- cover the target marker's own labels (rarity / name above it, lock state below it)
	local charge, chargeStroke = circle(ret, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.25, 0.25), Visible = false, ZIndex = 8 }, GOLD, 3)
	-- P0 2026-11-27: the status line and the reload / charge bar are positioned every frame by :_placeStatus (right of
	-- the reticle, flipped left near the right edge, above it near the bottom edge, clamped to the safe area). They
	-- used to be fixed to the reticle's right and ran off-screen when aiming near the right / bottom edge.
	local status = label(world, { Name = "EmitterStatus", AnchorPoint = Vector2.zero, Size = UDim2.fromOffset(STATUS_W, STATUS_H), TextSize = 13, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), TextXAlignment = Enum.TextXAlignment.Left, Text = "", TextStrokeTransparency = 0.35, ZIndex = 9 })
	local cdBack = frame(world, { Name = "EmitterBar", AnchorPoint = Vector2.zero, Size = UDim2.fromOffset(BAR_W, BAR_H), BackgroundTransparency = 0.5, BackgroundColor3 = Color3.new(0, 0, 0), ZIndex = 9 })
	local cd = frame(cdBack, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 0, BackgroundColor3 = C.Cyan, ZIndex = 10 })
	self.reticle = { root = ret, ring = retRing, stroke = retStroke, dot = dot, ticks = ticks, cdBack = cdBack, cd = cd, charge = charge, chargeStroke = chargeStroke, status = status }

	-- overlay layer (scaled)
	local overlay = frame(gui, { Name = "Overlay", Size = UDim2.fromScale(1, 1), ZIndex = 20 }) -- resized to 1/scale in setViewport
	self.scale = new("UIScale", { Scale = 1 }, overlay)
	self.overlay = overlay

	local panel = frame(overlay, { Name = "Panel", AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -18, 0, 74), Size = UDim2.fromOffset(300, 150), BackgroundTransparency = 0.25 })
	panelStyle(panel)
	self.panel = panel
	new("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12), PaddingTop = UDim.new(0, 8) }, panel)
	label(panel, { Size = UDim2.new(1, 0, 0, 22), Text = "GRAVITY HARVESTER", FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), TextSize = 18, TextColor3 = C.Cyan, TextXAlignment = Enum.TextXAlignment.Left })
	self.energyText = label(panel, { Position = UDim2.fromOffset(0, 28), Size = UDim2.new(1, 0, 0, 16), Text = "HARVEST ENERGY", TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left })
	local eBack = frame(panel, { Position = UDim2.fromOffset(0, 47), Size = UDim2.new(1, 0, 0, 8), BackgroundTransparency = 0.4, BackgroundColor3 = Color3.fromRGB(30, 36, 54) })
	new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, eBack)
	self.energyBar = frame(eBack, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 0, BackgroundColor3 = C.Violet })
	new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, self.energyBar)
	self.matText = label(panel, { Position = UDim2.fromOffset(0, 62), Size = UDim2.new(1, 0, 0, 38), RichText = true, TextWrapped = true, Text = "", TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top })
	self.sessionText = label(panel, { Position = UDim2.fromOffset(0, 104), Size = UDim2.new(1, 0, 0, 18), Text = "Captures this session: 0", TextSize = 13, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.SemiBold), TextXAlignment = Enum.TextXAlignment.Left })
	self.focusText = label(panel, { Position = UDim2.fromOffset(0, 124), Size = UDim2.new(1, 0, 0, 18), Text = "", TextSize = 13, TextColor3 = GOLD, TextXAlignment = Enum.TextXAlignment.Left })
	-- co-op crew strip (2026-12-01): the other operators on this harvester; hidden when harvesting alone
	self.crewText = label(panel, { Name = "Crew", Position = UDim2.fromOffset(0, 146), Size = UDim2.new(1, 0, 0, 18), Text = "", RichText = true, TextSize = 13, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), TextColor3 = C.Cyan, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Visible = false })
	self._crewExtra = 0

	self.noticeLabel = label(overlay, { Name = "Notice", AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -18, 0, 232), Size = UDim2.fromOffset(300, 22), TextSize = 15, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), TextXAlignment = Enum.TextXAlignment.Right, Text = "", TextStrokeTransparency = 0.35, TextTransparency = 1, ZIndex = 21 })

	self.feedback = label(overlay, { Name = "Feedback", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.3), Size = UDim2.fromOffset(700, 56), FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), TextSize = 44, Text = "", TextStrokeTransparency = 0.3, TextTransparency = 1 })
	self.feedbackSub = label(overlay, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.3, 40), Size = UDim2.fromOffset(700, 26), FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), TextSize = 20, Text = "", TextStrokeTransparency = 0.4, TextTransparency = 1 })

	local tut = frame(overlay, { Name = "Tutorial", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 18), Size = UDim2.fromOffset(600, 74), BackgroundTransparency = 0.2, Visible = false })
	panelStyle(tut)
	self.tutStep = label(tut, { Position = UDim2.fromOffset(0, 6), Size = UDim2.new(1, 0, 0, 16), TextSize = 13, TextColor3 = GOLD, Text = "" })
	self.tutText = label(tut, { Position = UDim2.fromOffset(12, 24), Size = UDim2.new(1, -24, 0, 44), TextSize = 20, TextWrapped = true, RichText = true, Text = "" })
	self.tutorial = tut

	self.hints = label(overlay, { Name = "Hints", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -14), Size = UDim2.fromOffset(820, 22), TextSize = 15, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.SemiBold), TextStrokeTransparency = 0.5, Text = "" })

	local exit = button(overlay, { Name = "Exit", AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -18, 0, 18), Size = UDim2.fromOffset(130, 44) }, "EXIT  [Q]", C.Text, false)
	exit.Activated:Connect(function()
		self.onExit()
	end)
	self.exitButton = exit

	local touch = frame(overlay, { Name = "Touch", Size = UDim2.fromScale(1, 1), Visible = false })
	local fire = button(touch, { Name = "Fire", AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -34, 1, -56), Size = UDim2.fromOffset(132, 132) }, "FIRE", C.Cyan, true)
	-- hold to charge, release to fire (the release is caught globally, so sliding off the button still fires)
	fire.InputBegan:Connect(function(input: InputObject)
		local t = input.UserInputType
		if (t == Enum.UserInputType.Touch or t == Enum.UserInputType.MouseButton1) and input.UserInputState == Enum.UserInputState.Begin and not self._fireInput then
			self._fireInput = input
			self.onFirePress()
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		if input == self._fireInput then
			self._fireInput = nil
			self.onFireRelease()
		end
	end)
	local nxt = button(touch, { Name = "Next", AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -184, 1, -80), Size = UDim2.fromOffset(86, 86) }, "NEXT", C.Violet, true)
	nxt.Activated:Connect(function()
		self.onCycle()
	end)
	self.touch = touch
	self.fireButton = fire
	self.nextButton = nxt

	self.popups = frame(overlay, { Name = "Popups", Size = UDim2.fromScale(1, 1) })

	-- perfect-capture screen-edge glow (world layer: unscaled, covers the whole viewport)
	local glow = frame(gui, { Name = "PerfectGlow", Size = UDim2.fromScale(1, 1), ZIndex = 30 })
	self.glowStroke = new("UIStroke", { Color = GOLD, Thickness = 16, Transparency = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, glow)

	-- walking-mode hint gui
	local hint = new("ScreenGui", { Name = "PF_HarvestHint", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 15, Enabled = true })
	local hintRoot = frame(hint, { Name = "Root", Size = UDim2.fromScale(1, 1) })
	self.hintRoot = hintRoot
	self.hintScale = new("UIScale", { Scale = 1 }, hintRoot)
	local banner = frame(hintRoot, { Name = "Banner", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 58), Size = UDim2.fromOffset(620, 72), BackgroundTransparency = 0.2, Visible = false })
	panelStyle(banner)
	self.bannerTitle = label(banner, { Position = UDim2.fromOffset(0, 6), Size = UDim2.new(1, 0, 0, 18), TextSize = 15, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), TextColor3 = C.Cyan, Text = "COSMIC CORE HUNT" })
	self.bannerText = label(banner, { Position = UDim2.fromOffset(14, 26), Size = UDim2.new(1, -28, 0, 40), TextSize = 16, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.SemiBold), TextWrapped = true, Text = "" })
	self.banner = banner
	self.toast = label(hintRoot, { Name = "Toast", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -120), Size = UDim2.fromOffset(600, 30), TextSize = 20, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), TextStrokeTransparency = 0.3, TextTransparency = 1, Text = "" })
	self.hintGui = hint

	-- the top-centre strip belongs to the Cosmic World Events chips (EventHud) while an event is shown:
	-- the onboarding banner then sits just below them instead of underneath
	task.spawn(function()
		local events = game:GetService("ReplicatedStorage"):WaitForChild("PF_WorldEvents", 30)
		if not events then
			return
		end
		local function place()
			local busy = #events:GetChildren() > 0
			banner.Position = UDim2.new(0.5, 0, 0, if busy then 136 else 58)
		end
		events.ChildAdded:Connect(place)
		events.ChildRemoved:Connect(function()
			task.defer(place)
		end)
		place()
	end)

	-- P0 2026-11-27: safe-area probes (empty, input-transparent). CoreUISafeInsets = clear of the Roblox top bar and
	-- notches (text); DeviceSafeInsets = notch / home indicator only (buttons). Read in this HUD's pixel space.
	self._probes = {}
	for key, ins in { core = "CoreUISafeInsets", device = "DeviceSafeInsets" } do
		pcall(function()
			local g = new("ScreenGui", { Name = "PF_HarvestSafeArea_" .. key, ResetOnSpawn = false, DisplayOrder = 0 })
			g.ScreenInsets = (Enum.ScreenInsets :: any)[ins]
			self._probes[key] = frame(g, { Name = "Area", Size = UDim2.fromScale(1, 1) })
			g.Parent = playerGui
		end)
	end

	gui.Parent = playerGui
	hint.Parent = playerGui
	return self
end

-- Safe rectangle in this HUD's viewport pixels { l, t, r, b } (r / b are coordinates). "core" also avoids the
-- Roblox top bar; "device" only the notch / home indicator. Falls back to the top-bar inset if probes are missing.
function HUD:_safe(kind: string): { l: number, t: number, r: number, b: number }
	local g = self.gui
	local gp, gs = g.AbsolutePosition, g.AbsoluteSize
	local f = self._probes and self._probes[kind]
	if f and f.AbsoluteSize.X > 0 and gs.X > 0 then
		local fp, fs = f.AbsolutePosition, f.AbsoluteSize
		return {
			l = math.max(0, fp.X - gp.X),
			t = math.max(0, fp.Y - gp.Y),
			r = math.min(gs.X, fp.X + fs.X - gp.X),
			b = math.min(gs.Y, fp.Y + fs.Y - gp.Y),
		}
	end
	local top = if kind == "core" then GuiService:GetGuiInset().Y else 0
	return { l = 0, t = top, r = gs.X, b = gs.Y }
end

-- Emitter status + reload bar beside the reticle at p (the reticle itself always stays on the true aim point).
function HUD:_placeStatus(p: Vector2, size: number, visible: boolean)
	local r = self.reticle
	local st, bar = r.status, r.cdBack
	st.Visible = visible
	bar.Visible = visible and self._cdWanted == true
	if not visible then
		return
	end
	local safe = self:_safe("core")
	local half = size / 2
	local gap = self._statusX or 14
	local textW = math.clamp(st.TextBounds.X, 40, STATUS_W)
	local blockW = math.max(textW, if bar.Visible then BAR_W else 0)
	local blockH = STATUS_H + (if bar.Visible then 2 + BAR_H else 0)
	local x: number
	local onRight = true
	if p.X + half + gap + blockW <= safe.r - EDGE then
		x = p.X + half + gap
	elseif p.X - half - gap - blockW >= safe.l + EDGE then
		x, onRight = p.X - half - gap - blockW, false
	else
		x = math.clamp(p.X + half + gap, safe.l + EDGE, math.max(safe.l + EDGE, safe.r - EDGE - blockW))
	end
	local y = p.Y - blockH / 2
	if y + blockH > safe.b - EDGE then
		y = p.Y - half - 6 - blockH -- near the bottom edge: above the reticle
	end
	y = math.clamp(y, safe.t + EDGE, math.max(safe.t + EDGE, safe.b - EDGE - blockH))
	if onRight then
		st.TextXAlignment = Enum.TextXAlignment.Left
		st.Position = UDim2.fromOffset(x, y)
		bar.Position = UDim2.fromOffset(x, y + STATUS_H + 2)
	else
		st.TextXAlignment = Enum.TextXAlignment.Right
		st.Position = UDim2.fromOffset(x + blockW - STATUS_W, y)
		bar.Position = UDim2.fromOffset(x + blockW - BAR_W, y + STATUS_H + 2)
	end
	self._statusSide = if onRight then "right" else "left"
	self._statusRect = { x = x, y = y, w = blockW, h = blockH }
end

-- Keeps a target marker's text (rarity + name above, state below) inside the safe area; the brackets and rings stay
-- centred on the target.
function HUD:_fitMarkerLabels(m: any, p: Vector2, size: number, safe: any)
	local half = size / 2
	local function dxFor(l: TextLabel): number
		local hw = math.max(20, l.TextBounds.X / 2)
		local cx = math.clamp(p.X, safe.l + EDGE + hw, math.max(safe.l + EDGE + hw, safe.r - EDGE - hw))
		return cx - p.X
	end
	local aboveTop = p.Y - half - 8 - 18 - 19
	local stateBottom = p.Y + half + 8 + 18
	local labelsBelow = aboveTop < safe.t + EDGE
	local stateAbove = (not labelsBelow) and stateBottom > safe.b - EDGE
	if labelsBelow then
		m.name.AnchorPoint = Vector2.new(0.5, 0)
		m.name.Position = UDim2.new(0.5, dxFor(m.name), 1, 8 + 18 + 4)
		m.rarity.AnchorPoint = Vector2.new(0.5, 0)
		m.rarity.Position = UDim2.new(0.5, dxFor(m.rarity), 1, 8 + 18 + 4 + 18)
	else
		m.name.AnchorPoint = Vector2.new(0.5, 1)
		m.name.Position = UDim2.new(0.5, dxFor(m.name), 0, -8)
		m.rarity.AnchorPoint = Vector2.new(0.5, 1)
		m.rarity.Position = UDim2.new(0.5, dxFor(m.rarity), 0, -27)
	end
	if stateAbove then
		m.state.AnchorPoint = Vector2.new(0.5, 1)
		m.state.Position = UDim2.new(0.5, dxFor(m.state), 0, -8 - 18 - 19 - 4)
	else
		m.state.AnchorPoint = Vector2.new(0.5, 0)
		m.state.Position = UDim2.new(0.5, dxFor(m.state), 1, 8)
	end
end

-- UIScale scales a frame from its top-left, so the scaled roots are sized 1/s to keep filling the screen.
function HUD:setViewport(vp: Vector2)
	local s = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.6, 1.25)
	if s ~= self._lastScale then
		self._lastScale = s
		self.scale.Scale = s
		self.hintScale.Scale = s
		self.overlay.Size = UDim2.fromScale(1 / s, 1 / s)
		self.hintRoot.Size = UDim2.fromScale(1 / s, 1 / s)
	end
	-- P0 2026-11-27: keep FIRE / NEXT / EXIT, the panel, the notice line and the hints inside the device safe area
	-- (notch, home indicator). Desktop insets are 0, so desktop positions are unchanged.
	local safe = self:_safe("device")
	local gs = self.gui.AbsoluteSize
	local insL, insT, insR, insB = safe.l, safe.t, math.max(0, gs.X - safe.r), math.max(0, gs.Y - safe.b)
	local key = string.format("%d|%d|%d|%d|%.3f", insL, insT, insR, insB, s)
	if key ~= self._insetKey then
		self._insetKey = key
		local k = 1 / s
		self.fireButton.Position = UDim2.new(1, -(34 + insR * k), 1, -(56 + insB * k))
		self.nextButton.Position = UDim2.new(1, -(184 + insR * k), 1, -(80 + insB * k))
		self.exitButton.Position = UDim2.new(1, -(18 + insR * k), 0, 18 + insT * k)
		self.panel.Position = UDim2.new(1, -(18 + insR * k), 0, 74 + insT * k)
		self.noticeLabel.Position = UDim2.new(1, -(18 + insR * k), 0, 232 + self._crewExtra + insT * k)
		self.hints.Position = UDim2.new(0.5, (insL - insR) * 0.5 * k, 1, -(14 + insB * k))
	end
end

-- Co-op: names of the other players operating this harvester (empty = solo). `owner` is the planet owner's
-- display name when the local player is visiting.
function HUD:setCrew(names: { string }, owner: string?)
	local n = #names
	local extra = if n > 0 then 22 else 0
	if n > 0 then
		local shown = {}
		for i = 1, math.min(n, 3) do
			shown[i] = names[i]
		end
		local list = table.concat(shown, ", ") .. (if n > 3 then string.format(" +%d", n - 3) else "")
		self.crewText.Text = string.format("CO-OP  <font color=\"#FFFFFF\">%s</font>", list)
	else
		self.crewText.Text = ""
	end
	self.crewText.Visible = n > 0
	if owner and n > 0 then
		self.crewText.Text ..= string.format("  <font color=\"#9AA4BF\">· %s's planet</font>", owner)
	end
	self.panel.Size = UDim2.fromOffset(300, 150 + extra)
	local p = self.noticeLabel.Position
	self.noticeLabel.Position = UDim2.new(p.X.Scale, p.X.Offset, p.Y.Scale, p.Y.Offset - self._crewExtra + extra)
	self._crewExtra = extra
end

function HUD:setActive(on: boolean)
	self.gui.Enabled = on
	self.hintGui.Enabled = not on
end

function HUD:setReticle(pos: Vector2, color: Color3, cooldownFrac: number, visible: boolean)
	local r = self.reticle
	local now = os.clock()
	local calm = Styles.reducedMotion()
	local p = pos
	local size = 46
	local missAge = now - (self._missT or -10)
	if missAge < 0.35 then
		color = RED:Lerp(color, missAge / 0.35)
		if not calm then
			-- Galactic UI 3.0 (QA D7): miss feedback is a centred flinch (size), never a positional shake, so the
			-- drawn reticle always stays on the authoritative aim point
			size = 46 * (1 - 0.18 * math.abs(math.sin(missAge * 30)) * (1 - missAge / 0.35))
		end
	end
	local popAge = now - (self._popT or -10)
	if popAge < 0.22 and not calm then
		size = 46 * (1 + 0.35 * (1 - popAge / 0.22) ^ 2)
	end
	r.root.Visible = visible
	r.root.Position = UDim2.fromOffset(p.X, p.Y)
	r.root.Size = UDim2.fromOffset(size, size)
	self:_placeStatus(p, size, visible)
	r.stroke.Color = color
	r.dot.BackgroundColor3 = color
	for _, t in r.ticks do
		t.BackgroundColor3 = color
	end
	local _ = cooldownFrac -- the reload / charge bar is driven by :setEmitter (Meteor V2)
end

-- READY transition: the reticle pops once.
function HUD:readyPop()
	self._popT = os.clock()
end

-- Miss: the reticle shakes (not under reduced motion) and flashes red for a moment.
function HUD:missPulse()
	self._missT = os.clock()
end

-- Perfect capture: a soft gold glow around the screen edge (one fade, never a strobe).
function HUD:perfectGlow(color: Color3?)
	local st = self.glowStroke
	st.Color = color or GOLD
	st.Transparency = if Styles.reducedMotion() then 0.6 else 0.25
	st.Thickness = 16
	TweenService:Create(st, TweenInfo.new(0.6, Enum.EasingStyle.Quad), { Transparency = 1, Thickness = 28 }):Play()
end

-- items: { id, pos: Vector2, size: number (px), onScreen, color, name, lockProgress, locked, hovered,
--          ringScale, bandScale, bandWidth, perfectScale, inWindow, perfect, tutorial, edge: Vector2?, edgeAngle }
function HUD:updateMarkers(items: { any })
	local safe = self:_safe("core")
	for i, m in self.markers do
		local it = items[i]
		local arrow = self.arrows[i]
		if not it then
			m.root.Visible = false
			arrow.Visible = false
			continue
		end
		if not it.onScreen then
			m.root.Visible = false
			arrow.Visible = it.edge ~= nil
			if it.edge then
				arrow.Position = UDim2.fromOffset(it.edge.X, it.edge.Y)
				arrow.Rotation = it.edgeAngle
				arrow.TextColor3 = it.color
			end
			continue
		end
		arrow.Visible = false
		m.root.Visible = true
		m.root.Position = UDim2.fromOffset(it.pos.X, it.pos.Y)
		-- lock acquired: the brackets snap in from wide (skipped under reduced motion)
		if it.locked and m.lockedId ~= it.id then
			m.lockedId = it.id
			m.lockPopT = os.clock()
		elseif not it.locked and m.lockedId == it.id then
			m.lockedId = nil
		end
		local popAge = os.clock() - (m.lockPopT or -10)
		local scale = if it.locked and popAge < 0.18 and not Styles.reducedMotion() then 1 + 0.6 * (1 - popAge / 0.18) ^ 2 else 1
		m.root.Size = UDim2.fromOffset(it.size * scale, it.size * scale)
		local bracketColor = if it.locked then (if it.inWindow then GREEN else C.Cyan) elseif it.hovered then WHITE else it.color
		for _, b in m.brackets do
			b.BackgroundColor3 = bracketColor
			b.BackgroundTransparency = if it.locked or it.hovered then 0 else 0.45
		end
		local showTiming = (it.locked or it.hovered or it.tutorial) and not it.telegraph and not it.phased
		m.ring.Visible = showTiming
		m.band.Visible = showTiming
		m.perfect.Visible = showTiming
		if showTiming then
			m.ring.Size = UDim2.fromScale(it.ringScale, it.ringScale)
			m.ringStroke.Color = if it.perfect then GOLD elseif it.inWindow then GREEN else WHITE
			m.ringStroke.Thickness = if it.inWindow then 4 else 2.5
			-- annulus [bandInner, bandOuter]: frame at the inner edge, stroke grows outwards
			m.band.Size = UDim2.fromScale(it.bandInner, it.bandInner)
			m.bandStroke.Thickness = math.max(2, (it.bandOuter - it.bandInner) * it.size / 2)
			m.bandStroke.Transparency = if it.inWindow then 0.25 else 0.6
			m.perfect.Size = UDim2.fromScale(it.perfectScale, it.perfectScale)
		end
		self:_fitMarkerLabels(m, it.pos, it.size * scale, safe)
		m.name.Text = it.name
		m.name.TextColor3 = it.color
		-- Galactic UI 3.0: a tier symbol before the name, so rarity never relies on colour alone
		m.rarity.Text = HUD.rarityLabel(it.rarityText)
		m.rarity.TextColor3 = it.rarityColor or it.color
		m.barBack.Visible = it.hovered and not it.locked and it.lockProgress > 0
		m.bar.Size = UDim2.fromScale(it.lockProgress, 1)
		-- Galactic UI 3.1 (QA): one status hierarchy. The marker describes only the TARGET (detected / locking /
		-- locked / release timing); the emitter line beside the reticle owns the weapon state and the next action
		-- (see :setEmitter). "HOLD TO CHARGE" used to be printed by both at once.
		if it.stateText then
			m.state.Text = it.stateText
			m.state.TextColor3 = it.stateColor or WHITE
		elseif it.locked then
			local em = it.emitter or "charged"
			if em == "charged" then
				-- the release cue belongs on the target: it is timed to the ring on this marker
				m.state.Text = if it.perfect then "PERFECT — RELEASE!" elseif it.inWindow then "RELEASE NOW" else "LOCKED"
				m.state.TextColor3 = if it.perfect then GOLD elseif it.inWindow then GREEN else C.Cyan
			else
				m.state.Text = "LOCKED"
				m.state.TextColor3 = C.Cyan
			end
		elseif it.hovered then
			if it.emitter == "charged" and it.inWindow and not it.phased then
				m.state.Text = if it.perfect then "PERFECT — RELEASE!" else "RELEASE NOW"
				m.state.TextColor3 = if it.perfect then GOLD else GREEN
			else
				m.state.Text = if it.lockProgress > 0 then "LOCKING…" else "TARGET"
				m.state.TextColor3 = WHITE
			end
		else
			m.state.Text = ""
		end
	end
	-- remember what the reticle is on, for the emitter line
	local focus = "none"
	for _, it in items do
		if it.locked and it.onScreen then
			focus = if it.phased then "phased" elseif it.inWindow then "window" else "locked"
			break
		elseif it.hovered and it.onScreen and not it.telegraph then
			-- a release also fires at the aimed (unlocked) target; the lock only makes the pulse home in
			focus = if it.phased then "phased" elseif it.inWindow then "window" else "target"
		end
	end
	self._focus = focus
end

-- Pulse emitter state. e = { mode = "reload" | "ready" | "charging" | "charged" | "firing", frac (0..1:
-- reload progress or charge), remaining (s, reload) }
local DIM = Color3.fromRGB(170, 185, 205)
function HUD:setEmitter(e: any)
	local r = self.reticle
	local mode = e.mode
	local frac = math.clamp(e.frac or 0, 0, 1)
	self._cdWanted = mode ~= "ready"
	r.cdBack.Visible = self._cdWanted and r.root.Visible
	r.cd.Size = UDim2.fromScale(frac, 1)
	r.cd.BackgroundColor3 = if mode == "charged" then GREEN elseif mode == "charging" then GOLD else C.Cyan
	local cs = if mode == "charging" or mode == "charged" then frac else 0
	r.charge.Visible = cs > 0
	r.charge.Size = UDim2.fromScale(0.25 + 0.75 * cs, 0.25 + 0.75 * cs)
	r.chargeStroke.Color = if mode == "charged" then GREEN else GOLD
	r.chargeStroke.Thickness = if mode == "charged" then 4 else 3
	-- Galactic UI 3.1: the emitter line = weapon state + the ONE next action for what the reticle is on
	-- (SEARCHING -> TARGET -> LOCKED -> CHARGING -> CHARGED -> PULSE IN FLIGHT -> RELOADING). Capture / miss
	-- results stay the big centre flash. Display only: timings and validation are untouched.
	local focus = self._focus or "none"
	local text, color
	if mode == "reload" then
		text, color = string.format("RELOADING  %.1fs", e.remaining or 0), DIM
	elseif mode == "firing" then
		text, color = "PULSE IN FLIGHT", C.Cyan
	elseif mode == "charging" then
		text, color = if focus == "none" then "CHARGING… · AIM AT A CORE" else "CHARGING…", GOLD
	elseif mode == "charged" then
		text, color = if focus == "window" then "CHARGED" elseif focus == "phased" then "CHARGED · WAIT" elseif focus == "none" then "CHARGED · AIM AT A CORE" else "CHARGED · RELEASE ON GREEN", GREEN
	else
		if e.readyText then
			text = e.readyText
		elseif focus == "phased" then
			text = "READY · WAIT" -- same wording as the charged/phased state; the marker explains the phase
		elseif focus ~= "none" then
			-- a release also hits an aimed, unlocked target, so charging is the next action whether or not the
			-- lock has completed (the marker shows TARGET / LOCKING… / LOCKED). QA 3.1: this used to flip between
			-- "HOLD TO CHARGE" and "KEEP AIM TO LOCK" with the ring timing.
			text = "READY · HOLD TO CHARGE"
		else
			text = "SEARCHING · AIM AT A CORE"
		end
		color = WHITE
	end
	r.status.Text = text
	r.status.TextColor3 = color
	local fb = self.fireButton
	fb.Text = if mode == "reload" then string.format("%.1f", e.remaining or 0) elseif mode == "firing" then "…" elseif mode == "charging" then "HOLD" elseif mode == "charged" then "RELEASE" else "FIRE"
	local stroke = fb:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = if mode == "charged" then GREEN elseif mode == "charging" then GOLD elseif mode == "ready" then C.Cyan else Color3.fromRGB(90, 100, 120)
	end
	fb.TextColor3 = if mode == "charged" then GREEN elseif mode == "charging" then GOLD elseif mode == "ready" then C.Cyan else DIM
end

-- Extra horizontal gap (px) between the reticle and its status line, so the status never sits on the
-- hovered / locked target's resonance ring.
function HUD:setStatusClearance(px: number)
	self._statusX = 14 + math.floor(px) -- applied by :_placeStatus on the next reticle update
end

-- One short line under the panel (newest wins): new reaction available, rare meteor inbound...
function HUD:notice(text: string, color: Color3?, seconds: number?)
	local n = self.noticeLabel
	n.Text = text
	n.TextColor3 = color or C.Text
	n.TextTransparency = 0
	n.TextStrokeTransparency = 0.35
	local token = {}
	self._noticeToken = token
	task.delay(seconds or 3.5, function()
		if self._noticeToken == token then
			TweenService:Create(n, TweenInfo.new(0.5), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
end

function HUD:setEnergy(cur: number, cap: number, cost: number)
	self.energyText.Text = string.format("HARVEST ENERGY  %d / %d   (−%d per capture)", cur, cap, cost)
	self.energyBar.Size = UDim2.fromScale(math.clamp(cur / math.max(cap, 1), 0, 1), 1)
	self.energyBar.BackgroundColor3 = if cur < cost then RED else C.Violet
end

-- m = { [materialId] = amount } (all six planet materials)
function HUD:setMaterials(m: { [string]: number })
	self.matText.Text = string.format(
		'<font color="#96E1FF">● ICE %d</font>  <font color="#FF7828">● MAGMA %d</font>  <font color="#D26EFF">● PLASMA %d</font>\n<font color="#FF96E6">● CRYSTAL %d</font>  <font color="#78FF8C">● BIO %d</font>  <font color="#FFE678">● CATALYST %d</font>',
		m.IceMatter or 0,
		m.MagmaMatter or 0,
		m.PlasmaMatter or 0,
		m.CrystalFragments or 0,
		m.BioEssence or 0,
		m.CosmicCatalyst or 0
	)
end

function HUD:setSession(captures: number, focusStacks: number)
	self.sessionText.Text = "Captures this session: " .. captures
	self.focusText.Text = if focusStacks > 0 then string.rep("◆", focusStacks) .. "  FOCUS: wider lock + earlier window" else ""
end

function HUD:flash(text: string, color: Color3, sub: string?)
	local f, s = self.feedback, self.feedbackSub
	f.Text = text
	f.TextColor3 = color
	s.Text = sub or ""
	s.TextColor3 = C.Text
	f.TextTransparency = 0
	s.TextTransparency = 0
	f.Size = UDim2.fromOffset(760, 64)
	TweenService:Create(f, TweenInfo.new(0.18, Enum.EasingStyle.Back), { Size = UDim2.fromOffset(700, 56) }):Play()
	local token = {}
	self._flashToken = token
	task.delay(1.1, function()
		if self._flashToken == token then
			TweenService:Create(f, TweenInfo.new(0.4), { TextTransparency = 1 }):Play()
			TweenService:Create(s, TweenInfo.new(0.4), { TextTransparency = 1 }):Play()
		end
	end)
end

function HUD:popup(text: string, color: Color3, pos: Vector2?)
	local s = self.scale.Scale
	local p = (pos or Vector2.new(self.gui.AbsoluteSize.X / 2, self.gui.AbsoluteSize.Y * 0.42)) / s
	local l = label(self.popups, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(p.X, p.Y), Size = UDim2.fromOffset(360, 30), TextSize = 26, FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Bold), Text = text, TextColor3 = color, TextStrokeTransparency = 0.3 })
	TweenService:Create(l, TweenInfo.new(1.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = UDim2.fromOffset(p.X, p.Y - 90), TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	task.delay(1.5, function()
		l:Destroy()
	end)
end

function HUD:setTutorial(text: string?, step: string?)
	self.tutorial.Visible = text ~= nil
	if text then
		self.tutText.Text = text
		self.tutStep.Text = step or ""
	end
end

function HUD:setHints(device: string)
	if device == "gamepad" then
		self.hints.Text = "Sticks: aim   •   Hold on a target: lock   •   Hold RT / A: charge, release: fire   •   RB: next   •   B: exit"
		self.exitButton.Text = "EXIT  [B]"
	elseif device == "touch" then
		self.hints.Text = "Drag to aim   •   Hold on a target to lock   •   Hold FIRE to charge, release on green"
		self.exitButton.Text = "EXIT"
	else
		self.hints.Text = "Mouse / arrows: aim   •   Hold on a target: lock   •   Hold Click / Space: charge, release: fire   •   R: next   •   Q: exit"
		self.exitButton.Text = "EXIT  [Q]"
	end
	self.touch.Visible = device == "touch"
end

function HUD:setFireReady(ready: boolean)
	self.fireButton.BackgroundTransparency = if ready then 0.15 else 0.55
end

function HUD:setBanner(text: string?)
	self.banner.Visible = text ~= nil
	if text then
		self.bannerText.Text = text
	end
end

function HUD:showToast(text: string, color: Color3?)
	local t = self.toast
	t.Text = text
	t.TextColor3 = color or C.Text
	t.TextTransparency = 0
	t.TextStrokeTransparency = 0.3
	local token = {}
	self._toastToken = token
	task.delay(2.5, function()
		if self._toastToken == token then
			TweenService:Create(t, TweenInfo.new(0.5), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
end

HUD.COLORS = { GREEN = GREEN, GOLD = GOLD, RED = RED, WHITE = WHITE, CYAN = C.Cyan, VIOLET = C.Violet }

return HUD
