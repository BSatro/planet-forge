--!strict
-- Base Protection System specs (2026-12-07): ProtectionConfig values, level durations, newbie shield, join / grant
-- rules (never shortening), the damage policy (and that SettlementRules applies the same order), the HUD view,
-- persistence (reconcile) and the wiring (profile section, remote limit, service order, Robux placeholder).
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SSS = game:GetService("ServerScriptService")
	local PC = ctx.require(RS.PF_Shared.Config.ProtectionConfig)
	local PR = ctx.require(RS.PF_Shared.Protection.ProtectionRules)
	local SR = ctx.require(RS.PF_Shared.Settlement.SettlementRules)
	local MC = require(RS.PF_Shared.Config.MonetizationConfig)
	local NetConfig = require(SSS.PF_Server.Config.NetConfig)

	local NOW = 1_800_000_000

	it("config: 60 / 75 / 90 s, 600 s newbie, 90 s Robux, newbie only at stage 0", function()
		expect(PC.DEFAULT_DURATION).toBe(60)
		expect(PC.LEVEL5_DURATION).toBe(75)
		expect(PC.LEVEL15_DURATION).toBe(90)
		expect(PC.NEWBIE_DURATION).toBe(600)
		expect(PC.ROBUX_DURATION).toBe(90)
		expect(PC.MAX_STAGE_FOR_NEWBIE).toBe(0)
		expect(PC.LEVEL5_THRESHOLD).toBe(5)
		expect(PC.LEVEL15_THRESHOLD).toBe(15)
		expect(PC.REMOTE_REQUEST).toBe("Protection_Request")
		expect(PC.ROBUX_PRODUCT_KEY).toBe("Protection90s")
	end)

	it("durations: planet level 1-4 -> 60 s, 5-14 -> 75 s, 15+ -> 90 s (durationForStage reads the level)", function()
		for level, want in { [1] = 60, [4] = 60, [5] = 75, [14] = 75, [15] = 90, [50] = 90 } do
			expect(PR.durationFor(level)).toBe(want)
			expect(PR.durationForStage({ level = level })).toBe(want)
			expect(PR.durationForStage(level)).toBe(want)
		end
		expect(PR.durationFor(nil)).toBe(60)
		expect(PR.durationFor(0 / 0)).toBe(60)
		expect(PR.durationForStage({ stage = 4 })).toBe(60) -- stages (0..4) never reach the thresholds
	end)

	it("newbie: a brand-new stage-0 profile gets 10 minutes, cannot attack or be attacked; ends at the time or at stage 1", function()
		local s, why = PR.onJoin({ protectionUntil = 0, newbieUntil = 0 }, true, 0, 1, NOW)
		expect(why).toBe("newbie")
		expect(s.newbieUntil).toBe(NOW + 600)
		expect(s.protectionUntil).toBe(0) -- the shield is newbieUntil itself
		expect(PR.effectiveUntil(s, 0, NOW)).toBe(NOW + 600)
		expect(PR.effectiveUntil(s, 1, NOW)).toBe(0) -- leaving stage 0 ends it at once
		expect(PR.isNewbie(s, 0, NOW + 599)).toBe(true)
		expect(PR.isNewbie(s, 0, NOW + 600)).toBe(false)
		expect(PR.isNewbie(s, 1, NOW + 10)).toBe(false) -- stage 1 ends the newbie shield
		expect(PR.canAttack(s, 0, NOW + 10)).toBe(false)
		expect(PR.canBeAttacked(s, 0, NOW + 10)).toBe(false)
		expect(PR.canAttack(s, 1, NOW + 10)).toBe(true)
		local ns = PR.newbieState(s, 0, NOW)
		expect(ns.isNewbie).toBe(true)
		expect(ns.newbieUntil).toBe(NOW + 600)
		expect(ns.stage).toBe(0)
		-- new profile but already past stage 0: no newbie, the normal login protection
		local s2, why2 = PR.onJoin({ protectionUntil = 0, newbieUntil = 0 }, true, 1, 1, NOW)
		expect(why2).toBe("login")
		expect(s2.newbieUntil).toBe(0)
		expect(s2.protectionUntil).toBe(NOW + 60)
	end)

	it("login: returning players get the level's protection unless still a newbie or already protected", function()
		local base = { protectionUntil = 0, newbieUntil = 0 }
		for level, want in { [1] = 60, [5] = 75, [15] = 90 } do
			local s, why = PR.onJoin(base, false, 2, level, NOW)
			expect(why).toBe("login")
			expect(s.protectionUntil).toBe(NOW + want)
		end
		local s, why = PR.onJoin({ protectionUntil = NOW + 500, newbieUntil = 0 }, false, 2, 1, NOW)
		expect(why).toBe("kept")
		expect(s.protectionUntil).toBe(NOW + 500)
		local s2, why2 = PR.onJoin({ protectionUntil = 0, newbieUntil = NOW + 300 }, false, 0, 1, NOW)
		expect(why2).toBe("kept") -- the newbie shield from the first session still runs
		expect(s2.newbieUntil).toBe(NOW + 300)
		expect(base.protectionUntil).toBe(0) -- input not mutated
	end)

	it("grants: raid / level / stage use the level's duration, Robux 90 s, never shortening; effective end includes the newbie shield", function()
		expect(PR.computeUntil({ protectionUntil = 0 }, "raid", 1, 2, NOW)).toBe(NOW + 60)
		expect(PR.computeUntil({ protectionUntil = 0 }, "raid", 15, 2, NOW)).toBe(NOW + 90)
		expect(PR.computeUntil({ protectionUntil = 0 }, "level", 5, 2, NOW)).toBe(NOW + 75)
		expect(PR.computeUntil({ protectionUntil = 0 }, "stage", 5, 2, NOW)).toBe(NOW + 75)
		expect(PR.computeUntil({ protectionUntil = 0 }, "robux", 1, 2, NOW)).toBe(NOW + 90)
		expect(PR.computeUntil({ protectionUntil = 0 }, "other", 15, 2, NOW)).toBe(NOW + 60)
		expect(PR.computeUntil({ protectionUntil = NOW + 400 }, "raid", 1, 2, NOW)).toBe(NOW + 400) -- never shorter
		expect(PR.computeUntil({ protectionUntil = NOW + 30, newbieUntil = NOW + 500 }, "raid", 1, 0, NOW)).toBe(NOW + 60)
		expect(PR.computeUntil({ protectionUntil = NOW + 30, newbieUntil = NOW + 500 }, "newbie", 1, 0, NOW)).toBe(NOW + 30)
		expect(PR.extend(NOW + 10, NOW, 60)).toBe(NOW + 60)
		expect(PR.extend(nil, NOW, -5)).toBe(NOW)
		local st = { protectionUntil = NOW + 20, newbieUntil = NOW + 500 }
		expect(PR.effectiveUntil(st, 0, NOW)).toBe(NOW + 500)
		expect(PR.effectiveUntil(st, 1, NOW)).toBe(NOW + 20) -- newbie ended by the stage: timed protection only
		expect(PR.effectiveUntil(st, 1, NOW + 20)).toBe(0)
		expect(PR.isProtected(st, NOW + 19)).toBe(true)
		expect(PR.isProtected(st, NOW + 20)).toBe(false)
	end)

	it("damage policy: SELF, NEWBIE_PROTECTED (even in a war zone), ATTACKER_NEWBIE, PROTECTED (outside war zones), OK", function()
		local function code(p: any): string
			return (select(2, PR.damageCheck(p)))
		end
		expect(code({ attackerId = 1, ownerId = 1, ownerIsNewbie = true })).toBe("SELF")
		expect(code({ attackerId = 2, ownerId = 1, ownerIsNewbie = true, warZone = true })).toBe("NEWBIE_PROTECTED")
		expect(code({ attackerId = 2, ownerId = 1, attackerIsNewbie = true, warZone = true })).toBe("ATTACKER_NEWBIE")
		expect(code({ attackerId = 2, ownerId = 1, protected = true })).toBe("PROTECTED")
		expect(code({ attackerId = 2, ownerId = 1, protected = true, warZone = true })).toBe("OK")
		expect(code({ attackerId = 2, ownerId = 1, protected = false })).toBe("OK")
		-- SettlementRules.damageCheck (what SettlementService runs on every colony hit) gives the same answers
		local map = { SELF = "OWN_COLONY" }
		for _, selfHit in { false, true } do
			for _, ownerNewbie in { false, true } do
				for _, attackerNewbie in { false, true } do
					for _, warZone in { false, true } do
						for _, protected in { false, true } do
							local p = { attackerId = if selfHit then 1 else 2, ownerId = 1, ownerIsNewbie = ownerNewbie, attackerIsNewbie = attackerNewbie, warZone = warZone, protected = protected or ownerNewbie }
							local want = code(p)
							local _, got = SR.damageCheck({
								attackerId = p.attackerId,
								ownerId = 1,
								warZone = warZone,
								protected = p.protected,
								absolute = ownerNewbie,
								attackerBlocked = if attackerNewbie then "ATTACKER_NEWBIE" else nil,
								hp = 10,
							})
							expect(got).toBe(map[want] or want)
						end
					end
				end
			end
		end
	end)

	it("view + countdown text", function()
		local v = PR.view({ protectionUntil = NOW + 30, newbieUntil = NOW + 581 }, 0, NOW)
		expect(v.newbie).toBe(true)
		expect(v.protected).toBe(true)
		expect(v.protectedUntil).toBe(NOW + 581)
		expect(v.newbieLeft).toBe(581)
		expect(v.canAttack).toBe(false)
		expect(v.canBeAttacked).toBe(false)
		local v2 = PR.view({ protectionUntil = NOW - 1, newbieUntil = 0 }, 2, NOW)
		expect(v2.protected).toBe(false)
		expect(v2.protectedUntil).toBe(0)
		expect(v2.canAttack).toBe(true)
		expect(v2.canBeAttacked).toBe(true)
		expect(PR.formatLeft(581)).toBe("9:41")
		expect(PR.formatLeft(57.2)).toBe("0:58")
		expect(PR.formatLeft(-3)).toBe("0:00")
	end)

	it("persistence: reconcile fills defaults, floors, never negative, never more than the longest protection ahead", function()
		local e = PR.reconcile(nil, NOW)
		expect(e.protectionUntil).toBe(0)
		expect(e.newbieUntil).toBe(0)
		local r = PR.reconcile({ protectionUntil = NOW + 59.7, newbieUntil = -4, junk = 1 }, NOW)
		expect(r.protectionUntil).toBe(NOW + 59)
		expect(r.newbieUntil).toBe(0)
		expect(r.junk).toBe(nil)
		expect(PR.reconcile({ protectionUntil = NOW + 1e9, newbieUntil = 0 / 0 }, NOW).protectionUntil).toBe(NOW + 600)
		expect(PR.reconcile({ newbieUntil = "x" }, NOW).newbieUntil).toBe(0)
	end)

	it("wiring: profile section (no schema bump), remote limit, service order, Robux placeholder unlisted and off sale", function()
		local Schema = ctx.require(SSS.PF_Server.Data.ProfileSchema)
		local p = Schema.default(NOW, 1)
		expect(p.protection.protectionUntil).toBe(0)
		expect(p.protection.newbieUntil).toBe(0)
		expect(Schema.CURRENT_VERSION).toBe(2)
		expect(NetConfig.RATE_LIMITS.Protection_Request ~= nil).toBe(true)
		local main = SSS.PF_Server:FindFirstChild("Main") :: Script
		local iP = string.find(main.Source, '"ProtectionService"', 1, true)
		local iS = string.find(main.Source, '"SettlementService"', 1, true)
		expect(iP ~= nil and iS ~= nil and (iP :: number) > (iS :: number)).toBe(true)
		local prod = MC.product("Protection90s")
		expect(prod ~= nil).toBe(true)
		expect(prod.productId).toBe(nil) -- not on sale until an ID is configured
		expect(prod.listed).toBe(false)
		expect(prod.grants.protectionSeconds).toBe(PC.ROBUX_DURATION)
		expect(MC.ALLOWED_GRANTS.protectionSeconds).toBe(true)
		for _, e in MC.sortedProducts() do
			expect(e.key ~= "Protection90s").toBe(true) -- never in the store catalog
		end
		local Data = ctx.require(SSS.PF_Server.Monetization.MonetizationData)
		expect(#Data.validateConfig()).toBe(0)
	end)
end
