--!strict
-- FlightConfig — owner: Gameplay (Flight System 2026-12-02; Astronaut EVA tune 2026-12-03, replacing the
-- short-lived Jetpack; camera-relative steering + delayed meter recharge 2026-12-03 evening). Tuning for the flight
-- mode plus the pure rules shared by the client controller (movement, boost meter prediction), the server
-- (Flight_Toggle validation, boost meter) and the tests. No Instance access.
--
-- Walk mode is the existing GravityController (unchanged). Fly mode detaches it and moves the character with a
-- force-limited LinearVelocity (the target velocity ramps at ACCELERATION / BRAKE, so the body keeps its inertia)
-- and an AlignOrientation (the body turns smoothly to face the camera look, yaw AND pitch, and leans into fast
-- flight); W flies along the camera look. Landing re-attaches GravityController.
-- No fuel: boost is gated by a meter that drains while boosting and recharges on its own after the cooldown.
local WorldLayout = require(script.Parent.WorldLayout)

local FlightConfig = {}

-- movement
FlightConfig.BASE_SPEED = 45 -- studs/s cruise at full input
FlightConfig.BOOST_SPEED = 110 -- studs/s while boosting (fast travel between planets, raids)
FlightConfig.ACCELERATION = 80 -- studs/s^2 towards the wished velocity
FlightConfig.BRAKE = 130 -- studs/s^2 when slowing down / stopping (input released)
FlightConfig.VERTICAL_FACTOR = 0.7 -- ascend / descend speed as a fraction of the current speed
FlightConfig.TAKEOFF_SPEED = 15 -- studs/s lift along "up" during the take-off grace
FlightConfig.TAKEOFF_LEVEL_TIME = 1.2 -- after take-off a view below the horizon eases up to level for this long ...
FlightConfig.TAKEOFF_LEVEL_RATE = math.rad(60) -- ... at this rate (rad/s), unless the player turns the camera
FlightConfig.MAX_LEAN = math.rad(45) -- body lean into fast flight (pitch forward, roll into strafes)
FlightConfig.BODY_PITCH_MAX = math.rad(75) -- the body faces the camera look; its pitch is clamped to +-this
FlightConfig.ACCEL_LEAN = 0.35 -- extra lean from acceleration (thrust kick), fraction of MAX_LEAN
FlightConfig.FORCE_HEADROOM = 1.6 -- LinearVelocity.MaxForce = mass * (Workspace.Gravity + BRAKE * this)
FlightConfig.SYNC_SLACK = 25 -- studs/s: if a collision stops the body, the controller adopts the real velocity
-- boost (no fuel; the meter is normalised 0..1)
FlightConfig.BOOST_DURATION = 3 -- seconds of full boost
FlightConfig.BOOST_COOLDOWN = 6 -- seconds after a boost ends before the meter recharges (and before the next boost)
FlightConfig.BOOST_REGEN_DELAY = FlightConfig.BOOST_COOLDOWN -- recharge pause after a boost (0 = recharge at once)
FlightConfig.BOOST_RECHARGE_RATE = 1 -- multiplier on BOOST_METER_REGEN (1 = normal; pets / upgrades raise it)
FlightConfig.BOOST_METER_MAX = 1
FlightConfig.BOOST_METER_DRAIN = 0.33 -- per second while boosting (a full meter = ~3 s of boost)
FlightConfig.BOOST_METER_REGEN = 0.2 -- per second while idle (empty -> full in 5 s)
FlightConfig.BOOST_MIN_METER = 0.2 -- a boost needs this much meter (~0.6 s), so a tap at 1 % can't waste the cooldown
FlightConfig.BOOST_METER_LOW = 0.3 -- HUD: yellow below this ...
FlightConfig.BOOST_METER_EMPTY = 0.05 -- ... red at or below this (a full 3 s boost ends at ~0.01)
-- landing
FlightConfig.LAND_DISTANCE = 6 -- studs between the feet and the ground below at which a descent lands
FlightConfig.LAND_MIN_DESCENT = 2 -- studs/s towards the surface needed to auto-land (skimming does not land)
FlightConfig.LAND_GRACE = 0.8 -- seconds after take-off with no auto-landing
FlightConfig.LAND_MIN_GROUND_DOT = 0.55 -- surfaces steeper than ~56 degrees are not landable (same as walking)
FlightConfig.MANUAL_LAND_RANGE = 320 -- F while flying: guided descent onto ground within this many studs below
FlightConfig.LAND_DESCENT_SPEED = 14 -- guided descent: final approach speed (studs/s) ...
FlightConfig.LAND_DESCENT_MAX = 45 -- ... faster higher up: LAND_DESCENT_GAIN * ground distance, clamped
FlightConfig.LAND_DESCENT_GAIN = 0.4
FlightConfig.AUTO_DESCENT_TIMEOUT = 6 -- plus ground distance / 20 s; a guided descent that never lands drops to walk
-- limits
FlightConfig.MAX_ALTITUDE = 700 -- studs above the nearest planet / THE FORGE: a soft ceiling (optional, nil = none)
FlightConfig.CEILING_PULL = 0.6 -- 1/s pull back towards the ceiling when above it
FlightConfig.TOGGLE_COOLDOWN = 1 -- seconds between take-offs (server)
-- thruster visuals (FlightFX)
FlightConfig.THRUSTER_FLAME_COLOR = Color3.fromRGB(255, 150, 60)
FlightConfig.THRUSTER_CORE_COLOR = Color3.fromRGB(120, 210, 255)
FlightConfig.BACKPACK_OFFSET = Vector3.new(0, 0.4, 0.75) -- nozzles behind the back, relative to the root

