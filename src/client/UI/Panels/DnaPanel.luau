--!strict
-- DnaPanel — owner: Developer A. PLANET DNA LAB. HYPERNOVA UI 4.0 "Living Hologram": the player's own planet
-- as a live, rotatable hologram (HoloPlanet, one ViewportFrame, desktop only) wrapped by a segmented DNA ring,
-- readout chips, a stage orbit and the matter row; reaction list in the middle; reaction detail with a single
-- REACT action on the right. Every number and every action still goes through EvolutionClient (no logic here):
-- previews show exactly what the server rules return; hidden reactions keep their name/lore/formations hidden.
local ContextActionService = game:GetService("ContextActionService")
local Kit = script.Parent.Parent.Kit
local Theme = require(Kit.Theme)
local C = require(Kit.Components)
local Motion = require(Kit.Motion)
local Prefs = require(Kit.Prefs)
local Instruments = require(Kit.Instruments)
local UIRoot = require(script.Parent.Parent.UIRoot)
local UIData = require(script.Parent.Parent.UIData)

local Col, Sp, S, F = Theme.Color, Theme.Space, Theme.Size, Theme.Font
local HN = Theme.Art.hn
local EC = UIData.Evolution
-- Solar Storm marker (Live Gameplay): which reactions currently refund part of their matter
local okEv, EventClient = pcall(function()
	return require(script.Parent.Parent.Parent:WaitForChild("Events"):WaitForChild("EventClient")) :: any
end)
local SURGE_HEX = Color3.fromRGB(255, 138, 61):ToHex()
local function surging(id: string): boolean
	return okEv and EventClient and EventClient.isBoosted(id) == true
end

local DnaPanel = {}

local STATUS_TEXT = { AVAILABLE = "Ready", NEEDS_MATERIALS = "Needs matter", LOCKED = "Locked", DONE = "Completed", MASTERED = "Mastered", COMMITTED = "Active", FUTURE = "Coming later" }
local function statusColor(s: string?): Color3
	return Theme.Status[s or "LOCKED"] or Col.TextMute
end
local DNA_SHORT = { Temperature = "Temp", Water = "Water", Life = "Life", CosmicEnergy = "Energy" }
local DNA_ORDER = Instruments.DNA_ORDER
-- readout chip corner per parameter (matches the arc quadrant)
local CHIP_CORNER = { Temperature = Vector2.new(0, 0), Water = Vector2.new(1, 0), Life = Vector2.new(1, 1), CosmicEnergy = Vector2.new(0, 1) }
local STAGE_COUNT = 5 -- stages 0..4 (EvolutionConfig.STAGES)

local function category(r: any): any
	return Theme.Category[r and r.category or ""] or { color = Col.Cyan, icon = "flask", label = "Reaction" }
end
local function tint(icon: Instance, color: Color3)
	for _, d in icon:GetDescendants() do
		if d:IsA("Frame") and d.BackgroundTransparency < 1 then
			d.BackgroundColor3 = color
		elseif d:IsA("UIStroke") then
			d.Color = color
		end
	end
end

