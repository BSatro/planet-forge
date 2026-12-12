--!strict
-- Hud — owner: Developer A. Always-on game HUD: planet identity + evolution stage, resources, current objective
-- and the hexagon dock (DNA Lab, Harvester, Inventory, Codex, Expedition when available, Settings).
-- Reads only UIData (Developer B's ProfileClient/EvolutionClient); hides while harvesting or in cinematics.
local Players = game:GetService("Players")
local Kit = script.Parent.Kit
local Theme = require(Kit.Theme)
local C = require(Kit.Components)
local Motion = require(Kit.Motion)
local UIRoot = require(script.Parent.UIRoot)
local UIData = require(script.Parent.UIData)
local Instruments = require(Kit.Instruments)
local GuiService = game:GetService("GuiService")

local Col, Sp, S, F = Theme.Color, Theme.Space, Theme.Size, Theme.Font
local Hud = {}
-- HYPERNOVA 4.0 command centre: compact left column (widget 248 x 72, resource row 248 x 24, objective title)
local COL_W = 248
local WIDGET_H = 72
local RES_H = 24
local STAGES = 5
-- dock: five primary systems + a Systems hex that fans out the rest (hotkeys still open every panel)
local MAIN_DOCK = { dna = true, codex = true, quests = true, inventory = true, store = true }
local panelOpen = false
local matterShownUntil = 0
local lastMatter: { [string]: number }? = nil

local refs: any = {}
local dockButtons: { [string]: any } = {}
local dockOrder: { string } = {}
local lastCredits = -1
local objective: any = nil

local STAGE_COLORS = { [0] = Col.TextMute, Col.Cyan, Col.Success, Col.Magenta, Col.Gold }

local function planetCard(parent: Instance)
	-- HYPERNOVA 4.0: planet identity widget (248 x 72): a 64 px orbital ring (progress to the next stage, one notch
	-- per stage) around the planet portrait; name, stage, branch (only once specialized) and the next goal
	local card = C.glass({ name = "PlanetCard", variant = "panel", dims = UDim2.fromOffset(COL_W, WIDGET_H), pos = UDim2.fromOffset(Sp.l, Sp.l), parent = parent, brackets = true })
	card.BackgroundTransparency = 0.18
	local emblem = C.make("TextButton", { Name = "Emblem", Text = "", AutoButtonColor = false, BackgroundTransparency = 1, Size = UDim2.fromOffset(64, 64), Position = UDim2.fromOffset(4, 4), SelectionImageObject = C.selectionImage, Parent = card })
	emblem.Activated:Connect(function()
		UIRoot.open("dna")
	end)
	refs.emblem = emblem
	C.make("ImageLabel", { Name = "Glow", BackgroundTransparency = 1, Image = Theme.Art.hn.glow, ImageColor3 = Col.Cyan, ImageTransparency = 0.7, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(70, 70), Parent = emblem })
	refs.ring = Instruments.orbitRing({ parent = emblem, size = 64, segments = 36, z = 4 })
	local art = C.make("ImageLabel", { Name = "PlanetArt", BackgroundTransparency = 1, Image = Theme.Art.planet.None, ScaleType = Enum.ScaleType.Fit, Size = UDim2.fromOffset(46, 46), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), ZIndex = 5, Parent = emblem })
	refs.planetArt = art
	local stageNum = C.text({ name = "StageNum", text = "0", size = 11, font = F.Bold, color = Col.Navy, align = Enum.TextXAlignment.Center, dims = UDim2.fromOffset(16, 16), parent = emblem })
	stageNum.AnchorPoint = Vector2.new(0.5, 0.5)
	stageNum.Position = UDim2.fromOffset(54, 54)
	stageNum.BackgroundTransparency = 0
	stageNum.BackgroundColor3 = Col.Cyan
	stageNum.ZIndex = 10
	C.corner(8).Parent = stageNum
	refs.stageNum = stageNum
	local info = C.make("Frame", { Name = "Info", BackgroundTransparency = 1, Position = UDim2.fromOffset(76, 9), Size = UDim2.new(1, -84, 1, -14), Parent = card }, { C.list(Enum.FillDirection.Vertical, 2) })
	refs.planetName = C.text({ name = "Name", text = "PLANET", size = 14, font = F.Display, parent = info, order = 1, dims = UDim2.new(1, 0, 0, 19) })
	local row = C.make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 2, Parent = info }, { C.list(Enum.FillDirection.Horizontal, 6, nil, Enum.VerticalAlignment.Center) })
	refs.stageName = C.text({ name = "Stage", text = "", size = S.Small, font = F.Bold, color = Col.Cyan, parent = row, order = 1, dims = UDim2.new(0, 0, 1, 0) })
	refs.stageName.AutomaticSize = Enum.AutomaticSize.X
	refs.branchChip = C.chip("Unspecialized", Col.TextMute, row, 2)
	-- the flat bar is gone (the orbital ring carries progress); kept as an inert stub for older callers
	refs.stageBar = { set = function() end }
	refs.nextLabel = C.text({ name = "Next", text = "", size = S.Micro, font = F.Semi, color = Col.TextMute, parent = info, order = 4, dims = UDim2.new(1, 0, 0, 14) })
	C.tooltip(card, function()
		local st = UIData.Evolution.stage()
		if not st then
			return nil
		end
		local lines = { st.name .. " — " .. (st.description or "") }
		if st.next then
			table.insert(lines, "Next: " .. st.next.name .. " — " .. (st.next.goal or ""))
			for _, t in st.next.unmetTexts or {} do
				table.insert(lines, "• " .. t)
			end
		end
		return table.concat(lines, "\n")
	end)
	refs.card = card
end

