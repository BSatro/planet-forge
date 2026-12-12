--!strict
-- SettlementPanel — owner: Gameplay (Settlement Progression, 2026-12-09). HUD colony card (replaced the Build menu,
-- BuildMenuPanel). Lives in Panels but is NOT a registered modal panel: UIController calls init() like the other HUD
-- widgets, so the planet and its colony stay visible.
--   * A "COLONY" button (hotkey N) shows only while the player stands on their OWN planet (UIData.onOwnPlanet) with
--     the HUD visible and no modal panel open. It opens the card; leaving the planet closes it.
--   * Card: the stage and population ("VILLAGE", "pop. 60"), the colony's HP and protection status (the shield chip's
--     wording, ProtectionPanel.describe), what it produces per second, and the next stage: progress bar, DNA
--     requirements and cost (missing ones in red), and "Advance to <stage>" (disabled with a reason tooltip).
--   * God-Creator view (2026-12-12): the stage follows the POPULATION, so the card shows the live population, its
--     growth and what the DNA allows (PF_ColonyPopulation / Capacity / Growth attributes) instead of the Advance
--     button; the next stage shows "at N people" and the DNA it needs. (The advance path below is kept for
--     PopulationConfig.AUTOMATIC = false.)
--   * Advance -> Settlement_Request { action = "advance" }; OK -> Transformation sound + toast; refusal -> toast
--     (SettlementView.message). The server decides (SettlementService); SettlementView mirrors SettlementRules.
--   * Data: the stage / HP from player attributes (PF_ColonyStage, PF_ColonyHp, PF_ColonyMaxHp), DNA / Credits /
--     materials from the profile snapshot, protection from PF_ProtectedUntil / PF_NewbieUntil. Refreshes on changes
--     and every 0.25 s.
--   * Placement: bottom-centre when there is room. It never covers the HUD's controls (TravelButtons, dock / Systems
--     fan, flight boost bar, convergence card, visit bar, touch controls); informational HUD (ForgeBot's tip, event
--     chips, ProtectionChip, the planet column) and, on phones, the thumbstick zone are covered only when nothing else
--     fits, and then as little as possible (narrow phones: beside the travel buttons, over part of the planet column).
--     Compact on phones ("short" canvas).
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local UI = script.Parent.Parent
local UIRoot = require(UI.UIRoot)
local UIData = require(UI.UIData)
local Theme = require(UI.Kit.Theme)
local C = require(UI.Kit.Components)
local Icons = require(UI.Kit.Icons)
local ProtectionPanel = require(script.Parent.ProtectionPanel)
local Shared = ReplicatedStorage:WaitForChild("PF_Shared")
local Config = require(Shared.Config.SettlementStageConfig)
local View = require(Shared.Settlement.SettlementView)
local ProfileClient = require(Shared.Client.ProfileClient)

local Col, Sp, S, F = Theme.Color, Theme.Space, Theme.Size, Theme.Font
local SettlementPanel = {}

local CARD_W = 376
local MIN_CARD_W = 296
local MIN_COMPACT_W = 260 -- phones: readable, narrow enough to fit between the planet column and the travel buttons
local TOGGLE_W, TOGGLE_H = 120, 36
local HOTKEY = Enum.KeyCode.N

local player = Players.LocalPlayer
local toggle: any = nil
local card: Frame? = nil
local ui: any = {}
local open = false
local pending = false
local lastKey = ""
local lastView: any = nil
local compact = false
local compactSet = false

