--!strict
-- Co-op Harvest Session specs (2026-12-01): one meteor stream per slot, capture removal for every peer,
-- per-player shot verification, sync bonus window, host take-over, tutorial stays solo.
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SSS = game:GetService("ServerScriptService")
	local HarvestConfig = require(RS.PF_Shared.Config.HarvestConfig)
	local EconomyConfig = require(RS.PF_Shared.Config.EconomyConfig)
	local MeteorPath = ctx.require(RS.PF_Shared.Harvest.MeteorPath)
	local HarvestRules = ctx.require(RS.PF_Shared.Harvest.HarvestRules)
	local Core = ctx.require(SSS.PF_Server.Harvest.HarvestSessionCore)
	local SHOT = HarvestConfig.SHOT

	local function start(core: any, key: string, slot: number, t: number): any
		return core:Start(key, slot, t, { tutorial = false })
	end
	local function inject(s: any, spec: any)
		s.meteors[spec.id] = spec
		s.issued[spec.id] = spec.t0 + spec.duration + 1000
	end
	local function windowTime(spec: any, t: number): number
		for i = 0, 3000 do
			local tt = t + i * 0.01
			if MeteorPath.evaluate(spec, tt) and not MeteorPath.isPhased(spec, tt) and HarvestRules.timingQuality(spec, tt, 0) ~= nil then
				return tt
			end
		end
		error("no capture window")
	end
	local function aimAt(L: any, spec: any, t: number): Vector3
		return (L.toWorld(MeteorPath.evaluate(spec, t) :: Vector3) - L.origin).Unit
	end
	local function shoot(core: any, key: string, id: number, t: number, aim: Vector3): any
		core:BeginCharge(key, t - 0.55)
		return core:Fire(key, { targetId = id, fireTime = t, aim = aim }, { now = t, canAfford = true })
	end
	-- a meteor (and a copy shifted by `dt`) whose capture windows are dt apart
	local function pair(seed: number, dt: number): (any, any)
		local a = MeteorPath.generate(Random.new(seed), 50000 + seed, "Ice", 0, "drift")
		local b = MeteorPath.generate(Random.new(seed), 60000 + seed, "Ice", dt, "drift")
		return a, b
	end
	local function ids(list: { any }): { [number]: boolean }
		local out = {}
		for _, spec in list do
			out[spec.id] = true
		end
		return out
	end

	it("config: co-op is off by default (read-only visits, 2026-12-02); sync settings stay sane", function()
		expect(HarvestConfig.COOP.ENABLED).toBe(false)
		local plain = Core.new({ seed = 1 })
		local a = start(plain, "a", 1, 0)
		local b = start(plain, "b", 1, 0)
		expect(a.meteors ~= b.meteors).toBe(true) -- no shared stream unless the core is created with coop = true
		expect(HarvestConfig.COOP_SYNC_WINDOW > 0 and HarvestConfig.COOP_SYNC_WINDOW < SHOT.COOLDOWN).toBe(true)
		expect(HarvestConfig.COOP_SYNC_MULTIPLIER > 1).toBe(true)
		expect(1.5 * 1.25 * HarvestConfig.COOP_SYNC_MULTIPLIER <= EconomyConfig.HARVEST.MAX_MULTIPLIER).toBe(true)
	end)

	it("shared stream: players on the same slot share one stream; the same specs reach both outboxes", function()
		local core = Core.new({ coop = true, seed = 3 })
		local a = start(core, "a", 1, 0)
		local b = start(core, "b", 1, 0.2)
		local c = start(core, "c", 2, 0)
		expect(b.meteors == a.meteors and b.issued == a.issued and b.claimed == a.claimed).toBe(true)
		expect(b.host).toBe("a")
		expect(c.meteors ~= a.meteors).toBe(true)
		local outA, outB = {}, {}
		for t = 0, 60, 0.25 do
			core:Tick(t)
			for _, spec in core:TakeOutbox("a") do
				table.insert(outA, spec)
			end
			for _, spec in core:TakeOutbox("b") do
				table.insert(outB, spec)
			end
			core:TakeOutbox("c")
		end
		expect(#outA > 3).toBe(true)
		expect(#outA).toBe(#outB)
		local seenB = ids(outB)
		local dup = {}
		for _, spec in outA do
			expect(seenB[spec.id]).toBe(true)
			expect(dup[spec.id]).toBe(nil) -- spawned once per slot, not once per player
			dup[spec.id] = true
		end
		expect(#a.spawnTimes <= HarvestConfig.SPAWN.MAX_SPAWNS_PER_MINUTE).toBe(true)
		expect(core:Crew("a")[1]).toBe("b")
		expect(#core:Crew("c")).toBe(0)
		local f = core:Footprint()
		local n = 0
		for _ in a.meteors do
			n += 1
		end
		for _ in c.meteors do
			n += 1
		end
		expect(f.meteors).toBe(n) -- shared stream counted once
	end)

	it("late joiner gets the live stream in its outbox", function()
		local core = Core.new({ coop = true, seed = 5 })
		start(core, "a", 3, 0)
		for t = 0, 12, 0.25 do
			core:Tick(t)
		end
		local live = 0
		for _ in core:Get("a").meteors do
			live += 1
		end
		expect(live > 0).toBe(true)
		start(core, "b", 3, 12.1)
		expect(#core:TakeOutbox("b")).toBe(live)
	end)

	it("capture by A removes the meteor for B; B cannot claim it; reloads and charges stay per player", function()
		local core = Core.new({ coop = true, seed = 7 })
		local a = start(core, "a", 1, 0)
		local b = start(core, "b", 1, 0)
		local spec = MeteorPath.generate(Random.new(11), 7001, "Ice", 0, "drift")
		inject(a, spec)
		expect(b.meteors[spec.id]).toBe(spec)
		local t = windowTime(spec, 0.6)
		local r = shoot(core, "a", spec.id, t, aimAt(a.layout, spec, t))
		expect(r.ok and r.outcome).toBe("capture")
		expect(b.meteors[spec.id]).toBe(nil)
		local removed = core:TakeRemoved("b")
		expect(#removed).toBe(1)
		expect(removed[1]).toBe(spec.id)
		expect(#core:TakeRemoved("a")).toBe(0)
		-- B's own verification: not charged first
		local nc = core:Fire("b", { targetId = spec.id, fireTime = t + 0.1, aim = aimAt(b.layout, spec, t) }, { now = t + 0.1, canAfford = true })
		expect(nc.code).toBe("NOT_CHARGED")
		local rb = shoot(core, "b", spec.id, t + 0.1, aimAt(b.layout, spec, t))
		expect(rb.ok).toBe(false)
		expect(rb.code).toBe("ALREADY_CLAIMED")
		expect(core:ReadyAt("b")).toBe(-math.huge) -- B's emitter untouched by A's shot
		expect(core:ReadyAt("a") > t).toBe(true)
		-- A failed reward -> Unclaim: B gets the meteor back
		core:Unclaim("a", r.spec, r.cancelled)
		expect(b.meteors[spec.id]).toBe(spec)
		expect(ids(core:TakeOutbox("b"))[spec.id]).toBe(true)
	end)

	it("per-player aim: B's miss does not touch A's focus; each shot is evaluated with its own aim", function()
		local core = Core.new({ coop = true, seed = 9 })
		local a = start(core, "a", 1, 0)
		local b = start(core, "b", 1, 0)
		local spec = MeteorPath.generate(Random.new(13), 7101, "Ice", 0, "drift")
		inject(a, spec)
		local t = windowTime(spec, 0.6)
		local good = aimAt(a.layout, spec, t)
		local rb = shoot(core, "b", spec.id, t, -good)
		expect(rb.ok and rb.outcome).toBe("miss")
		expect(b.missStacks).toBe(1)
		expect(a.missStacks).toBe(0)
		expect(a.meteors[spec.id]).toBe(spec) -- a miss removes nothing
		local ra = shoot(core, "a", spec.id, t + 0.02, aimAt(a.layout, spec, t + 0.02))
		expect(ra.outcome).toBe("capture")
	end)

	it("sync bonus: two players capturing within the window both qualify; outside the window nobody does", function()
		local W = HarvestConfig.COOP_SYNC_WINDOW
		local core = Core.new({ coop = true, seed = 21 })
		local a = start(core, "a", 1, 0)
		start(core, "b", 1, 0)
		local m1, m2 = pair(31, W * 0.6)
		inject(a, m1)
		inject(a, m2)
		local t1 = windowTime(m1, 0.6)
		local r1 = shoot(core, "a", m1.id, t1, aimAt(a.layout, m1, t1))
		expect(r1.outcome).toBe("capture")
		expect(r1.sync).toBe(false)
		expect(r1.multiplier).toBe(r1.baseMultiplier)
		core:Settle("a")
		local t2 = t1 + W * 0.6
		local r2 = shoot(core, "b", m2.id, t2, aimAt(a.layout, m2, t2))
		expect(r2.outcome).toBe("capture")
		expect(r2.sync).toBe(true)
		expect(math.abs(r2.multiplier - r2.baseMultiplier * HarvestConfig.COOP_SYNC_MULTIPLIER) < 1e-9).toBe(true)
		expect(#r2.syncPartners).toBe(1)
		expect(r2.syncPartners[1].key).toBe("a")
		expect(r2.syncPartners[1].t).toBe(t1)
		-- a failed reward undoes the pairing: A's capture can be paired again (here by C)
		core:Unclaim("b", r2.spec, r2.cancelled)
		expect(#a.syncLog).toBe(1)
		expect(a.syncLog[1].synced).toBe(false)
		start(core, "c", 1, 0)
		local r2c = shoot(core, "c", m2.id, t2 + 0.01, aimAt(a.layout, m2, t2 + 0.01))
		expect(r2c.sync).toBe(true)
		expect(#r2c.syncPartners).toBe(1)
		core:Settle("c")
		-- a fourth player outside the window of both
		start(core, "d", 1, 0)
		local m3 = MeteorPath.generate(Random.new(31), 70031, "Ice", W * 0.6 + W + 0.3, "drift")
		inject(a, m3)
		local t3 = t2 + W + 0.3
		local r3 = shoot(core, "d", m3.id, t3, aimAt(a.layout, m3, t3))
		expect(r3.outcome).toBe("capture")
		expect(r3.sync).toBe(false)
		expect(#r3.syncPartners).toBe(0)
	end)

	it("sync bonus needs two different players; solo captures never sync", function()
		local core = Core.new({ coop = true, seed = 23 })
		local a = start(core, "a", 4, 0)
		local m1, m2 = pair(41, SHOT.COOLDOWN + 0.6)
		inject(a, m1)
		inject(a, m2)
		local t1 = windowTime(m1, 0.6)
		local r1 = shoot(core, "a", m1.id, t1, aimAt(a.layout, m1, t1))
		core:Settle("a")
		-- pretend the window were huge: still no partner because it's the same key
		local t2 = t1 + SHOT.COOLDOWN + 0.6 -- next charge only after the reload
		local r2 = shoot(core, "a", m2.id, t2, aimAt(a.layout, m2, t2))
		expect(r1.sync).toBe(false)
		expect(r2.outcome).toBe("capture")
		expect(r2.sync).toBe(false)
	end)

	it("host leaves: the follower keeps the stream going; the host re-enters as a follower", function()
		local core = Core.new({ coop = true, seed = 25 })
		local a = start(core, "a", 2, 0)
		local b = start(core, "b", 2, 0)
		for t = 0, 10, 0.25 do
			core:Tick(t)
		end
		core:Stop("a", 10)
		core:TakeOutbox("b")
		local got = 0
		for t = 10, 40, 0.25 do
			core:Tick(t)
			got += #core:TakeOutbox("b")
		end
		expect(got > 0).toBe(true)
		expect(b.host).toBe(nil)
		local a2 = core:Start("a", 2, 41, { tutorial = false })
		expect(a2).toBe(a)
		expect(a2.meteors == b.meteors).toBe(true)
		expect(a2.host).toBe("b")
	end)

	it("tutorial sessions stay solo and join the slot's stream when the tutorial completes", function()
		local core = Core.new({ coop = true, seed = 27 })
		local v = start(core, "visitor", 5, 0)
		for t = 0, 8, 0.25 do
			core:Tick(t)
		end
		local t0 = core:Start("owner", 5, 8, { tutorial = true })
		expect(t0.tutorial).toBe(true)
		expect(t0.meteors ~= v.meteors).toBe(true)
		core:TakeOutbox("owner")
		core:CompleteTutorial("owner", 9)
		expect(t0.meteors == v.meteors).toBe(true)
		local live = 0
		for _ in v.meteors do
			live += 1
		end
		expect(#core:TakeOutbox("owner")).toBe(live)
		expect(core:Crew("visitor")[1]).toBe("owner")
	end)

	it("slot context: every session on the slot uses the owner's planet context", function()
		local core = Core.new({ coop = true, seed = 29 })
		local a = start(core, "a", 6, 0)
		local b = start(core, "b", 6, 0)
		local ctxv = { allowed = { Ice = true } }
		core:SetSlotContext(6, ctxv)
		expect(a.worldContext).toBe(ctxv)
		expect(b.worldContext).toBe(ctxv)
		for t = 0, 30, 0.25 do
			core:Tick(t)
		end
		for _, spec in a.meteors do
			expect(spec.kind).toBe("Ice")
		end
	end)
end
