--!strict
-- Travel Home & Hub buttons specs (2026-12-08): TravelConfig values and the refusal order, TravelService with stubbed
-- dependencies (server-resolved destination, NO_PLANET, CharacterService codes passed through, per-player cooldown),
-- and the wiring (remote limit, not visit / flight blocked, service order, HUD widget, Travel_Warp untouched).
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SSS = game:GetService("ServerScriptService")
	local StarterPlayer = game:GetService("StarterPlayer")
	local TC = ctx.require(RS.PF_Shared.Config.TravelConfig)
	local WorldLayout = require(RS.PF_Shared.Config.WorldLayout)
	local NetConfig = require(SSS.PF_Server.Config.NetConfig)

	local NOW = 1000
	local function base(over: any?): any
		local c = { action = "hub", alive = true, inRift = false, harvesting = false, warping = false, lastUse = nil }
		for k, v in over or {} do
			c[k] = v
		end
		return c
	end

	it("config: remote Travel_HomeHub, 3 s cooldown, 0.35 s warp-out, actions home / hub", function()
		expect(TC.REMOTE_NAME).toBe("Travel_HomeHub")
		expect(TC.COOLDOWN).toBe(3)
		expect(TC.WARP_OUT_TIME).toBe(0.35)
		expect(TC.ACTIONS.home).toBe(true)
		expect(TC.ACTIONS.hub).toBe(true)
		expect(TC.ACTIONS.station).toBe(nil) -- the client never names a destination
	end)

	it("check: OK for home and hub; refusals in order INVALID_PAYLOAD, DEAD, IN_RIFT, HARVESTING, BUSY, COOLDOWN", function()
		expect(select(2, TC.check(base(), NOW))).toBe("OK")
		expect(select(2, TC.check(base({ action = "home" }), NOW))).toBe("OK")
		for _, bad in { "station", "", 3, true, {} } do
			expect(select(2, TC.check(base({ action = bad }), NOW))).toBe("INVALID_PAYLOAD")
		end
		local noAction = base()
		noAction.action = nil
		expect(select(2, TC.check(noAction, NOW))).toBe("INVALID_PAYLOAD")
		local all = { alive = false, inRift = true, harvesting = true, warping = true, lastUse = NOW }
		expect(select(2, TC.check(base(all), NOW))).toBe("DEAD")
		all.alive = true
		expect(select(2, TC.check(base(all), NOW))).toBe("IN_RIFT")
		all.inRift = false
		expect(select(2, TC.check(base(all), NOW))).toBe("HARVESTING")
		all.harvesting = false
		expect(select(2, TC.check(base(all), NOW))).toBe("BUSY")
		all.warping = false
		expect(select(2, TC.check(base(all), NOW))).toBe("COOLDOWN")
	end)

	it("check: 3 s cooldown with retryIn, travel again at 3 s; newbie / flying state is not a reason to refuse", function()
		local ok, code, data = TC.check(base({ lastUse = NOW }), NOW + 1)
		expect(ok).toBe(false)
		expect(code).toBe("COOLDOWN")
		expect(data.retryIn).toBeNear(2)
		expect(select(2, TC.check(base({ lastUse = NOW }), NOW + 2.95))).toBe("COOLDOWN")
		expect(select(2, TC.check(base({ lastUse = NOW }), NOW + 3))).toBe("OK")
		expect(select(2, TC.check(base({ newbie = true, flying = true }), NOW))).toBe("OK")
	end)

	-- TravelService loaded from its Source with stubbed services (no Studio state, no remotes created)
	local function loadService(stubs: any): any
		local mod = SSS.PF_Server.Services.TravelService :: ModuleScript
		local fn = assert(loadstring(mod.Source, "=" .. mod:GetFullName()))
		setfenv(fn, setmetatable({
			script = mod,
			require = function(m: ModuleScript)
				local s = stubs[m.Name]
				if s ~= nil then
					return s
				end
				return ctx.require(m)
			end,
		}, { __index = getfenv() }) :: any)
		return fn()
	end
	local function fakePlayer(health: number): any
		local hum = { Health = health }
		local char = {}
		function char:FindFirstChildOfClass(cls: string)
			return if cls == "Humanoid" then hum else nil
		end
		function char:FindFirstChild(name: string)
			return if name == "HumanoidRootPart" then {} else nil
		end
		return { Character = char, Name = "Fake", hum = hum }
	end
	local function world(over: any?): any
		local w = { slot = WorldLayout.ACTIVE_SLOTS[1], warps = {}, warpCode = "OK", warping = false, run = nil, harvesting = false, bound = {} }
		for k, v in over or {} do
			w[k] = v
		end
		w.stubs = {
			CharacterService = {
				IsWarping = function()
					return w.warping
				end,
				WarpTo = function(_self, _p, dest)
					table.insert(w.warps, dest)
					return w.warpCode
				end,
			},
			PlanetSlotService = {
				GetSlot = function()
					return w.slot
				end,
			},
			RiftService = {
				GetRun = function()
					return w.run
				end,
			},
			HarvestService = {
				IsOperating = function()
					return w.harvesting
				end,
			},
			RemoteGuard = {
				bind = function(name, f)
					w.bound[name] = f
				end,
			},
		}
		return w
	end

	it("service: hub -> station, home -> the player's own Creator Station (needs a slot), data carries the cooldown", function()
		local w = world()
		local S = loadService(w.stubs)
		local ok, code, data = S:Request(fakePlayer(100), "hub")
		expect(ok).toBe(true)
		expect(code).toBe("OK")
		expect(w.warps[1]).toBe("station")
		expect(data.destination).toBe("station")
		expect(data.cooldown).toBe(3)
		local ok2, code2, data2 = S:Request(fakePlayer(100), "home") -- a different player: own cooldown
		expect(ok2).toBe(true)
		expect(code2).toBe("OK")
		expect(w.warps[2]).toBe("creator") -- God-Creator view (2026-12-12): home = the own Creator Station
		expect(data2.destination).toBe("creator")
		expect(data2.slot).toBe(w.slot)
		S:Start()
		expect(type(w.bound.Travel_HomeHub)).toBe("function")
		local okB, codeB = w.bound.Travel_HomeHub(fakePlayer(100), { action = "hub", destination = 7 })
		expect(okB).toBe(true)
		expect(codeB).toBe("OK")
		expect(w.warps[3]).toBe("station") -- a destination in the payload is ignored
	end)

	it("service: second use within 3 s -> COOLDOWN (no warp); NO_PLANET; refusals; WarpTo failures pass through", function()
		local w = world()
		local S = loadService(w.stubs)
		local p = fakePlayer(100)
		expect(select(2, S:Request(p, "hub"))).toBe("OK")
		local ok, code, data = S:Request(p, "home")
		expect(ok).toBe(false)
		expect(code).toBe("COOLDOWN")
		expect(data.retryIn > 2.5 and data.retryIn <= 3).toBe(true)
		expect(#w.warps).toBe(1)
		w.slot = nil
		expect(select(2, S:Request(fakePlayer(100), "home"))).toBe("NO_PLANET")
		w.slot = 0
		expect(select(2, S:Request(fakePlayer(100), "home"))).toBe("NO_PLANET")
		expect(select(2, S:Request(fakePlayer(0), "hub"))).toBe("DEAD")
		w.run = {}
		expect(select(2, S:Request(fakePlayer(100), "hub"))).toBe("IN_RIFT")
		w.run = nil
		w.harvesting = true
		expect(select(2, S:Request(fakePlayer(100), "hub"))).toBe("HARVESTING")
		w.harvesting = false
		w.warping = true
		expect(select(2, S:Request(fakePlayer(100), "hub"))).toBe("BUSY")
		w.warping = false
		expect(select(2, S:Request(fakePlayer(100), "nowhere"))).toBe("INVALID_PAYLOAD")
		expect(#w.warps).toBe(1)
		w.warpCode = "NOT_READY"
		local q = fakePlayer(100)
		expect(select(2, S:Request(q, "hub"))).toBe("NOT_READY")
		w.warpCode = "OK"
		expect(select(2, S:Request(q, "hub"))).toBe("OK") -- a failed warp does not start the cooldown
	end)

	it("wiring: remote limit, not visit / flight blocked, service order, HUD widget, Travel_Warp untouched", function()
		expect(NetConfig.RATE_LIMITS.Travel_HomeHub ~= nil).toBe(true)
		expect(NetConfig.VISIT_BLOCKED.Travel_HomeHub).toBe(nil) -- visitors can always go home
		expect(NetConfig.FLIGHT_BLOCKED.Travel_HomeHub).toBe(nil) -- a warp ends flight
		local main = SSS.PF_Server:FindFirstChild("Main") :: Script
		local iT = string.find(main.Source, '"TravelService"', 1, true)
		local iC = string.find(main.Source, '"CharacterService"', 1, true)
		expect(iT ~= nil and iC ~= nil and (iT :: number) > (iC :: number)).toBe(true)
		local cs = (SSS.PF_Server.Services.CharacterService :: ModuleScript).Source
		expect(string.find(cs, "Travel_Warp", 1, true) ~= nil).toBe(true)
		expect(string.find(cs, "Travel_HomeHub", 1, true)).toBe(nil)
		local ui = (StarterPlayer.StarterPlayerScripts:FindFirstChild("PF_Client") :: Instance):FindFirstChild("UI") :: Instance
		local panel = (ui:FindFirstChild("Panels") :: Instance):FindFirstChild("TravelButtonsPanel") :: ModuleScript
		expect(panel ~= nil).toBe(true)
		expect(loadstring(panel.Source) ~= nil).toBe(true)
		for _, s in { "My Planet", "THE FORGE", "Planet Slot %d", "Return to your Creator Station above your planet", "Return to THE FORGE station" } do
			expect(string.find(panel.Source, s, 1, true) ~= nil).toBe(true)
		end
		local uic = (ui:FindFirstChild("UIController") :: ModuleScript).Source
		expect(string.find(uic, '"TravelButtonsPanel"', 1, true) ~= nil).toBe(true)
	end)
end