local function hex(c: Color3): string
	return string.format("#%02x%02x%02x", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
end

local function paint(text: string, ok: boolean): string
	return string.format('<font color="%s">%s</font>', hex(if ok then Col.Success else Col.Danger), text)
end

local function attr(name: string, default: any): any
	local v = player:GetAttribute(name)
	return if v == nil then default else v
end

local function currentView(): any
	local snap = UIData.snapshot()
	return View.describe({
		loaded = snap ~= nil and UIData.slot() ~= nil and player:GetAttribute(Config.ATTR.STAGE) ~= nil,
		onOwnPlanet = UIData.onOwnPlanet(),
		stage = attr(Config.ATTR.STAGE, Config.FIRST),
		hp = attr(Config.ATTR.HP, Config.MAX_HP),
		maxHp = attr(Config.ATTR.MAX_HP, Config.MAX_HP),
		dna = snap and snap.planet and snap.planet.dna or {},
		credits = snap and snap.currencies and snap.currencies.Credits or 0,
		materials = snap and snap.materials or {},
		pending = pending,
		-- God-Creator view (2026-12-12): the population drives the stage (SettlementService attributes)
		population = player:GetAttribute("PF_ColonyPopulation"),
		capacity = player:GetAttribute("PF_ColonyCapacity"),
		growth = player:GetAttribute("PF_ColonyGrowth"),
	})
end

local function protectionState(): any
	local now = Workspace:GetServerTimeNow()
	return ProtectionPanel.describe(tonumber(player:GetAttribute("PF_ProtectedUntil")) or 0, tonumber(player:GetAttribute("PF_NewbieUntil")) or 0, now)
end

----------------------------------------------------------------------------------------------------
-- placement: never over the HUD's controls (hard), over informational HUD only when nothing else fits (soft)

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

-- hard: the controls (travel buttons, dock / Systems fan, boost bar, convergence card, visit bar, touch controls) are
-- never covered. soft: informational HUD (ForgeBot's tip, event chips, protection chip, planet column) and, on phones,
-- the thumbstick zone are covered only when nothing else fits, and then as little as possible.
local function obstacles(short: boolean): ({ any }, { any })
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
	for _, n in { "EventChips", "ProtectionChip", "PlanetCard", "Resources", "Objective" } do
		local r = rectOf(hud:FindFirstChild(n))
		if r then
			table.insert(soft, r)
		end
	end
	local fb = rectOf(UIRoot.layer("Toast"):FindFirstChild("ForgeBot"))
	if fb then
		table.insert(soft, fb)
	end
	if short and tc then
		local size = UIRoot.size()
		table.insert(soft, { x0 = 0, y0 = size.Y * 0.5, x1 = size.X * 0.4, y1 = size.Y }) -- the thumbstick's zone
	end
	return hard, soft
end

local function overlapArea(x0: number, y0: number, x1: number, y1: number, list: { any }): number
	local a = 0
	for _, o in list do
		local w = math.min(x1, o.x1) - math.max(x0, o.x0)
		local h = math.min(y1, o.y1) - math.max(y0, o.y0)
		if w > 0 and h > 0 then
			a += w * h
		end
	end
	return a
end

local function rise(x0: number, width: number, h: number, list: { any }, bottom: number): number
	for _ = 1, 12 do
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

-- Bottom-centre when there is room. Otherwise the candidate column (centred, beside the planet column, beside the
-- travel buttons / dock, either screen edge) and height (stacked above every obstacle, or above the hard ones only)
-- that covers no control and the least soft HUD, preferring the centre and the bottom.
local function slotFor(w: number, h: number): (number, number, number)
	local size = UIRoot.size()
	local hud = UIRoot.layer("Hud")
	local short = UIRoot.mode() == "short"
	local left, right = Sp.l, size.X - Sp.l
	if short then
		for _, n in { "PlanetCard", "Resources", "Objective" } do
			local r = rectOf(hud:FindFirstChild(n))
			if r then
				left = math.max(left, r.x1 + Sp.s)
			end
		end
		local tb = rectOf(hud:FindFirstChild("TravelButtons"))
		if tb and tb.x0 > left then
			right = math.min(right, tb.x0 - Sp.s)
		end
	else
		local dock = rectOf(hud:FindFirstChild("Dock"))
		if dock and dock.x0 > size.X / 2 then
			right = math.min(right, dock.x0 - Sp.s)
		end
	end
	local minW = math.min(w, if short then MIN_COMPACT_W else MIN_CARD_W)
	local width = math.min(math.max(math.min(w, right - left), minW), size.X - 2 * Sp.l)
	local preferred = math.clamp(size.X / 2 - width / 2, left, math.max(left, right - width))
	local hard, soft = obstacles(short)
	local all = table.clone(hard)
	for _, o in soft do
		table.insert(all, o)
	end
	local floor = size.Y - Sp.m
	local maxX = math.max(Sp.l, size.X - Sp.l - width)
	local bestX, bestBottom, bestScore = nil, nil, math.huge
	for _, x in { preferred, left, right - width, Sp.l, maxX } do
		local x0 = math.clamp(x, Sp.l, maxX)
		for _, list in { all, hard } do
			local bottom = rise(x0, width, h, list, floor)
			local y0 = bottom - h
			if y0 >= Sp.s and overlapArea(x0, y0, x0 + width, bottom, hard) == 0 then
				local score = overlapArea(x0, y0, x0 + width, bottom, soft) + math.abs(x0 - preferred) + (floor - bottom)
				if score < bestScore then
					bestX, bestBottom, bestScore = x0, bottom, score
				end
			end
		end
	end
	if bestX and bestBottom then
		return bestX, bestBottom, width
	end
	return preferred, math.min(floor, Sp.s + h), width -- nothing fits clear of the controls: as high as needed
end

-- phones: tighter card (applied when the canvas mode changes)
local function applyCompact(on: boolean)
	if compactSet and compact == on then
		return
	end
	compactSet = true
	compact = on
	lastKey = ""
	local p = if on then Sp.s else Sp.m
	if ui.pad then
		ui.pad.PaddingTop = UDim.new(0, p)
		ui.pad.PaddingBottom = UDim.new(0, p)
		ui.pad.PaddingLeft = UDim.new(0, p)
		ui.pad.PaddingRight = UDim.new(0, p)
	end
	if ui.list then
		ui.list.Padding = UDim.new(0, if on then Sp.xs else Sp.s)
	end
	if ui.title then
		ui.title.TextSize = if on then S.Small else S.Heading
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

local function render(v: any, prot: any)
	ui.title.Text = v.title
	ui.pop.Text = v.popText
	ui.desc.Text = v.description
	ui.desc.Visible = not compact and v.description ~= ""
	ui.hpFill.Size = UDim2.fromScale(math.clamp(v.hpFrac, 0, 1), 1)
	ui.hpFill.BackgroundColor3 = if v.hpFrac > 0.5 then Col.Success elseif v.hpFrac > 0.25 then Col.Warn else Col.Danger
	ui.hpValue.Text = v.hpText
	ui.prot.Text = prot.title
	ui.prot.TextColor3 = prot.color
	Icons.recolor(ui.protIcon, prot.color)
	ui.prod.Text = "Produces  " .. (if compact then v.productionShort else v.productionText)
	local n = v.next
	ui.divider.Visible = n ~= nil
	ui.nextHead.Visible = n ~= nil
	ui.progress.Visible = n ~= nil
	ui.nextProd.Visible = n ~= nil and not compact
	ui.reqs.Visible = n ~= nil and #n.requirements > 0
	ui.cost.Visible = n ~= nil or v.automatic == true
	ui.advance.Instance.Visible = n ~= nil and not v.automatic
	ui.maxed.Visible = n == nil
	if n then
		ui.nextTitle.Text = string.format("%s  ·  %s", n.title, n.popText)
		ui.nextPct.Text = n.progressText
		ui.progressFill.Size = UDim2.fromScale(math.clamp(n.progress, 0, 1), 1)
		ui.nextProd.Text = "Will produce  " .. n.productionText
		local reqs = {}
		for _, r in n.requirements do
			table.insert(reqs, paint(string.format("%s %d/%d", r.label, math.floor(r.have), r.need), r.ok))
		end
		ui.reqs.Text = (if v.automatic then "Needs DNA  " else "Planet DNA  ") .. table.concat(reqs, "  ·  ")
		if v.automatic then
			ui.cost.Text = paint(v.growthText, not (n.capped == true))
		elseif n.free then
			ui.cost.Text = "Costs  nothing"
		else
			local parts = {}
			for _, p in n.cost do
				table.insert(parts, paint(string.format("%s %s", View.formatInt(p.need), if compact then p.short else p.label), p.ok))
			end
			ui.cost.Text = "Costs  " .. table.concat(parts, "  ·  ")
		end
		ui.advance:setText(v.buttonText)
		ui.advance:setEnabled(v.canAdvance, v.tooltip)
		ui.advance:setBusy(pending)
	else
		ui.maxed.Text = string.format("%s is the highest stage.", v.name)
		if v.automatic then
			ui.cost.Text = paint(v.growthText, true)
		end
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
	local prot = protectionState()
	local n = v.next
	local key = table.concat({
		v.stageId,
		v.hpText,
		prot.title,
		tostring(v.canAdvance),
		tostring(v.reason),
		tostring(pending),
		if n then n.progressText else "-",
		if n then tostring(#n.requirements) else "-",
		tostring(compact),
		v.popText,
		tostring(v.growthText),
	}, "|")
	if n then
		for _, r in n.requirements do
			key ..= "|" .. r.id .. r.have
		end
		for _, p in n.cost do
			key ..= "|" .. p.id .. tostring(p.ok)
		end
	end
	if key ~= lastKey then
		lastKey = key
		render(v, prot)
	end
	layout()
end

local function advance()
	if pending or not lastView or not lastView.canAdvance then
		return
	end
	local target = lastView.next and lastView.next.id
	pending = true
	lastKey = ""
	refresh()
	task.spawn(function()
		local okCall, ok, code, data = pcall(ProfileClient.request, Config.REMOTE, { action = "advance" })
		pending = false
		if okCall and ok then
			UIRoot.sfx("Transformation", 0.5)
			UIRoot.toast(View.successText((type(data) == "table" and data.to) or target or ""), "success", "planet")
		else
			UIRoot.toast(View.message(if okCall then tostring(code) else "ERROR", data), "warn", "warning")
		end
		lastKey = ""
		refresh()
	end)
end

----------------------------------------------------------------------------------------------------
-- build

local function row(parent: Instance, name: string, order: number, height: number): Frame
	return C.make("Frame", { Name = name, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, height), LayoutOrder = order, Parent = parent }) :: Frame
end

local function bar(parent: Instance, name: string, pos: UDim2, size: UDim2, color: Color3): (Frame, Frame)
	local track = C.make("Frame", { Name = name, BackgroundColor3 = Col.PanelLo, BackgroundTransparency = 0.1, BorderSizePixel = 0, Position = pos, Size = size, Parent = parent }, {
		C.corner(3),
	}) :: Frame
	local fill = C.make("Frame", { Name = "Fill", BackgroundColor3 = color, BorderSizePixel = 0, Size = UDim2.fromScale(1, 1), Parent = track }, {
		C.corner(3),
	}) :: Frame
	return track, fill
end

function SettlementPanel.isOpen(): boolean
	return open
end
function SettlementPanel.setOpen(on: boolean)
	if on and not UIData.onOwnPlanet() then
		return
	end
	setOpen(on)
	refresh()
end
function SettlementPanel.view(): any
	return currentView()
end

function SettlementPanel.init(_deps: any?)
	if card then
		return
	end
	local hud = UIRoot.layer("Hud")
	toggle = C.button({
		name = "ColonyToggle",
		text = "Colony",
		icon = "planet",
		style = "primary",
		dims = UDim2.fromOffset(TOGGLE_W, TOGGLE_H),
		parent = hud,
		tooltip = function()
			local v = lastView or currentView()
			return string.format("Your colony: %s (%s)%s", v.name, v.popText, UIRoot.keyHint("N"))
		end,
		onClick = function()
			SettlementPanel.setOpen(true)
		end,
	})
	toggle.Instance.Visible = false

	local c = C.glass({ name = "ColonyCard", variant = "panel", brackets = true, anchor = Vector2.new(0, 1), pos = UDim2.fromOffset(0, 0), dims = UDim2.fromOffset(CARD_W, 0), parent = hud })
	c.AutomaticSize = Enum.AutomaticSize.Y
	c.Visible = false
	local inner = C.make("Frame", { Name = "Inner", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Parent = c }, {
		C.pad(Sp.m, Sp.m, Sp.m, Sp.m),
		C.list(Enum.FillDirection.Vertical, Sp.s),
	})
	ui.pad = inner:FindFirstChildOfClass("UIPadding")
	ui.list = inner:FindFirstChildOfClass("UIListLayout")

	-- header: icon, stage, population, close
	local head = row(inner, "Header", 1, 28)
	local hic = C.icon("planet", 18, Col.Cyan, head, 0)
	hic.AnchorPoint = Vector2.new(0, 0.5)
	hic.Position = UDim2.new(0, 0, 0.5, 0)
	ui.title = C.text({ name = "Title", text = "", size = S.Heading, font = F.Display, color = Col.Text, parent = head, dims = UDim2.new(1, -130, 1, 0) })
	ui.title.Position = UDim2.fromOffset(26, 0)
	ui.pop = C.text({ name = "Pop", text = "", size = S.Micro, font = F.Bold, color = Col.TextDim, align = Enum.TextXAlignment.Right, parent = head, dims = UDim2.new(0, 84, 1, 0) })
	ui.pop.AnchorPoint = Vector2.new(1, 0)
	ui.pop.Position = UDim2.new(1, -36, 0, 0)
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
			SettlementPanel.setOpen(false)
		end,
	})
	close.Instance.AnchorPoint = Vector2.new(1, 0.5)
	close.Instance.Position = UDim2.new(1, 0, 0.5, 0)

	ui.desc = C.text({ name = "Description", text = "", size = S.Micro, color = Col.TextDim, autoY = true, parent = inner, order = 2 })

	-- HP + protection
	local hpRow = row(inner, "Hp", 3, 16)
	C.text({ name = "Label", text = "COLONY HP", size = S.Micro, font = F.Bold, color = Col.TextMute, parent = hpRow, dims = UDim2.new(0, 78, 1, 0) })
	local _, hpFill = bar(hpRow, "HpBar", UDim2.new(0, 80, 0.5, -3), UDim2.new(1, -80 - 64, 0, 6), Col.Success)
	ui.hpFill = hpFill
	ui.hpValue = C.text({ name = "Value", text = "", size = S.Micro, font = F.Bold, color = Col.Text, align = Enum.TextXAlignment.Right, parent = hpRow, dims = UDim2.new(0, 58, 1, 0) })
	ui.hpValue.AnchorPoint = Vector2.new(1, 0)
	ui.hpValue.Position = UDim2.fromScale(1, 0)
	local protRow = row(inner, "Protection", 4, 16)
	ui.protIcon = C.icon("shield", 13, Col.Success, protRow, 0)
	ui.protIcon.AnchorPoint = Vector2.new(0, 0.5)
	ui.protIcon.Position = UDim2.new(0, 0, 0.5, 0)
	ui.prot = C.text({ name = "Status", text = "", size = S.Micro, font = F.Bold, color = Col.Success, parent = protRow, dims = UDim2.new(1, -18, 1, 0) })
	ui.prot.Position = UDim2.fromOffset(18, 0)
	ui.prod = C.text({ name = "Production", text = "", size = S.Micro, color = Col.Cyan, autoY = true, parent = inner, order = 5 })

	-- next stage
	ui.divider = C.make("Frame", { Name = "Divider", BackgroundColor3 = Col.TextMute, BackgroundTransparency = 0.6, BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 1), LayoutOrder = 6, Parent = inner })
	ui.nextHead = row(inner, "NextHead", 7, 18)
	ui.nextTitle = C.text({ name = "Title", text = "", size = S.Small, font = F.Bold, color = Col.Text, parent = ui.nextHead, dims = UDim2.new(1, -48, 1, 0) })
	ui.nextPct = C.text({ name = "Pct", text = "", size = S.Micro, font = F.Bold, color = Col.Cyan, align = Enum.TextXAlignment.Right, parent = ui.nextHead, dims = UDim2.new(0, 46, 1, 0) })
	ui.nextPct.AnchorPoint = Vector2.new(1, 0)
	ui.nextPct.Position = UDim2.fromScale(1, 0)
	ui.progress = row(inner, "Progress", 8, 6)
	local _, pFill = bar(ui.progress, "Bar", UDim2.fromScale(0, 0), UDim2.fromScale(1, 1), Col.Cyan)
	ui.progressFill = pFill
	ui.nextProd = C.text({ name = "NextProduction", text = "", size = S.Micro, color = Col.TextDim, autoY = true, parent = inner, order = 9 })
	ui.reqs = C.text({ name = "Requirements", text = "", size = S.Micro, color = Col.TextDim, rich = true, autoY = true, parent = inner, order = 10 })
	ui.cost = C.text({ name = "Cost", text = "", size = S.Micro, color = Col.TextDim, rich = true, autoY = true, parent = inner, order = 11 })
	ui.advance = C.button({
		name = "Advance",
		text = "Advance",
		icon = "star",
		style = "primary",
		dims = UDim2.new(1, 0, 0, 34),
		parent = inner,
		order = 12,
		tooltip = function()
			return (lastView and lastView.tooltip) or ""
		end,
		onClick = advance,
	})
	ui.maxed = C.text({ name = "Maxed", text = "", size = S.Micro, color = Col.Gold, autoY = true, parent = inner, order = 13 })
	card = c

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or input.KeyCode ~= HOTKEY or UserInputService:GetFocusedTextBox() then
			return
		end
		if open then
			SettlementPanel.setOpen(false)
		elseif canShow() then
			SettlementPanel.setOpen(true)
		end
	end)
	UIData.Changed:Connect(refresh)
	UIRoot.HudVisibilityChanged:Connect(refresh)
	UIRoot.PanelChanged:Connect(refresh)
	UIRoot.Resized:Connect(function()
		lastKey = ""
		refresh()
	end)
	-- automatic stage changes (population, God-Creator view): a toast + sound, whether or not the card is open
	local lastStage = player:GetAttribute(Config.ATTR.STAGE)
	player:GetAttributeChangedSignal(Config.ATTR.STAGE):Connect(function()
		local now = player:GetAttribute(Config.ATTR.STAGE)
		local a0, a1 = Config.getStageIndex(tostring(lastStage)), Config.getStageIndex(tostring(now))
		lastStage = now
		if a0 and a1 and a1 ~= a0 and not pending then
			local def = Config.get(now)
			local name = if def then def.displayName else tostring(now)
			local pop = View.formatInt(tonumber(player:GetAttribute("PF_ColonyPopulation")) or 0)
			if a1 > a0 then
				UIRoot.sfx("Transformation", 0.5)
				UIRoot.toast(string.format("Your colony grew into a %s! (pop. %s)", name, pop), "success", "planet")
			else
				UIRoot.toast(string.format("Your colony shrank to a %s (pop. %s)", name, pop), "warn", "warning")
			end
		end
	end)
	for _, a in { Config.ATTR.STAGE, Config.ATTR.HP, Config.ATTR.MAX_HP, "PF_ColonyPopulation", "PF_ColonyCapacity", "PF_ColonyGrowth" } do
		player:GetAttributeChangedSignal(a):Connect(refresh)
	end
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

return SettlementPanel
