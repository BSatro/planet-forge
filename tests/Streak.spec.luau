--!strict
-- Daily login streak specs (pure LoginStreak + catalog / schema integration). No clock, no Instances.
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SSS = game:GetService("ServerScriptService")
	local LoginStreak = ctx.require(RS.PF_Shared.Quests.LoginStreak)
	local ItemCatalog = ctx.require(RS.PF_Shared.Config.ItemCatalog)
	local EconomyConfig = ctx.require(RS.PF_Shared.Config.EconomyConfig)
	local Schema = ctx.require(SSS.PF_Server.Data.ProfileSchema)
	local DAY = 86400
	local T0 = 1795392000 + 3600 -- 2026-11-23 01:00 UTC
	local D0 = LoginStreak.dayIndex(T0)

	it("CFG: 14 reward days, the owner's day 1/3/7/14 values, real catalog ids, Streak reason", function()
		expect(LoginStreak.CYCLE).toBe(14)
		expect(EconomyConfig.REASONS.Streak).toBe(true)
		for day = 1, LoginStreak.CYCLE do
			local r = LoginStreak.REWARDS[day]
			expect(r ~= nil and r.credits > 0).toBe(true)
			for id in r.materials or {} do
				expect(ItemCatalog.MATERIALS[id] ~= nil).toBe(true)
			end
			for id in r.catalysts or {} do
				expect(ItemCatalog.CATALYSTS[id] ~= nil).toBe(true)
			end
			if r.cosmetic then
				local c = ItemCatalog.COSMETICS[r.cosmetic]
				expect(c ~= nil and ItemCatalog.EQUIPPABLE_CATEGORIES[c.category] == true).toBe(true)
				expect(c.premium ~= true).toBe(true) -- a streak reward is never a paid item
			end
		end
		local R = LoginStreak.REWARDS
		expect(R[1].credits).toBe(100)
		expect(R[3].credits == 200 and R[3].catalysts and R[3].catalysts.FrostSeed == 1).toBe(true)
		expect(R[7].credits == 500 and R[7].materials and R[7].materials.CosmicCatalyst == 1 and R[7].cosmetic ~= nil).toBe(true)
		expect(R[14].credits == 1000 and R[14].cosmetic ~= nil).toBe(true)
	end)

	it("ADVANCE: first join starts at 1, same day changes nothing, next day +1, a gap resets, never backwards", function()
		local s = LoginStreak.reconcile(nil)
		expect(LoginStreak.ensure(s, T0)).toBe(true)
		expect(s.n == 1 and s.d == D0 and s.total == 1).toBe(true)
		expect(LoginStreak.ensure(s, T0 + 5000)).toBe(false)
		LoginStreak.claim(s, T0)
		LoginStreak.ensure(s, T0 + DAY)
		expect(s.n).toBe(2)
		LoginStreak.claim(s, T0 + DAY)
		-- lagging server clock right after midnight: nothing moves
		expect(LoginStreak.ensure(s, T0 - 10)).toBe(false)
		expect(s.n == 2 and s.d == D0 + 1).toBe(true)
		-- skip a day -> reset
		LoginStreak.ensure(s, T0 + 3 * DAY)
		expect(s.n == 1 and s.d == D0 + 3 and s.best == 2 and s.total == 3).toBe(true)
	end)

	it("CLAIM: once per day, needs today's streak, unclaim restores on a failed grant", function()
		local s = LoginStreak.reconcile(nil)
		expect(select(2, LoginStreak.claim(s, T0))).toBe("NO_STREAK")
		LoginStreak.ensure(s, T0)
		local ok, code, r, prev = LoginStreak.claim(s, T0 + 10)
		expect(ok and code == "OK" and r and r.credits == 100).toBe(true)
		expect(select(2, LoginStreak.claim(s, T0 + 20))).toBe("ALREADY_CLAIMED")
		LoginStreak.unclaim(s, prev :: number)
		expect(LoginStreak.claimable(s)).toBe(true)
		expect((LoginStreak.claim(s, T0 + 30))).toBe(true)
		-- yesterday's streak but today not seen yet -> must ensure first
		expect(select(2, LoginStreak.claim(s, T0 + DAY))).toBe("NO_STREAK")
	end)

	it("LOST: an unclaimed day's reward is gone when the next day starts, the streak still counts the login", function()
		local s = LoginStreak.reconcile(nil)
		LoginStreak.ensure(s, T0) -- day 1, never claimed
		expect(LoginStreak.claimable(s)).toBe(true)
		expect(LoginStreak.ensure(s, T0 + DAY)).toBe(true) -- returns only "changed": nothing to pay out
		expect(s.n == 2 and s.c == -1).toBe(true)
		-- today's claim pays day 2 only; day 1 is not paid late
		local ok, _, r = LoginStreak.claim(s, T0 + DAY + 10)
		expect(ok and r ~= nil and r.credits == LoginStreak.REWARDS[2].credits).toBe(true)
		expect(select(2, LoginStreak.claim(s, T0 + DAY + 20))).toBe("ALREADY_CLAIMED")
		-- skip days: reset to 1, still nothing paid for the missed days, and the new day is claimable
		LoginStreak.ensure(s, T0 + 5 * DAY)
		expect(s.n == 1 and LoginStreak.claimable(s)).toBe(true)
		local v = LoginStreak.view(s, T0 + 5 * DAY)
		expect(v.claimable == true and v.day == 1).toBe(true)
		-- a claimable day that ends unclaimed is no longer claimable on the next day until ensure runs
		expect(LoginStreak.view(s, T0 + 6 * DAY).claimable).toBe(false)
	end)

	it("CYCLE: after day 14 the track restarts at day 1 while the streak keeps counting", function()
		local s = LoginStreak.reconcile(nil)
		for i = 0, 15 do
			LoginStreak.ensure(s, T0 + i * DAY)
			LoginStreak.claim(s, T0 + i * DAY)
		end
		expect(s.n).toBe(16)
		expect(LoginStreak.trackDay(s.n)).toBe(2)
		expect(LoginStreak.trackDay(14)).toBe(14)
		expect(LoginStreak.trackDay(15)).toBe(1)
		expect(LoginStreak.rewardFor(15).credits).toBe(LoginStreak.REWARDS[1].credits)
		expect(s.best).toBe(16)
	end)

	it("VIEW + PERSISTENCE: snapshot view states; new, old and corrupt profiles get a valid login section", function()
		local s = LoginStreak.reconcile(nil)
		LoginStreak.ensure(s, T0)
		local v = LoginStreak.view(s, T0)
		expect(v.claimable == true and v.streak == 1 and v.day == 1 and #v.track == 14).toBe(true)
		LoginStreak.claim(s, T0)
		v = LoginStreak.view(s, T0)
		expect(v.claimable == false and v.claimedToday == true).toBe(true)
		expect(LoginStreak.view(s, T0 + 2 * DAY).streak).toBe(0) -- a missed day shows the streak as broken
		local fresh = Schema.default(T0, 1)
		expect(type(fresh.login) == "table" and fresh.login.n == 0 and fresh.login.d == -1).toBe(true)
		local old = Schema.reconcile({ schemaVersion = 2 }, T0, 1)
		expect(old.login.n == 0 and old.login.c == -1).toBe(true)
		local junk = LoginStreak.reconcile({ d = "x", n = -4, c = 99999, best = 0 / 0 })
		expect(junk.d == -1 and junk.n == 0 and junk.c == -1 and junk.best == 0).toBe(true)
	end)
end
