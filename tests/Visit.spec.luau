--!strict
-- Friend Planet Visits specs (2026-12-02): VisitRules order and edge cases, the return target, the read-only
-- remote list and the visit configuration.
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SSS = game:GetService("ServerScriptService")
	local VisitRules = ctx.require(SSS.PF_Server.Events.VisitRules)
	local NetConfig = require(SSS.PF_Server.Config.NetConfig)
	local RemoteGuard = require(SSS.PF_Server.Net.RemoteGuard)
	local EventConfig = require(RS.PF_Shared.Events.EventConfig)
	local HarvestConfig = require(RS.PF_Shared.Config.HarvestConfig)
	local CD = 60

	local function req(over: any?): any
		local r = { userId = 1, inRift = false, harvesting = false, warping = false, currentSlot = 1, lastVisitAt = nil }
		for k, v in over or {} do
			r[k] = v
		end
		return r
	end
	local function host(over: any?): any
		local h = { userId = 2, online = true, slot = 3, activeSlot = true, onPlanet = true, inRift = false, friends = false, sameServer = true }
		for k, v in over or {} do
			h[k] = v
		end
		return h
	end
	local function code(r: any, h: any, now: number?): string
		local _, c = VisitRules.check(r, h, now or 1000, CD)
		return c
	end

	it("a valid visit: online host on their planet, same server", function()
		local ok, c = VisitRules.check(req(), host(), 1000, CD)
		expect(ok).toBe(true)
		expect(c).toBe("OK")
	end)

	it("cannot visit your own planet", function()
		expect(code(req(), host({ userId = 1, slot = 1 }))).toBe("SELF")
	end)

	it("host must be online with an active planet", function()
		expect(code(req(), host({ online = false }))).toBe("NOT_ONLINE")
		expect(code(req(), host({ slot = false }))).toBe("NO_PLANET") -- no slot
		expect(code(req(), host({ activeSlot = false }))).toBe("NO_PLANET")
	end)

	it("friends OR the same server session", function()
		expect(code(req(), host({ friends = true, sameServer = false }))).toBe("OK")
		expect(code(req(), host({ friends = false, sameServer = true }))).toBe("OK")
		expect(code(req(), host({ friends = false, sameServer = false }))).toBe("NOT_ALLOWED")
	end)

	it("requester must be free: not in a rift, not harvesting, not mid-warp", function()
		expect(code(req({ inRift = true }), host())).toBe("IN_RIFT")
		expect(code(req({ harvesting = true }), host())).toBe("HARVESTING")
		expect(code(req({ warping = true }), host())).toBe("BUSY")
	end)

	it("host must be present on their planet (not in a rift / at the station or an event)", function()
		expect(code(req(), host({ onPlanet = false }))).toBe("HOST_AWAY")
		expect(code(req(), host({ inRift = true }))).toBe("HOST_AWAY")
	end)

	it("already on that planet", function()
		expect(code(req({ currentSlot = 3 }), host())).toBe("ALREADY_THERE")
	end)

	it("60 s cooldown between visits, with the remaining time", function()
		local ok, c, info = VisitRules.check(req({ lastVisitAt = 1000 }), host(), 1030, CD)
		expect(ok).toBe(false)
		expect(c).toBe("COOLDOWN")
		expect(info.retryIn).toBe(30)
		expect(code(req({ lastVisitAt = 1000 }), host(), 1060)).toBe("OK")
		expect(CD).toBe(EventConfig.SOCIAL.planetVisitCooldown)
	end)

	it("check order: SELF before everything, cooldown last", function()
		expect(code(req({ inRift = true, lastVisitAt = 999 }), host({ userId = 1, online = false }))).toBe("SELF")
		expect(code(req({ lastVisitAt = 999 }), host({ onPlanet = false }))).toBe("HOST_AWAY")
	end)

	it("return target: own planet if the visit started there, otherwise the station", function()
		expect(VisitRules.returnTarget(4, 4)).toBe(4)
		expect(VisitRules.returnTarget(4, nil)).toBe("station")
		expect(VisitRules.returnTarget(4, 2)).toBe("station")
		expect(VisitRules.returnTarget(nil, nil)).toBe("station")
	end)

	it("read-only list: harvesting, reactions, planet changes, purchases and economy are blocked; exits and travel are not", function()
		for _, name in { "Harvest_Enter", "Harvest_Charge", "Harvest_Fire", "Evolution_React", "Evolution_Commit", "Evolution_Cosmetic", "Economy_PurchaseUpgrade", "Economy_SellMaterial", "Store_Action", "Quest_Action", "Expedition_Start" } do
			expect(NetConfig.VISIT_BLOCKED[name]).toBe(true)
		end
		for _, name in { "Harvest_Exit", "Planet_Visit", "Social_Action", "Profile_RequestSnapshot", "LB_Request" } do
			expect(NetConfig.VISIT_BLOCKED[name]).toBe(nil)
		end
		expect(NetConfig.RATE_LIMITS.Planet_Visit ~= nil).toBe(true)
		expect(type(RemoteGuard.setGate)).toBe("function")
		expect(EventConfig.SOCIAL.planetVisitCooldown).toBe(60)
		expect(HarvestConfig.COOP.ENABLED).toBe(false) -- owner decision: visitors never harvest
	end)
end
