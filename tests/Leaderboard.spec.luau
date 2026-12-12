--!strict
-- Global leaderboard specs (pure LeaderboardConfig + MockOrderedDataStore + schema). LeaderboardService itself is
-- exercised in Play through ServerStorage.PF_LeaderboardHook (Studio mock store).
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SSS = game:GetService("ServerScriptService")
	local HttpService = game:GetService("HttpService")
	local L = ctx.require(RS.PF_Shared.Config.LeaderboardConfig)
	local ReactionRegistry = ctx.require(RS.PF_Shared.Evolution.ReactionRegistry)
	local Mock = ctx.require(SSS.PF_Server.Data.MockOrderedDataStore)
	local Schema = ctx.require(SSS.PF_Server.Data.ProfileSchema)
	local T0 = 1795392000

	local function keys(list: { any }): string
		local out = {}
		for _, e in list do
			table.insert(out, string.format("%d:%d#%d", e.userId, e.value, e.rank or 0))
		end
		return table.concat(out, " ")
	end

	it("CFG: exactly the three OrderedDataStores, top 10, write limits of at least a minute", function()
		local names = {}
		for _, b in L.BOARDS do
			table.insert(names, b.key)
			expect(L.isBoard(b.key)).toBe(true)
		end
		expect(table.concat(names, ",")).toBe("LB_PlanetStage,LB_Reactions,LB_Credits")
		expect(L.isBoard("LB_Other") or L.isBoard(nil) or L.isBoard(5)).toBe(false)
		expect(L.TOP_N).toBe(10)
		expect(L.FETCH_N >= L.TOP_N and L.FETCH_N <= 100).toBe(true) -- one GetSortedAsync page
		expect(L.WRITE_INTERVAL >= 60 and L.CREDITS_INTERVAL >= L.WRITE_INTERVAL).toBe(true)
		expect(L.CACHE_SECONDS >= 60 and L.RETRY_SECONDS > 0).toBe(true)
	end)

	it("VALUES: highest stage ever (respec keeps it), Codex discoveries, lifetime credits; junk is 0", function()
		local p = { planet = { stage = 3, stageAt = { s1 = T0, s2 = T0, s3 = T0, s4 = T0 } }, reactions = {}, stats = { creditsEarned = 12345 } }
		expect(L.valueOf("LB_PlanetStage", p)).toBe(4) -- reached 4 once, respecced to 3
		p.planet = { stage = 2, stageAt = {} }
		expect(L.valueOf("LB_PlanetStage", p)).toBe(2)
		for i = 1, 14 do
			p.reactions[ReactionRegistry.ORDER[i]] = { n = 1, d = T0 }
		end
		p.reactions[ReactionRegistry.ORDER[20]] = { n = 0 } -- tried, never discovered
		p.reactions.R99 = { n = 1, d = T0 } -- unknown id
		expect(L.valueOf("LB_Reactions", p)).toBe(14)
		expect(L.valueOf("LB_Credits", p)).toBe(12345)
		for _, junk in { 5, "x", {}, { planet = "x", reactions = 3, stats = { creditsEarned = 0 / 0 } }, { stats = { creditsEarned = -50 } } } do
			for _, b in L.BOARDS do
				expect(L.valueOf(b.key, junk)).toBe(0)
			end
		end
		expect(L.valueOf("LB_PlanetStage", nil)).toBe(0)
		expect(L.formatValue("LB_PlanetStage", 4)).toBe("Stage 4 · Advanced World")
		expect(L.formatValue("LB_Reactions", 14)).toBe("14 / " .. #ReactionRegistry.ORDER)
		expect(L.formatValue("LB_Credits", 1234567)).toBe("1,234,567")
		expect(L.formatValue("LB_Credits", 999)).toBe("999")
		expect(L.formatValue("LB_Credits", 123456)).toBe("123,456")
	end)

	it("RANKS: competition ranking, stable ties, live values only raise entries, own rank known or not", function()
		local r = L.ranked({ { userId = 1, value = 3 }, { userId = 2, value = 5 }, { userId = 3, value = 5 }, { userId = 4, value = 0 }, { userId = 5, value = 1 } })
		expect(keys(r)).toBe("2:5#1 3:5#1 1:3#3 5:1#4")
		-- live: 1 goes up to 6 (first), 3 would go DOWN to 2 (ignored), 9 is new, 8 has 0 (ignored)
		local m = L.merge(r, { [1] = 6, [3] = 2, [9] = 4, [8] = 0 })
		expect(keys(m)).toBe("1:6#1 2:5#2 3:5#2 9:4#4 5:1#5")
		expect(L.find(m, 9).rank).toBe(4)
		expect(L.find(m, 8)).toBe(nil)
		-- own rank: page not full -> exact
		expect(L.ownRank(r, m, 9, 100)).toBe(4)
		-- page full (fetchN = 4 entries) and the player is below its lowest value -> unknown
		local full = L.ranked({ { userId = 11, value = 50 }, { userId = 12, value = 40 }, { userId = 13, value = 30 }, { userId = 14, value = 20 } })
		local merged = L.merge(full, { [99] = 10 })
		expect(L.ownRank(full, merged, 99, 4)).toBe(nil)
		local merged2 = L.merge(full, { [99] = 35 })
		expect(L.ownRank(full, merged2, 99, 4)).toBe(3)
		expect(L.ownRank(full, merged2, 12345, 4)).toBe(nil) -- not on the board at all
		-- top rows for a viewer tied just past the cut (5 share #4, 4 rows shown): the viewer is shown in that group
		local tied = L.ranked({ { userId = 1, value = 4 }, { userId = 2, value = 4 }, { userId = 3, value = 3 }, { userId = 4, value = 1 }, { userId = 5, value = 1 }, { userId = 6, value = 1 } })
		expect(keys(L.topFor(tied, 4, nil))).toBe("1:4#1 2:4#1 3:3#3 4:1#4")
		expect(keys(L.topFor(tied, 4, 6))).toBe("1:4#1 2:4#1 3:3#3 6:1#4")
		expect(keys(L.topFor(tied, 4, 3))).toBe("1:4#1 2:4#1 3:3#3 4:1#4") -- already visible
		expect(keys(L.topFor(tied, 2, 6))).toBe("1:4#1 2:4#1") -- rank 4 is outside the top 2: unchanged
		expect(#L.topFor({}, 10, 1)).toBe(0)
	end)

	it("WRITES + KEYS: only grown values after the interval; entry keys round-trip per environment", function()
		expect(L.shouldWrite(3, 0, nil, 100, 60)).toBe(true) -- first write in this server
		expect(L.shouldWrite(3, 3, nil, 100, 60)).toBe(false) -- unchanged
		expect(L.shouldWrite(2, 3, nil, 100, 60)).toBe(false) -- lower: never written
		expect(L.shouldWrite(4, 3, 50, 100, 60)).toBe(false) -- 50 s since the last write
		expect(L.shouldWrite(4, 3, 40, 100, 60)).toBe(true) -- 60 s
		expect(L.shouldWrite(0, 0, nil, 100, 60)).toBe(false) -- nothing to show
		for _, prefix in { "u_", "test_u_", "mock_u_" } do
			expect(L.userIdOf(L.entryKey(prefix, 8319150623))).toBe(8319150623)
		end
		expect(L.userIdOf("u_") or L.userIdOf("abc") or L.userIdOf(5) or L.userIdOf("u_0")).toBe(nil)
		local s = L.reconcileSubmitted({ LB_PlanetStage = 3, LB_Reactions = "x", LB_Credits = 1e6 + 0.5, Other = 9, LB_Bad = -1 })
		expect(s.LB_PlanetStage == 3 and s.LB_Reactions == nil and s.LB_Credits == 1000000 and s.Other == nil).toBe(true)
	end)

	it("MOCK STORE + PERSISTENCE: max-only UpdateAsync, sorted pages, injected failures; profile map survives JSON", function()
		local store = Mock.new("LB_Test")
		local function raise(key: string, v: number): number?
			return store:UpdateAsync(key, function(old: number?): number?
				if v <= (old or 0) then
					return nil
				end
				return v
			end)
		end
		expect(raise("u_1", 3)).toBe(3)
		expect(raise("u_1", 2)).toBe(nil) -- cancelled: never lowered
		expect(store:GetAsync("u_1")).toBe(3)
		raise("u_2", 7)
		raise("u_3", 3)
		raise("u_4", 1)
		local pages = store:GetSortedAsync(false, 2)
		local first = pages:GetCurrentPage()
		expect(#first == 2 and first[1].key == "u_2" and first[2].value == 3).toBe(true)
		expect(pages.IsFinished).toBe(false)
		pages:AdvanceToNextPageAsync()
		expect(#pages:GetCurrentPage() == 2 and pages.IsFinished).toBe(true)
		store:failNext(1)
		expect(pcall(store.GetSortedAsync, store, false, 10)).toBe(false)
		expect((pcall(store.GetSortedAsync, store, false, 10))).toBe(true)
		expect(pcall(store.UpdateAsync, store, "u_5", function()
			return 1.5
		end)).toBe(false) -- values must be whole numbers
		expect(store:stats().entries).toBe(4)
		local fresh = Schema.default(T0, 1)
		expect(type(fresh.leaderboard) == "table" and next(fresh.leaderboard) == nil).toBe(true)
		local old = Schema.reconcile({ schemaVersion = 2 }, T0, 1)
		expect(type(old.leaderboard)).toBe("table")
		local p = Schema.reconcile({ schemaVersion = 2, leaderboard = { LB_PlanetStage = 4, LB_Credits = 999 } }, T0, 1)
		local back = HttpService:JSONDecode(HttpService:JSONEncode(p.leaderboard))
		local again = Schema.reconcile({ schemaVersion = 2, leaderboard = back }, T0, 1)
		expect(again.leaderboard.LB_PlanetStage == 4 and again.leaderboard.LB_Credits == 999).toBe(true)
	end)
end