function DnaPanel.build(shell: any)
	local body: Frame = shell.Body
	local state = { tab = "reactions", filter = "all", selected = nil :: string?, branch = nil :: string?, busy = false, compactDetail = false, actionKind = nil :: string?, open = false, holoDirty = true, wide = true, stacked = false }
	local ui: any = {}
	local holo: any = nil

	------------------------------------------------------------------ HOLOGRAM BAY (desktop)
	local bay = C.make("Frame", { Name = "HologramBay", BackgroundColor3 = Col.DeepField, BackgroundTransparency = 0.05, BorderSizePixel = 0, ClipsDescendants = true, Size = UDim2.new(0, 460, 1, 0), Parent = body }, { C.stroke(Col.Cyan, 0.78, 1) })
	C.make("ImageLabel", { Name = "Grid", BackgroundTransparency = 1, Image = HN.holoGrid, ImageColor3 = Col.Cyan, ImageTransparency = 0.72, ScaleType = Enum.ScaleType.Tile, TileSize = UDim2.fromOffset(64, 64), Size = UDim2.fromScale(1, 1), Parent = bay })
	-- under-light from the projector (cyan, bottom) and the warm key (upper left)
	C.make("Frame", { Name = "KeyLight", BackgroundColor3 = Col.Starlight, BorderSizePixel = 0, Size = UDim2.fromScale(1, 1), Parent = bay }, {
		C.make("UIGradient", { Rotation = 45, Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(0.45, 1), NumberSequenceKeypoint.new(1, 1) }) }),
	})
	Instruments.brackets(bay, Col.Cyan, 22, 0.3)
	local stage = C.make("Frame", { Name = "Stage", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0), Size = UDim2.fromOffset(460, 460), Parent = bay })
	ui.stage = stage
	ui.glow = C.make("ImageLabel", { Name = "Glow", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Image = HN.glow, ImageColor3 = Col.Cyan, ImageTransparency = 0.55, ZIndex = 1, Parent = stage })
	ui.dial = C.make("ImageLabel", { Name = "Dial", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Image = HN.dial, ImageColor3 = Col.CyanDim, ImageTransparency = 0.55, ZIndex = 1, Parent = stage })
	ui.projector = C.make("ImageLabel", { Name = "Projector", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Image = HN.projector, ImageColor3 = Col.Cyan, ImageTransparency = 0.25, ZIndex = 2, Parent = stage })
	ui.orbitArt = C.make("ImageLabel", { Name = "OrbitTrace", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Image = HN.orbit, ImageColor3 = Col.Starlight, ImageTransparency = 0.65, Rotation = -14, ZIndex = 5, Parent = stage })
	ui.projGlow = C.make("ImageLabel", { Name = "ProjectorGlow", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Image = HN.glow, ImageColor3 = Col.Cyan, ImageTransparency = 0.6, ZIndex = 1, Parent = stage })
	-- planet well: live hologram (desktop) or the branch portrait (fallback)
	ui.well = C.make("Frame", { Name = "PlanetWell", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), ZIndex = 4, Parent = stage })
	ui.wellScale = C.make("UIScale", { Parent = ui.well })
	ui.heroArt = C.make("ImageLabel", { Name = "Portrait", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ScaleType = Enum.ScaleType.Fit, Image = Theme.Art.planet.None, ZIndex = 4, Parent = ui.well })
	ui.holoRim = C.make("ImageLabel", { Name = "Rim", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(1, 8, 1, 8), Image = HN.ring, ImageColor3 = Col.Cyan, ImageTransparency = 0.7, ZIndex = 5, Parent = ui.well })
	ui.scan = C.make("ImageLabel", { Name = "Scanlines", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Image = HN.holoGrid, ImageColor3 = Col.Cyan, ImageTransparency = 0.88, ScaleType = Enum.ScaleType.Tile, TileSize = UDim2.fromOffset(48, 48), ZIndex = 5, Parent = ui.well }, { C.corner(9999) })
	ui.wellHint = C.text({ text = "", size = S.Micro, color = Col.TextMute, align = Enum.TextXAlignment.Center, parent = stage, dims = UDim2.new(0, 220, 0, 14) })
	ui.wellHint.AnchorPoint = Vector2.new(0.5, 0)
	ui.wellHint.ZIndex = 6
	C.tooltip(ui.well, function()
		return if holo and holo.root and ui.holoOn then "Your planet, live. Drag to rotate." else "Branch portrait — general look of your planet's branch."
	end)
	-- DNA ring + stage orbit
	ui.ring = Instruments.dnaRing({ parent = stage, radius = 178, thick = 8, z = 3 })
	ui.orbit = Instruments.stageOrbit({ parent = stage, radius = 214, count = STAGE_COUNT, fromDeg = -28, toDeg = 28, z = 2 })
	C.tooltip(ui.orbit.Instance:FindFirstChild("Ring") :: GuiObject, function()
		local st = EC.stage()
		return st and string.format("Evolution: stage %d of %d · %s", st.stage or 0, STAGE_COUNT - 1, st.name or "") or nil
	end)
	-- readout chips + leader lines
	ui.chips = {}
	for _, id in DNA_ORDER do
		local corner = CHIP_CORNER[id]
		local hue = Theme.Dna[id]
		local chip = C.make("Frame", { Name = "Readout_" .. id, BackgroundColor3 = Col.PanelLo, BackgroundTransparency = 0.25, BorderSizePixel = 0, AnchorPoint = corner, Position = UDim2.fromScale(corner.X, corner.Y), Size = UDim2.fromOffset(104, 52), ZIndex = 6, Parent = stage }, { C.stroke(hue, 0.55, 1) })
		C.make("Frame", { Name = "Tick", BackgroundColor3 = hue, BorderSizePixel = 0, Size = UDim2.new(0, 3, 1, 0), Position = UDim2.fromScale(corner.X, 0), AnchorPoint = Vector2.new(corner.X, 0), ZIndex = 7, Parent = chip })
		local lab = C.text({ text = string.upper(DNA_SHORT[id]), size = S.Micro, font = F.Bold, color = hue, parent = chip, dims = UDim2.new(1, -20, 0, 14) })
		lab.Position = UDim2.fromOffset(10, 5)
		lab.ZIndex = 7
		local val = C.text({ text = "0", size = 22, font = F.Bold, color = Col.Text, parent = chip, dims = UDim2.new(1, -20, 0, 26) })
		val.Position = UDim2.fromOffset(10, 21)
		val.RichText = true
		val.ZIndex = 7
		local line = Instruments.line(stage, 0, 0, 1, 1, hue, 0.45, 2)
		ui.chips[id] = { frame = chip, label = lab, value = val, line = line, stroke = chip:FindFirstChildOfClass("UIStroke") }
		C.tooltip(chip, function()
			for _, d in EC.dna() do
				if d.id == id then
					return d.description
				end
			end
			return nil
		end)
	end
	-- under the stage: stage name, branch chip, next goal (checklist in tooltip), matter row
	local info = C.make("Frame", { Name = "StageInfo", BackgroundTransparency = 1, Size = UDim2.new(1, -32, 0, 44), Position = UDim2.fromOffset(16, 0), Parent = bay })
	ui.info = info
	ui.stageName = C.text({ text = "", size = S.Heading, font = F.Display, color = Col.Starlight, parent = info, dims = UDim2.new(1, -150, 0, 20) })
	ui.branchChip = C.chip("Unspecialized", Col.TextMute, info)
	ui.branchChip.AnchorPoint = Vector2.new(1, 0)
	ui.branchChip.Position = UDim2.new(1, 0, 0, 0)
	ui.nextTitle = C.text({ text = "", size = S.Small, font = F.Semi, color = Col.TextDim, parent = info, dims = UDim2.new(1, 0, 0, 18) })
	ui.nextTitle.Position = UDim2.fromOffset(0, 24)
	C.tooltip(ui.nextTitle, function()
		local st = EC.stage()
		if st and st.next and st.next.unmetTexts and #st.next.unmetTexts > 0 then
			return "Still needed:\n• " .. table.concat(st.next.unmetTexts, "\n• ")
		end
		return nil
	end)
	local matterRow = C.scroll({ name = "MatterRow", parent = bay, gap = 6, horizontal = true, padding = 0 })
	matterRow.AnchorPoint = Vector2.new(0, 1)
	matterRow.Position = UDim2.new(0, 16, 1, -10)
	matterRow.Size = UDim2.new(1, -32, 0, 36)
	matterRow.ScrollBarThickness = 2
	ui.matterRow = matterRow
	ui.matterPool = C.pool(function()
		local r = C.make("Frame", { Name = "M", BackgroundColor3 = Col.PanelLo, BackgroundTransparency = 0.3, BorderSizePixel = 0, Size = UDim2.fromOffset(72, 32), Parent = matterRow }, { C.stroke(Col.Cyan, 0.85, 1) })
		local ic = C.icon("matter", 14, Col.Cyan, r)
		ic.Position = UDim2.fromOffset(7, 9)
		local a = C.text({ text = "", size = S.Small, font = F.Bold, align = Enum.TextXAlignment.Right, parent = r, dims = UDim2.new(1, -30, 1, 0) })
		a.Position = UDim2.fromOffset(24, 0)
		local item: any = { Instance = r, icon = ic, amount = a, name = "" }
		C.tooltip(r, function()
			return item.name
		end)
		return item
	end)

	------------------------------------------------------------------ PHONE / COMPACT STRIP
	local strip = C.make("Frame", { Name = "HoloStrip", BackgroundColor3 = Col.DeepField, BackgroundTransparency = 0.1, BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 64), Visible = false, Parent = body }, { C.stroke(Col.Cyan, 0.8, 1) })
	ui.strip = strip
	ui.stripArt = C.make("ImageLabel", { Name = "Planet", BackgroundTransparency = 1, Position = UDim2.fromOffset(6, 4), Size = UDim2.fromOffset(56, 56), ScaleType = Enum.ScaleType.Fit, Image = Theme.Art.planet.None, Parent = strip })
	local gauges = C.make("Frame", { Name = "Gauges", BackgroundTransparency = 1, Position = UDim2.fromOffset(70, 6), Size = UDim2.fromOffset(4 * 50, 52), Parent = strip }, { C.list(Enum.FillDirection.Horizontal, 6) })
	ui.minis = {}
	for i, id in DNA_ORDER do
		ui.minis[id] = Instruments.miniArc({ parent = gauges, size = 44, color = Theme.Dna[id], label = string.upper(DNA_SHORT[id]), order = i })
	end
	ui.stripStage = C.text({ text = "", size = S.Micro, font = F.Display, color = Col.Starlight, parent = strip, dims = UDim2.new(0, 160, 0, 16) })
	ui.stripStage.Position = UDim2.fromOffset(282, 8)
	ui.stripNext = C.text({ text = "", size = S.Micro, color = Col.TextDim, parent = strip, dims = UDim2.new(0, 160, 0, 30), wrap = true })
	ui.stripNext.Position = UDim2.fromOffset(282, 26)
	ui.stripNext.TextYAlignment = Enum.TextYAlignment.Top

	------------------------------------------------------------------ MIDDLE: tabs, filters, reaction list
	local mid = C.make("Frame", { Name = "ListCol", BackgroundTransparency = 1, Parent = body })
	ui.mid = mid
	local tabs = C.tabs({ items = { { id = "reactions", label = "Reactions", icon = "flask" }, { id = "specialize", label = "Specialize", icon = "star" } }, parent = mid, onSelect = function(id)
		state.tab = id
		state.compactDetail = false
		DnaPanel._refresh()
	end })
	ui.tabs = tabs
	local filters = C.make("Frame", { Name = "Filters", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 46), Size = UDim2.new(1, 0, 0, 30), Parent = mid }, { C.list(Enum.FillDirection.Horizontal, 6) })
	ui.filterButtons = {}
	for i, f in { { "all", "All" }, { "ready", "Ready" }, { "new", "Undiscovered" } } do
		ui.filterButtons[f[1]] = C.button({ text = f[2], style = "ghost", dims = UDim2.new(0, 0, 0, 26), parent = filters, order = i, size = S.Micro, onClick = function()
			state.filter = f[1]
			DnaPanel._refresh()
		end })
		ui.filterButtons[f[1]].Instance.AutomaticSize = Enum.AutomaticSize.X
	end
	ui.filters = filters
	ui.rowH = 56
	local list = C.scroll({ name = "Reactions", parent = mid, gap = 6 })
	ui.list = list
	local bList = C.scroll({ name = "Branches", parent = mid, gap = 6 })
	bList.Visible = false
	ui.bList = bList
	ui.empty = C.text({ text = "", size = S.Small, color = Col.TextMute, wrap = true, parent = mid, dims = UDim2.new(1, 0, 0, 60) })
	ui.rowPool = C.pool(function()
		local b = C.make("TextButton", { Name = "Reaction", Text = "", AutoButtonColor = false, BackgroundColor3 = Col.PanelHi, BackgroundTransparency = 0.55, Size = UDim2.new(1, 0, 0, ui.rowH), SelectionImageObject = C.selectionImage, Parent = list }, { C.corner(Theme.Radius.m) })
		local st = C.stroke(Col.Cyan, 0.85)
		st.Parent = b
		local stripe = C.make("Frame", { Name = "Stripe", BackgroundColor3 = Col.Cyan, Size = UDim2.new(0, 3, 1, -16), Position = UDim2.fromOffset(4, 8), Parent = b }, { C.corner(2) })
		-- category emblem (shape + hue; colour is never the only signal)
		local em = C.make("Frame", { Name = "Emblem", BackgroundColor3 = Col.Cyan, BackgroundTransparency = 0.8, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 14, 0.5, 0), Size = UDim2.fromOffset(26, 26), Rotation = 45, Parent = b }, { C.corner(5), C.stroke(Col.Cyan, 0.35, 1) })
		local emIconHolder = C.make("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 27, 0.5, 0), Size = UDim2.fromOffset(14, 14), Parent = b })
		local name = C.text({ text = "", size = S.Body, font = F.Bold, parent = b, dims = UDim2.new(1, -150, 0, 20) })
		name.Position = UDim2.fromOffset(50, 8)
		local star = C.icon("star", 12, Col.Gold, b)
		star.Visible = false
		local sub = C.text({ text = "", size = S.Micro, font = F.Semi, color = Col.TextMute, parent = b, dims = UDim2.new(1, -60, 0, 16) })
		sub.Position = UDim2.fromOffset(50, 30)
		sub.RichText = true
		local chip = C.chip("Ready", Col.Success, b)
		chip.AnchorPoint = Vector2.new(1, 0)
		chip.Position = UDim2.new(1, -10, 0, 9)
		local item: any = { Instance = b, stroke = st, stripe = stripe, emblem = em, emHolder = emIconHolder, emIcon = nil, emName = "", name = name, star = star, sub = sub, chip = chip, id = "", baseT = 0.85 }
		b.MouseEnter:Connect(function() if state.selected ~= item.id then st.Transparency = math.min(item.baseT, 0.5) end end)
		b.MouseLeave:Connect(function() if state.selected ~= item.id then st.Transparency = item.baseT end end)
		b.SelectionGained:Connect(function()
			-- gamepad: focusing a reaction previews it (A confirms the selection on compact layouts)
			if state.wide and state.selected ~= item.id then
				state.selected = item.id
				DnaPanel._refresh()
			end
		end)
		b.Activated:Connect(function()
			state.selected = item.id
			state.compactDetail = true
			DnaPanel._refresh()
		end)
		return item
	end)
	ui.branchPool = C.pool(function()
		local b = C.make("TextButton", { Name = "Branch", Text = "", AutoButtonColor = false, BackgroundColor3 = Col.PanelHi, BackgroundTransparency = 0.55, Size = UDim2.new(1, 0, 0, 62), SelectionImageObject = C.selectionImage, Parent = bList }, { C.corner(Theme.Radius.m) })
		local st = C.stroke(Col.Cyan, 0.85)
		st.Parent = b
		local sw = C.make("Frame", { Name = "Swatch", BackgroundColor3 = Col.Cyan, Size = UDim2.fromOffset(30, 30), Position = UDim2.fromOffset(12, 16), Rotation = 45, Parent = b }, { C.corner(6) })
		local name = C.text({ text = "", size = S.Body, font = F.Bold, parent = b, dims = UDim2.new(1, -150, 0, 20) })
		name.Position = UDim2.fromOffset(56, 10)
		local focus = C.text({ text = "", size = S.Micro, font = F.Semi, color = Col.TextMute, parent = b, dims = UDim2.new(1, -66, 0, 16) })
		focus.Position = UDim2.fromOffset(56, 34)
		local chip = C.chip("", Col.TextMute, b)
		chip.AnchorPoint = Vector2.new(1, 0)
		chip.Position = UDim2.new(1, -10, 0, 10)
		local item: any = { Instance = b, stroke = st, swatch = sw, name = name, focus = focus, chip = chip, id = "" }
		b.Activated:Connect(function()
			state.branch = item.id
			state.compactDetail = true
			DnaPanel._refresh()
		end)
		return item
	end)

	------------------------------------------------------------------ RIGHT: detail + single primary action
	local detail = C.glass({ name = "Detail", variant = "card", parent = body })
	ui.detail = detail
	local back = C.button({ text = "Back", icon = "back", style = "ghost", dims = UDim2.new(0, 0, 0, 28), parent = detail, size = S.Micro, onClick = function()
		state.compactDetail = false
		DnaPanel._refresh()
	end })
	back.Instance.AutomaticSize = Enum.AutomaticSize.X
	back.Instance.Position = UDim2.fromOffset(12, 10)
	back.Instance.ZIndex = 5
	ui.back = back
	local dScroll = C.scroll({ name = "DetailScroll", parent = detail, gap = Sp.s, padding = Sp.l })
	ui.dScroll = dScroll
	local head = C.make("Frame", { Name = "Head", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 1, Parent = dScroll })
	ui.dCat = C.text({ text = "", size = S.Micro, font = F.Display, color = Col.Cyan, parent = head, dims = UDim2.new(1, 0, 0, 14) })
	ui.dTitle = C.text({ text = "", size = S.Title, font = F.Display, autoY = true, parent = dScroll, order = 2 })
	ui.dHeadline = C.text({ text = "", size = S.Body, font = F.Semi, color = Col.Cyan, autoY = true, parent = dScroll, order = 3 })
	ui.dDesc = C.text({ text = "", size = S.Small, color = Col.TextDim, autoY = true, parent = dScroll, order = 4 })
	local function section(title: string, order: number)
		local holder = C.make("Frame", { Name = "Sec_" .. title, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = order, Parent = dScroll }, { C.list(Enum.FillDirection.Vertical, 4) })
		C.caption(title, holder, 0)
		local rows = C.make("Frame", { Name = "Rows", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 1, Parent = holder }, { C.list(Enum.FillDirection.Vertical, 4) })
		return holder, rows
	end
	ui.secCost, ui.costRows = section("Required matter", 10)
	ui.costPool = C.pool(function()
		local r = C.make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22), Parent = ui.costRows })
		local ic = C.icon("matter", 13, Col.Cyan, r)
		ic.Position = UDim2.fromOffset(0, 4)
		local n = C.text({ text = "", size = S.Small, parent = r, dims = UDim2.new(1, -120, 1, 0) })
		n.Position = UDim2.fromOffset(22, 0)
		local a = C.text({ text = "", size = S.Small, font = F.Bold, align = Enum.TextXAlignment.Right, parent = r, dims = UDim2.new(0, 100, 1, 0) })
		a.AnchorPoint = Vector2.new(1, 0)
		a.Position = UDim2.fromScale(1, 0)
		a.RichText = true
		return { Instance = r, icon = ic, name = n, amount = a }
	end)
	-- DNA effect: four mini bars in the DNA hues (affected ones bright, the rest dimmed)
	ui.secDna, ui.dnaRowsHolder = section("Effect on DNA", 11)
	ui.effect = {}
	for i, id in DNA_ORDER do
		local r = C.make("Frame", { Name = "Eff_" .. id, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 18), LayoutOrder = i, Parent = ui.dnaRowsHolder })
		local l = C.text({ text = string.upper(DNA_SHORT[id]), size = S.Micro, font = F.Bold, color = Theme.Dna[id], parent = r, dims = UDim2.new(0, 56, 1, 0) })
		local bar = C.bar({ height = 5, parent = r, dims = UDim2.new(1, -150, 0, 5) })
		bar.Instance.Position = UDim2.new(0, 60, 0.5, -2)
		bar:setColor(Theme.Dna[id])
		local v = C.text({ text = "", size = S.Micro, font = F.Bold, align = Enum.TextXAlignment.Right, parent = r, dims = UDim2.new(0, 82, 1, 0) })
		v.AnchorPoint = Vector2.new(1, 0)
		v.Position = UDim2.fromScale(1, 0)
		v.RichText = true
		ui.effect[id] = { row = r, label = l, bar = bar, value = v }
	end
	ui.secForm, ui.formRows = section("New formations", 12)
	ui.formPool = C.pool(function()
		local r = C.make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 20), Parent = ui.formRows })
		C.icon("formation", 13, Col.Success, r).Position = UDim2.fromOffset(0, 3)
		local t = C.text({ text = "", size = S.Small, font = F.Semi, color = Col.Success, parent = r, dims = UDim2.new(1, -22, 1, 0) })
		t.Position = UDim2.fromOffset(22, 0)
		return { Instance = r, text = t }
	end)
	ui.secReward, ui.rewardRows = section("First discovery reward", 13)
	ui.rewardText = C.text({ text = "", size = S.Small, font = F.Bold, color = Col.Gold, autoY = true, parent = ui.rewardRows })
	ui.secReq, ui.reqRows = section("Requirements", 14)
	ui.reqPool = C.pool(function()
		local r = C.make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Parent = ui.reqRows })
		C.icon("lock", 12, Col.Warn, r).Position = UDim2.fromOffset(0, 3)
		local t = C.text({ text = "", size = S.Small, color = Col.TextDim, autoY = true, parent = r })
		t.Size = UDim2.new(1, -22, 0, 0)
		t.Position = UDim2.fromOffset(22, 0)
		return { Instance = r, text = t }
	end)
	ui.secExtra, ui.extraRows = section("Consequences", 15)
	ui.extraText = C.text({ text = "", size = S.Small, color = Col.TextDim, autoY = true, parent = ui.extraRows })
	C.make("Frame", { Name = "EndSpacer", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 8), LayoutOrder = 99, Parent = dScroll })

	local actionBar = C.make("Frame", { Name = "ActionBar", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, 0), Size = UDim2.new(1, 0, 0, 96), Parent = detail })
	ui.actionBar = actionBar
	C.divider(actionBar).Position = UDim2.fromOffset(0, 0)
	ui.action = C.button({ text = "React", icon = "flask", style = "solid", dims = UDim2.fromOffset(284, 56), size = S.Heading, parent = actionBar, onClick = function()
		DnaPanel._act()
	end })
	if ui.action.Label then
		ui.action.Label.FontFace = F.Display
		ui.action.Label.TextSize = 17
	end
	ui.reason = C.text({ text = "", size = S.Small, color = Col.TextMute, wrap = true, parent = actionBar, dims = UDim2.new(1, -32, 0, 20) })
	ui.padHint = C.text({ text = "", size = S.Micro, font = F.Bold, color = Col.TextMute, parent = actionBar, dims = UDim2.new(0, 40, 0, 14) })

	------------------------------------------------------------------ data -> view
	local function currentReaction(rs: { any }): any
		for _, r in rs do
			if r.id == state.selected then
				return r
			end
		end
		return nil
	end
	local function currentBranch(bs: { any }): any
		for _, b in bs do
			if b.id == state.branch then
				return b
			end
		end
		return nil
	end

	local function paintDna(preview: { [string]: number }?, accent: Color3?)
		local values, focus = {}, false
		for _, id in DNA_ORDER do
			if preview and (preview[id] or 0) ~= 0 then
				focus = true
			end
		end
		for _, d in EC.dna() do
			values[d.id] = d.value
			local delta = preview and preview[d.id] or 0
			local after = math.clamp(d.value + delta, 0, 100)
			local hue = Theme.Dna[d.id] or d.color or Col.Cyan
			local dim = focus and delta == 0
			local ch = ui.chips[d.id]
			if ch then
				ch.value.Text = if delta ~= 0 then string.format("%d<font size=\"14\" color=\"#%s\"> → %d</font>", d.value, (if delta > 0 then Col.Success else Col.Danger):ToHex(), after) else tostring(d.value)
				ch.value.TextTransparency = if dim then 0.6 else 0
				ch.label.TextTransparency = if dim then 0.6 else 0
				ch.frame.BackgroundTransparency = if dim then 0.7 else 0.25
				ch.stroke.Transparency = if delta ~= 0 then 0.05 elseif dim then 0.85 else 0.55
				ch.line.BackgroundTransparency = if dim then 0.85 else 0.45
			end
			local mini = ui.minis[d.id]
			if mini then
				mini:set(d.value, delta)
			end
			local ef = ui.effect[d.id]
			if ef then
				ef.bar:set(d.value / 100, if delta ~= 0 then after / 100 else nil)
				ef.value.Text = if delta ~= 0 then string.format("%d <font color=\"#%s\">→ %d</font>", d.value, (if delta > 0 then Col.Success else Col.Danger):ToHex(), after) else tostring(d.value)
				ef.value.TextTransparency = if delta == 0 then 0.55 else 0
				ef.label.TextTransparency = if delta == 0 then 0.55 else 0
				local _ = hue
			end
		end
		ui.ring:set(values, preview, true)
		-- projector ring takes the selected reaction's category hue
		local pc = accent or Col.Cyan
		ui.projector.ImageColor3 = pc
		ui.projGlow.ImageColor3 = pc
	end

	local function fillCosts(costs: { any })
		ui.secCost.Visible = #costs > 0
		ui.costPool:sync(#costs, function(item, i)
			local c = costs[i]
			item.name.Text = c.name
			item.amount.Text = string.format("<font color=\"#%s\">%s</font> / %s", (if c.ok then Col.Success else Col.Danger):ToHex(), UIData.fmt(c.have), UIData.fmt(c.need))
			local color = UIData.materialColor(c.id)
			for _, d in item.icon:GetDescendants() do
				if d:IsA("Frame") and d.BackgroundColor3 ~= Color3.new(1, 1, 1) then
					d.BackgroundColor3 = color
				end
			end
		end)
	end

	-- Galactic 3.0: matter appears once (the Required matter rows). Unmet lines that only restate a
	-- matter cost are dropped from Requirements, and the footer points at the rows instead of repeating them.
	local function splitUnmet(unmet: { string }?, costs: { any }): ({ string }, boolean)
		local out, missing = {}, false
		for _, c in costs do
			if not c.ok then
				missing = true
			end
		end
		for _, t in unmet or {} do
			local dup = false
			for _, c in costs do
				if type(c.name) == "string" and c.name ~= "" and string.find(t, c.name, 1, true) then
					dup = true
					break
				end
			end
			if not dup then
				table.insert(out, t)
			end
		end
		return out, missing
	end

	local function fillReq(texts: { string })
		ui.secReq.Visible = #texts > 0
		ui.reqPool:sync(#texts, function(item, i)
			item.text.Text = texts[i]
		end)
	end

	-- Galactic UI 3.0 (QA D2): one secrecy rule everywhere (list, detail, Codex, Inventory): a reaction that is
	-- undiscovered AND locked keeps its name, lore and formations hidden. Requirement lines that name such a
	-- reaction are masked too.
	local function isHidden(r: any): boolean
		return r.codexState == "UNDISCOVERED" and r.status == "LOCKED"
	end
	local function maskNames(texts: { string }): { string }
		local hiddenNames = {}
		for _, o in EC.reactions() do
			if isHidden(o) and type(o.name) == "string" and o.name ~= "" then
				table.insert(hiddenNames, o.name)
			end
		end
		local out = {}
		for _, t in texts do
			for _, n in hiddenNames do
				local s, e = string.find(t, n, 1, true)
				if s then
					t = string.sub(t, 1, s - 1) .. "a hidden reaction" .. string.sub(t, e + 1)
				end
			end
			table.insert(out, t)
		end
		return out
	end

	local function showReaction(r: any)
		local hidden = isHidden(r)
		local cat = category(r)
		ui.dCat.Text = string.upper(cat.label) .. " REACTION" .. (if r.status == "MASTERED" then "  ·  MASTERED" else "")
		ui.dCat.TextColor3 = if r.status == "MASTERED" then Col.Gold else cat.color
		ui.dTitle.Text = if hidden then "UNKNOWN REACTION" else string.upper(r.name)
		ui.dHeadline.Text = if hidden then "" else (r.headline or "")
		ui.dHeadline.Visible = not hidden and (r.headline or "") ~= ""
		ui.dDesc.Text = (if hidden then "Not discovered yet. Meet the requirements below to reveal it." else (r.description or "")) .. (if surging(r.id) then "\nSOLAR SURGE: half of this reaction's matter cost is returned when it completes during the storm." else "")
		fillCosts(r.costs or {})
		local anyDelta = false
		for _, id in DNA_ORDER do
			if r.dnaDelta and (r.dnaDelta[id] or 0) ~= 0 then
				anyDelta = true
			end
		end
		ui.secDna.Visible = anyDelta
		local forms = if hidden then {} else (r.formations or {})
		ui.secForm.Visible = #forms > 0
		ui.formPool:sync(#forms, function(item, i)
			item.text.Text = string.format("%s%s", forms[i].name, if (forms[i].to or 1) > 1 then string.format("  ×%d", forms[i].to) else "")
		end)
		local rw = r.reward
		ui.secReward.Visible = rw ~= nil
		if rw then
			local parts = {}
			if rw.credits then
				table.insert(parts, UIData.fmt(rw.credits) .. " credits")
			end
			if rw.xp then
				table.insert(parts, rw.xp .. " XP")
			end
			if type(rw.materials) == "table" then
				for id, n in rw.materials do
					local d = UIData.materialDef(id)
					table.insert(parts, string.format("%d %s", n, d and d.displayName or id))
				end
			end
			if rw.cosmetic then
				table.insert(parts, "cosmetic: " .. tostring(rw.cosmetic))
			end
			ui.rewardText.Text = table.concat(parts, "  ·  ")
		end
		local unmet, missingMatter = splitUnmet(r.unmet, r.costs or {})
		unmet = maskNames(unmet)
		fillReq(unmet)
		ui.secExtra.Visible = false
		-- action
		local onPlanet = UIData.onOwnPlanet()
		ui.action.Instance.Visible = true
		if r.available and not onPlanet then
			ui.action:setText("Travel home")
			ui.action:setStyle("primary")
			ui.action:setEnabled(true)
			ui.reason.Text = "Reactions happen on your own planet."
			state.actionKind = "travel"
		elseif r.available then
			ui.action:setText("React")
			ui.action:setStyle("solid")
			ui.action:setEnabled(not state.busy)
			ui.reason.Text = if r.completions and r.completions > 0 then string.format("Completed %d× — ready again.", r.completions) else "Ready — all requirements met."
			state.actionKind = "react"
		else
			ui.action:setText(STATUS_TEXT[r.status] or "Locked")
			ui.action:setStyle("ghost")
			ui.action:setEnabled(false)
			ui.reason.Text = if r.status == "DONE" then "Already completed." elseif unmet[1] then unmet[1] elseif missingMatter then "Collect the missing matter listed above." elseif (r.unmet and r.unmet[1]) then r.unmet[1] else "Not available yet."
			state.actionKind = nil
		end
		paintDna(r.dnaDelta, cat.color)
	end

	local function showBranch(b: any)
		ui.dCat.Text = "PLANET SPECIALIZATION"
		ui.dCat.TextColor3 = b.color or Col.Magenta
		ui.dTitle.Text = string.upper(b.name)
		ui.dHeadline.Text = b.headline or ""
		ui.dHeadline.Visible = (b.headline or "") ~= ""
		ui.dDesc.Text = string.format("Focus: %s%s", b.focus or "—", if b.capstone then "\nCapstone landmark: " .. b.capstone else "")
		fillCosts(b.costs or {})
		ui.secDna.Visible = false
		local forms = {}
		for _, f in b.formations or {} do
			table.insert(forms, { name = f })
		end
		ui.secForm.Visible = #forms > 0
		ui.formPool:sync(#forms, function(item, i)
			item.text.Text = forms[i].name
		end)
		ui.secReward.Visible = false
		local bUnmet, bMissing = splitUnmet(b.unmet, b.costs or {})
		fillReq(bUnmet)
		ui.secExtra.Visible = (b.consequences or "") ~= ""
		ui.extraText.Text = b.consequences or ""
		paintDna(nil, b.color)
		if b.status == "COMMITTED" then
			ui.action:setText("Active branch")
			ui.action:setStyle("ghost")
			ui.action:setEnabled(false)
			ui.reason.Text = "Your planet is specialized in this branch."
			state.actionKind = nil
		elseif b.available then
			ui.action:setText(if b.isRespec then "Re-specialize" else "Specialize")
			ui.action:setStyle("danger")
			ui.action:setEnabled(not state.busy)
			ui.reason.Text = "Permanent choice for your planet's identity (can be changed later at a cost)."
			state.actionKind = "commit"
		else
			ui.action:setText(STATUS_TEXT[b.status] or "Locked")
			ui.action:setStyle("ghost")
			ui.action:setEnabled(false)
			ui.reason.Text = if b.status == "FUTURE" then "This branch arrives in a future update." elseif bUnmet[1] then bUnmet[1] elseif bMissing then "Collect the missing matter listed above." elseif (b.unmet and b.unmet[1]) then b.unmet[1] else "Not available yet."
			state.actionKind = nil
		end
	end

	-- live hologram: desktop layouts only, built lazily, rebuilt when the planet's published look changes
	local function syncHolo()
		local want = state.open and state.wide
		if want and not holo then
			local ok, mod = pcall(require, Kit:FindFirstChild("HoloPlanet"))
			if ok and mod then
				local okNew, h = pcall(mod.new, ui.well)
				if okNew then
					holo = h
					ui.holo = h
				end
			end
		end
		if not holo then
			ui.holoOn = false
			ui.heroArt.Visible = true
			return
		end
		if want then
			local ok, built = pcall(function()
				return holo:setPlanet(UIData.slot())
			end)
			ui.holoOn = ok and built == true
			holo:setVisible(ui.holoOn)
			ui.heroArt.Visible = not ui.holoOn
			if not holo.active and ui.holoOn then
				holo:setActive(true)
			end
		else
			if holo.active then
				holo:setActive(false)
			end
			holo:setVisible(false)
			ui.holoOn = false
			ui.heroArt.Visible = true
		end
		ui.wellHint.Text = if ui.holoOn then "DRAG TO ROTATE" else ""
	end
	DnaPanel._syncHolo = syncHolo

	function DnaPanel._refresh()
		local st = EC.stage()
		if st then
			local branchCol = Theme.Branch[st.branch or ""]
			local art = Theme.Art.planet[st.branch or "None"] or Theme.Art.planet.None
			ui.stageName.Text = string.format("STAGE %d · %s", st.stage or 0, string.upper(st.name or ""))
			C.setChip(ui.branchChip, st.branchName or "Unspecialized", branchCol or (if st.branch and st.branch ~= "None" then Col.Magenta else Col.TextMute))
			ui.heroArt.Image = art
			ui.stripArt.Image = art
			ui.glow.ImageColor3 = branchCol or Col.Cyan
			ui.holoRim.ImageColor3 = branchCol or Col.Cyan
			ui.orbit:set(st.stage or 0)
			local nextText = if st.next then "Next: " .. (st.next.name or "") .. " — " .. (st.next.goal or "") else "Your planet is fully evolved."
			ui.nextTitle.Text = nextText
			ui.stripStage.Text = string.format("STAGE %d · %s", st.stage or 0, string.upper(st.name or ""))
			ui.stripNext.Text = nextText
			shell.Subtitle.Text = string.format("STAGE %d · %s", st.stage or 0, string.upper(st.name or ""))
		end
		local mats = EC.materials()
		ui.matterPool:sync(#mats, function(item, i)
			local mm = mats[i]
			item.name = string.format("%s: %s", mm.name, UIData.fmt(mm.amount))
			item.amount.Text = UIData.fmt(mm.amount)
			item.amount.TextColor3 = if mm.amount > 0 then Col.Text else Col.TextMute
			for _, d in item.icon:GetDescendants() do
				if d:IsA("Frame") and d.BackgroundColor3 ~= Color3.new(1, 1, 1) then
					d.BackgroundColor3 = mm.color or Col.Cyan
				end
			end
		end)
		ui.tabs:select(state.tab)
		local isReactions = state.tab == "reactions"
		local showList = not state.stacked or not state.compactDetail
		ui.mid.Visible = showList
		ui.list.Visible = isReactions
		ui.filters.Visible = isReactions
		ui.bList.Visible = not isReactions
		ui.back.Instance.Visible = state.stacked
		if isReactions then
			for id, b in ui.filterButtons do
				b:setSelected(id == state.filter)
				b:setStyle(if id == state.filter then "primary" else "ghost")
			end
			local all = EC.reactions()
			local rs = {}
			for _, r in all do
				if state.filter == "all" or (state.filter == "ready" and r.available) or (state.filter == "new" and r.codexState == "UNDISCOVERED" and r.status ~= "LOCKED") then
					table.insert(rs, r)
				end
			end
			-- ready first, then needs matter, then the rest (Developer B's order inside each group)
			local rank = { AVAILABLE = 1, NEEDS_MATERIALS = 2, LOCKED = 3, DONE = 4, MASTERED = 4 }
			table.sort(rs, function(a, b)
				local ra, rb = rank[a.status] or 3, rank[b.status] or 3
				if ra ~= rb then
					return ra < rb
				end
				return (a.order or 0) < (b.order or 0)
			end)
			ui.empty.Visible = #rs == 0
			ui.empty.Text = if state.filter == "ready" then "No reaction is ready yet. Harvest more matter or change your planet's DNA." else "Nothing here yet."
			ui.rowPool:sync(#rs, function(item, i)
				local r = rs[i]
				item.id = r.id
				local hidden = isHidden(r)
				local cat = category(r)
				item.name.Text = if hidden then "Unknown reaction" else r.name
				local costBits = {}
				for _, c in r.costs or {} do
					table.insert(costBits, string.format("<font color=\"#%s\">%d %s</font>", (if c.ok then Col.TextDim else Col.Danger):ToHex(), c.need, c.name))
				end
				item.sub.Text = (if surging(r.id) then string.format("<font color=\"#%s\">SOLAR SURGE</font>  ·  ", SURGE_HEX) else "") .. (if #costBits > 0 then table.concat(costBits, "  ·  ") else string.upper(r.category or ""))
				local sc = statusColor(r.status)
				-- category emblem
				if item.emName ~= cat.icon then
					if item.emIcon then
						item.emIcon:Destroy()
					end
					item.emIcon = C.icon(cat.icon, 14, cat.color, item.emHolder)
					item.emName = cat.icon
				end
				tint(item.emIcon, if hidden then Col.TextMute else cat.color)
				item.emblem.BackgroundColor3 = if hidden then Col.Ghost else cat.color
				local es = item.emblem:FindFirstChildOfClass("UIStroke")
				if es then
					es.Color = if hidden then Col.Ghost else cat.color
				end
				-- mastered: gold star after the name
				item.star.Visible = r.status == "MASTERED"
				if item.star.Visible then
					item.star.Position = UDim2.fromOffset(50 + math.min(item.name.TextBounds.X, item.name.AbsoluteSize.X) + 6, 12)
				end
				-- Galactic 3.0: READY rows dominate (green rim + tint); "Needs matter" is a calm grey chip
				local ready = r.status == "AVAILABLE"
				C.setChip(item.chip, STATUS_TEXT[r.status] or r.status, if r.status == "NEEDS_MATERIALS" then Col.TextDim else sc)
				item.stripe.BackgroundColor3 = sc
				local sel = r.id == state.selected
				item.baseT = if ready then 0.45 else 0.85
				item.stroke.Color = if ready and not sel then Col.Success else Col.Cyan
				item.stroke.Transparency = if sel then 0.1 else item.baseT
				item.Instance.BackgroundColor3 = if ready then Col.Success:Lerp(Col.PanelHi, 0.8) else Col.PanelHi
				item.Instance.BackgroundTransparency = if sel then 0.3 else 0.55
			end)
			if not state.selected or not currentReaction(all) then
				state.selected = rs[1] and rs[1].id or nil
			end
			local r = currentReaction(all)
			ui.detail.Visible = r ~= nil and (not state.stacked or state.compactDetail)
			if r then
				showReaction(r)
			else
				paintDna(nil)
			end
		else
			ui.empty.Visible = false
			local bs = EC.branches()
			ui.branchPool:sync(#bs, function(item, i)
				local b = bs[i]
				item.id = b.id
				item.name.Text = b.name
				item.focus.Text = b.focus or ""
				item.swatch.BackgroundColor3 = b.color or Col.Cyan
				item.swatch.BackgroundTransparency = if b.status == "FUTURE" then 0.7 else 0
				C.setChip(item.chip, STATUS_TEXT[b.status] or b.status or "", statusColor(b.status))
				local sel = b.id == state.branch
				item.stroke.Transparency = if sel then 0.1 else 0.85
			end)
			if not state.branch or not currentBranch(bs) then
				state.branch = bs[1] and bs[1].id or nil
			end
			local b = currentBranch(bs)
			ui.detail.Visible = b ~= nil and (not state.stacked or state.compactDetail)
			if b then
				showBranch(b)
			end
		end
		if state.open then
			syncHolo()
		end
	end

	local function confirmedFx()
		-- server-confirmed reaction: planet pulse + projector flash (presentation only)
		if Prefs.reducedMotion() then
			return
		end
		if holo and ui.holoOn then
			holo:pulseOnce(1.04)
		else
			ui.wellScale.Scale = 1
			Motion.tween(ui.wellScale, 0.17, { Scale = 1.04 }, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, "wellpulse")
			task.delay(0.17, function()
				Motion.tween(ui.wellScale, 0.18, { Scale = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In, "wellpulse")
			end)
		end
		ui.projector.ImageTransparency = 0
		ui.projGlow.ImageTransparency = 0.2
		Motion.tween(ui.projector, 0.25, { ImageTransparency = 0.25 }, nil, nil, "projflash")
		Motion.tween(ui.projGlow, 0.25, { ImageTransparency = 0.6 }, nil, nil, "projglow")
	end

	function DnaPanel._act()
		if state.busy then
			return
		end
		if state.actionKind == "travel" then
			ui.action:setBusy(true)
			task.spawn(function()
				local ok, code = UIData.travelHome()
				ui.action:setBusy(false)
				if ok then
					UIRoot.close()
				else
					UIRoot.toast("Travel failed: " .. code, "error")
				end
			end)
		elseif state.actionKind == "react" and state.selected then
			local id = state.selected
			state.busy = true
			ui.action:setBusy(true)
			task.spawn(function()
				local ok, code, data = EC.react(id)
				state.busy = false
				ui.action:setBusy(false)
				if ok then
					local name = (data and data.name) or id
					local bits = {}
					if data and data.reward then
						if data.reward.credits then table.insert(bits, "+" .. UIData.fmt(data.reward.credits) .. " credits") end
						if data.reward.xp then table.insert(bits, "+" .. data.reward.xp .. " XP") end
					end
					-- Galactic UI 3.1: through the presentation coordinator (server-confirmed reward: kept, never merged away)
					require(script.Parent.Parent.Presenter).toast(string.format("%s%s", string.upper(name), if #bits > 0 then "  ·  " .. table.concat(bits, "  ") else ""), if data and data.firstDiscovery then "reward" else "success", "flask", { keep = true })
					UIRoot.sfx("Power_Up", 0.35, 1.25)
					confirmedFx()
				else
					UIRoot.toast(EC.describeError(code, data), "error")
				end
				DnaPanel._refresh()
			end)
		elseif state.actionKind == "commit" and state.branch then
			local bs = EC.branches()
			local b = currentBranch(bs)
			if not b then
				return
			end
			UIRoot.confirm({
				title = "Specialize: " .. b.name,
				body = (b.consequences or "") .. "\n\nThis shapes your planet's identity.",
				confirmText = if b.isRespec then "Re-specialize" else "Specialize",
				danger = true,
				onConfirm = function()
					state.busy = true
					ui.action:setBusy(true)
					task.spawn(function()
						local ok, code, data = EC.commit(b.id)
						state.busy = false
						ui.action:setBusy(false)
						if ok then
							require(script.Parent.Parent.Presenter).toast(string.upper(b.name) .. " — specialization committed", "reward", "planet", { keep = true })
							confirmedFx()
						else
							UIRoot.toast(EC.describeError(code, data), "error")
						end
						DnaPanel._refresh()
					end)
				end,
			})
		end
	end

	------------------------------------------------------------------ layout
	local function placeStage(S0: number)
		-- everything on the stage scales from the art-direction reference (460 px stage)
		local k = S0 / 460
		ui.stage.Size = UDim2.fromOffset(S0, S0)
		local planetD = math.floor(300 * k)
		ui.well.Size = UDim2.fromOffset(planetD, planetD)
		ui.glow.Size = UDim2.fromOffset(planetD * 1.7, planetD * 1.7)
		ui.dial.Size = UDim2.fromOffset(326 * k, 326 * k)
		ui.projector.Size = UDim2.fromOffset(330 * k, 103 * k)
		ui.projector.Position = UDim2.new(0.5, 0, 0.5, planetD * 0.5 + 4 * k)
		ui.orbitArt.Size = UDim2.fromOffset(planetD * 1.22, planetD * 0.38)
		ui.projGlow.Size = UDim2.fromOffset(300 * k, 90 * k)
		ui.projGlow.Position = UDim2.new(0.5, 0, 0.5, planetD * 0.5)
		ui.wellHint.Position = UDim2.new(0.5, 0, 0.5, planetD / 2 + 58 * k)
		local ringR = math.floor(178 * k)
		ui.ring:setRadius(ringR, math.max(6, math.floor(8 * k)))
		ui.orbit:setRadius(math.floor(214 * k))
		local cw, chh = 104, 52
		for _, id in DNA_ORDER do
			local ch = ui.chips[id]
			local corner = CHIP_CORNER[id]
			-- inner corner of the chip, relative to the stage centre
			local ix = (if corner.X == 0 then cw else S0 - cw) - S0 / 2
			local iy = (if corner.Y == 0 then chh else S0 - chh) - S0 / 2
			local p = ui.ring:arcPoint(id, 7)
			local dx, dy = p.X - ix, p.Y - iy
			local len = math.sqrt(dx * dx + dy * dy)
			ch.line.Position = UDim2.new(0.5, (ix + p.X) / 2, 0.5, (iy + p.Y) / 2)
			ch.line.Size = UDim2.fromOffset(len, 1)
			ch.line.Rotation = math.deg(math.atan2(dy, dx))
		end
	end

	local impl: any = {}
	function impl.refresh()
		DnaPanel._refresh()
	end
	function impl.layout(size: Vector2, mode: string)
		-- body = shell minus header and padding
		local W = size.X - 48
		local H = size.Y - 57 - 32
		local wide = mode == "wide"
		state.wide = wide
		bay.Visible = wide
		strip.Visible = not wide
		local tight = not wide and size.Y < 520
		ui.rowH = if tight then 52 else 56
		for _, it in ui.rowPool.items do
			it.Instance.Size = UDim2.new(1, 0, 0, ui.rowH)
			it.name.Position = UDim2.fromOffset(50, if tight then 6 else 8)
			it.sub.Position = UDim2.fromOffset(50, if tight then 28 else 30)
		end
		if ui.action.Label then
			ui.action.Label.TextSize = if wide then 17 else 13
		end
		local padHint = UIRoot.isGamepad()
		ui.padHint.Visible = padHint
		ui.padHint.Text = "[X]"
		if wide then
			state.stacked = false
			local bayW = math.clamp(math.floor(W * 0.41), 400, 470)
			bay.Size = UDim2.new(0, bayW, 1, 0)
			local S0 = math.min(bayW, H - 96)
			placeStage(S0)
			ui.info.Position = UDim2.fromOffset(16, S0 + 2)
			local listX = bayW + 16
			local listW = math.clamp(math.floor((W - bayW - 28) * 0.45), 230, 290)
			mid.Position = UDim2.fromOffset(listX, 0)
			mid.Size = UDim2.new(0, listW, 1, 0)
			tabs.Instance.Position = UDim2.new()
			tabs.Instance.Size = UDim2.new(1, 0, 0, 38)
			filters.Position = UDim2.fromOffset(0, 46)
			ui.list.Position = UDim2.fromOffset(0, 82)
			ui.list.Size = UDim2.new(1, 0, 1, -82)
			ui.bList.Position = UDim2.fromOffset(0, 46)
			ui.bList.Size = UDim2.new(1, 0, 1, -46)
			ui.empty.Position = UDim2.fromOffset(0, 90)
			local dx = listX + listW + 12
			detail.Position = UDim2.fromOffset(dx, 0)
			detail.Size = UDim2.new(1, -dx, 1, 0)
			local dW = W - dx
			actionBar.Size = UDim2.new(1, 0, 0, 96)
			local bw = math.min(284, dW - 32)
			ui.action.Instance.Size = UDim2.fromOffset(bw, 56)
			ui.action.Instance.AnchorPoint = Vector2.new(0.5, 0)
			ui.action.Instance.Position = UDim2.new(0.5, 0, 0, 12)
			ui.reason.Size = UDim2.new(1, -32, 0, 20)
			ui.reason.AnchorPoint = Vector2.new(0.5, 0)
			ui.reason.Position = UDim2.new(0.5, 0, 0, 72)
			ui.reason.TextXAlignment = Enum.TextXAlignment.Center
			ui.padHint.Position = UDim2.new(0.5, bw / 2 - 40, 0, 4)
			dScroll.Position = UDim2.new()
			dScroll.Size = UDim2.new(1, 0, 1, -96)
		else
			-- phone / narrow: strip on top (art + 4 mini gauges), list | detail below, REACT pinned
			local stripH = 64
			strip.Size = UDim2.new(1, 0, 0, stripH)
			local sideBySide = W >= 640
			state.stacked = not sideBySide
			-- tabs ride on the strip when there is room, else under it
			local tabsInline = W >= 700
			ui.stripStage.Visible = W >= 760
			ui.stripNext.Visible = W >= 760
			local top = stripH + 8
			if tabsInline then
				mid.Position = UDim2.fromOffset(0, top)
			else
				mid.Position = UDim2.fromOffset(0, top)
			end
			local listW = if sideBySide then math.floor(W * 0.55) - 6 else W
			mid.Size = UDim2.new(0, listW, 1, -top)
			-- reparent-free trick: tabs live in `mid`; when inline, lift them onto the strip row
			if tabsInline then
				local tabsW = math.min(300, W - (if ui.stripStage.Visible then 450 else 290))
				tabs.Instance.Size = UDim2.fromOffset(tabsW, 38)
				tabs.Instance.Position = UDim2.fromOffset(W - tabsW, -top + 13)
				filters.Position = UDim2.fromOffset(0, 0)
				ui.list.Position = UDim2.fromOffset(0, 34)
				ui.list.Size = UDim2.new(1, 0, 1, -34)
				ui.bList.Position = UDim2.fromOffset(0, 0)
				ui.bList.Size = UDim2.fromScale(1, 1)
				ui.empty.Position = UDim2.fromOffset(0, 40)
			else
				tabs.Instance.Size = UDim2.new(1, 0, 0, 38)
				tabs.Instance.Position = UDim2.new()
				filters.Position = UDim2.fromOffset(0, 44)
				ui.list.Position = UDim2.fromOffset(0, 78)
				ui.list.Size = UDim2.new(1, 0, 1, -78)
				ui.bList.Position = UDim2.fromOffset(0, 44)
				ui.bList.Size = UDim2.new(1, 0, 1, -44)
				ui.empty.Position = UDim2.fromOffset(0, 86)
			end
			mid.ClipsDescendants = false
			if sideBySide then
				detail.Position = UDim2.fromOffset(listW + 12, top)
				detail.Size = UDim2.new(1, -(listW + 12), 1, -top)
			else
				detail.Position = UDim2.fromOffset(0, top)
				detail.Size = UDim2.new(1, 0, 1, -top)
			end
			-- pinned action: reason left, REACT (48 tall) right
			actionBar.Size = UDim2.new(1, 0, 0, 60)
			local dW = if sideBySide then W - listW - 12 else W
			local bw = math.clamp(math.floor(dW * 0.45), 120, 200)
			ui.action.Instance.Size = UDim2.fromOffset(bw, 48)
			ui.action.Instance.AnchorPoint = Vector2.new(1, 0.5)
			ui.action.Instance.Position = UDim2.new(1, -8, 0, 32)
			ui.reason.Size = UDim2.new(1, -(bw + 28), 0, 44)
			ui.reason.AnchorPoint = Vector2.new(0, 0.5)
			ui.reason.Position = UDim2.new(0, 12, 0, 32)
			ui.reason.TextXAlignment = Enum.TextXAlignment.Left
			ui.padHint.Position = UDim2.new(1, -(bw + 8), 0, 6)
			local backH = if state.stacked then 40 else 0
			dScroll.Position = UDim2.fromOffset(0, backH)
			dScroll.Size = UDim2.new(1, 0, 1, -(60 + backH))
		end
		DnaPanel._refresh()
	end
	function impl.firstSelection(): GuiObject?
		local first = ui.rowPool.items[1]
		return if first and first.Instance.Visible then first.Instance else ui.tabs.buttons.reactions.Instance
	end

	-- gamepad: X = REACT, LB/RB = tabs, right stick = rotate the hologram
	local function bindPad(on: boolean)
		if on then
			ContextActionService:BindActionAtPriority("PF_Dna_React", function(_, st)
				if st == Enum.UserInputState.Begin and not UIRoot.modalOpen() then
					DnaPanel._act()
				end
				return Enum.ContextActionResult.Sink
			end, false, 3500, Enum.KeyCode.ButtonX)
			ContextActionService:BindActionAtPriority("PF_Dna_Tabs", function(_, st, input)
				if st == Enum.UserInputState.Begin and not UIRoot.modalOpen() then
					local nextTab = if input.KeyCode == Enum.KeyCode.ButtonR1 then "specialize" else "reactions"
					if nextTab ~= state.tab then
						state.tab = nextTab
						state.compactDetail = false
						DnaPanel._refresh()
					end
				end
				return Enum.ContextActionResult.Sink
			end, false, 3500, Enum.KeyCode.ButtonL1, Enum.KeyCode.ButtonR1)
			ContextActionService:BindActionAtPriority("PF_Dna_Rotate", function(_, _st, input)
				if holo and ui.holoOn and input.KeyCode == Enum.KeyCode.Thumbstick2 then
					local v = input.Position
					if v.Magnitude > 0.2 then
						holo:nudge(-v.X * 0.06, -v.Y * 0.03)
					end
				end
				return Enum.ContextActionResult.Pass
			end, false, 3500, Enum.KeyCode.Thumbstick2)
		else
			ContextActionService:UnbindAction("PF_Dna_React")
			ContextActionService:UnbindAction("PF_Dna_Tabs")
			ContextActionService:UnbindAction("PF_Dna_Rotate")
		end
	end

	function impl.onOpen()
		state.compactDetail = false
		state.open = true
		bindPad(true)
		syncHolo()
		-- open sequence: arcs sweep in (0.06 s stagger); reduced motion = static
		ui.ring:sweepIn()
	end
	function impl.onClose()
		state.open = false
		bindPad(false)
		syncHolo()
	end
	-- external entry (onboarding): open with a reaction pre-selected
	function DnaPanel.focusReaction(id: string?)
		state.tab = "reactions"
		state.filter = "all"
		state.selected = id
		state.compactDetail = id ~= nil
	end
	-- QA / diagnostics (Studio test hook): what the Lab currently shows
	function DnaPanel._debug(): any
		return { holoOn = ui.holoOn == true, holoParts = holo and holo.parts or 0, holoActive = holo and holo.active or false, wide = state.wide, stacked = state.stacked, selected = state.selected, tab = state.tab }
	end
	return impl
end

return DnaPanel
