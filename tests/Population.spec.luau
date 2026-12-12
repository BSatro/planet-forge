--!strict
-- Population specs (God-Creator view, 2026-12-12): PopulationConfig bands, DNA capacity (the stage ladder's DNA
-- gates + Life / Water fill), logistic growth and slow decline, building count, DNA themes, raids, and the card view.
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local P = ctx.require(RS.PF_Shared.Config.PopulationConfig)
	local Stage = ctx.require(RS.PF_Shared.Config.SettlementStageConfig)
	local V = ctx.require(RS.PF_Shared.Settlement.SettlementView)
	local FULL = { Temperature = 50, Water = 100, Life = 100, CosmicEnergy = 100 }

	it("bands: the brief's thresholds map population to stages, both ways", function()
		local cases = { { 1, "LoneSurvivor" }, { 10, "LoneSurvivor" }, { 11, "Hamlet" }, { 50, "Hamlet" }, { 51, "Village" }, { 200, "Village" }, { 201, "Town" }, { 1000, "Town" }, { 1001, "City" }, { 5000, "City" }, { 5001, "Metropolis" }, { 20000, "Metropolis" }, { 20001, "Province" }, { 50000, "Province" } }
		for _, c in cases do
			expect(P.stageFor(c[1])).toBe(c[2])
		end
		for _, id in Stage.ORDER do
			expect(P.stageFor(math.max(1, P.bandLow(id)))).toBe(id)
			expect(P.stageFor(P.bandTop(id))).toBe(id)
		end
		expect(P.bandTop("Province")).toBe(P.MAX)
		expect(P.bandTop("Hamlet")).toBe(50)
	end)

	it("capacity: the stage ladder's DNA gates decide the band, Life + Water fill it", function()
		expect(P.unlockedStage({})).toBe("LoneSurvivor")
		expect(P.unlockedStage({ Life = 10, Water = 5 })).toBe("Hamlet")
		expect(P.unlockedStage({ Life = 30, Water = 20 })).toBe("Village")
		expect(P.unlockedStage({ Life = 60, Water = 45, CosmicEnergy = 10 })).toBe("Town")
		expect(P.unlockedStage({ Life = 60, Water = 45 })).toBe("Village") -- CE missing: Town stays locked
		expect(P.unlockedStage(FULL)).toBe("Province")
		expect(P.unlockedStage({ Life = 100, Water = 100, CosmicEnergy = 80 })).toBe("Metropolis")
		-- capacity always lands inside the unlocked band, and grows with Life + Water there
		for _, dna in { {}, { Life = 10, Water = 5 }, { Life = 30, Water = 20 }, { Life = 60, Water = 45, CosmicEnergy = 10 }, FULL } do
			local cap = P.capacity(dna)
			expect(P.stageFor(cap)).toBe(P.unlockedStage(dna))
		end
		expect(P.capacity({ Life = 40, Water = 40 }) > P.capacity({ Life = 30, Water = 20 })).toBe(true)
		expect(P.capacity(FULL)).toBe(P.MAX)
		expect(P.capacity({}) >= 1).toBe(true)
	end)

	it("growth: logistic up to capacity, faster with more Life, slow decline above it, bounded", function()
		local cap = P.capacity(FULL)
		local p, t = 1, 0
		while p < 20001 and t < 3600 do
			p = P.step(p, cap, FULL, 1)
			t += 1
		end
		expect(p >= 20001).toBe(true)
		expect(t < 1200).toBe(true) -- Province within 20 minutes online at full DNA
		expect(t > 120).toBe(true) -- but not instantly
		local lowLife = { Life = 10, Water = 100 }
		expect(P.step(5, 1000, FULL, 1) - 5 > P.step(5, 1000, lowLife, 1) - 5).toBe(true)
		expect(P.step(100, 100, FULL, 1)).toBe(100) -- at capacity: stable
		expect(P.step(99.9, 100, FULL, 100)).toBe(100) -- never overshoots
		local down = P.step(5000, 100, FULL, 1)
		expect(down < 5000 and down > 4900).toBe(true) -- 1 % of the excess per second
		expect(P.step(100.02, 100, FULL, 1)).toBe(100) -- small excess: minimum rate, stops at capacity
		expect(P.step(0 / 0, 100, FULL, 1) >= 1).toBe(true)
		expect(P.growthPerSecond(50, 100, FULL) > 0).toBe(true)
		expect(P.growthPerSecond(200, 100, FULL) < 0).toBe(true)
	end)

	it("buildings: one per sqrt(population), at least 1, capped; themes follow DNA; raids drop one band", function()
		expect(P.buildingCount(1)).toBe(1)
		expect(P.buildingCount(11)).toBe(3)
		expect(P.buildingCount(1000)).toBe(32)
		expect(P.buildingCount(50000)).toBe(P.MAX_BUILDINGS)
		local last = 0
		for p = 1, 50000, 97 do
			local n = P.buildingCount(p)
			expect(n >= last).toBe(true)
			last = n
		end
		-- themes: index 1 is always a home; deterministic; a dominant DNA dominates
		expect(P.themeFor(FULL, 5, 1)).toBe("home")
		expect(P.themeFor(FULL, 5, 17)).toBe(P.themeFor(FULL, 5, 17))
		local counts = { home = 0, water = 0, life = 0, energy = 0, heat = 0 }
		local waterWorld = { Water = 100, Life = 0, CosmicEnergy = 0, Temperature = 0 }
		for i = 2, 400 do
			local t = P.themeFor(waterWorld, 9, i)
			counts[t] += 1
		end
		expect(counts.water > counts.life + counts.energy + counts.heat).toBe(true)
		expect(counts.home > 150 and counts.home < 330).toBe(true) -- about 60 % homes
		-- raids
		expect(P.afterRaid(300)).toBe(200) -- Town -> top of Village
		expect(P.stageFor(P.afterRaid(20001))).toBe("Metropolis")
		expect(P.afterRaid(8)).toBe(4) -- Lone Survivor halves
		expect(P.afterRaid(1)).toBe(1)
		local nxt, at, prog = P.progressToNext(126)
		expect(nxt).toBe("Town")
		expect(at).toBe(201)
		expect(prog).toBeNear((126 - 51) / (201 - 51))
		expect((P.progressToNext(30000))).toBe(nil)
	end)

	it("card: population, growth line and next stage 'at N people' replace the advance button", function()
		local base = { loaded = true, onOwnPlanet = true, stage = "Village", hp = 100, maxHp = 100, dna = { Life = 40, Water = 30 }, credits = 0, materials = {} }
		local function d(over: any): any
			local c = table.clone(base)
			for k, x in over do
				c[k] = x
			end
			return V.describe(c)
		end
		local v = d({ population = 126, capacity = 140, growth = 2.4 })
		expect(v.automatic).toBe(true)
		expect(v.popText).toBe("pop. 126")
		expect(v.canAdvance).toBe(false)
		expect(v.reason).toBe("AUTOMATIC")
		expect(v.next.popText).toBe("at 201 people")
		expect(v.next.progressText).toBe("50%")
		expect(v.next.capped).toBe(true) -- DNA allows only 140: raise it to reach Town
		expect(v.growthText:find("Growing +2.4 people/s", 1, true) ~= nil).toBe(true)
		expect(v.growthText:find("DNA allows 140", 1, true) ~= nil).toBe(true)
		expect(d({ population = 140, capacity = 140, growth = 0 }).growthText).toBe("Stable · DNA allows 140 people")
		expect(d({ population = 300, capacity = 140, growth = -1.6 }).growthText:find("Shrinking", 1, true) ~= nil).toBe(true)
		expect(d({ population = 30000, capacity = 50000, growth = 5, stage = "Province" }).next).toBe(nil)
		expect(d({}).automatic).toBe(nil) -- no population in the context: the legacy view
	end)

	it("scale: every look and theme builds at most 1 stud (brief), on a planet of at most 80 studs radius", function()
		local WorldLayout = ctx.require(RS.PF_Shared.Config.WorldLayout)
		expect(WorldLayout.PLANET_RADIUS <= 80).toBe(true)
		expect(P.BUILDING_MAX <= 1 and P.LANDMARK_MAX <= 1).toBe(true)
		local SSS = game:GetService("ServerScriptService")
		local Col = ctx.require(SSS.PF_Server.World.ColonyBuilder) :: any
		local L = ctx.require(RS.PF_Shared.Settlement.SettlementLayout)
		local sites = L.growthSites(3, 10)
		local themes = { "home", "water", "life", "energy", "heat", "home", "water", "life", "energy", "heat" }
		for _, look in { "barren", "hamlet", "village", "town", "city", "metropolis", "province" } do
			local m = Col.build(look, sites, { ownerName = "Spec", stageName = look, population = 10, hp = 1, maxHp = 1, seed = 3 }, themes)
			local n = 0
			for _, b in m:GetChildren() do
				if b:IsA("Model") then
					n += 1
					local e = b:GetExtentsSize()
					local mx = math.max(e.X, e.Y, e.Z)
					if mx > 1.0 + 1e-3 then
						error(string.format("%s %s (%s) is %.3f studs", look, b.Name, tostring(b:GetAttribute("Theme")), mx))
					end
				end
			end
			expect(n).toBe(10)
			m:Destroy()
		end
	end)
end