FlightConfig.CAMERA = {
	DISTANCE = 18,
	MIN_DISTANCE = 8,
	MAX_DISTANCE = 45,
	HEIGHT = 3, -- focus above the root along the flight "up"
	FOLLOW_RATE = 8, -- 1/s, camera position smoothing
	UP_FOLLOW_RATE = 1.5, -- 1/s, how fast the flight "up" turns to the nearest gravity up (0 in deep space)
	MIN_PITCH = math.rad(-80),
	MAX_PITCH = math.rad(80),
	BOOST_FOV_ADD = 8,
}

-- Pets / upgrades later: modifier tables { speedMul?, boostMul?, boostDurationAdd?, cooldownMul?, rechargeMul? }.
FlightConfig.LIMITS = { MAX_SPEED_MUL = 3, MAX_BOOST_MUL = 3, MAX_DURATION_ADD = 5, MIN_COOLDOWN = 2, MAX_RECHARGE_MUL = 4 }

export type Stats = {
	speed: number,
	boostSpeed: number,
	boostDuration: number,
	boostCooldown: number,
	boostMeterMax: number,
	boostMeterDrain: number,
	boostMeterRegen: number,
	boostRegenDelay: number,
	acceleration: number,
	brake: number,
	landDistance: number,
	maxAltitude: number?,
}

function FlightConfig.stats(mods: { any }?): Stats
	local L = FlightConfig.LIMITS
	local speedMul, boostMul, durAdd, cdMul, rechargeMul = 1, 1, 0, 1, 1
	for _, m in mods or {} do
		if type(m) == "table" then
			speedMul *= if type(m.speedMul) == "number" and m.speedMul > 0 then m.speedMul else 1
			boostMul *= if type(m.boostMul) == "number" and m.boostMul > 0 then m.boostMul else 1
			durAdd += if type(m.boostDurationAdd) == "number" then m.boostDurationAdd else 0
			cdMul *= if type(m.cooldownMul) == "number" and m.cooldownMul > 0 then m.cooldownMul else 1
			rechargeMul *= if type(m.rechargeMul) == "number" and m.rechargeMul > 0 then m.rechargeMul else 1
		end
	end
	speedMul = math.clamp(speedMul, 0.25, L.MAX_SPEED_MUL)
	boostMul = math.clamp(boostMul, 0.25, L.MAX_BOOST_MUL)
	durAdd = math.clamp(durAdd, 0, L.MAX_DURATION_ADD)
	rechargeMul = math.clamp(rechargeMul, 0.25, L.MAX_RECHARGE_MUL)
	local F = FlightConfig
	local duration = F.BOOST_DURATION + durAdd
	local cooldown = math.max(L.MIN_COOLDOWN, F.BOOST_COOLDOWN * cdMul)
	return {
		speed = F.BASE_SPEED * speedMul,
		boostSpeed = F.BOOST_SPEED * speedMul * boostMul,
		boostDuration = duration,
		boostCooldown = cooldown,
		boostMeterMax = F.BOOST_METER_MAX,
		-- a longer boost (pets) drains the same full meter over its whole duration
		boostMeterDrain = F.BOOST_METER_DRAIN * F.BOOST_DURATION / duration,
		boostMeterRegen = F.BOOST_METER_REGEN * F.BOOST_RECHARGE_RATE * rechargeMul,
		boostRegenDelay = math.min(F.BOOST_REGEN_DELAY, cooldown),
		acceleration = F.ACCELERATION * speedMul,
		brake = F.BRAKE * speedMul,
		landDistance = F.LAND_DISTANCE,
		maxAltitude = F.MAX_ALTITUDE,
	}
