--!strict
-- Presenter — Galactic UI 3.1. One small client-side coordinator for feedback moments, so a single discovery no
-- longer fires a banner, a card, two toasts and a ForgeBot line on top of each other. PRESENTATION ONLY: it never
-- grants, changes or invents rewards; every text it shows comes from the caller (server-confirmed results).
--
--   * Cinematics: Presenter.begin(id, opts?) / Presenter.finish(id). While one runs, minor toasts wait and are
--     shown afterwards. opts.holdBot = true also holds ForgeBot (full-screen moments such as the EvolutionScreen;
--     the first-reaction camera showcase lets ForgeBot narrate). Every cinematic auto-finishes after `timeout`
--     seconds (default 30), so a missed finish can never hold feedback forever.
--   * Presenter.toast(text, kind, icon, opts?) — opts = { key?, group?, keep? }:
--       - "error" / "warn" toasts are critical: always shown at once, never queued or merged
--       - `key`: the same key shown within DEDUPE_S seconds is a cosmetic duplicate and is dropped
--       - while a cinematic runs (or the player is operating the harvester) other toasts queue; on release,
--         queued toasts that share a `group` merge into one line ("2 quests complete: A, B"); distinct rewards
--         keep their own toast and are paced so the 2-4 toast cap never recycles one unseen
--       - `keep` = carries a server-confirmed reward: survives the reset / teleport cleanup
--   * Presenter.claim(key) -> boolean: the first caller wins (the same formation announced by TransformationFX
--     and EvolutionScreen is shown once). Keys are existing event ids (transformation id), never invented ones.
--   * Character reset / teleport: pending non-reward toasts are dropped (they would be stale).
local Players = game:GetService("Players")
local UIRoot = require(script.Parent.UIRoot)
local UIData = require(script.Parent.UIData)

local Presenter = {}

local DEDUPE_S = 6
local PACE_S = 0.9
local CRITICAL = { error = true, warn = true }

type Item = { text: string, kind: string?, icon: string?, key: string?, group: string?, keep: boolean?, at: number }
local cinematics: { [string]: { holdBot: boolean, token: number } } = {}
local queue: { Item } = {}
local recent: { [string]: number } = {}
local claimed: { [string]: number } = {}
local seq = 0
local flushing = false
local stats = { shown = 0, queued = 0, merged = 0, deduped = 0, dropped = 0, critical = 0 }

local GROUP_FORMAT: { [string]: (items: { Item }) -> string } = {
	quest = function(items)
		local names = {}
		for _, it in items do
			local n = it.text:match("^Quest complete: (.-) —") or it.text
			table.insert(names, n)
		end
		return string.format("%d quests complete: %s — claim them in Quests%s", #items, table.concat(names, ", "), UIRoot.keyHint("Y"))
	end,
}

local function holding(): boolean
	return next(cinematics) ~= nil or UIData.isHarvesting()
end

local function show(it: Item)
	stats.shown += 1
	if it.key then
		recent[it.key] = os.clock()
	end
	UIRoot.toast(it.text, it.kind, it.icon)
end

local function flush()
	if flushing then
		return
	end
	flushing = true
	task.spawn(function()
		while #queue > 0 and not holding() do
			-- merge every queued item of the first item's group into one line
			local first = table.remove(queue, 1) :: Item
			local fmt = first.group and GROUP_FORMAT[first.group]
			if fmt then
				local same = { first }
				for i = #queue, 1, -1 do
					if queue[i].group == first.group then
						table.insert(same, 2, table.remove(queue, i) :: Item)
					end
				end
				if #same > 1 then
					stats.merged += #same - 1
					first = { text = fmt(same), kind = first.kind, icon = first.icon, group = first.group, keep = first.keep, at = first.at }
				end
			end
			show(first)
			if #queue > 0 then
				task.wait(PACE_S)
			end
		end
		flushing = false
	end)
end

function Presenter.toast(text: string, kind: string?, icon: string?, opts: any?)
	local o = opts or {}
	if type(text) ~= "string" or text == "" then
		return
	end
	local k = kind or "info"
	if CRITICAL[k] then
		stats.critical += 1
		UIRoot.toast(text, kind, icon)
		return
	end
	if o.key then
		local last = recent[o.key]
		if last and os.clock() - last < DEDUPE_S then
			stats.deduped += 1
			return
		end
		for _, q in queue do
			if q.key == o.key then
				stats.deduped += 1
				return
			end
		end
	end
	local it: Item = { text = text, kind = kind, icon = icon, key = o.key, group = o.group, keep = o.keep == true, at = os.clock() }
	if holding() or #queue > 0 then
		stats.queued += 1
		table.insert(queue, it)
		flush()
		return
	end
	show(it)
end

function Presenter.begin(id: string, opts: any?)
	seq += 1
	local my = seq
	local o = opts or {}
	cinematics[id] = { holdBot = o.holdBot == true, token = my }
	task.delay(o.timeout or 30, function()
		local c = cinematics[id]
		if c and c.token == my then
			Presenter.finish(id)
		end
	end)
end

function Presenter.finish(id: string)
	if cinematics[id] == nil then
		return
	end
	cinematics[id] = nil
	if not holding() then
		task.delay(0.35, flush) -- a beat after the screen closes
	end
end

-- true while a cinematic runs (forBot: only cinematics that also hold ForgeBot)
function Presenter.busy(forBot: boolean?): boolean
	for _, c in cinematics do
		if not forBot or c.holdBot then
			return true
		end
	end
	return false
end

function Presenter.claim(key: string): boolean
	local now = os.clock()
	local t = claimed[key]
	if t and now - t < 120 then
		return false
	end
	claimed[key] = now
	return true
end

function Presenter.clearPending(reason: string?)
	for i = #queue, 1, -1 do
		if not queue[i].keep then
			table.remove(queue, i)
			stats.dropped += 1
		end
	end
	local _ = reason
end

function Presenter.stats(): any
	local c = 0
	for _ in cinematics do
		c += 1
	end
	return { shown = stats.shown, queued = stats.queued, merged = stats.merged, deduped = stats.deduped, dropped = stats.dropped, critical = stats.critical, pending = #queue, cinematics = c, holding = holding() }
end

local inited = false
function Presenter.init()
	if inited then
		return
	end
	inited = true
	local player = Players.LocalPlayer
	local first = player.Character == nil
	player.CharacterAdded:Connect(function()
		if first then
			first = false
			return
		end
		Presenter.clearPending("respawn")
	end)
	player.OnTeleport:Connect(function(state)
		if state == Enum.TeleportState.Started then
			Presenter.clearPending("teleport")
		end
	end)
	UIData.HarvestingChanged:Connect(function(on)
		if not on then
			task.delay(0.5, flush) -- harvest session over: show what waited
		end
	end)
end

return Presenter
