--!strict
-- LoginStreak — owner: Live Gameplay. PURE daily login streak (no Instances, no clock: callers pass `now`).
-- Shared so the client can render the 14-day track; only QuestService mutates state. Unit-tested: Streak.spec.
--
-- Rules (2026-11-30, retention feature #1):
--   * a "login day" is a UTC day (00:00 UTC, same clock as the daily quests). The first time the server sees the
--     player on a new day (join, or still online at midnight) the streak advances: the day after the last one
--     -> n + 1, any gap -> n = 1.
--   * every streak day has a reward; the player claims it once that day (Quest_Action "streak"). A reward not
--     claimed that day is LOST when the day ends (owner decision 2026-11-30); the streak itself still counts logins.
--   * the reward track has CYCLE (14) days; after day 14 it starts again at day 1 while the streak count keeps
--     growing (n = 15, 16, ...). One-time cosmetics a player already owns pay DUPLICATE_CREDITS instead.
--
-- Persisted (profile.login, compact): { d = dayIndex of the last streak day, n = consecutive days,
--   c = dayIndex whose reward was paid (-1 none), best = longest streak, total = streak days counted }

local LoginStreak = {}

LoginStreak.VERSION = 1
LoginStreak.DAY_SECONDS = 86400
LoginStreak.CYCLE = 14
LoginStreak.DUPLICATE_CREDITS = 300 -- paid instead of a cosmetic the player already owns
LoginStreak.MILESTONES = { [3] = true, [7] = true, [14] = true }

export type Reward = {
	credits: number,
	xp: number?,
	materials: { [string]: number }?,
	catalysts: { [string]: number }?,
	cosmetic: string?, -- ItemCatalog.COSMETICS id, granted once (duplicates pay DUPLICATE_CREDITS)
}

-- Day 1/3/7/14 are the owner's spec (2026-11-30); the days in between are modest defaults (tunable).
LoginStreak.REWARDS = {
	[1] = { credits = 100 },
	[2] = { credits = 120 },
	[3] = { credits = 200, catalysts = { FrostSeed = 1 } },
	[4] = { credits = 140 },
	[5] = { credits = 150 },
	[6] = { credits = 170 },
	[7] = { credits = 500, materials = { CosmicCatalyst = 1 }, cosmetic = "Ring_Devoted" },
	[8] = { credits = 180 },
	[9] = { credits = 190 },
	[10] = { credits = 220, catalysts = { EmberCore = 1 } },
	[11] = { credits = 200 },
	[12] = { credits = 210 },
	[13] = { credits = 240, catalysts = { IonSpark = 1 } },
	[14] = { credits = 1000, cosmetic = "Atmosphere_Starlit" },
} :: { [number]: Reward }

local function isFinite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function int(v: any, min: number, max: number, fallback: number): number
	if not isFinite(v) then
		return fallback
	end
	return math.clamp(math.floor(v), min, max)
end

function LoginStreak.dayIndex(now: number): number
	return math.floor(now / LoginStreak.DAY_SECONDS)
end

-- position on the reward track for streak length n (1..CYCLE)
function LoginStreak.trackDay(n: number): number
	if n < 1 then
		return 1
	end
	return ((n - 1) % LoginStreak.CYCLE) + 1
end

function LoginStreak.rewardFor(n: number): Reward
	return LoginStreak.REWARDS[LoginStreak.trackDay(n)] or { credits = 100 }
end

function LoginStreak.new(): any
	return { v = LoginStreak.VERSION, d = -1, n = 0, c = -1, best = 0, total = 0 }
end

-- Repairs a stored state IN PLACE (or builds a fresh one). Never invents a streak.
function LoginStreak.reconcile(raw: any): any
	local s = if type(raw) == "table" then raw else LoginStreak.new()
	s.v = LoginStreak.VERSION
	s.d = int(s.d, -1, 1e7, -1)
	s.n = int(s.n, 0, 1e6, 0)
	s.c = int(s.c, -1, 1e7, -1)
	if s.c > s.d then
		s.c = s.d
	end
	s.best = math.max(int(s.best, 0, 1e6, 0), s.n)
	s.total = int(s.total, 0, 1e7, 0)
	return s
end

-- Brings the streak up to `now` (never backwards: a lagging server clock right at midnight changes nothing).
-- Returns changed. The reward of an earlier day that was never claimed is simply gone: nothing is paid for it
-- (owner decision 2026-11-30, replaces the first version's automatic payout).
function LoginStreak.ensure(s: any, now: number): boolean
	local today = LoginStreak.dayIndex(now)
	if today <= s.d then
		return false
	end
	if s.d >= 0 and today == s.d + 1 then
		s.n += 1
	else
		s.n = 1
	end
	s.d = today
	s.total += 1
	s.best = math.max(s.best, s.n)
	return true
end

-- Claims today's reward. Codes: OK, NO_STREAK (ensure not run for today), ALREADY_CLAIMED.
-- The caller grants the reward and calls unclaim() if the grant fails.
function LoginStreak.claim(s: any, now: number): (boolean, string, Reward?, number?)
	local today = LoginStreak.dayIndex(now)
	if s.n < 1 or s.d < today then
		return false, "NO_STREAK", nil, nil
	end
	if s.c >= s.d then
		return false, "ALREADY_CLAIMED", nil, nil
	end
	local prev = s.c
	s.c = s.d
	return true, "OK", LoginStreak.rewardFor(s.n), prev
end

function LoginStreak.unclaim(s: any, prev: number)
	s.c = prev
end

function LoginStreak.claimable(s: any): boolean
	return type(s) == "table" and s.n >= 1 and s.c < s.d
end

-- Client view (Profile_Snapshot `login`). `now` only decides whether the streak is still alive for display.
function LoginStreak.view(s: any, now: number): any
	local today = LoginStreak.dayIndex(now)
	local out: any = { streak = 0, day = 0, claimable = false, best = 0, total = 0, cycle = LoginStreak.CYCLE, nextAt = (today + 1) * LoginStreak.DAY_SECONDS, track = {} }
	if type(s) == "table" then
		local alive = s.n >= 1 and s.d >= today - 1
		out.streak = if alive then s.n else 0
		out.day = if alive then LoginStreak.trackDay(s.n) else 0
		out.claimable = LoginStreak.claimable(s) and s.d >= today
		out.claimedToday = s.n >= 1 and s.d >= today and s.c >= s.d
		out.best = s.best or 0
		out.total = s.total or 0
	end
	for day = 1, LoginStreak.CYCLE do
		local r = LoginStreak.REWARDS[day]
		table.insert(out.track, {
			day = day,
			credits = r.credits,
			materials = r.materials,
			catalysts = r.catalysts,
			cosmetic = r.cosmetic,
			milestone = LoginStreak.MILESTONES[day] == true,
		})
	end
	return out
end

return LoginStreak
