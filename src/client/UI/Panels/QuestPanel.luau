--!strict
-- QuestPanel — owner: Live Gameplay (on Developer A's UI kit). Daily login streak + quests (INTERFACES §11):
--   * DAILY LOGIN STREAK card (2026-11-30): streak length, the 14-day reward track (day 3 / 7 / 14 milestones),
--     today's reward and Claim (Quest_Action "streak")
--   * STARTER GOALS: one-time quests (first capture / reaction / stage-up / rift), hidden once all are claimed
--   * six daily and six weekly cards (title, what to do, progress bar, reward incl. items, Claim), reset timers
-- Reads only the Profile_Snapshot `quests` and `login` views; requests: Quest_Action "claim" / "streak".
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Kit = script.Parent.Parent.Kit
local Theme = require(Kit.Theme)
local C = require(Kit.Components)
local UIRoot = require(script.Parent.Parent.UIRoot)
local UIData = require(script.Parent.Parent.UIData)
local QuestConfig = require(ReplicatedStorage.PF_Shared.Quests.QuestConfig)
local LoginStreak = require(ReplicatedStorage.PF_Shared.Quests.LoginStreak)
local ItemCatalog = require(ReplicatedStorage.PF_Shared.Config.ItemCatalog)

local Col, Sp, S, F = Theme.Color, Theme.Space, Theme.Size, Theme.Font
local Quests = {}

local KIND_COLOR = { day = Col.Cyan, week = Col.Magenta, once = Col.Gold }
local KIND_TITLE = { day = "Daily quests", week = "Weekly quests", once = "Starter goals" }

function Quests.available(): boolean
	local r = ReplicatedStorage:FindFirstChild("PF_Remotes")
	return r ~= nil and r:FindFirstChild("Quest_Action") ~= nil
end

local function fmtLeft(sec: number): string
	sec = math.max(0, math.floor(sec))
	local d, h, m = sec // 86400, (sec % 86400) // 3600, (sec % 3600) // 60
	if d > 0 then
		return string.format("%dd %dh", d, h)
	elseif h > 0 then
		return string.format("%dh %02dm", h, m)
	end
	return string.format("%dm %02ds", m, sec % 60)
end

local function nameOf(section: string, id: string): string
	local map = if section == "materials" then ItemCatalog.MATERIALS elseif section == "catalysts" then ItemCatalog.CATALYSTS else ItemCatalog.COSMETICS
	local e = map and map[id]
	return if e and e.displayName then e.displayName else id
end

-- "+1 Frost Seed · +1 Cosmic Catalyst" (sorted, so the text is stable)
local function itemsText(materials: any?, catalysts: any?, cosmetic: string?): string
	local parts = {}
	for _, pair in { { "materials", materials }, { "catalysts", catalysts } } do
		if type(pair[2]) == "table" then
			local ids = {}
			for id in pair[2] do
				table.insert(ids, id)
			end
			table.sort(ids)
			for _, id in ids do
				table.insert(parts, string.format("+%d %s", pair[2][id], nameOf(pair[1], id)))
			end
		end
	end
	if cosmetic then
		table.insert(parts, nameOf("cosmetics", cosmetic) .. " (cosmetic)")
	end
	return table.concat(parts, " · ")
end

local function rewardText(credits: number, xp: number?, materials: any?, catalysts: any?, cosmetic: string?): string
	local t = "+" .. UIData.fmt(credits) .. " credits"
	if xp and xp > 0 then
		t ..= string.format(" · +%d XP", xp)
	end
	local extra = itemsText(materials, catalysts, cosmetic)
	if extra ~= "" then
		t ..= " · " .. extra
	end
	return t
end

function Quests.build(shell: any)
	local body: Frame = shell.Body
	local list = C.scroll({ parent = body, gap = Sp.m })
	local ui: any = { cards = { day = {}, week = {}, once = {} }, tiles = {} }
	local busy = false

	------------------------------------------------------------------------------------------------
	-- daily login streak card
	local sc = C.glass({ name = "StreakCard", variant = "card", dims = UDim2.new(1, 0, 0, 0), parent = list, order = 1 })
	sc.AutomaticSize = Enum.AutomaticSize.Y
	local sInner = C.make("Frame", { Name = "Inner", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Parent = sc }, { C.pad(Sp.m, Sp.l, Sp.m, Sp.l), C.list(Enum.FillDirection.Vertical, 6) })
	local sHead = C.make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 1, Parent = sInner })
	local sCap = C.caption("Daily login streak", sHead, 0, Col.Gold)
	sCap.Size = UDim2.new(1, -150, 0, 16)
	ui.best = C.text({ text = "", size = S.Micro, font = F.Display, color = Col.TextDim, align = Enum.TextXAlignment.Right, parent = sHead, dims = UDim2.new(0, 150, 0, 16) })
	ui.best.AnchorPoint = Vector2.new(1, 0)
	ui.best.Position = UDim2.fromScale(1, 0)
	ui.streakTitle = C.text({ text = "", size = S.Body, font = F.Bold, autoY = true, parent = sInner, order = 2 })
	ui.streakTitle.RichText = true
	local track = C.make("Frame", { Name = "Track", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 40), LayoutOrder = 3, Parent = sInner }, { C.list(Enum.FillDirection.Horizontal, 3, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center) })
	for day = 1, LoginStreak.CYCLE do
		local r = LoginStreak.REWARDS[day]
		local tile = C.make("Frame", { Name = "Day" .. day, BackgroundColor3 = Col.PanelHi, BackgroundTransparency = 0.2, Size = UDim2.new(1 / LoginStreak.CYCLE, -3, 1, 0), LayoutOrder = day, Parent = track }, { C.corner(6) })
		local stroke = C.stroke(if LoginStreak.MILESTONES[day] then Col.Gold else Col.Cyan, 0.7, if LoginStreak.MILESTONES[day] then 2 else 1)
		stroke.Parent = tile
		local num = C.text({ text = tostring(day), size = S.Micro, font = F.Display, color = Col.Text, align = Enum.TextXAlignment.Center, parent = tile, dims = UDim2.new(1, 0, 0.55, 0) })
		local hint = C.text({ text = if r.cosmetic then "★" else UIData.fmt(r.credits), size = 12, font = F.Semi, color = Col.TextDim, align = Enum.TextXAlignment.Center, parent = tile, dims = UDim2.new(1, 0, 0.4, 0) })
		hint.Position = UDim2.fromScale(0, 0.55)
		C.tooltip(tile, function()
			return string.format("Day %d: %s", day, rewardText(r.credits, r.xp, r.materials, r.catalysts, r.cosmetic))
		end)
		ui.tiles[day] = { tile = tile, stroke = stroke, num = num, hint = hint }
	end
	local sRow = C.make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 32), LayoutOrder = 4, Parent = sInner })
	ui.today = C.text({ text = "", size = S.Small, font = F.Semi, parent = sRow, dims = UDim2.new(1, -160, 1, 0) })
	ui.today.RichText = true
	ui.today.TextWrapped = true
	local function claimStreak()
		if busy then
			return
		end
		busy = true
		ui.streakBtn:setBusy(true)
		task.spawn(function()
			local ok, code, data = UIData.Profile.request("Quest_Action", { action = "streak" })
			busy = false
			ui.streakBtn:setBusy(false)
			if ok and type(data) == "table" then
				local extra = itemsText(data.materials, data.catalysts, data.cosmetic)
				UIRoot.toast(string.format("Day %d streak reward: +%s credits%s%s", data.day or 0, UIData.fmt(data.credits or 0), if extra ~= "" then " · " .. extra else "", if data.duplicate then " (cosmetic already owned: bonus credits)" else ""), "reward")
				UIRoot.sfx("reward")
			else
				UIRoot.toast("Login streak: " .. tostring(code), "error")
			end
			UIRoot.refreshOpen()
		end)
	end
	ui.streakBtn = C.button({ text = "Claim", icon = "check", style = "solid", dims = UDim2.fromOffset(150, 30), parent = sRow, onClick = claimStreak })
	ui.streakBtn.Instance.AnchorPoint = Vector2.new(1, 0.5)
	ui.streakBtn.Instance.Position = UDim2.fromScale(1, 0.5)

	ui.summary = C.text({ text = "", size = S.Small, color = Col.TextDim, autoY = true, parent = list, order = 2 })
	C.text({ text = "New quests every day at 00:00 UTC and every Monday. Finished quests you forget to claim are paid out automatically at the reset. The daily login reward must be claimed the same day: it expires at 00:00 UTC.", size = S.Small, color = Col.TextDim, autoY = true, parent = list, order = 3 })

	------------------------------------------------------------------------------------------------
	-- quest cards
	local function claim(kind: string, index: number)
		if busy then
			return
		end
		busy = true
		local card = ui.cards[kind][index]
		if card then
			card.claim:setBusy(true)
		end
		task.spawn(function()
			local ok, code, data = UIData.Profile.request("Quest_Action", { action = "claim", period = kind, index = index })
			busy = false
			if card then
				card.claim:setBusy(false)
			end
			if ok and type(data) == "table" then
				local extra = itemsText(data.materials, data.catalysts, nil)
				UIRoot.toast(string.format("Quest reward: +%s credits · +%d XP%s", UIData.fmt(data.credits), data.xp or 0, if extra ~= "" then " · " .. extra else ""), "reward")
				UIRoot.sfx("reward")
			else
				UIRoot.toast("Quest: " .. tostring(code), "error")
			end
			UIRoot.refreshOpen()
		end)
	end

	local order = 10
	for _, kind in { "once", "day", "week" } do
		local section = C.make("Frame", { Name = "Section_" .. kind, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = order, Parent = list }, { C.list(Enum.FillDirection.Vertical, Sp.m) })
		ui[kind .. "Section"] = section
		C.divider(section, 1)
		local head = C.make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 2, Parent = section })
		local cap = C.caption(KIND_TITLE[kind], head, 0, KIND_COLOR[kind])
		cap.Size = UDim2.new(1, -160, 0, 16)
		local timer = C.text({ text = "", size = S.Micro, font = F.Display, color = Col.TextDim, align = Enum.TextXAlignment.Right, parent = head, dims = UDim2.new(0, 160, 0, 16) })
		timer.AnchorPoint = Vector2.new(1, 0)
		timer.Position = UDim2.fromScale(1, 0)
		ui[kind .. "Timer"] = timer
		local count = if kind == "once" then #(QuestConfig.ORDER.once or {}) else QuestConfig.COUNT[kind]
		for i = 1, count do
			local card = C.glass({ name = "QuestCard", variant = "card", dims = UDim2.new(1, 0, 0, 0), parent = section, order = 2 + i })
			card.AutomaticSize = Enum.AutomaticSize.Y
			local inner = C.make("Frame", { Name = "Inner", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Parent = card }, { C.pad(Sp.m, Sp.l, Sp.m, Sp.l), C.list(Enum.FillDirection.Vertical, 5) })
			local title = C.text({ text = "", size = S.Body, font = F.Bold, autoY = true, parent = inner, order = 1 })
			local detail = C.text({ text = "", size = S.Small, color = Col.TextDim, autoY = true, parent = inner, order = 2 })
			local bar = C.bar({ color = KIND_COLOR[kind], height = 6, parent = inner, order = 3 })
			local row = C.make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 32), LayoutOrder = 4, Parent = inner })
			local info = C.text({ text = "", size = S.Small, font = F.Semi, parent = row, dims = UDim2.new(1, -150, 1, 0) })
			info.RichText = true
			info.TextWrapped = true
			local k, idx = kind, i
			local btn = C.button({ text = "Claim", icon = "check", style = "solid", dims = UDim2.fromOffset(140, 30), parent = row, onClick = function()
				claim(k, idx)
			end })
			btn.Instance.AnchorPoint = Vector2.new(1, 0.5)
			btn.Instance.Position = UDim2.fromScale(1, 0.5)
			ui.cards[kind][i] = { card = card, title = title, detail = detail, bar = bar, info = info, claim = btn }
		end
		order += 10
	end
	ui.empty = C.text({ text = "Quests are loading…", size = S.Small, color = Col.TextDim, autoY = true, parent = list, order = 4 })

	------------------------------------------------------------------------------------------------
	local impl: any = {}
	local function fillStreak(l: any, nowT: number)
		if not l then
			ui.streakTitle.Text = "Login streak loading…"
			ui.today.Text = ""
			ui.streakBtn:setEnabled(false, "")
			return
		end
		ui.best.Text = if (l.best or 0) > 0 then string.format("BEST %d DAY%s", l.best, if l.best == 1 then "" else "S") else ""
		ui.streakTitle.Text = if (l.streak or 0) > 0
			then string.format("<font color=\"#%s\">%d-day streak</font>  ·  reward day %d of %d", Col.Gold:ToHex(), l.streak, l.day, l.cycle or LoginStreak.CYCLE)
			else "Log in every day to build a streak — rewards grow up to day 14."
		for day, t in ui.tiles do
			local past = (l.day or 0) > 0 and day < l.day
			local current = day == l.day
			local done = past or (current and l.claimedToday)
			t.tile.BackgroundColor3 = if current then Col.Gold elseif done then Col.Cyan else Col.PanelHi
			t.tile.BackgroundTransparency = if current then 0.1 elseif done then 0.45 else 0.2
			t.num.TextColor3 = if current then Col.Navy else Col.Text
			t.hint.TextColor3 = if current then Col.Navy else Col.TextDim
		end
		local r = LoginStreak.REWARDS[if (l.day or 0) > 0 then l.day else 1]
		local rText = rewardText(r.credits, r.xp, r.materials, r.catalysts, r.cosmetic)
		if l.claimable then
			ui.today.Text = string.format("Today: <font color=\"#%s\">%s</font>  ·  expires in %s", Col.Gold:ToHex(), rText, fmtLeft((l.nextAt or 0) - nowT))
			ui.streakBtn:setIcon("star") -- QA D10: same glyph language as quest cards (star = claim, check = claimed)
			ui.streakBtn:setText(string.format("Claim day %d", l.day))
			ui.streakBtn:setEnabled(not busy, "")
		elseif l.claimedToday then
			ui.today.Text = string.format("Claimed today. Next reward in %s", fmtLeft((l.nextAt or 0) - nowT))
			ui.streakBtn:setIcon("check")
			ui.streakBtn:setText("Claimed")
			ui.streakBtn:setEnabled(false, "Come back tomorrow")
		else
			ui.today.Text = "Your streak updates when you join on a new day."
			ui.streakBtn:setIcon("timer")
			ui.streakBtn:setText("Claim")
			ui.streakBtn:setEnabled(false, "Nothing to claim yet")
		end
	end

	local function fill()
		local snap = UIData.snapshot()
		local q = snap and snap.quests
		local nowT = workspace:GetServerTimeNow()
		fillStreak(snap and snap.login, nowT)
		ui.empty.Visible = q == nil or q.day == nil
		if not q then
			return
		end
		local ready = 0
		for _, kind in { "once", "day", "week" } do
			local v = q[kind]
			ui[kind .. "Timer"].Text = if v and (v.endsAt or 0) > 0 then "RESETS IN " .. string.upper(fmtLeft(v.endsAt - nowT)) else ""
			local open = 0
			for i, card in ui.cards[kind] do
				local e = v and v.list[i]
				card.card.Visible = e ~= nil and not (kind == "once" and e.claimed)
				if e then
					if not e.claimed then
						open += 1
					end
					card.title.Text = e.title
					card.detail.Text = e.detail
					card.bar:set(e.progress / math.max(1, e.target))
					card.info.Text = string.format("%s / %s   <font color=\"#%s\">%s</font>", UIData.fmt(e.progress), UIData.fmt(e.target), Col.Gold:ToHex(), rewardText(e.credits, e.xp, e.materials, e.catalysts, nil))
					-- Galactic 3.0: each state has its own glyph (check = done, timer = still running)
					if e.claimed then
						card.claim:setIcon("check")
						card.claim:setText("Claimed")
						card.claim:setEnabled(false, "Already claimed")
					elseif e.complete then
						ready += 1
						card.claim:setIcon("star")
						card.claim:setText("Claim")
						card.claim:setEnabled(not busy, "")
					else
						card.claim:setIcon("timer")
						card.claim:setText("In progress")
						card.claim:setEnabled(false, "Finish the quest first")
					end
				end
			end
			if kind == "once" then
				ui.onceSection.Visible = open > 0 -- starter goals disappear once every one is claimed
			end
		end
		-- one truthful line: what is waiting right now, then the lifetime count of claimed quests
		local done = q.claimed or 0
		ui.summary.Text = (if ready > 0 then string.format("%d quest%s ready to claim  ·  ", ready, if ready == 1 then "" else "s") else "")
			.. string.format("%d quest%s claimed so far", done, if done == 1 then "" else "s")
	end
	impl.refresh = fill
	local isOpen = false
	function impl.onOpen()
		isOpen = true
		task.spawn(function()
			while isOpen do
				pcall(fill) -- timers tick once per second while the panel is open
				task.wait(1)
			end
		end)
	end
	function impl.onClose()
		isOpen = false
	end
	function impl.firstSelection(): GuiObject?
		-- QA D12: `enabled` (set by setEnabled) is the real state; Instance.Active never changes
		if ui.streakBtn.enabled then
			return ui.streakBtn.Instance
		end
		for _, kind in { "once", "day", "week" } do
			for _, card in ui.cards[kind] do
				if card.card.Visible and card.claim.enabled then
					return card.claim.Instance
				end
			end
		end
		return ui.cards.day[1] and ui.cards.day[1].claim.Instance
	end
	return impl
end

return Quests