end

-- Moves `current` towards `target` by at most `rate * dt` (studs/s).
function FlightConfig.approach(current: Vector3, target: Vector3, rate: number, dt: number): Vector3
	local d = target - current
	local step = rate * dt
	if d.Magnitude <= step then
		return target
	end
	return current + d.Unit * step
end

-- The rate to use: accelerate towards a faster wish, brake when the wish is slower or opposite.
function FlightConfig.rateFor(current: Vector3, target: Vector3, s: Stats): number
	if target.Magnitude < 1e-3 or target.Magnitude < current.Magnitude or target:Dot(current) < 0 then
		return s.brake
	end
	return s.acceleration
end

-- Body pitch that faces the camera look: the view pitch, clamped to BODY_PITCH_MAX.
function FlightConfig.bodyPitch(viewPitch: number): number
	return math.clamp(viewPitch, -FlightConfig.BODY_PITCH_MAX, FlightConfig.BODY_PITCH_MAX)
end

-- Take-off levelling: the walking camera looks down at the character, so a view pitched below the horizon eases up
-- to level (never past it; a view above the horizon is kept). W right after F then flies forward, not straight back
-- into the ground.
function FlightConfig.levelPitch(viewPitch: number, dt: number): number
	if viewPitch >= 0 then
		return viewPitch
	end
	return math.min(0, viewPitch + FlightConfig.TAKEOFF_LEVEL_RATE * dt)
end

-- Body lean (radians) from the velocity and the acceleration in the view frame (x right, z = -forward):
-- pitch forward with forward speed (full lean at boost speed) plus a kick while accelerating, back while braking;
-- roll into sideways motion. Both clamped to MAX_LEAN.
function FlightConfig.lean(localVel: Vector3, localAccel: Vector3, s: Stats): (number, number)
	local F = FlightConfig
	local fwd = -localVel.Z / math.max(s.boostSpeed, 1)
	local kick = -localAccel.Z / math.max(s.acceleration, 1) * F.ACCEL_LEAN
	local pitch = math.clamp((fwd + kick) * F.MAX_LEAN, -F.MAX_LEAN * 0.35, F.MAX_LEAN)
	local side = localVel.X / math.max(s.boostSpeed, 1) + localAccel.X / math.max(s.acceleration, 1) * F.ACCEL_LEAN
	local roll = math.clamp(side * F.MAX_LEAN, -F.MAX_LEAN, F.MAX_LEAN)
	return pitch, roll
end

-- Nearest body for the ceiling: every active planet slot (sphere) and THE FORGE (deck disc as a sphere).
-- Returns the altitude above its surface and the outward unit vector.
function FlightConfig.nearestBody(pos: Vector3): (number, Vector3)
	local bestAlt, bestOut = math.huge, Vector3.yAxis
	for _, slot in WorldLayout.ACTIVE_SLOTS do
		local c = WorldLayout.getSlotCenter(slot)
		local d = pos - c
		local alt = d.Magnitude - WorldLayout.PLANET_RADIUS
		if alt < bestAlt then
			bestAlt, bestOut = alt, if d.Magnitude > 1e-3 then d.Unit else Vector3.yAxis
		end
	end
	local st = pos - WorldLayout.STATION_CENTER
	local altS = st.Magnitude - WorldLayout.STATION_DECK_SIZE.X * 0.5
	if altS < bestAlt then
		bestAlt, bestOut = altS, if st.Magnitude > 1e-3 then st.Unit else Vector3.yAxis
	end
	return bestAlt, bestOut
end

-- Soft ceiling: at/above maxAltitude the outward part of the velocity is removed; above it the outward component is
-- capped at a gentle inward speed (over * CEILING_PULL, at most 40 studs/s) that brings the character back. The cap
-- is a limit, not an added push, so applying it every frame never accumulates. nil maxAltitude = no ceiling.
function FlightConfig.clampCeiling(vel: Vector3, altitude: number, outward: Vector3, maxAltitude: number?): Vector3
	if not maxAltitude or altitude < maxAltitude then
		return vel
	end
	local over = altitude - maxAltitude
	local maxOut = if over > 1 then -math.min(over * FlightConfig.CEILING_PULL, 40) else 0
	local out = vel:Dot(outward)
	if out > maxOut then
		return vel - outward * (out - maxOut)
	end
	return vel