-- HYPERNOVA 4.0: one borderless resource row (icon + value, hairline progress under LV and energy)
local function resourceItem(parent: Instance, icon: string, color: Color3, order: number, width: number, tooltip: string)
	local item = C.make("Frame", { Name = "Res_" .. icon, BackgroundTransparency = 1, Size = UDim2.fromOffset(width, RES_H), LayoutOrder = order, Parent = parent })
	local ic = C.icon(icon, 14, color, item)
	ic.Position = UDim2.fromOffset(0, 4)
	local v = C.text({ name = "Value", text = "0", size = 15, font = F.Bold, parent = item, dims = UDim2.new(1, -20, 0, 20) })
	v.Position = UDim2.fromOffset(20, 0)
	C.tooltip(item, tooltip)
	return item, v
end

local function resources(parent: Instance)
	local holder = C.make("Frame", { Name = "Resources", BackgroundTransparency = 1, Position = UDim2.fromOffset(Sp.l + 4, Sp.l + WIDGET_H + 6), Size = UDim2.fromOffset(COL_W, RES_H), Parent = parent }, { C.list(Enum.FillDirection.Horizontal, 14, Enum.HorizontalAlignment.Left) })
	local levelItem, level = resourceItem(holder, "level", Col.Magenta, 1, 56, "Level — earn XP from captures, reactions and quests")
	refs.level = level
	refs.xpBar = C.bar({ color = Col.Magenta, height = 2, parent = levelItem })
	refs.xpBar.Instance.Position = UDim2.new(0, 20, 1, -2)
	refs.xpBar.Instance.Size = UDim2.new(1, -20, 0, 2)
	local _, credits = resourceItem(holder, "credits", Col.Gold, 2, 70, "Credits")
	refs.credits = credits
	local energyItem, energy = resourceItem(holder, "energy", Col.Cyan, 3, 90, "Cosmic Energy")
	refs.energy = energy
	refs.energyBar = C.bar({ color = Col.Cyan, height = 2, parent = energyItem })
	refs.energyBar.Instance.Position = UDim2.new(0, 20, 1, -2)
	refs.energyBar.Instance.Size = UDim2.new(1, -20, 0, 2)
	refs.resources = holder
	-- matter strip
	local strip = C.make("Frame", { Name = "Matter", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -Sp.l, 0, Sp.m + 48), Size = UDim2.fromOffset(420, 28), Parent = parent }, { C.list(Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Right) })
	refs.matterStrip = strip
	refs.matterPool = C.pool(function()
		local p = C.make("TextButton", { Name = "Matter", Text = "", AutoButtonColor = false, Selectable = false, BackgroundColor3 = Col.Panel, BackgroundTransparency = 0.15, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 28), Parent = strip }, { C.corner(14), C.stroke(Col.Cyan, 0.8), C.pad(0, 10, 0, 8), C.list(Enum.FillDirection.Horizontal, 6, nil, Enum.VerticalAlignment.Center) })
		local ic = C.icon("matter", 14, Col.Cyan, p, 1)
		local t = C.text({ name = "Amount", text = "0", size = S.Small, font = F.Bold, parent = p, order = 2, dims = UDim2.new(0, 0, 1, 0) })
		t.AutomaticSize = Enum.AutomaticSize.X
		p.Activated:Connect(function() UIRoot.open("inventory") end)
		local item = { Instance = p, icon = ic, amount = t, tip = "" }
		C.tooltip(p, function() return item.tip end)
		return item
	end)
end

-- Galactic UI 3.0: on phone landscape ("short") the objective collapses to header + title so it stays out of
-- the thumbstick zone; tapping the header expands it (detail, progress, action, discoveries).
local objShort, objExpanded = false, false
local objHeaderOnly = false -- Galactic UI 3.1: very short phones show only the header row while collapsed

