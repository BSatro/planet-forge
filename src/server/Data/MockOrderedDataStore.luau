--!strict
-- MockOrderedDataStore — owner: Live Gameplay. In-memory stand-in for an OrderedDataStore, used by
-- LeaderboardService in Studio mock mode (DataEnvironment "studio") and by Leaderboard.spec. Nothing is persisted.
-- Same surface LeaderboardService uses: GetAsync, UpdateAsync, GetSortedAsync -> pages (GetCurrentPage,
-- AdvanceToNextPageAsync, IsFinished). Values must be whole numbers, like the real store.
-- Test helpers: failNext(n) makes the next n calls error; stats() counts reads / writes.
local MockOrderedDataStore = {}
MockOrderedDataStore.__index = MockOrderedDataStore

local registry: { [string]: any } = {}

function MockOrderedDataStore.new(name: string): any
	return setmetatable({ name = name, data = {} :: { [string]: number }, fails = 0, reads = 0, writes = 0 }, MockOrderedDataStore)
end

-- One store per name for the whole server (like DataStoreService:GetOrderedDataStore).
function MockOrderedDataStore.shared(name: string): any
	local s = registry[name]
	if not s then
		s = MockOrderedDataStore.new(name)
		registry[name] = s
	end
	return s
end

function MockOrderedDataStore.resetAll()
	for _, s in registry do
		table.clear(s.data)
		s.fails, s.reads, s.writes = 0, 0, 0
	end
end

local function maybeFail(self: any)
	if self.fails > 0 then
		self.fails -= 1
		error("mock OrderedDataStore failure (" .. self.name .. ")")
	end
end

function MockOrderedDataStore:failNext(n: number)
	self.fails = math.max(0, math.floor(n))
end

function MockOrderedDataStore:stats(): { reads: number, writes: number, entries: number }
	local n = 0
	for _ in self.data do
		n += 1
	end
	return { reads = self.reads, writes = self.writes, entries = n }
end

function MockOrderedDataStore:GetAsync(key: string): number?
	maybeFail(self)
	return self.data[key]
end

-- transform(old) -> new | nil (nil cancels the write, like the real UpdateAsync).
function MockOrderedDataStore:UpdateAsync(key: string, transform: (number?) -> number?): number?
	maybeFail(self)
	local new = transform(self.data[key])
	if new ~= nil then
		assert(type(new) == "number" and new == math.floor(new), "OrderedDataStore values must be integers")
		self.data[key] = new
		self.writes += 1
	end
	return new
end

function MockOrderedDataStore:SetAsync(key: string, value: number)
	maybeFail(self)
	assert(type(value) == "number" and value == math.floor(value), "OrderedDataStore values must be integers")
	self.data[key] = value
	self.writes += 1
end

function MockOrderedDataStore:RemoveAsync(key: string)
	maybeFail(self)
	self.data[key] = nil
end

-- Sorted pages of { key, value }; ties ordered by key so results are deterministic.
function MockOrderedDataStore:GetSortedAsync(ascending: boolean, pageSize: number): any
	maybeFail(self)
	self.reads += 1
	local rows = {}
	for k, v in self.data do
		table.insert(rows, { key = k, value = v })
	end
	table.sort(rows, function(a, b)
		if a.value ~= b.value then
			return if ascending then a.value < b.value else a.value > b.value
		end
		return a.key < b.key
	end)
	local size = math.clamp(math.floor(pageSize), 1, 100)
	local chunks = {}
	for i = 1, #rows, size do
		table.insert(chunks, table.move(rows, i, math.min(i + size - 1, #rows), 1, {}))
	end
	local pages: any = { _chunks = chunks, _i = 1, IsFinished = #chunks <= 1 }
	function pages:GetCurrentPage(): { any }
		return self._chunks[self._i] or {}
	end
	function pages:AdvanceToNextPageAsync()
		if self._i < #self._chunks then
			self._i += 1
		end
		self.IsFinished = self._i >= #self._chunks
	end
	return pages
end

return MockOrderedDataStore
