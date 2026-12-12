--!strict
-- LeaderboardConfig — owner: Live Gameplay. Global leaderboards (retention, 2026-12-01; INTERFACES §13).
-- Three OrderedDataStores with EXACTLY these names: LB_PlanetStage, LB_Reactions, LB_Credits.
-- Every value is computed from the SERVER-SIDE profile by the pure functions below (shared only so the client can
-- label its rows); the client never supplies a leaderboard value. LeaderboardService does the reads and writes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage.PF_Shared
local EvolutionConfig = require(Shared.Config.EvolutionConfig)
local ReactionRegistry = require(Shared.Evolution.ReactionRegistry)

local LeaderboardConfig = {}

LeaderboardConfig.VERSION = 1
LeaderboardConfig.TOP_N = 10 -- rows sent to a client
LeaderboardConfig.FETCH_N = 100 -- entries read per board (one GetSortedAsync page); own rank is exact inside it
LeaderboardConfig.CACHE_SECONDS = 60 -- each board is read at most once a minute per server, shared by all requests
LeaderboardConfig.RETRY_SECONDS = 15 -- after a failed read, the next attempt waits this long
LeaderboardConfig.WRITE_INTERVAL = 60 -- min seconds between two writes of one player's entry on one board
LeaderboardConfig.CREDITS_INTERVAL = 300 -- lifetime credits grow constantly: at most every 5 min while online
LeaderboardConfig.FLUSH_TICK = 5 -- seconds between write sweeps
LeaderboardConfig.BUDGET_RESERVE = 5 -- requests left untouched for other systems before reading / writing
LeaderboardConfig.CLIENT_CACHE_SECONDS = 20 -- the panel reuses a board it fetched this recently (tab switching)

export type Board = { key: string, id: string, title: string, description: string, icon: string }
export type Entry = { userId: number, value: number, rank: number? }

LeaderboardConfig.BOARDS = {
	{ key = "LB_PlanetStage", id = "stage", title = "Planet Stage", icon = "planet", description = "Highest planet stage reached" },
	{ key = "LB_Reactions", id = "reactions", title = "Reactions", icon = "flask", description = "Reactions discovered in the Codex" },
	{ key = "LB_Credits", id = "credits", title = "Credits", icon = "credits", description = "Credits earned in total (lifetime)" },
} :: { Board }

LeaderboardConfig.BY_KEY = {} :: { [string]: Board }
for _, b in LeaderboardConfig.BOARDS do
	LeaderboardConfig.BY_KEY[b.key] = b
end

function LeaderboardConfig.isBoard(key: any): boolean
	return type(key) == "string" and LeaderboardConfig.BY_KEY[key] ~= nil
end

local MAX_STAGE = 0
for k in EvolutionConfig.STAGES do
	if type(k) == "number" and k > MAX_STAGE then
		MAX_STAGE = k
	end
end

local function int(v: any): number
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return 0
	end
	return math.max(0, math.floor(v))
end

-- Highest stage EVER reached: planet.stageAt keeps s1..s4 once reached (a respec does not lower it).
function LeaderboardConfig.highestStage(p: any): number
	local planet = type(p) == "table" and p.planet
	if type(planet) ~= "table" then
		return 0
	end
	local best = int(planet.stage)
	if type(planet.stageAt) == "table" then
		for k = 1, MAX_STAGE do
			if k > best and planet.stageAt["s" .. k] ~= nil then
				best = k
			end
		end
	end
	return math.min(best, MAX_STAGE)
end

-- Codex rule (same as the Codex panel and BadgesConfig): a reaction counts once it has a discovery date.
function LeaderboardConfig.discoveredReactions(p: any): number
	local codex = type(p) == "table" and p.reactions
	if type(codex) ~= "table" then
		return 0
	end
	local n = 0
	for _, id in ReactionRegistry.ORDER do
		local r = codex[id]
		if type(r) == "table" and r.d ~= nil then
			n += 1
		end
	end
	return n
end

-- Lifetime credits: EconomyService counts every positive Credits change into stats.creditsEarned.
function LeaderboardConfig.lifetimeCredits(p: any): number
	local stats = type(p) == "table" and p.stats
	return if type(stats) == "table" then int(stats.creditsEarned) else 0
end

function LeaderboardConfig.valueOf(key: string, p: any): number
	if key == "LB_PlanetStage" then
		return LeaderboardConfig.highestStage(p)
	elseif key == "LB_Reactions" then
		return LeaderboardConfig.discoveredReactions(p)
	elseif key == "LB_Credits" then
		return LeaderboardConfig.lifetimeCredits(p)
	end
	return 0
end

