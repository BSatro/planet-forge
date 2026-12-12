--!strict
-- Specs for HubRules (THE FORGE social hub texts + hub volume, 2026-11-27).
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local HubRules = ctx.require(RS.PF_Shared.Hub.HubRules)
	local WorldLayout = ctx.require(RS.PF_Shared.Config.WorldLayout)
	local C = WorldLayout.STATION_CENTER

	it("hub volume: plaza, docks, pads and spawns are inside; planets and deep space are outside", function()
		expect(HubRules.isInHub(WorldLayout.getStationSpawn().Position)).toBe(true)
		for s = 1, WorldLayout.SLOT_COUNT do
			expect(HubRules.isInHub(WorldLayout.getStationPadPosition(s) + Vector3.new(0, 3, 0))).toBe(true)
			expect(HubRules.isInHub(WorldLayout.getStationArrival(s).Position)).toBe(true)
			expect(HubRules.isInHub(WorldLayout.getPlanetSpawn(s).Position)).toBe(false)
			expect(HubRules.isInHub(WorldLayout.getSlotCenter(s))).toBe(false)
		end
		expect(HubRules.isInHub(C + Vector3.new(0, HubRules.ABOVE + 1, 0))).toBe(false)
		expect(HubRules.isInHub(C - Vector3.new(0, HubRules.BELOW + 1, 0))).toBe(false)
		expect(HubRules.isInHub(C + Vector3.new(HubRules.RADIUS + 1, 0, 0))).toBe(false)
		expect(HubRules.isInHub(Vector3.new(0 / 0, C.Y, 0))).toBe(false)
	end)

	it("roster: case-insensitive order, one name per line, capped with +N more, dash when empty", function()
		expect(HubRules.roster({})).toBe("—")
		expect(HubRules.roster({ "bob", "Alice", "carl" })).toBe("Alice\nbob\ncarl")
		local many = {}
		for i = 1, 11 do
			table.insert(many, string.format("P%02d", i))
		end
		local out = HubRules.roster(many, 8)
		local lines = string.split(out, "\n")
		expect(#lines).toBe(8)
		expect(lines[1]).toBe("P01")
		expect(lines[7]).toBe("P07")
		expect(lines[8]).toBe("+4 more")
		expect(HubRules.roster({ "A", "B" }, 2)).toBe("A\nB") -- exactly at the cap: no "+N more"
	end)

	it("crew status covers forming, full, rifts in progress and idle; seconds round up", function()
		expect(HubRules.crewStatus(2, 8, 13.2, 0)).toBe("Crew forming 2/8 · launching in 14s · step up to the portal to join")
		expect(HubRules.crewStatus(8, 8, 0.4, 1)).toBe("Crew full 8/8 · launching in 1s")
		expect(HubRules.crewStatus(1, 8, -3, 0)).toBe("Crew forming 1/8 · launching in 0s · step up to the portal to join")
		expect(HubRules.crewStatus(0, 8, 0, 1)).toBe("1 rift in progress · step up to the portal to open a new one")
		expect(HubRules.crewStatus(0, 8, 0, 3)).toBe("3 rifts in progress · step up to the portal to open a new one")
		expect(string.find(HubRules.crewStatus(0, 8, 0, 0), "Portal ready", 1, true) ~= nil).toBe(true)
		expect(HubRules.crewHeader(0, 8)).toBe("CREW FORMING")
		expect(HubRules.crewHeader(3, 8)).toBe("CREW FORMING (3/8)")
		expect(HubRules.crewList({})).toBe("nobody yet")
		expect(HubRules.hubHeader(5)).toBe("IN THE HUB NOW (5)")
	end)

	it("planet registry texts: owner name or 'open', two-digit slot on the hologram tag", function()
		expect(HubRules.registryOwner("Nova")).toBe("Nova")
		expect(HubRules.registryOwner(nil)).toBe("open")
		expect(HubRules.registryOwner("")).toBe("open")
		expect(HubRules.holoTag(3, "Nova")).toBe("03 · Nova")
		expect(HubRules.holoTag(8, nil)).toBe("08 · open")
	end)
end
