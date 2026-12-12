--!strict
-- Lava specs (God-Creator view, 2026-12-12): LavaConfig tiers from Temperature, growing feature counts and volcano
-- size, rebuild buckets, deterministic surface sites clear of the pole zones and the colony, and the builder output.
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SSS = game:GetService("ServerScriptService")
	local LC = ctx.require(RS.PF_Shared.Config.LavaConfig)
	local L = ctx.require(RS.PF_Shared.Settlement.SettlementLayout)
	local WorldLayout = require(RS.PF_Shared.Config.WorldLayout)

	it("tiers: 0-20 none, 21-40 cracks, 41-60 pools, 61-80 cones, 81-100 massive", function()
		local cases = { { 0, "none" }, { 20, "none" }, { 21, "cracks" }, { 40, "cracks" }, { 41, "pools" }, { 60, "pools" }, { 61, "cones" }, { 80, "cones" }, { 81, "massive" }, { 100, "massive" }, { -5, "none" }, { 250, "massive" } }
		for _, c in cases do
			expect(LC.tierFor(c[1])).toBe(c[2])
		end
		expect(LC.tierFor(nil)).toBe("none")
		expect(LC.bucket(57)).toBe(55)
		expect(LC.bucket(100)).toBe(100)
	end)

	it("features: each tier adds its feature, counts and volcano size grow with temperature", function()
		local f0, f30, f50, f70, f90, f100 = LC.features(10), LC.features(30), LC.features(50), LC.features(70), LC.features(90), LC.features(100)
		expect(f0.cracks + f0.pools + f0.cones + f0.massive).toBe(0)
		expect(f30.cracks > 0 and f30.pools == 0).toBe(true)
		expect(f50.pools > 0 and f50.cones == 0).toBe(true)
		expect(f70.cones > 0 and f70.massive == 0 and not f70.ash).toBe(true)
		expect(f90.massive > 0 and f90.rivers > 0 and f90.ash).toBe(true)
		expect(f100.cracks >= f90.cracks and f90.cracks >= f70.cracks and f70.cracks >= f30.cracks).toBe(true)
		expect(LC.volcanoScale(60)).toBe(0)
		local last = 0
		for t = 61, 100 do
			local s = LC.volcanoScale(t)
			expect(s >= last).toBe(true)
			last = s
		end
		expect(LC.volcanoScale(100) > LC.volcanoScale(70) * 1.5).toBe(true)
	end)

	it("sites: deterministic, prefix-stable, apart, clear of the pole zones and the colony", function()
		local LavaService = SSS.PF_Server.Services:FindFirstChild("LavaService") :: ModuleScript
		expect(LavaService ~= nil).toBe(true)
		for _, slot in { 1, 5 } do
			local avoid = table.clone(L.blockedZones(slot))
			local colony = L.toWorldDir(slot, L.centerLocalDir())
			table.insert(avoid, { dir = colony, ang = math.rad(LC.COLONY_CLEAR_DEG) })
			local a = LC.sites(slot, 27, avoid)
			local b = LC.sites(slot, 28, avoid)
			expect(#a).toBe(27) -- the most a 100-degree planet needs: 14 + 7 + 4 + 2
			for k = 1, 27 do
				expect(a[k]:FuzzyEq(b[k], 1e-9)).toBe(true)
				for _, z in avoid do
					expect(math.acos(math.clamp(a[k]:Dot(z.dir), -1, 1)) >= z.ang - 1e-6).toBe(true)
				end
				for j = k + 1, 27 do
					expect(math.deg(math.acos(math.clamp(a[k]:Dot(a[j]), -1, 1))) >= LC.SITE_MIN_SEP_DEG - 1e-6).toBe(true)
				end
			end
		end
		expect(LC.PLANET_RADIUS).toBe(WorldLayout.PLANET_RADIUS)
	end)

	it("builder: nothing when cold, more parts as it heats, volcanoes and ash at the top", function()
		local LavaBuilder = ctx.require(SSS.PF_Server.World.LavaBuilder) :: any
		local avoid = L.blockedZones(2)
		local counts = {}
		for _, t in { 10, 30, 50, 70, 95 } do
			local m = LavaBuilder.build(2, t, avoid)
			counts[t] = #m:GetChildren()
			if t == 95 then
				local ash, cones = 0, 0
				for _, p in m:GetChildren() do
					if p.Name == "Ash" then
						ash += 1
					elseif p.Name == "Crater" then
						cones += 1
					end
				end
				expect(ash > 0).toBe(true)
				expect(cones >= 3).toBe(true)
				expect(m:GetAttribute("Tier")).toBe("massive")
			end
			for _, p in m:GetChildren() do
				expect(p:IsA("BasePart") and p.Anchored).toBe(true)
			end
			m:Destroy()
		end
		expect(counts[10]).toBe(0)
		expect(counts[30] > 0).toBe(true)
		expect(counts[50] > counts[30]).toBe(true)
		expect(counts[70] > counts[50]).toBe(true)
		expect(counts[95] > counts[70]).toBe(true)
	end)
end