local function objectiveCard(parent: Instance)
	-- First 10 Minutes 2.0: premium objective card — icon badge, step pips, glowing progress, completion stamp and
	-- up to three optional "next discoveries" (same Hud.setObjective API, extra optional fields).
	local card = C.glass({ name = "Objective", variant = "panel", dims = UDim2.fromOffset(340, 0), pos = UDim2.fromOffset(Sp.l, Sp.m + 96 + Sp.s), parent = parent })
	card.AutomaticSize = Enum.AutomaticSize.Y
	C.pad(Sp.m, Sp.l, Sp.m, Sp.l).Parent = card
	C.list(Enum.FillDirection.Vertical, 6).Parent = card
	local objStroke = card:FindFirstChildOfClass("UIStroke")
	if objStroke then
		objStroke.Color = Color3.new(1, 1, 1)
		objStroke.Transparency = 0.25
		objStroke.Thickness = 1.5
		C.gradient(Col.Cyan, Col.Magenta, 0).Parent = objStroke
		refs.objStroke = objStroke
	end
	-- header: badge · caption · pips
	local head = C.make("Frame", { Name = "Head", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 32), LayoutOrder = 1, Parent = card })
	local badge = C.make("Frame", { Name = "Badge", BackgroundColor3 = Col.VioletDeep, Size = UDim2.fromOffset(30, 30), Position = UDim2.fromOffset(0, 1), Parent = head }, { C.corner(15), C.stroke(Col.Cyan, 0.35, 1.5) })
	C.gradient(Color3.fromRGB(46, 62, 130), Col.VioletDeep, 90).Parent = badge
	refs.objBadge = badge
	refs.objIconName = ""
	local cap = C.caption("Objective", head, 0, Col.Cyan)
	cap.Position = UDim2.fromOffset(40, 8)
	cap.Size = UDim2.new(1, -120, 0, 14)
	refs.objCaption = cap
	local pips = C.make("Frame", { Name = "Pips", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -40, 0.5, 0), Size = UDim2.fromOffset(80, 10), Parent = head }, { C.list(Enum.FillDirection.Horizontal, 5, Enum.HorizontalAlignment.Right, Enum.VerticalAlignment.Center) })
	-- HYPERNOVA 4.0: the objective's action ("Show the way" etc.) is a 32 px icon button on the title row
	local go = C.button({ icon = "travel", iconOnly = true, style = "primary", dims = UDim2.fromOffset(32, 32), parent = head, tooltip = function()
		return objective and objective.actionText or nil
	end, onClick = function()
		if objective and objective.action then
			objective.action()
		end
	end })
	go.Instance.AnchorPoint = Vector2.new(1, 0.5)
	go.Instance.Position = UDim2.new(1, 0, 0.5, 0)
	go.Instance.ZIndex = 9
	go.Instance.Visible = false
	refs.objGo = go
	refs.objPips = pips
	refs.objStep = C.text({ name = "Step", text = "", size = S.Micro, font = F.Display, color = Col.TextMute, align = Enum.TextXAlignment.Right, parent = head, dims = UDim2.new(0, 60, 0, 14) })
	refs.objStep.AnchorPoint = Vector2.new(1, 0)
	refs.objStep.Position = UDim2.new(1, -40, 0, 8)
	refs.objStep.Visible = false
	local chev = C.make("Frame", { Name = "Chevron", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -126, 0.5, 0), Size = UDim2.fromOffset(14, 14), Visible = false, Parent = head })
	C.icon("chevron", 14, Col.Cyan, chev)
	refs.objChevron = chev
	local expand = C.make("TextButton", { Name = "Expand", Text = "", AutoButtonColor = false, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 8, Visible = false, Selectable = false, Parent = head })
	expand.Activated:Connect(function()
		objExpanded = not objExpanded
		Hud.applyObjectiveCompact()
	end)
	refs.objExpandBtn = expand
	refs.objTitle = C.text({ name = "Title", text = "", size = 16, font = F.Bold, autoY = true, parent = card, order = 2 })
	refs.objDetail = C.text({ name = "Detail", text = "", size = S.Small, color = Col.TextDim, autoY = true, parent = card, order = 3 })
	refs.objDetail.RichText = true
	local prog = C.make("Frame", { Name = "Progress", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 14), LayoutOrder = 4, Parent = card })
	refs.objBar = C.bar({ color = Col.Cyan, height = 6, parent = prog, dims = UDim2.new(1, -44, 0, 6) })
	refs.objBar.Instance.Position = UDim2.fromOffset(0, 4)
	local fill = refs.objBar.Instance:FindFirstChild("Fill")
	if fill then
		local g = fill:FindFirstChildOfClass("UIGradient")
		if g then
			g.Color = ColorSequence.new(Col.Cyan, Col.Magenta)
		end
	end
	refs.objPct = C.text({ name = "Pct", text = "", size = S.Micro, font = F.Display, color = Col.Cyan, align = Enum.TextXAlignment.Right, parent = prog, dims = UDim2.new(0, 40, 1, 0) })
	refs.objPct.AnchorPoint = Vector2.new(1, 0)
	refs.objPct.Position = UDim2.new(1, 0, 0, 0)
	refs.objProgress = prog
	refs.objAction = C.button({ text = "", style = "primary", dims = UDim2.new(0, 0, 0, 30), parent = card, order = 5, onClick = function()
		if objective and objective.action then
			objective.action()
		end
	end })
	refs.objAction.Instance.AutomaticSize = Enum.AutomaticSize.X
	-- next discoveries (optional, up to 3)
	local disc = C.make("Frame", { Name = "Discoveries", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 6, Visible = false, Parent = card }, { C.list(Enum.FillDirection.Vertical, 4) })
	C.divider(disc, 0)
	C.caption("Next discoveries", disc, 1, Col.Magenta)
	refs.objDisc = disc
	refs.objDiscRows = {}
	for i = 1, 3 do
		local row = C.make("TextButton", { Name = "Row" .. i, Text = "", AutoButtonColor = false, BackgroundColor3 = Col.PanelHi, BackgroundTransparency = 0.5, Size = UDim2.new(1, 0, 0, 34), LayoutOrder = 1 + i, Selectable = true, Parent = disc }, { C.corner(8), C.stroke(Col.Cyan, 0.8, 1) })
		local iconHolder = C.make("Frame", { Name = "Icon", BackgroundTransparency = 1, Size = UDim2.fromOffset(18, 18), Position = UDim2.fromOffset(8, 8), Parent = row })
		local t = C.text({ name = "Text", text = "", size = S.Small, font = F.Semi, color = Col.Text, parent = row, dims = UDim2.new(1, -60, 0, 16) })
		t.Position = UDim2.fromOffset(32, 2)
		t.TextTruncate = Enum.TextTruncate.AtEnd
		local sub = C.text({ name = "Sub", text = "", size = S.Micro, color = Col.TextMute, parent = row, dims = UDim2.new(1, -60, 0, 13) })
		sub.Position = UDim2.fromOffset(32, 18)
		sub.TextTruncate = Enum.TextTruncate.AtEnd
		local chev = C.icon("chevron", 12, Col.CyanDim, row)
		chev.AnchorPoint = Vector2.new(1, 0.5)
		chev.Position = UDim2.new(1, -10, 0.5, 0)
		local item: any = { Instance = row, iconHolder = iconHolder, text = t, sub = sub, action = nil, icon = "" }
		row.Activated:Connect(function()
			if item.action then
				UIRoot.sfx("Bot_Blip", 0.1, 1.8)
				item.action()
			end
		end)
		row.MouseEnter:Connect(function()
			Motion.tween(row, Theme.Motion.fast, { BackgroundTransparency = 0.25 }, nil, nil, "hover")
		end)
		row.MouseLeave:Connect(function()
			Motion.tween(row, Theme.Motion.fast, { BackgroundTransparency = 0.5 }, nil, nil, "hover")
		end)
		refs.objDiscRows[i] = item
	end
	-- completion stamp (overlay, no input)
	local stamp = C.make("Frame", { Name = "ObjectiveComplete", BackgroundColor3 = Col.Success, BackgroundTransparency = 1, Size = UDim2.fromOffset(340, 80), ZIndex = 20, Visible = false, Parent = parent }, { C.corner(Theme.Radius.l) })
	local stampRow = C.make("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(260, 30), ZIndex = 21, Parent = stamp }, { C.list(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Center, Enum.VerticalAlignment.Center) })
	local ck = C.make("Frame", { BackgroundColor3 = Col.Success, Size = UDim2.fromOffset(26, 26), ZIndex = 22, LayoutOrder = 1, Parent = stampRow }, { C.corner(13) })
	C.icon("check", 16, Col.Navy, ck).Position = UDim2.fromOffset(5, 5)
	local stampText = C.text({ text = "OBJECTIVE COMPLETE", size = S.Small, font = F.Display, color = Col.Success, parent = stampRow, order = 2, dims = UDim2.new(0, 0, 0, 20) })
	stampText.AutomaticSize = Enum.AutomaticSize.X
	stampText.ZIndex = 22
	local stampScale = C.make("UIScale", { Parent = stampRow })
	refs.objStamp, refs.objStampText, refs.objStampScale = stamp, stampText, stampScale
	refs.objective = card
end

local function dock(parent: Instance)
	local d = C.make("Frame", { Name = "Dock", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -Sp.l, 0.5, 30), Size = UDim2.fromOffset(64, 480), Parent = parent }, { C.list(Enum.FillDirection.Vertical, 2, Enum.HorizontalAlignment.Center, Enum.VerticalAlignment.Center) })
	refs.dock = d
	local items = {
		{ id = "dna", icon = "dna", label = "DNA Lab", key = "L" },
		{ id = "quests", icon = "objective", label = "Quests", key = "Y" }, -- daily/weekly quests (Live Gameplay)
		{ id = "harvester", icon = "harvester", label = "Harvester", key = "H" },
		{ id = "inventory", icon = "inventory", label = "Inventory", key = "I" },
		{ id = "codex", icon = "codex", label = "Codex", key = "K" },
		{ id = "expedition", icon = "expedition", label = "Expedition", key = "X" },
		{ id = "social", icon = "planet", label = "Planets", key = "P" },
		{ id = "leaderboard", icon = "podium", label = "Ranks", key = "G" }, -- global leaderboards (Live Gameplay)
		{ id = "store", icon = "store", label = "Store", key = "B" },
		{ id = "settings", icon = "settings", label = "Settings", key = "O" },
	}
	table.insert(items, { id = "events", icon = "star", label = "Events", key = "J" })
	-- HYPERNOVA 4.0: five primary hexes + a Systems hex; the other systems live in a fan that opens beside it
	local fan = C.glass({ name = "SystemsFan", variant = "panel", parent = parent })
	fan.Visible = false
	fan.ZIndex = 12
	C.pad(Sp.s, Sp.s, Sp.s, Sp.s).Parent = fan
	local fanList = C.list(Enum.FillDirection.Vertical, 2, Enum.HorizontalAlignment.Center, Enum.VerticalAlignment.Center)
	fanList.Parent = fan
	refs.fan = fan
	local fanCount = 0
	local function setFan(open: boolean)
		fan.Visible = open
		if refs.systems then
			local cur = UIRoot.current()
			refs.systems:setActive(open or (cur ~= nil and dockButtons[cur] ~= nil and not MAIN_DOCK[cur]))
		end
		if open then
			UIRoot.sfx("Whoosh", 0.08, 1.7)
			if UIRoot.isGamepad() then
				for _, id in dockOrder do
					local b = dockButtons[id]
					if not MAIN_DOCK[id] and b.Instance.Visible and b.Instance.Parent == fan then
						GuiService.SelectedObject = b.Instance
						break
					end
				end
			end
		end
		Hud.layout(UIRoot.size(), UIRoot.mode())
	end
	Hud.setFan = setFan
	local order = 0
	for _, it in items do
		local inFan = not MAIN_DOCK[it.id]
		order += 1
		local b = C.hexButton({ icon = it.icon, label = it.label, hotkey = it.key, size = 56, parent = if inFan then fan else d, order = order, onClick = function()
			setFan(false)
			UIRoot.toggle(it.id)
		end })
		dockButtons[it.id] = b
		table.insert(dockOrder, it.id)
		if inFan then
			fanCount += 1
		end
	end
	refs.fanCount = fanCount
	local sys = C.hexButton({ icon = "plus", label = "Systems", size = 56, parent = d, order = 99, onClick = function()
		setFan(not fan.Visible)
	end })
	sys.Instance.Name = "Hex_Systems"
	refs.systems = sys
	UIRoot.PanelChanged:Connect(function()
		if fan.Visible then
			setFan(false)
		end
	end)