end

-- Auto-landing: ground (landable slope) within hipTarget + landDistance below, moving towards it, after the grace.
function FlightConfig.shouldLand(groundDist: number?, groundDot: number?, hipTarget: number, vUp: number, sinceTakeoff: number, landDistance: number): boolean
	if groundDist == nil or groundDot == nil then
		return false
	end
	if sinceTakeoff < FlightConfig.LAND_GRACE then
		return false
	end
	if groundDot < FlightConfig.LAND_MIN_GROUND_DOT then
		return false
	end
	return groundDist <= hipTarget + landDistance and vUp <= -FlightConfig.LAND_MIN_DESCENT
end

-- Guided descent (F): fast high up, LAND_DESCENT_SPEED for the final approach.
function FlightConfig.descentSpeed(groundDist: number?): number
	if groundDist == nil then
		return FlightConfig.LAND_DESCENT_SPEED
	end
	return math.clamp(groundDist * FlightConfig.LAND_DESCENT_GAIN, FlightConfig.LAND_DESCENT_SPEED, FlightConfig.LAND_DESCENT_MAX)
end

-- Boost meter ----------------------------------------------------------------------------------------------------
-- m = { meter (value at `from`), from (server time), boostUntil (a boost runs from `from` to it), regenAt (server
-- time before which the meter does not recharge: boost end + boostRegenDelay) }.
-- Drains at boostMeterDrain during the boost, pauses until regenAt, then recharges at boostMeterRegen; 0..max.
function FlightConfig.meterAt(m: any, s: Stats, now: number): number
	local max = s.boostMeterMax
	local v = m.meter or max
	local a = m.from or now
	local untilT = m.boostUntil or 0
	if untilT > a then
		local e = math.min(now, untilT)
		if e > a then
			v -= s.boostMeterDrain * (e - a)
			a = e
		end
	end
	a = math.max(a, m.regenAt or 0)
	if now > a then
		v += s.boostMeterRegen * (now - a)
	end
	return math.clamp(v, 0, max)
end

-- Server rules ---------------------------------------------------------------------------------------------------
-- st = { flying: boolean, toggledAt: number?, boostUntil: number, boostReadyAt: number, meter, from, regenAt }
-- ctx = { alive, inRift, harvesting, warping }
function FlightConfig.canFly(st: any, ctx: any, now: number): (boolean, string, any?)
	if st.flying then
		return false, "ALREADY_FLYING", nil
	end
	if not ctx.alive then
		return false, "DEAD", nil
	end
	if ctx.inRift then
		return false, "IN_RIFT", nil
	end
	if ctx.harvesting then
		return false, "HARVESTING", nil
	end
	if ctx.warping then
		return false, "BUSY", nil
	end
	if type(st.toggledAt) == "number" and now - st.toggledAt < FlightConfig.TOGGLE_COOLDOWN then
		return false, "COOLDOWN", { retryIn = FlightConfig.TOGGLE_COOLDOWN - (now - st.toggledAt) }
	end
	return true, "OK", nil
end

-- Boost: flying only, one at a time, needs meter >= BOOST_MIN_METER (always > 0), lasts BOOST_DURATION or until the
-- meter is empty, then BOOST_COOLDOWN after it ends. Returns ok, code, until, readyAt, regenAt (server time).
function FlightConfig.boost(st: any, s: Stats, now: number): (boolean, string, number?, number?, number?)
	if not st.flying then
		return false, "NOT_FLYING", nil, nil
	end
	if now < (st.boostUntil or 0) then
		return false, "ACTIVE", st.boostUntil, st.boostReadyAt
	end
	if now < (st.boostReadyAt or 0) then
		return false, "COOLDOWN", nil, st.boostReadyAt
	end
	local meter = FlightConfig.meterAt(st, s, now)
	if meter <= 0 or meter < math.min(FlightConfig.BOOST_MIN_METER, s.boostMeterMax) then
		return false, "EMPTY", nil, st.boostReadyAt
	end
	local untilT = now + math.min(s.boostDuration, meter / math.max(s.boostMeterDrain, 1e-6))
	return true, "OK", untilT, untilT + s.boostCooldown, untilT + s.boostRegenDelay
end

return FlightConfig
