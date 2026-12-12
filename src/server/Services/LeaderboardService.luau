--!strict
-- LeaderboardService — owner: Live Gameplay. Global leaderboards (retention, 2026-12-01; INTERFACES §13).
--   * Three OrderedDataStores with the exact names from LeaderboardConfig: LB_PlanetStage (highest stage ever
--     reached), LB_Reactions (reactions discovered in the Codex), LB_Credits (stats.creditsEarned, lifetime).
--     Environment follows the profiles (DataEnvironment): Studio -> in-memory MockOrderedDataStore (nothing saved);
--     live TEST -> scope "test"; PRODUCTION -> default scope "global". Entry key = profile key prefix .. userId.
--   * WRITES (server values only): an entry is written when its value GREW, after committed changes —
--     EvolutionService.StageChanged / ReactionCompleted, EconomyService.TransactionCompleted / LevelUp (economy
--     commit) and session end (ProfileService.ProfileReleasing). Never per harvest shot: a sweep every FLUSH_TICK
--     writes each player's entry at most once per WRITE_INTERVAL (60 s) per board; lifetime credits at most every
--     CREDITS_INTERVAL (5 min) while online and once more after the player leaves. UpdateAsync only ever raises an
--     entry. The request budget is checked first; a failed write is retried at the next interval. The last value
--     confirmed per board is kept in profile.leaderboard, so a rejoin does not rewrite unchanged entries.
--   * READS: each board's top FETCH_N (100) is read at most once per CACHE_SECONDS (60) per server and shared by all
--     requests; players in this server are merged in with their live values. If the store is unavailable the last
--     good list (or an empty one) is served and the problem is logged once — never an error for the player.
-- Remotes: LB_Request {requestId, key} (RemoteGuard rate limit; Action_Result ack) -> LB_Response {requestId, key,
--   ok, code, entries = {{userId, name, value, rank}} (top 10), me = {userId, name, value, rank?}, total, updatedAt,
--   source = "live" | "mock" | "stale" | "unavailable"}.
-- Studio only: ServerStorage.PF_LeaderboardHook (BindableFunction): state / seed / clear / fail / age / flush /
--   reload / peek (seed, clear, fail and peek work on the mock store only).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local DataStoreService = game:GetService("DataStoreService")
local UserService = game:GetService("UserService")

local L = require(ReplicatedStorage.PF_Shared.Config.LeaderboardConfig)
local DataEnvironment = require(script.Parent.Parent.Data.DataEnvironment)
local MockOrderedDataStore = require(script.Parent.Parent.Data.MockOrderedDataStore)
local RemoteGuard = require(script.Parent.Parent.Net.RemoteGuard)
local ProfileService = require(script.Parent.ProfileService)
local EvolutionService = require(script.Parent.EvolutionService)
local EconomyService = require(script.Parent.EconomyService)

local LeaderboardService = {}

type Pending = { value: number, written: number, last: number?, inflight: boolean, leaving: boolean }
type Cache = { list: { L.Entry }, at: number, unix: number, ok: boolean, fetching: boolean }

local envName = "studio"
local keyPrefix = "mock_u_"
local liveSource = "mock"
local stores: { [string]: any } = {}
local pending: { [number]: { [string]: Pending } } = {} -- userId -> board key -> write state
local dirty: { [Player]: boolean } = {}
local cache: { [string]: Cache } = {}
local names: { [number]: string } = {}
local loggedAt: { [string]: number } = {}
local clockOffset = 0 -- Studio tests only (PF_LeaderboardHook "age")
local responseRemote: RemoteEvent? = nil

local function now(): number
	return os.clock() + clockOffset
end

local function logOnce(tag: string, msg: string)
	local t = os.clock()
	if (loggedAt[tag] or -math.huge) + 600 <= t then
		loggedAt[tag] = t
		warn(msg)
	end
end

local function storeFor(key: string): any
	local s = stores[key]
	if not s then
		if envName == "studio" then
			s = MockOrderedDataStore.shared(key)
		else
			s = DataStoreService:GetOrderedDataStore(key, if envName == "production" then "global" else envName)
		end
		stores[key] = s
	end
	return s
