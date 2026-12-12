--!strict
-- BuildMenuPanel — owner: Gameplay (Build Menu, 2026-12-08). HUD Build menu for the economy structures
-- (StructureConfig / StructureService). Lives in Panels (per the brief) but is NOT a registered modal panel: UIController
-- calls init() like the other HUD widgets, so the planet stays visible while building.
--   * A "BUILD" button (hotkey N) shows only while the player stands on their OWN planet (UIData.onOwnPlanet) with the
--     HUD visible and no modal panel open. It opens the card; leaving the planet closes it.
--   * Card "BUILD STRUCTURES" + close (X): one row per StructureConfig.ORDER type with output, HP, build time, cost
--     (missing parts in red), builds left, and a Build button disabled when the base / type limit is reached, the
--     cost can't be paid, or a request is in flight (BuildMenuModel.view mirrors the server's limits).
--   * Build -> Structure_Build { action = "build", typeId } (no position: the server places it in front of the
--     player, StructureService:Build). OK -> Discovery_Reveal + "Structure placed" toast; refusal -> toast with the
--     reason (BuildMenuModel.message).
--   * Counts come from the replicated structure models (CollectionService tag "Structure", attributes OwnerUserId /
--     TypeId); Credits and materials from the profile snapshot. Refreshes on snapshot changes, structure models added /
--     removed and every 0.25 s.
--   * Placement: bottom-centre, kept clear of the TravelButtons, the hex dock / Systems fan, the flight boost bar, the
--     convergence card and the touch controls (it rises above whatever is under it), and of ForgeBot's tip bubble
--     when there is room (phones have none: the bubble may then cover the card's corner until it closes); never up to
--     the top-centre ProtectionChip. On phones ("short" canvas) the card is compact (no status line, tighter rows, no
--     build time, short material names) so it fits between the ProtectionChip and the bottom dock.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local UI = script.Parent.Parent
local UIRoot = require(UI.UIRoot)
local UIData = require(UI.UIData)
local Theme = require(UI.Kit.Theme)
local C = require(UI.Kit.Components)
local Shared = ReplicatedStorage:WaitForChild("PF_Shared")
local StructureConfig = require(Shared.Config.StructureConfig)
local BuildMenuModel = require(Shared.Structures.BuildMenuModel)
local ProfileClient = require(Shared.Client.ProfileClient)

local Col, Sp, S, F = Theme.Color, Theme.Space, Theme.Size, Theme.Font
local BuildMenuPanel = {}

local CARD_W = 376
local MIN_CARD_W = 296
local TOGGLE_W, TOGGLE_H = 112, 36
local HOTKEY = Enum.KeyCode.N
local TAG = "Structure"

local player = Players.LocalPlayer
local toggle: any = nil
local card: Frame? = nil
local countLabel: TextLabel? = nil
local statusLabel: TextLabel? = nil
local innerPad: UIPadding? = nil
local innerList: UIListLayout? = nil
local titleLabel: TextLabel? = nil
local compact = false
local compactSet = false
local rowsUi: { [string]: any } = {}
local open = false
local pending: string? = nil
local lastKey = ""
local lastView: any = nil

local function hex(c: Color3): string
	return string.format("#%02x%02x%02x", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
end

-- own structures by type, from the replicated models
local function counts(): { [string]: number }
	local by = {}
	for _, m in CollectionService:GetTagged(TAG) do
		if m:GetAttribute("OwnerUserId") == player.UserId then
			local t = m:GetAttribute("TypeId")
			if type(t) == "string" and StructureConfig.get(t) then
				by[t] = (by[t] or 0) + 1
			end
		end
	end
	return by
end

local function currentView(): any
	local snap = UIData.snapshot()
	return BuildMenuModel.view({
		loaded = snap ~= nil and UIData.slot() ~= nil,
		onOwnPlanet = UIData.onOwnPlanet(),
		credits = snap and snap.currencies and snap.currencies.Credits or 0,
		materials = snap and snap.materials or {},
		counts = counts(),
		pending = pending,
	})
end

local function costRich(parts: { any }): string
	local out = {}
	for _, p in parts do
		local s = string.format("%d %s", p.need, if compact then p.short else p.label)
		if not p.ok then
			s = string.format('<font color="%s">%s</font>', hex(Col.Danger), s)
		end
		table.insert(out, s)
	end
	return table.concat(out, "  ·  ")
end

----------------------------------------------------------------------------------------------------
-- placement

-- design-unit rectangle of a visible HUD element (nil when hidden)
local function rectOf(g: Instance?): { x0: number, y0: number, x1: number, y1: number }?
	if not g or not g:IsA("GuiObject") or not g.Visible or g.AbsoluteSize.X <= 0 then
		return nil
	end
	local origin = UIRoot.layer("Hud").AbsolutePosition
	local sc = math.max(UIRoot.scale(), 0.01)
	local p = (g.AbsolutePosition - origin) / sc
	local s = g.AbsoluteSize / sc
	return { x0 = p.X, y0 = p.Y, x1 = p.X + s.X, y1 = p.Y + s.Y }
end

-- hard obstacles are never covered; soft ones (ForgeBot's transient tip bubble) only when there is no other room
local function obstacles(): ({ any }, { any })
	local hard, soft = {}, {}
	local hud = UIRoot.layer("Hud")
	for _, n in { "TravelButtons", "Dock", "SystemsFan", "FlightBoost", "ConvergenceCard", "VisitBar" } do
		local r = rectOf(hud:FindFirstChild(n))
		if r then
			table.insert(hard, r)
		end
	end
	local tc = UIRoot.touchCluster()
	if tc then
		table.insert(hard, { x0 = tc.x, y0 = tc.y, x1 = tc.x + tc.w, y1 = tc.y + tc.h })
	end
	local fb = rectOf(UIRoot.layer("Toast"):FindFirstChild("ForgeBot"))
	if fb then
		table.insert(soft, fb)
	end
	return hard, soft
end

-- lowest bottom edge at which [x0, x0 + width] x [bottom - h, bottom] clears every obstacle in the list
local function rise(x0: number, width: number, h: number, list: { any }, bottom: number): number
	for _ = 1, 8 do
		local moved = false
		for _, o in list do
			if o.x1 > x0 and o.x0 < x0 + width and o.y1 > bottom - h and o.y0 < bottom then
				bottom = o.y0 - Sp.s
				moved = true
			end
		end
		if not moved then
			break
		end
	end
	return bottom
end

-- bottom-centre slot for a w x h element: clamp into the band between the left column (phones) and the TravelButtons
-- (phones) / the right dock, then rise above every obstacle underneath it. Never above the ProtectionChip.
local function slotFor(w: number, h: number): (number, number, number)
	local size = UIRoot.size()
	local hud = UIRoot.layer("Hud")
	local left, right = Sp.l, size.X - Sp.l
	local short = UIRoot.mode() == "short"
	if short then
		for _, n in { "PlanetCard", "Resources", "Objective" } do
			local r = rectOf(hud:FindFirstChild(n))
			if r then
				left = math.max(left, r.x1 + Sp.s)
			end
		end
		local tb = rectOf(hud:FindFirstChild("TravelButtons"))
		if tb then
			right = math.min(right, tb.x0 - Sp.s)
		end
	else
		local dock = rectOf(hud:FindFirstChild("Dock"))
		if dock and dock.x0 > size.X / 2 then
			right = math.min(right, dock.x0 - Sp.s)
		end
	end
	local width = math.max(math.min(w, right - left), math.min(w, MIN_CARD_W))
	local x0 = math.clamp(size.X / 2 - width / 2, left, math.max(left, right - width))
	local chip = rectOf(hud:FindFirstChild("ProtectionChip"))
	local topLimit = (if chip then chip.y1 else 60) + Sp.s
	local hard, soft = obstacles()
	local all = table.clone(hard)
	for _, o in soft do
		table.insert(all, o)
	end
	local bottom = rise(x0, width, h, all, size.Y - Sp.m)
	if bottom - h < topLimit then
		bottom = rise(x0, width, h, hard, size.Y - Sp.m) -- no room: cover ForgeBot's tip rather than the dock
	end
	if bottom - h < topLimit then
		bottom = math.min(size.Y - Sp.m, topLimit + h)
	end
	return x0, bottom, width
end

-- phones: tighter card (applied when the canvas mode changes)
local function applyCompact(on: boolean)
	if compactSet and compact == on then
		return
	end
	compactSet = true
	compact = on
	lastKey = ""
	if innerPad then
		local p = if on then Sp.s else Sp.m
		innerPad.PaddingTop = UDim.new(0, p)
		innerPad.PaddingBottom = UDim.new(0, p)
		innerPad.PaddingLeft = UDim.new(0, p)
		innerPad.PaddingRight = UDim.new(0, p)
	end
	if innerList then
		innerList.Padding = UDim.new(0, if on then Sp.xs else Sp.s)
	end
	if statusLabel then
		statusLabel.Visible = not on
	end
	if titleLabel then
		titleLabel.TextSize = if on then S.Small else S.Heading
	end
	for _, ui in rowsUi do
		local rp = if on then Sp.xs else Sp.s
		ui.pad.PaddingTop = UDim.new(0, rp)
		ui.pad.PaddingBottom = UDim.new(0, rp)
	end
end

local function layout()
	applyCompact(UIRoot.mode() == "short")
	local c = card
	if c and c.Visible then
		local h = math.max(c.AbsoluteSize.Y / math.max(UIRoot.scale(), 0.01), 120)
		local x0, bottom, width = slotFor(CARD_W, h)
		c.AnchorPoint = Vector2.new(0, 1)
		c.Size = UDim2.fromOffset(width, 0)
		c.Position = UDim2.fromOffset(math.floor(x0), math.floor(bottom))
	end
	if toggle and toggle.Instance.Visible then
		local x0, bottom = slotFor(TOGGLE_W, TOGGLE_H)
		toggle.Instance.AnchorPoint = Vector2.new(0, 1)
		toggle.Instance.Position = UDim2.fromOffset(math.floor(x0), math.floor(bottom))
	end
end

----------------------------------------------------------------------------------------------------
-- state

local function canShow(): boolean
	return UIRoot.hudVisible() and UIRoot.current() == nil and UIData.onOwnPlanet()
end

local function setOpen(on: boolean)
	if open == on then
		return
	end
	open = on
	lastKey = ""
	if on then
		UIRoot.sfx("Whoosh", 0.12, 1.6)
	end
end

local function refresh()
	local c = card
	if not c or not toggle then
		return
	end
	local show = canShow()
	if open and not UIData.onOwnPlanet() then
		setOpen(false) -- left the planet (warp, flight, visit)
	end
	c.Visible = show and open
	toggle.Instance.Visible = show and not open
	applyCompact(UIRoot.mode() == "short")
	if not c.Visible then
		layout()
		return
	end
	local v = currentView()
	lastView = v
	local parts = { v.status, tostring(v.total) }
	for _, r in v.rows do
		table.insert(parts, r.typeId .. r.leftText .. tostring(r.enabled) .. tostring(r.reason) .. costRich(r.cost))
	end
	local key = table.concat(parts, "|")
	if key ~= lastKey then
		lastKey = key
		if countLabel then
			countLabel.Text = string.format("%d/%d", v.total, v.maxTotal)
		end
		if statusLabel then
			statusLabel.Text = v.status
		end
		for _, r in v.rows do
			local ui = rowsUi[r.typeId]
			if ui then
				ui.left.Text = r.leftText
				ui.left.TextColor3 = if r.left > 0 then Col.TextDim else Col.Warn
				ui.stats.Text = if compact then r.statsShort else r.statsText
				ui.cost.Text = costRich(r.cost)
				ui.button:setEnabled(r.enabled, BuildMenuModel.tooltip(r))
				ui.button:setBusy(pending == r.typeId)
			end
		end
	end
	layout()
end

local function build(typeId: string)
	if pending or not lastView then
		return
	end
	local row: any = nil
	for _, r in lastView.rows do
		if r.typeId == typeId then
			row = r
		end
	end
	if not row or not row.enabled then
		return
	end
	pending = typeId
	lastKey = ""
	refresh()
	task.spawn(function()
		local okCall, ok, code, data = pcall(ProfileClient.request, BuildMenuModel.REMOTE, { action = "build", typeId = typeId })
		pending = nil
		if okCall and ok then
			UIRoot.sfx("Discovery_Reveal", 0.45)
			UIRoot.toast(BuildMenuModel.successText(typeId), "success", "formation")
		else
			UIRoot.toast(BuildMenuModel.message(if okCall then tostring(code) else "ERROR", data), "warn", "warning")
		end
		lastKey = ""
		refresh()
	end)
end

----------------------------------------------------------------------------------------------------
-- build

local function makeRow(parent: Instance, def: any, order: number)
	local row = C.make("Frame", { Name = "Row_" .. def.id, BackgroundColor3 = Col.PanelLo, BackgroundTransparency = 0.35, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = order, Parent = parent }, {
		C.corner(Theme.Radius.s),
		C.pad(Sp.s, Sp.s, Sp.s, Sp.s),
	})
	local pad = row:FindFirstChildOfClass("UIPadding") :: UIPadding
	local ic = C.icon("formation", 22, def.color, row, 0)
	ic.AnchorPoint = Vector2.new(0, 0.5)
	ic.Position = UDim2.new(0, 0, 0.5, 0)
	local texts = C.make("Frame", { Name = "Texts", BackgroundTransparency = 1, Position = UDim2.fromOffset(32, 0), Size = UDim2.new(1, -32 - 84, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Parent = row }, {
		C.list(Enum.FillDirection.Vertical, 1),
	})
	local head = C.make("Frame", { Name = "Head", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 1, Parent = texts })
	C.text({ name = "Name", text = def.displayName, size = S.Small, font = F.Bold, color = Col.Text, parent = head, dims = UDim2.new(1, -72, 1, 0) })
	local left = C.text({ name = "Left", text = "", size = S.Micro, font = F.Bold, color = Col.TextDim, align = Enum.TextXAlignment.Right, parent = head, dims = UDim2.new(0, 72, 1, 0) })
	left.AnchorPoint = Vector2.new(1, 0)
	left.Position = UDim2.fromScale(1, 0)
	local stats = C.text({ name = "Stats", text = "", size = S.Micro, color = Col.Cyan, parent = texts, order = 2, autoY = true })
	local cost = C.text({ name = "Cost", text = "", size = S.Micro, color = Col.TextDim, rich = true, autoY = true, parent = texts, order = 3 })
	local b = C.button({
		name = "Build",
		text = "Build",
		style = "primary",
		dims = UDim2.fromOffset(76, 30),
		parent = row,
		tooltip = function()
			for _, r in (lastView and lastView.rows) or {} do
				if r.typeId == def.id then
					return BuildMenuModel.tooltip(r)
				end
			end
			return def.description
		end,
		onClick = function()
			build(def.id)
		end,
	})
	b.Instance.AnchorPoint = Vector2.new(1, 0.5)
	b.Instance.Position = UDim2.new(1, 0, 0.5, 0)
	rowsUi[def.id] = { left = left, stats = stats, cost = cost, button = b, pad = pad }
end

function BuildMenuPanel.isOpen(): boolean
	return open
end
function BuildMenuPanel.setOpen(on: boolean)
	if on and not UIData.onOwnPlanet() then
		return
	end
	setOpen(on)
	refresh()
end
function BuildMenuPanel.view(): any
	return currentView()
end

function BuildMenuPanel.init(_deps: any?)
	if card then
		return
	end
	local hud = UIRoot.layer("Hud")
	toggle = C.button({
		name = "BuildToggle",
		text = "Build",
		icon = "formation",
		style = "primary",
		dims = UDim2.fromOffset(TOGGLE_W, TOGGLE_H),
		parent = hud,
		tooltip = function()
			return "Build structures on your planet" .. UIRoot.keyHint("N")
		end,
		onClick = function()
			BuildMenuPanel.setOpen(true)
		end,
	})
	toggle.Instance.Visible = false

	local c = C.glass({ name = "BuildMenu", variant = "panel", brackets = true, anchor = Vector2.new(0, 1), pos = UDim2.fromOffset(0, 0), dims = UDim2.fromOffset(CARD_W, 0), parent = hud })
	c.AutomaticSize = Enum.AutomaticSize.Y
	c.Visible = false
	local inner = C.make("Frame", { Name = "Inner", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Parent = c }, {
		C.pad(Sp.m, Sp.m, Sp.m, Sp.m),
		C.list(Enum.FillDirection.Vertical, Sp.s),
	})
	innerPad = inner:FindFirstChildOfClass("UIPadding")
	innerList = inner:FindFirstChildOfClass("UIListLayout")
	local head = C.make("Frame", { Name = "Header", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 28), LayoutOrder = 1, Parent = inner })
	local hic = C.icon("formation", 18, Col.Cyan, head, 0)
	hic.AnchorPoint = Vector2.new(0, 0.5)
	hic.Position = UDim2.new(0, 0, 0.5, 0)
	local title = C.text({ name = "Title", text = "BUILD STRUCTURES", size = S.Heading, font = F.Display, color = Col.Text, parent = head, dims = UDim2.new(1, -120, 1, 0) })
	title.Position = UDim2.fromOffset(26, 0)
	titleLabel = title
	local cnt = C.text({ name = "Count", text = "", size = S.Micro, font = F.Bold, color = Col.TextDim, align = Enum.TextXAlignment.Right, parent = head, dims = UDim2.new(0, 48, 1, 0) })
	cnt.AnchorPoint = Vector2.new(1, 0)
	cnt.Position = UDim2.new(1, -36, 0, 0)
	countLabel = cnt
	local close = C.button({
		name = "Close",
		icon = "close",
		iconOnly = true,
		style = "ghost",
		dims = UDim2.fromOffset(28, 28),
		parent = head,
		tooltip = function()
			return "Close" .. UIRoot.keyHint("N")
		end,
		onClick = function()
			BuildMenuPanel.setOpen(false)
		end,
	})
	close.Instance.AnchorPoint = Vector2.new(1, 0.5)
	close.Instance.Position = UDim2.new(1, 0, 0.5, 0)
	statusLabel = C.text({ name = "Status", text = "", size = S.Micro, color = Col.TextDim, autoY = true, parent = inner, order = 2 })
	for i, id in StructureConfig.ORDER do
		local def = StructureConfig.get(id)
		if def then
			makeRow(inner, def, 10 + i)
		end
	end
	card = c

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or input.KeyCode ~= HOTKEY or UserInputService:GetFocusedTextBox() then
			return
		end
		if open then
			BuildMenuPanel.setOpen(false)
		elseif canShow() then
			BuildMenuPanel.setOpen(true)
		end
	end)
	UIData.Changed:Connect(refresh)
	UIRoot.HudVisibilityChanged:Connect(refresh)
	UIRoot.PanelChanged:Connect(refresh)
	UIRoot.Resized:Connect(function()
		lastKey = ""
		refresh()
	end)
	CollectionService:GetInstanceAddedSignal(TAG):Connect(function()
		task.defer(refresh) -- attributes are set before the model is parented, but let them replicate
	end)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(function()
		task.defer(refresh)
	end)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 0.25 then
			acc = 0
			refresh()
		end
	end)
	refresh()
end

return BuildMenuPanel