end

----------------------------------------------------------------------------------------------------
function Hud.layout(size: Vector2, mode: string)
	if not refs.card then
		return
	end
	local short = mode == "short"
	-- HYPERNOVA 4.0 command centre. Left column: planet widget (248 x 72) -> resource row (24) -> objective title.
	-- The matter strip only appears for 3 s after matter changes (beside the widget). Top-centre stays free for
	-- event banners, top-right for ForgeBot / the player list.
	local colW = COL_W
	local y = Sp.l
	refs.card.Size = UDim2.fromOffset(colW, WIDGET_H)
	refs.card.Position = UDim2.fromOffset(Sp.l, y)
	y += WIDGET_H + 6
	-- Galactic UI 3.1 (QA D5): on touch phones the column must end above the movement thumb zone (UIRoot.moveZone,
	-- live TouchGui bounds when present). When planet card + pills + the collapsed objective do not fit above it,
	-- the resource pills move into the top row beside the planet card (the band ForgeBot / event chips leave free:
	-- both start lower); if even that does not fit, the collapsed objective drops to its header row.
	local zone = if short then UIRoot.moveZone() else nil
	local zoneTop = if zone then zone.y0 - Sp.s else math.huge
	local OBJ_COMPACT, OBJ_HEADER = 62, 54
	local pillsBeside = false
	refs.resources.AnchorPoint = Vector2.zero
	refs.resources.Size = UDim2.fromOffset(colW, RES_H)
	refs.resources.Position = UDim2.fromOffset(Sp.l + 4, y)
	y += RES_H + Sp.s
	-- ephemeral matter strip: right of the widget, top row
	refs.matterStrip.AnchorPoint = Vector2.zero
	refs.matterStrip.Position = UDim2.fromOffset(Sp.l + colW + Sp.s, Sp.l + 22)
	refs.matterStrip.Size = UDim2.fromOffset(420, 28)
	local layoutM = refs.matterStrip:FindFirstChildOfClass("UIListLayout") :: UIListLayout
	layoutM.HorizontalAlignment = Enum.HorizontalAlignment.Left
	refs.matterStrip.Visible = not panelOpen and os.clock() < matterShownUntil
	local objW = if short then colW else colW + 40
	refs.objective.Position = UDim2.fromOffset(Sp.l, y)
	refs.objective.Size = UDim2.fromOffset(objW, 0)
	local headerOnly = short and y + OBJ_COMPACT > zoneTop
	local _ = OBJ_HEADER -- header row height (pad + badge row), documented for the fit check above
	refs.layoutInfo = { zone = zone, zoneTop = zoneTop, pillsBeside = pillsBeside, objY = y, headerOnly = headerOnly }
	-- HYPERNOVA 4.0: the objective is title-only on every layout; its body expands on tap (and briefly when a new
	-- objective arrives on desktop, see apply)
	if not objShort or objHeaderOnly ~= headerOnly then
		objShort = true
		objHeaderOnly = headerOnly
		Hud.applyObjectiveCompact()
	end
	-- a panel is open: the left column steps aside (the panel owns the screen; dock shows the lit hex)
	local leftVisible = not panelOpen
	refs.card.Visible = leftVisible
	refs.resources.Visible = leftVisible
	refs.objective.Visible = leftVisible and objective ~= nil
	-- the planet card's "Next" line: the full requirement on wide columns, a short "NAME  have/need" form on phones
	-- (QA D9: the long form was truncated at 320 design px)
	if refs.nextFull then
		refs.nextLabel.Text = if short then refs.nextShort else refs.nextFull
	end
	local dk = refs.dock :: Frame
	local layout = dk:FindFirstChildOfClass("UIListLayout") :: UIListLayout
	local visibleCount = 1 -- the Systems hex
	local fanVisible = 0
	for _, id in dockOrder do
		if dockButtons[id].Instance.Visible then
			if MAIN_DOCK[id] then
				visibleCount += 1
			else
				fanVisible += 1
			end
		end
	end
	local dockHexes = {}
	for id, bt in dockButtons do
		if MAIN_DOCK[id] then
			table.insert(dockHexes, bt)
		end
	end
	if refs.systems then
		table.insert(dockHexes, refs.systems)
	end
	for _, bt in dockHexes do
		local cap = bt.Instance:FindFirstChild("Caption") :: TextLabel
		cap.Visible = not short
		bt.Instance.Size = UDim2.fromOffset(56, if short then 58 else 74)
	end
	-- fan buttons always keep their captions (it is a labelled menu)
	for id, bt in dockButtons do
		if not MAIN_DOCK[id] then
			(bt.Instance:FindFirstChild("Caption") :: TextLabel).Visible = true
			bt.Instance.Size = UDim2.fromOffset(56, 74)
		end
	end
	if short then
		-- P0 2026-11-27: the bottom dock ran under the objective column (left) and into the jump / sprint buttons
		-- (right). It now lives in the band between the left column and the touch controls, and wraps to a second
		-- row when one row does not fit (narrow phones).
		local left = Sp.l + colW + Sp.s
		-- Galactic UI 3.1 (QA D5): the bottom dock band also starts right of the thumb zone
		if zone then
			left = math.max(left, math.ceil(zone.x1) + Sp.s)
		end
		local right = size.X - Sp.l - Hud.thumbReserve(size)
		local perRow = math.max(1, math.floor((right - left) / 62))
		local cols = math.min(perRow, math.max(1, visibleCount))
		local rows = math.ceil(math.max(1, visibleCount) / cols)
		layout.FillDirection = Enum.FillDirection.Horizontal
		pcall(function()
			(layout :: any).Wraps = rows > 1
		end)
		dk.AnchorPoint = Vector2.new(0.5, 1)
		dk.Position = UDim2.new(0, math.floor((left + right) / 2), 1, -Sp.s)
		dk.Size = UDim2.fromOffset(cols * 62, rows * 60)
	else
		pcall(function()
			(layout :: any).Wraps = false
		end)
		layout.FillDirection = Enum.FillDirection.Vertical
		dk.AnchorPoint = Vector2.new(1, 0.5)
		-- QA-2026-11-21: with 8 buttons (Planets, Store) the dock outgrew a 720p canvas and the last button was
		-- clipped at the bottom edge. Keep the preferred drop below centre only as far as the screen allows, and
		-- fall back to caption-less buttons (as on phones) when even a centred dock would not fit.
		local compact = visibleCount * 76 > size.Y - 2 * Sp.m
		local perButton = if compact then 60 else 76
		local dockH = visibleCount * perButton
		local room = math.max(0, math.floor((size.Y - dockH) / 2) - Sp.m)
		dk.Position = UDim2.new(1, -Sp.m, 0.5, math.min(if mode == "narrow" then 40 else 70, room))
		dk.Size = UDim2.fromOffset(64, dockH)
		if compact then
			for _, bt in dockHexes do
				(bt.Instance:FindFirstChild("Caption") :: TextLabel).Visible = false
				bt.Instance.Size = UDim2.fromOffset(56, 58)
			end
		end
	end
	-- Systems fan: beside the Systems hex (left of the vertical dock; above the bottom dock on phones)
	local fan = refs.fan :: Frame?
	if fan then
		local fl = fan:FindFirstChildOfClass("UIListLayout") :: UIListLayout
		if short then
			fl.FillDirection = Enum.FillDirection.Horizontal
			fan.Size = UDim2.fromOffset(fanVisible * 62 + 16, 74 + 16)
			fan.AnchorPoint = Vector2.new(1, 1)
			local right = dk.Position.X.Offset + dk.Size.X.Offset / 2
			fan.Position = UDim2.fromOffset(math.min(right, size.X - Sp.s), size.Y - Sp.s - dk.Size.Y.Offset - Sp.s)
		else
			fl.FillDirection = Enum.FillDirection.Vertical
			fan.Size = UDim2.fromOffset(88, fanVisible * 76 + 16)
			fan.AnchorPoint = Vector2.new(1, 1)
			local dockBottom = size.Y / 2 + dk.Position.Y.Offset + dk.Size.Y.Offset / 2
			fan.Position = UDim2.fromOffset(size.X - Sp.m - 64 - 10, math.min(size.Y - Sp.s, dockBottom))
		end
	end