local function thousands(n: number): string
	local s = tostring(math.floor(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

function LeaderboardConfig.formatValue(key: string, value: number): string
	local v = int(value)
	if key == "LB_PlanetStage" then
		local st = EvolutionConfig.STAGES[v]
		return if st then string.format("Stage %d · %s", v, st.name) else ("Stage " .. v)
	elseif key == "LB_Reactions" then
		return string.format("%d / %d", v, #ReactionRegistry.ORDER)
	end
	return thousands(v)
end

-- OrderedDataStore entry key: the profile key prefix of the environment + user id ("u_123", "test_u_123", ...).
function LeaderboardConfig.entryKey(prefix: string, userId: number): string
	return prefix .. tostring(userId)
end

function LeaderboardConfig.userIdOf(key: any): number?
	if type(key) ~= "string" then
		return nil
	end
	local digits = string.match(key, "(%d+)$")
	local id = digits and tonumber(digits)
	return if id and id > 0 then id else nil
end

-- Competition ranking ("1224"): equal values share a rank. Stable: equal values keep their input order.
-- Drops entries without a user id or with a value <= 0.
function LeaderboardConfig.ranked(list: { Entry }): { Entry }
	local rows = {}
	for i, e in list do
		if type(e) == "table" and type(e.userId) == "number" and int(e.value) > 0 then
			table.insert(rows, { userId = e.userId, value = int(e.value), _i = i })
		end
	end
	table.sort(rows, function(a, b)
		if a.value ~= b.value then
			return a.value > b.value
		end
		return a._i < b._i
	end)
	local out = {}
	for i, r in rows do
		local rank = if i > 1 and r.value == rows[i - 1].value then out[i - 1].rank else i
		table.insert(out, { userId = r.userId, value = r.value, rank = rank })
	end
	return out
end

-- Merges live server values (players in this server) into a fetched list: an entry only ever goes UP.
function LeaderboardConfig.merge(list: { Entry }, live: { [number]: number }): { Entry }
	local copy = {}
	local at = {}
	for _, e in list do
		table.insert(copy, { userId = e.userId, value = e.value })
		at[e.userId] = #copy
	end
	local ids = {}
	for userId in live do
		table.insert(ids, userId)
	end
	table.sort(ids) -- deterministic order for new entries with equal values
	for _, userId in ids do
		local v = int(live[userId])
		local i = at[userId]
		if i then
			if v > copy[i].value then
				copy[i].value = v
			end
		elseif v > 0 then
			table.insert(copy, { userId = userId, value = v })
			at[userId] = #copy
		end
	end
	return LeaderboardConfig.ranked(copy)
end

function LeaderboardConfig.find(list: { Entry }, userId: number): Entry?
	for _, e in list do
		if e.userId == userId then
			return e
		end
	end
	return nil
end

-- The first n rows for one viewer. When a tie pushes the viewer just past row n although their rank is inside
-- (e.g. five players share #8), the viewer is shown first within that tie group (tie order is arbitrary anyway);
-- ranks are unchanged and the list keeps n rows.
function LeaderboardConfig.topFor(merged: { Entry }, n: number, userId: number?): { Entry }
	local out = table.move(merged, 1, math.min(n, #merged), 1, {})
	if userId == nil or #out == 0 then
		return out
	end
	for _, e in out do
		if e.userId == userId then
			return out
		end
	end
	local mine = LeaderboardConfig.find(merged, userId)
	if not mine or mine.rank ~= out[#out].rank then
		return out
	end
	local at = #out
	while at > 1 and out[at - 1].rank == mine.rank do
		at -= 1
	end
	table.insert(out, at, mine)
	table.remove(out)
	return out
end

-- The player's rank, or nil when it is not known: the fetched page was full (fetchN entries) and the player's
-- value is below its lowest entry (someone outside the page could be ahead).
function LeaderboardConfig.ownRank(fetched: { Entry }, merged: { Entry }, userId: number, fetchN: number): number?
	local mine = LeaderboardConfig.find(merged, userId)
	if not mine then
		return nil
	end
	if #fetched >= fetchN then
		local lowest = math.huge
		for _, e in fetched do
			lowest = math.min(lowest, e.value)
		end
		if mine.value < lowest then
			return nil
		end
	end
	return mine.rank
end

-- Write gating: only a value that grew, and not before `interval` seconds since this entry's last write.
function LeaderboardConfig.shouldWrite(value: number, written: number?, lastWrite: number?, now: number, interval: number): boolean
	return value > 0 and value > (written or 0) and (lastWrite == nil or now - lastWrite >= interval)
end

-- profile.leaderboard: { [boardKey] = last value the server confirmed written }. Unknown keys are dropped.
function LeaderboardConfig.reconcileSubmitted(raw: any): { [string]: number }
	local out = {}
	if type(raw) == "table" then
		for _, b in LeaderboardConfig.BOARDS do
			local v = raw[b.key]
			if type(v) == "number" and v == v and v > 0 and v < 2 ^ 53 then
				out[b.key] = math.floor(v)
			end
		end
	end
	return out
end

return LeaderboardConfig
