--!strict
-- QuestNotifier — owner: Live Gameplay. Small, non-intrusive quest feedback from the Profile_Snapshot `quests` view:
--   * a toast when a quest becomes complete ("claim it in Quests (Y)")
--   * one toast per session at join if rewards are waiting
--   * a toast when the daily login-streak reward becomes claimable (join, or a new day while online; 2026-11-30)
-- The dock badge (Hud) shows the number of claimable quests (+1 for an unclaimed streak reward).
local Kit = script.Parent.Kit
local _Theme = require(Kit.Theme)
local UIRoot = require(script.Parent.UIRoot)
local UIData = require(script.Parent.UIData)
-- Galactic UI 3.1: quest feedback goes through the presentation coordinator (merged while a reward moment or a
-- harvest session runs) and only names the Y key where a keyboard exists
local Presenter = require(script.Parent.Presenter)

local QuestNotifier = {}
local known: { [string]: boolean }? = nil -- "day:D_Capture" -> complete, from the previous snapshot
local streakSeen: number? = nil -- login-streak day index whose "reward ready" toast was shown

local function scan(q: any): { [string]: { title: string, complete: boolean } }
	local out = {}
	for _, kind in { "once", "day", "week" } do
		local v = q[kind]
		for _, e in (v and v.list) or {} do
			out[kind .. ":" .. e.id] = { title = e.title, complete = e.complete and not e.claimed }
		end
	end
	return out
end

local function streakToast(snap: any)
	local l = snap and snap.login
	if type(l) ~= "table" or not l.claimable then
		return
	end
	local dayKey = math.floor((l.nextAt or 0) / 86400) -- one toast per streak day
	if streakSeen == dayKey then
		return
	end
	streakSeen = dayKey
	Presenter.toast(string.format("Daily reward ready: %d-day streak (reward day %d of %d) — claim it in Quests%s before 00:00 UTC", l.streak or 1, l.day or 1, l.cycle or 14, UIRoot.keyHint("Y")), "reward", "star", { key = "streak:" .. tostring(dayKey), keep = true })
end

local function onChanged()
	local snap = UIData.snapshot()
	pcall(streakToast, snap)
	local q = snap and snap.quests
	if not q or not q.day then
		return
	end
	local now = scan(q)
	if known == nil then
		known = {}
		if (q.claimable or 0) > 0 then
			Presenter.toast(string.format("%d quest reward%s waiting — open Quests%s", q.claimable, if q.claimable == 1 then " is" else "s are", UIRoot.keyHint("Y")), "reward", "objective", { keep = true })
		end
	else
		for key, e in now do
			if e.complete and not (known :: any)[key] then
				Presenter.toast("Quest complete: " .. e.title .. " — claim it in Quests" .. UIRoot.keyHint("Y"), "success", "check", { key = "quest:" .. key, group = "quest", keep = true })
			end
		end
	end
	local k = {}
	for key, e in now do
		k[key] = e.complete
	end
	known = k
end

function QuestNotifier.init(_deps: any?)
	UIData.Changed:Connect(function()
		local ok, err = pcall(onChanged)
		if not ok then
			warn("[PF][Quests] notifier: " .. tostring(err))
		end
	end)
	task.defer(onChanged)
end

return QuestNotifier