end

-- P0 2026-11-27: design-unit width to keep free at the bottom-right on touch layouts (the Roblox jump button;
-- the SPRINT button sits directly above it). 0 on keyboard / gamepad layouts.
function Hud.thumbReserve(size: Vector2): number
	local tc = UIRoot.touchCluster()
	if not tc then
		return 0
	end
	return math.max(0, size.X - tc.x) + Sp.s
end

local function setIcon(name: string)
	if refs.objIconName == name then
		return
	end
	refs.objIconName = name
	for _, ch in refs.objBadge:GetChildren() do
		if ch:IsA("Frame") then
			ch:Destroy()
		end
	end
	local ic = C.icon(name, 16, Col.Cyan, refs.objBadge)
	ic.Position = UDim2.fromOffset(7, 7)
end

local function setPips(step: number?, total: number?)
	for _, ch in refs.objPips:GetChildren() do
		if ch:IsA("Frame") then
			ch:Destroy()
		end
	end
	if not (step and total) then
		return
	end
	for i = 1, total do
		local done, cur = i < step, i == step
		C.make("Frame", { Name = "Pip" .. i, BackgroundColor3 = if done then Col.Success elseif cur then Col.Cyan else Col.PanelHi, BackgroundTransparency = if done or cur then 0 else 0.2, Size = UDim2.fromOffset(if cur then 18 else 8, 8), LayoutOrder = i, Parent = refs.objPips }, { C.corner(4) })
	end