end

local function budgetOk(kind: Enum.DataStoreRequestType): boolean
	if envName == "studio" then
		return true
	end
	local ok, b = pcall(DataStoreService.GetRequestBudgetForRequestType, DataStoreService, kind)
	return not ok or b > L.BUDGET_RESERVE
end

---------------------------------------------------------------------------------------------------- writes

local function entryFor(userId: number, key: string): Pending
	local u = pending[userId]
	if not u then
		u = {}
		pending[userId] = u
	end
	local e = u[key]
	if not e then
		e = { value = 0, written = 0, last = nil, inflight = false, leaving = false }
		u[key] = e
	end
	return e
end

-- Reads the player's current values from the server profile into the write queue.
local function capture(player: Player, leaving: boolean?)
	local d = ProfileService:GetData(player)
	if not d then
		return
	end
	local submitted = if type(d.leaderboard) == "table" then d.leaderboard else {}
	for _, b in L.BOARDS do
		local e = entryFor(player.UserId, b.key)
		e.written = math.max(e.written, tonumber(submitted[b.key]) or 0)
		e.value = math.max(e.value, L.valueOf(b.key, d))
		if leaving then
			e.leaving = true
		end
	end
	names[player.UserId] = player.DisplayName
end

-- Shows a confirmed value in the cached board right away (this server's players see themselves move up).
local function raiseCached(key: string, userId: number, value: number)
	local c = cache[key]
	if c then
		c.list = L.merge(c.list, { [userId] = value })
	end
end

local function write(userId: number, key: string, e: Pending)
	e.inflight = true
	local value = e.value
	local ok, err = pcall(function()
		return storeFor(key):UpdateAsync(L.entryKey(keyPrefix, userId), function(old: any): number?
			if value <= (tonumber(old) or 0) then
				return nil -- never lower an entry (another server may already have written more)
			end
			return value
		end)
	end)
	e.inflight = false
	e.last = now()
	if not ok then
		logOnce("write:" .. key, string.format("[PF][Leaderboard] %s write failed, retrying later: %s", key, tostring(err)))
		return
	end
	e.written = math.max(e.written, value)
	raiseCached(key, userId, value)
	local p = Players:GetPlayerByUserId(userId)
	local d = p and ProfileService:GetData(p)
	if p and d then
		if type(d.leaderboard) ~= "table" then
			d.leaderboard = {}
		end
		if (tonumber(d.leaderboard[key]) or 0) < value then
			d.leaderboard[key] = value
			ProfileService:MarkChanged(p, "leaderboard")
		end
	end
end

local function intervalFor(key: string, e: Pending): number
	return if key == "LB_Credits" and not e.leaving then L.CREDITS_INTERVAL else L.WRITE_INTERVAL
end

-- One sweep: starts every write that is due. Returns the threads started (BindToClose waits for them).
local function flush(): number
	local t = now()
	local started = 0
	for userId, u in pending do
		local waiting = false
		for key, e in u do
			if e.inflight then
				waiting = true
			elseif L.shouldWrite(e.value, e.written, e.last, t, intervalFor(key, e)) then
				waiting = true
				if budgetOk(Enum.DataStoreRequestType.SetIncrementSortedAsync) then
					started += 1
					task.spawn(write, userId, key, e)
				end
			elseif e.value > e.written then
				waiting = true -- grew, but its interval has not passed yet
			end
		end
		if not waiting and not Players:GetPlayerByUserId(userId) then
			pending[userId] = nil -- left and nothing more to write
		end
	end
	return started
end

---------------------------------------------------------------------------------------------------- reads

local function fetch(key: string): Cache
	local c = cache[key]
	if not c then
		c = { list = {}, at = -math.huge, unix = 0, ok = false, fetching = false }
		cache[key] = c
	end
	if c.fetching then
		local deadline = os.clock() + 8
		while c.fetching and os.clock() < deadline do
			task.wait(0.1)
		end
		return c
	end
	if now() - c.at < L.CACHE_SECONDS then
		return c
	end
	c.fetching = true
	local list: { L.Entry }? = nil
	if budgetOk(Enum.DataStoreRequestType.GetSortedAsync) then
		local ok, res = pcall(function()
			return storeFor(key):GetSortedAsync(false, L.FETCH_N):GetCurrentPage()
		end)
		if ok and type(res) == "table" then
			local rows = {}
			for _, item in res do
				local uid = L.userIdOf(item.key)
				local v = tonumber(item.value)
				if uid and v then
					table.insert(rows, { userId = uid, value = v })
				end
			end
			list = rows
		else
			logOnce("read:" .. key, string.format("[PF][Leaderboard] %s unavailable, showing the last known list: %s", key, tostring(res)))
		end
	end
	if list then
		c.list = L.ranked(list)
		c.ok = true
		c.at = now()
		c.unix = os.time()
	else
		c.ok = false
		c.at = now() - L.CACHE_SECONDS + L.RETRY_SECONDS -- try again soon, but never hammer the store
	end
	c.fetching = false
	return c
end

-- Display names: players in this server, then one batched UserService call, then GetNameFromUserIdAsync.
local function resolveNames(ids: { number })
	local missing = {}
	for _, id in ids do
		if not names[id] then
			local p = Players:GetPlayerByUserId(id)
			if p then
				names[id] = p.DisplayName
			elseif not table.find(missing, id) then
				table.insert(missing, id)
			end
		end
	end
	if #missing == 0 then
		return
	end
	local ok, infos = pcall(UserService.GetUserInfosByUserIdsAsync, UserService, missing)
	if ok and type(infos) == "table" then
		for _, info in infos do
			if type(info) == "table" and type(info.Id) == "number" then
				local n = info.DisplayName or info.Username
				if type(n) == "string" and n ~= "" then
					names[info.Id] = n
				end
			end
		end
	end
	for _, id in missing do
		if not names[id] then
			local ok2, n = pcall(Players.GetNameFromUserIdAsync, Players, id)
			names[id] = if ok2 and type(n) == "string" then n else ("Player " .. id)
		end
	end
end

local function liveValues(key: string): { [number]: number }
	local out = {}
	for _, p in ProfileService:GetLoadedPlayers() do
		local d = ProfileService:GetData(p)
		if d then
			out[p.UserId] = L.valueOf(key, d)
		end
	end
	return out
end

-- Builds the response for one player and board (top TOP_N + the player's own row). Yields (store / names).
function LeaderboardService:GetBoard(player: Player, key: string): any
	local c = fetch(key)
	local merged = L.merge(c.list, liveValues(key))
	local top = L.topFor(merged, L.TOP_N, player.UserId) -- a tied viewer is shown inside their rank group
	local ids = { player.UserId }
	for _, e in top do
		table.insert(ids, e.userId)
	end
	resolveNames(ids)
	local entries = {}
	for _, e in top do
		table.insert(entries, { userId = e.userId, name = names[e.userId], value = e.value, rank = e.rank })
	end
	local d = ProfileService:GetData(player)
	local mine = L.find(merged, player.UserId)
	local source = if c.ok then liveSource elseif #c.list > 0 then "stale" else "unavailable"
	return {
		key = key,
		ok = c.ok,
		code = if c.ok then "OK" else "UNAVAILABLE",
		entries = entries,
		me = { userId = player.UserId, name = names[player.UserId], value = if d then L.valueOf(key, d) else (mine and mine.value or 0), rank = L.ownRank(c.list, merged, player.UserId, L.FETCH_N) },
		total = #merged,
		updatedAt = if c.unix > 0 then c.unix else os.time(),
		source = source,
	}
end

---------------------------------------------------------------------------------------------------- Studio hook

local function installHook()
	if not RunService:IsStudio() then
		return
	end
	local hook = ServerStorage:FindFirstChild("PF_LeaderboardHook") or Instance.new("BindableFunction")
	hook.Name = "PF_LeaderboardHook"
	hook.Archivable = false
	;(hook :: BindableFunction).OnInvoke = function(cmd: string, arg: any): any
		local mock = envName == "studio"
		if cmd == "state" then
			local p, cs = {}, {}
			for userId, u in pending do
				local row = {}
				for key, e in u do
					row[key] = { value = e.value, written = e.written, sinceLast = if e.last then math.floor(now() - e.last) else -1, inflight = e.inflight, leaving = e.leaving }
				end
				p[tostring(userId)] = row
			end
			for key, c in cache do
				cs[key] = { n = #c.list, ok = c.ok, age = math.floor(now() - c.at) }
			end
			local st = {}
			if mock then
				for _, b in L.BOARDS do
					st[b.key] = storeFor(b.key):stats()
				end
			end
			return { env = envName, source = liveSource, pending = p, cache = cs, stores = st }
		elseif cmd == "age" then
			clockOffset += tonumber(arg) or 0
			return clockOffset
		elseif cmd == "flush" then
			return flush()
		elseif cmd == "reload" then
			for _, c in cache do
				c.at = -math.huge
			end
			return true
		end
		if not mock then
			return { error = "MOCK_ONLY" }
		end
		if cmd == "seed" and type(arg) == "table" and L.isBoard(arg.key) then
			local s = storeFor(arg.key)
			for _, row in arg.entries or {} do
				s:SetAsync(L.entryKey(keyPrefix, row[1]), math.floor(row[2]))
			end
			if cache[arg.key] then
				cache[arg.key].at = -math.huge
			end
			return #(arg.entries or {})
		elseif cmd == "clear" then
			MockOrderedDataStore.resetAll()
			table.clear(cache)
			table.clear(pending)
			return true
		elseif cmd == "fail" and type(arg) == "table" and L.isBoard(arg.key) then
			storeFor(arg.key):failNext(tonumber(arg.n) or 1)
			return true
		elseif cmd == "peek" and L.isBoard(arg) then
			return table.clone(storeFor(arg).data)
		end
		return { error = "UNKNOWN_COMMAND" }
	end
	hook.Parent = ServerStorage
end

---------------------------------------------------------------------------------------------------- lifecycle

function LeaderboardService:Init() end

function LeaderboardService:Start()
	local env = DataEnvironment.resolve()
	envName = env.name
	keyPrefix = env.keyPrefix
	liveSource = if envName == "studio" then "mock" else "live"
	ProfileService.ProfileLoaded:Connect(function(player: Player)
		capture(player)
	end)
	ProfileService.ProfileReleasing:Connect(function(player: Player)
		capture(player, true) -- session end: data is still readable here
		dirty[player] = nil
	end)
	local function mark(player: Player)
		dirty[player] = true
	end
	EvolutionService.StageChanged:Connect(mark)
	EvolutionService.ReactionCompleted:Connect(mark)
	EconomyService.TransactionCompleted:Connect(mark)
	EconomyService.LevelUp:Connect(mark)
	Players.PlayerRemoving:Connect(function(p: Player)
		dirty[p] = nil
	end)

	responseRemote = RemoteGuard.getRemote("LB_Response")
	RemoteGuard.bind("LB_Request", function(player: Player, payload: any): (boolean, string?, any?)
		local key = payload.key
		if not L.isBoard(key) then
			return false, "INVALID_PAYLOAD"
		end
		if not ProfileService:GetData(player) then
			return false, "NOT_READY"
		end
		local board = self:GetBoard(player, key)
		board.requestId = payload.requestId
		if player.Parent == Players and responseRemote then
			responseRemote:FireClient(player, board)
		end
		return true, board.code
	end)

	task.spawn(function()
		while true do
			task.wait(L.FLUSH_TICK)
			for p in dirty do
				dirty[p] = nil
				capture(p)
			end
			flush()
		end
	end)
	game:BindToClose(function()
		for _, p in ProfileService:GetLoadedPlayers() do
			capture(p, true)
		end
		flush()
		local deadline = os.clock() + 10
		repeat
			local busy = false
			for _, u in pending do
				for _, e in u do
					busy = busy or e.inflight
				end
			end
			if busy then
				task.wait(0.2)
			end
		until not busy or os.clock() > deadline
	end)
	installHook()
end

return LeaderboardService
