--!strict
-- Roblox badge specs (pure BadgesConfig + schema integration, retention feature #3). No BadgeService calls here:
-- AchievementService is exercised in Play through ServerStorage.PF_BadgeHook with a mock backend.
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SSS = game:GetService("ServerScriptService")
	local HttpService = game:GetService("HttpService")
	local BadgesConfig = ctx.require(RS.PF_Shared.Config.BadgesConfig)
	local ReactionRegistry = ctx.require(RS.PF_Shared.Evolution.ReactionRegistry)
	local EventConfig = ctx.require(RS.PF_Shared.Events.EventConfig)
	local Schema = ctx.require(SSS.PF_Server.Data.ProfileSchema)
	local T0 = 1795392000

	local function profile(stage: number, discovered: number, rifts: number): any
		local reactions = {}
		for i = 1, math.min(discovered, #ReactionRegistry.ORDER) do
			reactions[ReactionRegistry.ORDER[i]] = { n = 1, d = T0 }
		end
		return { planet = { stage = stage }, reactions = reactions, expeditions = { totalCompleted = rifts } }
	end

	it("CFG: the owner's 7 badges, unique keys, a condition or an event each, ids are 0 (placeholder) or real", function()
		local names = {}
		local keys = {}
		for _, b in BadgesConfig.BADGES do
			expect(keys[b.key] == nil).toBe(true)
			keys[b.key] = true
			table.insert(names, b.name)
			expect((b.awardCondition ~= nil) ~= (b.event ~= nil)).toBe(true)
			expect(b.badgeId == 0 or BadgesConfig.isConfigured(b.badgeId)).toBe(true)
			expect(type(b.milestone) == "string" and #b.milestone > 0).toBe(true)
		end
		expect(table.concat(names, "|")).toBe("First World Forged|Terraformer|Advanced World|Rift Master|Solar Survivor|Cosmic Collector|Week Warrior")
		expect(BadgesConfig.BY_KEY.SolarSurvivor.event).toBe("SolarStorm")
		expect(BadgesConfig.BY_KEY.WeekWarrior.event).toBe("Streak")
		expect(BadgesConfig.STREAK_DAYS).toBe(7)
		expect(BadgesConfig.COLLECTOR_REACTIONS).toBe(15)
		expect(BadgesConfig.COLLECTOR_REACTIONS <= #ReactionRegistry.ORDER).toBe(true) -- reachable
		local storm = EventConfig.EVENTS.SolarStorm.duration
		expect(BadgesConfig.SOLAR_SURVIVOR_SECONDS > 0 and BadgesConfig.SOLAR_SURVIVOR_SECONDS < storm).toBe(true) -- reachable in one storm
	end)

	it("CONDITIONS: stage 1 / 3 / 4, a completed rift, 15 Codex discoveries; junk profiles are safe", function()
		local B = BadgesConfig.BY_KEY
		local function met(key: string, p: any): boolean
			return BadgesConfig.isEarned(B[key], p, nil)
		end
		expect(met("FirstWorldForged", profile(0, 0, 0))).toBe(false)
		expect(met("FirstWorldForged", profile(1, 0, 0))).toBe(true)
		expect(met("Terraformer", profile(2, 0, 0))).toBe(false)
		expect(met("Terraformer", profile(3, 0, 0)) and met("AdvancedWorld", profile(4, 0, 0))).toBe(true)
		expect(met("AdvancedWorld", profile(3, 0, 0))).toBe(false)
		expect(met("RiftMaster", profile(0, 0, 0))).toBe(false)
		expect(met("RiftMaster", profile(0, 0, 1))).toBe(true)
		expect(met("CosmicCollector", profile(0, 14, 0))).toBe(false)
		expect(met("CosmicCollector", profile(0, 15, 0))).toBe(true)
		-- attempted but undiscovered entries and unknown ids do not count
		local p = profile(0, 14, 0)
		p.reactions[ReactionRegistry.ORDER[20]] = { n = 0 }
		p.reactions.R99 = { n = 3, d = T0 }
		expect(BadgesConfig.discoveredReactions(p)).toBe(14)
		-- event badges never pass on profile data alone
		expect(met("SolarSurvivor", profile(4, 30, 9)) or met("WeekWarrior", profile(4, 30, 9))).toBe(false)
		for _, b in BadgesConfig.BADGES do
			expect(BadgesConfig.isEarned(b, nil, nil)).toBe(false)
			for _, junk in { 5, "x", {}, { planet = "x", reactions = 3, expeditions = { totalCompleted = "9" } } } do
				expect(BadgesConfig.isEarned(b, junk, nil)).toBe(false)
			end
		end
	end)

	it("DUE: only configured, reached, not-yet-awarded badges; id 0 is a silent no-op", function()
		local maxed = profile(4, 30, 3)
		local all = { SolarSurvivor = T0, WeekWarrior = T0 }
		-- placeholder ids (0): nothing is ever due, whatever the player did
		local zero = {}
		for _, b in BadgesConfig.BADGES do
			zero[b.key] = 0
		end
		expect(#BadgesConfig.due(maxed, {}, all, zero)).toBe(0)
		-- test ids
		local ids = { FirstWorldForged = 101, Terraformer = 102, AdvancedWorld = 103, RiftMaster = 104, SolarSurvivor = 105, CosmicCollector = 106, WeekWarrior = 107 }
		local function keys(list: { any }): string
			local out = {}
			for _, b in list do
				table.insert(out, b.key)
			end
			return table.concat(out, ",")
		end
		expect(keys(BadgesConfig.due(profile(3, 2, 0), {}, {}, ids))).toBe("FirstWorldForged,Terraformer")
		expect(keys(BadgesConfig.due(profile(3, 2, 0), { ["101"] = T0 }, {}, ids))).toBe("Terraformer")
		expect(keys(BadgesConfig.due(profile(0, 0, 0), {}, { WeekWarrior = T0 }, ids))).toBe("WeekWarrior")
		expect(#BadgesConfig.due(maxed, {}, all, ids)).toBe(7)
		local awardedAll = {}
		for _, id in ids do
			awardedAll[tostring(id)] = T0
		end
		expect(#BadgesConfig.due(maxed, awardedAll, all, ids)).toBe(0)
		-- a new id for an already-awarded milestone (badge recreated on Creator Hub) is awarded again under the new id
		ids.FirstWorldForged = 201
		expect(keys(BadgesConfig.due(maxed, awardedAll, all, ids))).toBe("FirstWorldForged")
		for _, bad in { -5, 1.5, 0 / 0, math.huge, "123", true } do
			expect(BadgesConfig.isConfigured(bad)).toBe(false)
		end
		expect(BadgesConfig.isConfigured(2124567890)).toBe(true)
	end)

	it("ON PLANET + PERSISTENCE: planet range; new, old and corrupt profiles get valid badge maps that survive JSON", function()
		expect(BadgesConfig.isOnPlanet(160, 160)).toBe(true)
		expect(BadgesConfig.isOnPlanet(160 * BadgesConfig.ON_PLANET_RANGE, 160)).toBe(true)
		expect(BadgesConfig.isOnPlanet(160 * BadgesConfig.ON_PLANET_RANGE + 1, 160)).toBe(false)
		local fresh = Schema.default(T0, 1)
		expect(type(fresh.badgesAwarded) == "table" and next(fresh.badgesAwarded) == nil).toBe(true)
		expect(type(fresh.badgesEarned) == "table" and next(fresh.badgesEarned) == nil).toBe(true)
		local old = Schema.reconcile({ schemaVersion = 2 }, T0, 1)
		expect(type(old.badgesAwarded) == "table" and type(old.badgesEarned) == "table").toBe(true)
		local a = BadgesConfig.reconcileAwarded({ ["2124567890"] = T0, [55] = T0 + 1, legacy = true, ["7"] = true, ["8"] = -1, ["9"] = { 1 }, ["10"] = 0 / 0 })
		expect(a["2124567890"] == T0 and a["55"] == T0 + 1 and a["7"] == 0).toBe(true)
		expect(a.legacy == nil and a["8"] == nil and a["9"] == nil and a["10"] == nil).toBe(true)
		local e = BadgesConfig.reconcileEarned({ WeekWarrior = T0, SolarSurvivor = "x", ["bad key"] = T0, FutureBadge = T0 })
		expect(e.WeekWarrior == T0 and e.SolarSurvivor == nil and e["bad key"] == nil and e.FutureBadge == T0).toBe(true)
		local p = Schema.reconcile({ schemaVersion = 2, badgesAwarded = { ["2124567890"] = T0 }, badgesEarned = { WeekWarrior = T0 } }, T0, 1)
		local back = HttpService:JSONDecode(HttpService:JSONEncode({ a = p.badgesAwarded, e = p.badgesEarned }))
		local again = Schema.reconcile({ schemaVersion = 2, badgesAwarded = back.a, badgesEarned = back.e }, T0, 1)
		expect(again.badgesAwarded["2124567890"] == T0 and again.badgesEarned.WeekWarrior == T0).toBe(true)
	end)
end