end

local autoToken = 0
local function apply(o: any)
	local prevTitle = objective and objective.title
	objective = o
	local card = refs.objective
	card.Visible = o ~= nil and not panelOpen
	if not o then
		return
	end
	-- HYPERNOVA 4.0: a NEW objective unfolds its body for 6 s on desktop (then folds back to the title), so the
	-- first-time instructions are still read; phones keep the tap-to-expand header (thumb zone)
	if o.title ~= prevTitle and UIRoot.mode() ~= "short" then
		objExpanded = true
		autoToken += 1
		local my = autoToken
		task.delay(6, function()
			if my == autoToken and objExpanded then
				objExpanded = false
				Hud.applyObjectiveCompact()
			end
		end)
	end
	refs.objTitle.Text = o.title or ""
	refs.objDetail.Text = o.detail or ""
	refs.objDetail.Visible = (o.detail or "") ~= ""
	refs.objCaption.Text = string.upper(o.caption or (if o.step then "Objective" else "Next goal"))
	refs.objStep.Text = if o.step and o.total then string.format("%d / %d", o.step, o.total) else ""
	setIcon(o.icon or "objective")
	setPips(o.step, o.total)
	refs.objProgress.Visible = o.progress ~= nil
	if o.progress then
		refs.objBar:set(o.progress)
		refs.objPct.Text = string.format("%d%%", math.floor(math.clamp(o.progress, 0, 1) * 100 + 0.5))
	end
	refs.objAction.Instance.Visible = false
	if o.actionText then
		refs.objAction:setText(o.actionText)
	end
	local list = o.discoveries or {}
	refs.objDisc.Visible = #list > 0
	for i, item in refs.objDiscRows do
		local d = list[i]
		item.Instance.Visible = d ~= nil
		if d then
			item.text.Text = d.text or ""
			item.sub.Text = d.sub or ""
			item.action = d.action
			if item.icon ~= (d.icon or "star") then
				item.icon = d.icon or "star"
				for _, ch in item.iconHolder:GetChildren() do
					ch:Destroy()
				end
				C.icon(item.icon, 16, d.color or Col.Cyan, item.iconHolder)
			end
		end
	end
	Hud.applyObjectiveCompact()
	Hud.fitObjective()
end

