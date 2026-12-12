--!strict
-- Flight specs (Flight System 2026-12-02; Astronaut EVA tune + boost meter 2026-12-03, replacing Jetpack.spec;
-- camera-relative body + recharge after the cooldown 2026-12-03 evening): FlightConfig tuning and pure rules (stats
-- + pet modifiers, acceleration / inertia, body pitch + lean, boost meter, boost validation, ceiling, landing,
-- take-off validation) and the wiring (rate limit, FLYING gate list, modules).
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SSS = game:GetService("ServerScriptService")
	local StarterPlayer = game:GetService("StarterPlayer")
	local FC = ctx.require(RS.PF_Shared.Config.FlightConfig)
	local WorldLayout = require(RS.PF_Shared.Config.WorldLayout)
	local NetConfig = require(SSS.PF_Server.Config.NetConfig)
	local RemoteGuard = require(SSS.PF_Server.Net.RemoteGuard)

	local function near(a: number, b: number, eps: number?): boolean
		return math.abs(a - b) <= (eps or 1e-6)
	end

	it("config: the EVA tuning from the brief; no fuel; the ceiling stays above the safety floor", function()
		expect(FC.BASE_SPEED).toBe(45)
		expect(FC.BOOST_SPEED).toBe(110)
		expect(FC.BOOST_DURATION).toBe(3)
		expect(FC.BOOST_COOLDOWN).toBe(6)
		expect(FC.BOOST_RECHARGE_RATE).toBe(1)
		expect(FC.ACCELERATION).toBe(80)
		expect(FC.BRAKE).toBe(130)
		expect(FC.VERTICAL_FACTOR).toBe(0.7)
		expect(FC.TAKEOFF_SPEED).toBe(15)
		expect(FC.LAND_DISTANCE).toBe(6)
		expect(FC.MAX_ALTITUDE).toBe(700)
		expect(near(FC.MAX_LEAN, math.rad(45))).toBe(true)
		expect(FC.BOOST_METER_MAX).toBe(1)
		expect(FC.BOOST_METER_DRAIN).toBe(0.33)
		expect(FC.BOOST_METER_REGEN).toBe(0.2)
		expect(FC.BOOST_REGEN_DELAY).toBe(FC.BOOST_COOLDOWN) -- the meter recharges only after the cooldown
		expect(FC.BOOST_MIN_METER > 0 and FC.BOOST_MIN_METER < 0.5).toBe(true)
		expect(FC.BODY_PITCH_MAX > math.rad(45) and FC.BODY_PITCH_MAX < math.rad(90)).toBe(true)
		expect(typeof(FC.THRUSTER_FLAME_COLOR)).toBe("Color3")
		expect(FC.FUEL_CAPACITY).toBe(nil)
		local lowest = WorldLayout.getSlotCenter(1).Y - WorldLayout.PLANET_RADIUS - FC.MAX_ALTITUDE
		expect(lowest > WorldLayout.STATION_CENTER.Y - 1500).toBe(true)
	end)

	it("stats: base values; pet / upgrade modifiers combine and are clamped; a longer boost drains the same meter", function()
		local s = FC.stats(nil)
		expect(s.speed).toBe(45)
		expect(s.boostSpeed).toBe(110)
		expect(s.boostDuration).toBe(3)
		expect(s.boostCooldown).toBe(6)
		expect(s.boostMeterMax).toBe(1)
		expect(near(s.boostMeterDrain, 0.33)).toBe(true)
		expect(near(s.boostMeterRegen, 0.2)).toBe(true)
		expect(s.boostRegenDelay).toBe(6)
		expect(s.acceleration).toBe(80)
		expect(s.brake).toBe(130)
		expect(s.landDistance).toBe(6)
		expect(s.maxAltitude).toBe(700)
		local m = FC.stats({ { speedMul = 1.2 }, { boostDurationAdd = 1, rechargeMul = 2 }, { cooldownMul = 0.5 } })
		expect(near(m.speed, 45 * 1.2)).toBe(true)
		expect(near(m.boostSpeed, 110 * 1.2)).toBe(true)
		expect(m.boostDuration).toBe(4)
		expect(m.boostCooldown).toBe(3)
		expect(m.boostRegenDelay).toBe(3) -- never longer than the cooldown
		expect(near(m.boostMeterRegen, 0.4)).toBe(true)
		expect(near(m.boostMeterDrain * m.boostDuration, 0.33 * 3)).toBe(true)
		local capped = FC.stats({ { speedMul = 10, cooldownMul = 0.01, boostDurationAdd = 99, rechargeMul = 99 }, "junk", { speedMul = -1 } })
		expect(capped.speed).toBe(45 * FC.LIMITS.MAX_SPEED_MUL)
		expect(capped.boostCooldown).toBe(FC.LIMITS.MIN_COOLDOWN)
		expect(capped.boostDuration).toBe(3 + FC.LIMITS.MAX_DURATION_ADD)
		expect(near(capped.boostMeterRegen, 0.2 * FC.LIMITS.MAX_RECHARGE_MUL)).toBe(true)
	end)

	it("inertia: speed ramps up at ACCELERATION and down at BRAKE, never snaps", function()
		local s = FC.stats(nil)
		local dt = 1 / 60
		local function run(from: Vector3, target: Vector3, seconds: number): Vector3
			local v = from
			for _ = 1, math.floor(seconds / dt + 0.5) do
				v = FC.approach(v, target, FC.rateFor(v, target, s), dt)
			end
			return v
		end
		local fwd = Vector3.new(0, 0, -1)
		-- cruise: 45 studs/s in ~0.56 s, but not after one frame
		expect(run(Vector3.zero, fwd * 45, dt).Magnitude <= 80 * dt + 1e-6).toBe(true)
		expect(near(run(Vector3.zero, fwd * 45, 0.25).Magnitude, 20, 0.5)).toBe(true)
		expect(near(run(Vector3.zero, fwd * 45, 0.6).Magnitude, 45, 1e-3)).toBe(true)
		-- boost: 45 -> 110 in ~0.8 s
		expect(near(run(fwd * 45, fwd * 110, 0.5).Magnitude, 85, 0.5)).toBe(true)
		expect(near(run(fwd * 45, fwd * 110, 0.85).Magnitude, 110, 1e-3)).toBe(true)
		-- release at 110: the body coasts down at BRAKE (still 84 after 0.2 s, stopped after ~0.85 s)
		expect(near(run(fwd * 110, Vector3.zero, 0.2).Magnitude, 84, 0.5)).toBe(true)
		expect(run(fwd * 110, Vector3.zero, 0.9).Magnitude).toBe(0)
		expect(FC.rateFor(Vector3.zero, fwd * 45, s)).toBe(s.acceleration)
		expect(FC.rateFor(fwd * 45, Vector3.zero, s)).toBe(s.brake)
		expect(FC.rateFor(fwd * 45, -fwd * 45, s)).toBe(s.brake)
	end)

	it("body faces the camera look: pitch follows the view, clamped; lean: none at rest, up to MAX_LEAN at boost speed, back while braking, roll into strafes", function()
		local s = FC.stats(nil)
		expect(FC.bodyPitch(math.rad(30))).toBe(math.rad(30))
		expect(FC.bodyPitch(math.rad(-50))).toBe(math.rad(-50))
		expect(FC.bodyPitch(math.rad(89))).toBe(FC.BODY_PITCH_MAX)
		expect(FC.bodyPitch(math.rad(-89))).toBe(-FC.BODY_PITCH_MAX)
		-- W flies along the camera look and the body faces it: the view look (yaw, pitch) is the forward axis
		local look = (CFrame.Angles(0, math.rad(40), 0) * CFrame.Angles(math.rad(25), 0, 0)).LookVector
		local face = CFrame.Angles(0, math.rad(40), 0) * CFrame.Angles(FC.bodyPitch(math.rad(25)), 0, 0)
		expect(face.LookVector:Dot(look) > 0.9999).toBe(true)
		-- take-off levelling: a downward view eases up to level (never past it); an upward view is kept
		expect(FC.TAKEOFF_LEVEL_RATE > 0 and FC.TAKEOFF_LEVEL_TIME > 0).toBe(true)
		expect(math.abs(FC.levelPitch(math.rad(-20), 0.1) - (math.rad(-20) + FC.TAKEOFF_LEVEL_RATE * 0.1)) < 1e-9).toBe(true)
		expect(FC.levelPitch(math.rad(-20), 5)).toBe(0)
		expect(FC.levelPitch(math.rad(15), 0.1)).toBe(math.rad(15))
		expect(FC.levelPitch(math.rad(-35), FC.TAKEOFF_LEVEL_TIME)).toBe(0) -- the take-off window levels the lowest start
		local p0, r0 = FC.lean(Vector3.zero, Vector3.zero, s)
		expect(p0).toBe(0)
		expect(r0).toBe(0)
		local pc = FC.lean(Vector3.new(0, 0, -45), Vector3.zero, s)
		expect(pc > 0 and pc < FC.MAX_LEAN).toBe(true)
		local pb = FC.lean(Vector3.new(0, 0, -110), Vector3.zero, s)
		expect(near(pb, FC.MAX_LEAN)).toBe(true)
		local pa = FC.lean(Vector3.new(0, 0, -45), Vector3.new(0, 0, -80), s)
		expect(pa > pc).toBe(true) -- thrust kick while accelerating
		local pBrake = FC.lean(Vector3.new(0, 0, -5), Vector3.new(0, 0, 130), s)
		expect(pBrake < 0 and pBrake >= -FC.MAX_LEAN * 0.35 - 1e-9).toBe(true)
		local _, rr = FC.lean(Vector3.new(60, 0, 0), Vector3.zero, s)
		expect(rr > 0).toBe(true)
		local px, rx = FC.lean(Vector3.new(999, 0, -999), Vector3.new(999, 0, -999), s)
		expect(near(px, FC.MAX_LEAN) and near(rx, FC.MAX_LEAN)).toBe(true)
	end)

	it("boost meter: drains 0.33/s while boosting, pauses for the cooldown, then recharges 0.2/s; stays within 0..1", function()
		local s = FC.stats(nil)
		expect(FC.meterAt({ meter = 1, from = 0, boostUntil = 0 }, s, 50)).toBe(1)
		local m = { meter = 1, from = 10, boostUntil = 13, regenAt = 19 }
		expect(near(FC.meterAt(m, s, 11), 0.67)).toBe(true)
		expect(near(FC.meterAt(m, s, 13), 0.01)).toBe(true)
		expect(near(FC.meterAt(m, s, 16), 0.01)).toBe(true) -- no recharge during the cooldown
		expect(near(FC.meterAt(m, s, 19), 0.01)).toBe(true)
		expect(near(FC.meterAt(m, s, 21), 0.41)).toBe(true) -- recharging after it
		expect(FC.meterAt(m, s, 30)).toBe(1)
		expect(near(FC.meterAt({ meter = 1, from = 10, boostUntil = 13 }, s, 15), 0.41)).toBe(true) -- no pause given
		expect(FC.meterAt({ meter = 0.1, from = 0, boostUntil = 5 }, s, 5)).toBe(0) -- never below zero
		expect(near(FC.meterAt({ meter = 0, from = 0, boostUntil = 0 }, s, 2.5), 0.5)).toBe(true)
		expect(FC.meterAt({}, s, 0)).toBe(1) -- unknown = full
		-- HUD thresholds: a full boost ends in the red "empty" band, and red sits below yellow
		expect(FC.BOOST_METER_EMPTY < FC.BOOST_METER_LOW).toBe(true)
		expect(FC.meterAt(m, s, 13) <= FC.BOOST_METER_EMPTY).toBe(true)
	end)

	it("boost: flying only, needs BOOST_MIN_METER, ends with the meter, cooldown + recharge pause after it ends", function()
		local s = FC.stats(nil)
		local st: any = { flying = false, boostUntil = 0, boostReadyAt = 0, meter = 1, from = 0, regenAt = 0 }
		expect((select(2, FC.boost(st, s, 10)))).toBe("NOT_FLYING")
		st.flying = true
		local ok, c, untilT, readyAt, regenAt = FC.boost(st, s, 10)
		expect(ok).toBe(true)
		expect(c).toBe("OK")
		expect(untilT).toBe(13)
		expect(readyAt).toBe(19)
		expect(regenAt).toBe(19)
		st.meter, st.from, st.boostUntil, st.boostReadyAt, st.regenAt = 1, 10, untilT, readyAt, regenAt
		expect((select(2, FC.boost(st, s, 12)))).toBe("ACTIVE")
		expect((select(2, FC.boost(st, s, 15)))).toBe("COOLDOWN")
		expect((select(2, FC.boost(st, s, 19)))).toBe("EMPTY") -- 1 % left: below BOOST_MIN_METER, recharging now
		expect((select(2, FC.boost(st, s, 20)))).toBe("OK") -- 0.21 after one second of recharge
		expect((select(2, FC.boost(st, s, 24)))).toBe("OK") -- full again 5 s after the cooldown
		-- a partial meter gives a shorter boost; an empty one none
		local part: any = { flying = true, boostUntil = 0, boostReadyAt = 0, meter = 0.33, from = 50 }
		local _, _, u2 = FC.boost(part, s, 50)
		expect(near(u2 :: number, 51, 1e-6)).toBe(true)
		local empty: any = { flying = true, boostUntil = 0, boostReadyAt = 0, meter = 0, from = 60 }
		expect((select(2, FC.boost(empty, s, 60)))).toBe("EMPTY")
		local low: any = { flying = true, boostUntil = 0, boostReadyAt = 0, meter = FC.BOOST_MIN_METER * 0.5, from = 60 }
		expect((select(2, FC.boost(low, s, 60)))).toBe("EMPTY")
	end)

	it("boost is unlimited in the long run: a full 3 s boost every ~14 s, never stuck", function()
		local s = FC.stats(nil)
		local function sim(waitForFull: boolean): (number, number)
			local st: any = { flying = true, boostUntil = 0, boostReadyAt = 0, meter = 1, from = 0, regenAt = 0 }
			local boosts, boosted, t = 0, 0, 0
			while t < 120 do
				if not waitForFull or FC.meterAt(st, s, t) >= 1 then
					local okB, _, u, r, g = FC.boost(st, s, t)
					if okB then
						st.meter, st.from = FC.meterAt(st, s, t), t
						st.boostUntil, st.boostReadyAt, st.regenAt = u, r, g
						boosts += 1
						boosted += (u :: number) - t
					end
				end
				t += 0.25
			end
			return boosts, boosted
		end
		local fullBoosts, fullTime = sim(true)
		expect(fullBoosts >= 8).toBe(true) -- 3 s boost + 6 s pause + ~5 s recharge
		expect(fullTime >= 8 * 2.9).toBe(true)
		local anyBoosts, anyTime = sim(false)
		expect(anyBoosts >= 10).toBe(true) -- tapping as soon as allowed still boosts (shorter boosts), never stuck
		expect(anyTime > 10).toBe(true)
	end)

	it("nearestBody: altitude above THE FORGE and above a planet, with the outward direction", function()
		local above = WorldLayout.STATION_CENTER + Vector3.new(0, 300, 0)
		local alt, out = FC.nearestBody(above)
		expect(near(alt, 300 - WorldLayout.STATION_DECK_SIZE.X * 0.5, 1e-3)).toBe(true)
		expect(out:Dot(Vector3.yAxis) > 0.99).toBe(true)
		local c = WorldLayout.getSlotCenter(2)
		local dir = (c - WorldLayout.STATION_CENTER).Unit
		local p = c + dir * (WorldLayout.PLANET_RADIUS + 50)
		local alt2, out2 = FC.nearestBody(p)
		expect(near(alt2, 50, 1e-3)).toBe(true)
		expect(out2:Dot(dir) > 0.99).toBe(true)
	end)

	it("ceiling: below it nothing changes; at it outward speed is removed; above it a bounded pull brings you back", function()
		local out = Vector3.yAxis
		local v = Vector3.new(10, 30, 0)
		expect(FC.clampCeiling(v, 100, out, 700)).toBe(v)
		expect(FC.clampCeiling(v, 1000, out, nil)).toBe(v)
		local atCap = FC.clampCeiling(v, 700, out, 700)
		expect(atCap.Y).toBe(0)
		expect(atCap.X).toBe(10)
		expect(FC.clampCeiling(Vector3.new(0, -20, 0), 700, out, 700).Y).toBe(-20)
		local v2 = Vector3.new(0, 30, 0)
		for _ = 1, 120 do
			v2 = FC.clampCeiling(v2, 900, out, 700)
		end
		expect(v2.Y >= -40 - 1e-6 and v2.Y <= -39).toBe(true)
		expect(FC.clampCeiling(Vector3.new(0, -90, 0), 900, out, 700).Y).toBe(-90)
	end)

	it("landing: ground in range, a landable slope, a descent and the take-off grace; guided descent speeds", function()
		local hip = 3
		expect(FC.shouldLand(5, 1, hip, -10, 2, FC.LAND_DISTANCE)).toBe(true)
		expect(FC.shouldLand(nil, nil, hip, -10, 2, FC.LAND_DISTANCE)).toBe(false)
		expect(FC.shouldLand(hip + FC.LAND_DISTANCE + 0.5, 1, hip, -10, 2, FC.LAND_DISTANCE)).toBe(false)
		expect(FC.shouldLand(5, 0.3, hip, -10, 2, FC.LAND_DISTANCE)).toBe(false)
		expect(FC.shouldLand(5, 1, hip, 0, 2, FC.LAND_DISTANCE)).toBe(false)
		expect(FC.shouldLand(5, 1, hip, -10, FC.LAND_GRACE * 0.5, FC.LAND_DISTANCE)).toBe(false)
		expect(FC.descentSpeed(nil)).toBe(FC.LAND_DESCENT_SPEED)
		expect(FC.descentSpeed(5)).toBe(FC.LAND_DESCENT_SPEED)
		expect(FC.descentSpeed(1000)).toBe(FC.LAND_DESCENT_MAX)
		expect(FC.MANUAL_LAND_RANGE >= WorldLayout.PLANET_RADIUS * 1.5).toBe(true)
	end)

	it("take-off validation order and the toggle cooldown", function()
		local ok = { alive = true, inRift = false, harvesting = false, warping = false }
		local function code(st: any, c: any, t: number?): string
			local _, k = FC.canFly(st, c, t or 100)
			return k
		end
		expect(code({ flying = true }, ok)).toBe("ALREADY_FLYING")
		expect(code({ flying = false }, { alive = false })).toBe("DEAD")
		expect(code({ flying = false }, { alive = true, inRift = true })).toBe("IN_RIFT")
		expect(code({ flying = false }, { alive = true, harvesting = true })).toBe("HARVESTING")
		expect(code({ flying = false }, { alive = true, warping = true })).toBe("BUSY")
		local allowed, c1, info = FC.canFly({ flying = false, toggledAt = 99.5 }, ok, 100)
		expect(allowed).toBe(false)
		expect(c1).toBe("COOLDOWN")
		expect(near(info.retryIn, FC.TOGGLE_COOLDOWN - 0.5)).toBe(true)
		expect(code({ flying = false, toggledAt = 99 - FC.TOGGLE_COOLDOWN }, ok)).toBe("OK")
	end)

	it("wiring: Flight_Toggle rate limit, walk-mode actions refused while flying, Flight modules replace the Jetpack", function()
		expect(NetConfig.RATE_LIMITS.Flight_Toggle ~= nil).toBe(true)
		for _, name in { "Harvest_Enter", "Harvest_Charge", "Harvest_Fire", "Expedition_Start" } do
			expect(NetConfig.FLIGHT_BLOCKED[name]).toBe(true)
		end
		for _, name in { "Travel_Warp", "Character_Recover", "Harvest_Exit", "Flight_Toggle", "Planet_Visit", "Profile_RequestSnapshot" } do
			expect(NetConfig.FLIGHT_BLOCKED[name]).toBe(nil)
		end
		expect(type(RemoteGuard.addGate)).toBe("function")
		expect(SSS.PF_Server.Services:FindFirstChild("FlightController") ~= nil).toBe(true)
		expect(SSS.PF_Server.Services:FindFirstChild("JetpackService")).toBe(nil)
		expect(RS.PF_Shared.Config:FindFirstChild("JetpackConfig")).toBe(nil)
		local client = StarterPlayer.StarterPlayerScripts:FindFirstChild("PF_Client") :: Instance
		local controllers = client:FindFirstChild("Controllers") :: Instance
		expect(controllers:FindFirstChild("FlightController") ~= nil).toBe(true)
		expect(controllers:FindFirstChild("FlightFX") ~= nil).toBe(true)
		expect(controllers:FindFirstChild("JetpackController")).toBe(nil)
		local ui = client:FindFirstChild("UI") :: Instance
		expect(ui:FindFirstChild("FlightHud") ~= nil).toBe(true)
		expect(ui:FindFirstChild("JetpackHud")).toBe(nil)
	end)
end