function Hud.applyObjectiveCompact()
	local o = objective
	if not refs.objective or not o then
		return
	end
	local compact = objShort and not objExpanded
	refs.objTitle.Visible = not (compact and objHeaderOnly)
	refs.objDetail.Visible = not compact and (o.detail or "") ~= ""
	refs.objProgress.Visible = not compact and o.progress ~= nil
	-- the full-width action button is replaced by the 32 px icon on the title row
	refs.objAction.Instance.Visible = false
	refs.objGo.Instance.Visible = o.actionText ~= nil and o.action ~= nil
	refs.objDisc.Visible = not compact and #(o.discoveries or {}) > 0
	refs.objExpandBtn.Visible = objShort
	refs.objChevron.Visible = objShort
	refs.objChevron.Rotation = if objExpanded then -90 else 90
	if objExpanded then
		Hud.fitObjective()
	end
end

local completing = false
local pendingObjective: any = nil

-- P0 2026-11-27: the objective card grows with up to three "next discoveries" rows. On short (phone landscape)
-- canvases that pushed it past the bottom edge. Rows (then the whole section) are dropped until the card fits.
local fitToken = 0
function Hud.fitObjective()
	fitToken += 1
	local my = fitToken
	task.spawn(function()
		local card = refs.objective
		if not card then
			return
		end
		for _ = 1, 6 do
			task.wait() -- let AutomaticSize settle
			if my ~= fitToken or not card.Visible then
				return
			end
			local h = card.AbsoluteSize.Y / math.max(UIRoot.scale(), 0.01)
			if card.Position.Y.Offset + h <= UIRoot.size().Y - Sp.s then
				return
			end
			local last = 0
			for i, item in refs.objDiscRows do
				if item.Instance.Visible then
					last = i
				end
			end
			if last > 1 then
				refs.objDiscRows[last].Instance.Visible = false
			elseif refs.objDisc.Visible then
				refs.objDisc.Visible = false
			else
				return
			end
		end
	end)
end

-- opts = { completed: boolean? } -> plays the "OBJECTIVE COMPLETE" stamp, then shows `o`
function Hud.setObjective(o: any, opts: any?)
	if not refs.objective then
		objective = o
		return
	end
	if opts and opts.completed and refs.objective.Visible then
		pendingObjective = o
		if completing then
			return
		end
		completing = true
		UIRoot.sfx("UI_ObjectiveDone")
		local stamp = refs.objStamp :: Frame
		-- cover the card exactly (design units: the HUD layer is scaled by UIRoot)
		local card = refs.objective :: Frame
		local k = if card.Size.X.Offset > 0 and card.AbsoluteSize.X > 0 then card.Size.X.Offset / card.AbsoluteSize.X else 1
		stamp.Position = card.Position
		stamp.AnchorPoint = card.AnchorPoint
		stamp.Size = UDim2.fromOffset(card.Size.X.Offset, math.max(60, card.AbsoluteSize.Y * k))
		stamp.Visible = true
		local reduced = require(Kit.Prefs).reducedMotion()
		if reduced then
			stamp.BackgroundTransparency = 0.82
			task.delay(0.9, function()
				stamp.Visible = false
				completing = false
				apply(pendingObjective)
			end)
		else
			stamp.BackgroundTransparency = 1
			refs.objStampScale.Scale = 0.6
			Motion.tween(stamp, 0.18, { BackgroundTransparency = 0.78 }, nil, nil, "stamp")
			Motion.tween(refs.objStampScale, 0.35, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out, "stampScale")
			if refs.objStroke then
				refs.objStroke.Transparency = 0
			end
			task.delay(1.05, function()
				Motion.tween(stamp, 0.25, { BackgroundTransparency = 1 }, nil, nil, "stamp")
				task.delay(0.25, function()
					stamp.Visible = false
					completing = false
					if refs.objStroke then
						refs.objStroke.Transparency = 0.25
					end
					apply(pendingObjective)
					UIRoot.sfx("UI_ObjectiveNew")
				end)
			end)
		end
		return
	end
	if completing then
		pendingObjective = o
		return
	end
	apply(o)
end

-- dock helpers used by onboarding (pulse) and panels (active state)
function Hud.dockButton(id: string): any
	return dockButtons[id]
end
function Hud.pulse(id: string?, on: boolean)
	for bid, b in dockButtons do
		b:setPulse(on and bid == id)
	end
	-- a system that lives in the fan pulses the Systems hex too
	if refs.systems then
		refs.systems:setPulse(on and id ~= nil and dockButtons[id] ~= nil and not MAIN_DOCK[id])
	end
end

function Hud.refresh()
	local snap = UIData.snapshot()
	if not snap or not refs.card then
		return
	end
	local slot = UIData.slot()
	refs.planetName.Text = if slot then string.format("PLANET %02d", slot) else "NO PLANET"
	local st = UIData.Evolution.stage()
	if st then
		refs.stageName.Text = string.upper(st.name or "")
		refs.stageNum.Text = tostring(st.stage or 0)
		local sc = STAGE_COLORS[st.stage or 0] or Col.Cyan
		refs.stageNum.BackgroundColor3 = sc
		local artTheme = require(script.Parent.Kit.Theme)
		local branchCol = artTheme.Branch[st.branch or ""]
		C.setChip(refs.branchChip, st.branchName or "Unspecialized", branchCol or (if st.branch and st.branch ~= "None" then Col.Magenta else Col.TextMute))
		-- HYPERNOVA 4.0: the branch chip appears once the planet is specialized (no permanent "UNSPECIALIZED")
		refs.branchChip.Visible = st.branch ~= nil and st.branch ~= "None" and st.branch ~= ""
		if refs.planetArt then
			refs.planetArt.Image = artTheme.Art.planet[st.branch or "None"] or artTheme.Art.planet.None
		end
		if st.next then
			local unmet = st.next.unmet or {}
			local have, need = 0, 0
			for _, u in unmet do
				if type(u) == "table" and type(u.have) == "number" and type(u.need) == "number" and u.need > 0 then
					have += math.min(u.have, u.need)
					need += u.need
				end
			end
			local frac = if #unmet == 0 then 1 elseif need > 0 then have / need else 0
			refs.stageBar:set(frac)
			refs.ring:set(frac, st.stage or 0, STAGES)
			local shortName = string.upper(string.gsub(st.next.name or "", " World$", ""))
			refs.nextFull = "NEXT · " .. shortName .. (if need > 0 then string.format(" · %d/%d", have, need) else "")
			refs.nextShort = refs.nextFull
		else
			refs.stageBar:set(1)
			refs.ring:set(1, st.stage or 0, STAGES)
			refs.nextFull, refs.nextShort = "FULLY EVOLVED", "FULLY EVOLVED"
		end
		refs.nextLabel.Text = refs.nextFull
	end
	local credits = (snap.currencies and snap.currencies.Credits) or 0
	if lastCredits < 0 then
		refs.credits.Text = UIData.fmt(credits)
	elseif credits ~= lastCredits then
		Motion.count(refs.credits, lastCredits, credits, UIData.fmt)
	end
	lastCredits = credits
	local energy = (snap.currencies and snap.currencies.CosmicEnergy) or 0
	local cap = snap.energyCap or 100
	refs.energy.Text = string.format("%s / %s", UIData.fmt(energy), UIData.fmt(cap))
	refs.energyBar:set(energy / math.max(1, cap))
	refs.level.Text = "LV " .. tostring(snap.level or 1)
	refs.xpBar:set((snap.xp or 0) / math.max(1, snap.xpToNext or 1))
	-- matter strip (Developer B's display order). HYPERNOVA 4.0: hidden while exploring; it appears for 3 s
	-- whenever an amount changes (gains are what the player wants to see), the full list lives in the panels
	local mats = UIData.Evolution.materials()
	local now: { [string]: number } = {}
	local changed = false
	for _, m in mats do
		local key = tostring(m.id or m.name)
		now[key] = m.amount
		if lastMatter and lastMatter[key] ~= m.amount then
			changed = true
		end
	end
	lastMatter = now
	if changed then
		matterShownUntil = os.clock() + 3
		task.delay(3.05, function()
			if os.clock() >= matterShownUntil then
				refs.matterStrip.Visible = false
			end
		end)
	end
	refs.matterPool:sync(#mats, function(item, i)
		local m = mats[i]
		item.amount.Text = UIData.fmt(m.amount)
		item.amount.TextColor3 = if m.amount > 0 then Col.Text else Col.TextMute
		local C3 = m.color or Col.Cyan
		for _, d in item.icon:GetDescendants() do
			if d:IsA("Frame") and d.BackgroundColor3 ~= Color3.new(1, 1, 1) then
				d.BackgroundColor3 = C3
			end
		end
		item.tip = string.format("%s — %s", m.name, m.description or "")
	end)
	-- dock state
	local avail = UIData.availableReactions()
	dockButtons.dna:setBadge(avail)
	if dockButtons.quests then
		local snap = UIData.snapshot()
		local waiting = (snap and snap.quests and snap.quests.claimable or 0) + (if snap and snap.login and snap.login.claimable then 1 else 0)
		dockButtons.quests:setBadge(waiting)
		dockButtons.quests.Instance.Visible = UIRoot.isAvailable("quests")
	end
	dockButtons.expedition.Instance.Visible = UIRoot.isAvailable("expedition")
	dockButtons.social.Instance.Visible = UIRoot.isAvailable("social")
	if dockButtons.store then
		dockButtons.store.Instance.Visible = UIRoot.isAvailable("store")
	end
	Hud.layout(UIRoot.size(), UIRoot.mode())
end

function Hud.init()
	local layer = UIRoot.layer("Hud")
	planetCard(layer)
	resources(layer)
	objectiveCard(layer)
	dock(layer)
	Hud.setObjective(nil)
	UIRoot.Resized:Connect(Hud.layout)
	UIRoot.Resized:Connect(function()
		-- re-apply (restores rows a smaller canvas had dropped), then fit the current canvas
		if objective and not completing then
			apply(objective)
		else
			Hud.fitObjective()
		end
	end)
	UIRoot.PanelChanged:Connect(function(id)
		for bid, b in dockButtons do
			b:setActive(bid == id)
		end
		if refs.systems then
			refs.systems:setActive(id ~= nil and dockButtons[id] ~= nil and not MAIN_DOCK[id])
		end
		panelOpen = id ~= nil
		Hud.layout(UIRoot.size(), UIRoot.mode())
	end)
	UIData.Changed:Connect(Hud.refresh)
	-- Galactic UI 3.1 (QA D5): an objective the player expanded on a phone folds back as soon as they start to move,
	-- so the expanded card never sits over the thumbstick while walking
	local function watchMove(char: Model)
		local hum = char:WaitForChild("Humanoid", 10) :: Humanoid?
		if not hum then
			return
		end
		hum:GetPropertyChangedSignal("MoveDirection"):Connect(function()
			if objShort and objExpanded and hum.MoveDirection.Magnitude > 0.1 then
				objExpanded = false
				Hud.applyObjectiveCompact()
			end
		end)
	end
	if Players.LocalPlayer.Character then
		task.spawn(watchMove, Players.LocalPlayer.Character)
	end
	Players.LocalPlayer.CharacterAdded:Connect(watchMove)
	UIData.HarvestingChanged:Connect(function(on)
		UIRoot.setHudHidden("harvesting", on)
		if on then
			UIRoot.close()
		end
	end)
	Hud.layout(UIRoot.size(), UIRoot.mode())
	Hud.refresh()
end

return Hud
