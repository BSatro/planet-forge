--!strict
-- FlightController (client) — owner: Gameplay (Flight System 2026-12-02; Astronaut EVA tune 2026-12-03, replacing
-- the Jetpack; camera-relative steering 2026-12-03 evening). Flight for the local character, tuned to feel like an
-- EVA jetpack. Camera-relative: the camera always looks exactly along the flight view (yaw / pitch in the flight
-- frame), W flies along that look, and the body turns smoothly to face it (yaw AND pitch, clamped). On take-off a
-- view below the horizon (the walking camera looks down) eases up to level unless the player turns the camera.
--
-- Walk mode = the existing GravityController (unchanged). Taking off asks the server (Flight_Toggle "fly"); on OK
-- this controller DETACHES GravityController through its public API and drives the root with:
--   * a LinearVelocity whose target velocity ramps towards the wished velocity at ACCELERATION and back at BRAKE
--     (inertia: never a velocity snap), with MaxForce limited to mass * (gravity + BRAKE * FORCE_HEADROOM) so
--     collisions and the ramp both feel physical; camera-relative 3D input (pitch included), soft ceiling
--   * an AlignOrientation: the body turns smoothly to face the camera look (view yaw + view pitch clamped to
--     BODY_PITCH_MAX) and leans into fast flight (pitch forward up to MAX_LEAN at boost speed, a kick while
--     accelerating, back while braking, roll into strafes)
--   * thruster flames (FlightFX) on the backpack, rate scaled by the thrust in use, bigger + smoke while boosting
-- Boost (Shift / L3 / touch SPRINT): no fuel; a meter (0..1) drains while boosting, pauses for the cooldown, then
-- recharges on its own. The server owns it (boost reply + PF_FlightBoost); this module predicts it with
-- FlightConfig.meterAt for a smooth HUD and adopts the server value when the prediction drifts.
-- Landing re-ATTACHES GravityController (resetFacing + CameraController.snapBehind):
--   * auto: descending onto landable ground within LAND_DISTANCE below the feet (after a short take-off grace)
--   * F while flying: guided descent onto ground within MANUAL_LAND_RANGE (fast high up, slow final approach;
--     F again cancels); no ground in range or deep space = drop into walk mode (GravityController catches it;
--     in deep space CharacterService's recovery brings the player back)
--   * forced: server ends flight (PF_Flying cleared: warp, rift, respawn) or a warp transition starts
-- Camera: while flying GravityController has no root, so CameraController idles; this module renders a chase camera
-- at RenderPriority.Camera + 2: its AIM is exactly the flight view (so the screen centre is where W flies), only its
-- POSITION trails smoothly; the flight "up" follows the nearest gravity only to keep the horizon level. Right-drag /
-- touch drag / right stick turn camera and flight view together; wheel zoom; boost FOV.
-- Input: F / DPadDown toggle; WASD / left stick = move relative to the view (pitch included);
-- Space / ButtonA / ButtonR2 / touch jump = up; LeftControl / C / ButtonL2 = down.
-- Studio test hooks: player attribute PFTestFlightCmd = "toggle" | "land" | "boost" | "takeoff"; character attributes
-- PFTestMove (Vector3, ControlModule convention), PFTestFlyVertical (-1..1), PFTestFlyLook (world Vector3).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.PF_Shared
local FlightConfig = require(Shared.Config.FlightConfig)
local GravityFields = require(Shared.Gravity.GravityFields)
local Signal = require(Shared.Util.Signal)
local ProfileClient = require(Shared.Client.ProfileClient)
local CharacterAnimator = require(script.Parent.CharacterAnimator)
local SprintInput = require(script.Parent.SprintInput)
local FlightFX = require(script.Parent.FlightFX)

local FlightController = {}
FlightController.Changed = Signal.new() -- (flying: boolean)
FlightController.Notice = Signal.new() -- (text: string, kind: string?)
FlightController.BoostChanged = Signal.new() -- ()

local CAM = FlightConfig.CAMERA
local REASONS: { [string]: string } = {
	ALREADY_FLYING = "You're already flying.",
	DEAD = "You can't fly right now.",
	IN_RIFT = "Flight is disabled inside a rift.",
	HARVESTING = "Leave the harvester first.",
	BUSY = "You're travelling — try again in a moment.",
	COOLDOWN = "One moment…",
	RATE_LIMITED = "One moment…",
	NOT_FLYING = "You're not flying.",
	EMPTY = "Boost is recharging.",
	TIMEOUT = "The server didn't answer — try again.",
}

local player = Players.LocalPlayer
local gravity: any = nil
local cameraCtl: any = nil
local fields = GravityFields.buildDefault()
local flying = false
local busy = false
local stats: FlightConfig.Stats = FlightConfig.stats(nil)
local boostUntil, boostReadyAt = 0, 0
local meterState = { meter = FlightConfig.BOOST_METER_MAX, from = 0, boostUntil = 0, regenAt = 0 }
local char: Model? = nil
local root: BasePart? = nil
local hum: Humanoid? = nil
local att: Attachment? = nil
local lv: LinearVelocity? = nil
local ao: AlignOrientation? = nil
local fx: FlightFX.Handle? = nil
local diedConn: RBXScriptConnection? = nil
local vel = Vector3.zero
local accelSmoothed = Vector3.zero
local ref = CFrame.identity -- flight reference frame: its UpVector is the flight "up"
local yaw, pitch = 0, 0
local camDist = CAM.DISTANCE
local camPos: Vector3? = nil
local fovOffset = 0
local takeoffAt = 0
local levelUntil = 0 -- take-off view levelling runs until then (os.clock); turning the camera cancels it
local autoDescentSince: number? = nil
local descentDeadline = 0
local gamepadLook = Vector2.zero
local touches: { [InputObject]: boolean } = {}
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
local moveAction: InputAction? = nil
local jumpAction: InputAction? = nil
local controls: any = nil
local nextResolve = 0
local attrAcc = 0
local lastThrust = 0

local function serverNow(): number
	return Workspace:GetServerTimeNow()
end

local function notice(text: string, kind: string?)
	FlightController.Notice:Fire(text, kind)
end

local function reasonText(code: any, data: any): string
	if code == "COOLDOWN" and type(data) == "table" and type(data.retryIn) == "number" then
		return string.format("Boost ready in %d s.", math.ceil(data.retryIn))
	end
	return REASONS[tostring(code)] or ("Flight: " .. tostring(code))
end

local function meterNow(): number
	return FlightConfig.meterAt(meterState, stats, serverNow())
end

local function adoptMeter(data: any)
	if type(data) == "table" and type(data.meter) == "number" then
		meterState = {
			meter = data.meter,
			from = if type(data.meterFrom) == "number" then data.meterFrom else serverNow(),
			boostUntil = if type(data.boostUntil) == "number" then data.boostUntil else 0,
			regenAt = if type(data.regenAt) == "number" then data.regenAt else 0,
		}
	end
	if type(data) == "table" and type(data.boostReadyAt) == "number" then
		boostReadyAt = data.boostReadyAt
	end
end

----------------------------------------------------------------------------------------------------
-- input (same sources as GravityController: 2026 PlayerModule input actions, legacy ControlModule fallback)
local function resolveInput()
	local t = os.clock()
	if t < nextResolve then
		return
	end
	nextResolve = t + 1
	if not (moveAction and moveAction.Parent) then
		moveAction, jumpAction = nil, nil
		local pm = game:GetService("StarterPlayer"):FindFirstChild("PlayerModule")
		local ctx = pm and pm:FindFirstChild("InputContexts")
		ctx = ctx and ctx:FindFirstChild("CharacterContext")
		if ctx then
			local m, j = ctx:FindFirstChild("MoveAction"), ctx:FindFirstChild("JumpAction")
			moveAction = if m and m:IsA("InputAction") then m else nil
			jumpAction = if j and j:IsA("InputAction") then j else nil
		end
	end
	if not moveAction and not controls then
		local ps = player:FindFirstChild("PlayerScripts")
		local legacy = ps and ps:FindFirstChild("PlayerModule")
		if legacy and legacy:IsA("ModuleScript") then
			local ok, pm = pcall(require, legacy)
			if ok and type(pm) == "table" and (pm :: any).GetControls then
				controls = (pm :: any):GetControls()
			end
		end
	end
end

-- ControlModule convention: X = right, Z = -forward, |v| <= 1.
local function readMove(): Vector3
	local c = char
	if RunService:IsStudio() and c then
		local o = c:GetAttribute("PFTestMove")
		if typeof(o) == "Vector3" then
			return o
		end
	end
	resolveInput()
	if moveAction then
		local ok, v = pcall(moveAction.GetState, moveAction)
		if ok and typeof(v) == "Vector2" then
			return Vector3.new(v.X, 0, -v.Y)
		end
	end
	if controls then
		local ok, v = pcall(controls.GetMoveVector, controls)
		if ok and typeof(v) == "Vector3" then
			return v
		end
	end
	return Vector3.zero
end

local function readVertical(): number
	local c, h = char, hum
	if RunService:IsStudio() and c then
		local o = c:GetAttribute("PFTestFlyVertical")
		if type(o) == "number" then
			return math.clamp(o, -1, 1)
		end
	end
	if UserInputService:GetFocusedTextBox() then
		return 0
	end
	local v = 0
	local up = UserInputService:IsKeyDown(Enum.KeyCode.Space)
		or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonA)
		or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonR2)
	if not up and jumpAction then
		local ok, s = pcall(jumpAction.GetState, jumpAction)
		up = ok and s == true
	end
	if not up and h and h.Jump then
		up = true -- touch jump button on the legacy control scheme
		h.Jump = false
	end
	if up then
		v += 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.C)
		or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonL2) then
		v -= 1
	end
	return v
end

----------------------------------------------------------------------------------------------------
-- flight frame (parallel-transported like CameraController so flying over a pole never flips the view)
local function rotateRefTowards(up: Vector3, alpha: number)
	local cur = ref.UpVector
	local angle = math.acos(math.clamp(cur:Dot(up), -1, 1))
	if angle < 1e-5 then
		return
	end
	local axis = cur:Cross(up)
	if axis.Magnitude < 1e-6 then
		axis = ref.RightVector
	end
	ref = CFrame.fromAxisAngle(axis.Unit, angle * alpha) * ref
	ref = CFrame.fromMatrix(Vector3.zero, ref.RightVector, ref.UpVector):Orthonormalize()
end

local function viewRot(): CFrame
	return ref * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)
end

local function setLook(dir: Vector3)
	if dir.Magnitude < 1e-3 then
		return
	end
	local l = ref:VectorToObjectSpace(dir.Unit)
	yaw = math.atan2(-l.X, -l.Z)
	pitch = math.clamp(math.asin(math.clamp(l.Y, -1, 1)), CAM.MIN_PITCH, CAM.MAX_PITCH)
end

local function rotateView(dx: number, dy: number)
	local cfg = if cameraCtl then cameraCtl.CONFIG else nil
	local scale = if cfg then cfg.SensitivityScale or 1 else 1
	local inv = cfg and cfg.InvertY == true
	yaw -= dx * scale
	pitch = math.clamp(pitch - dy * scale * (if inv then -1 else 1), CAM.MIN_PITCH, CAM.MAX_PITCH)
	levelUntil = 0 -- the player took the view: no take-off levelling
end

local function hipTarget(): number
	local h, r = hum, root
	if not h or not r then
		return 3
	end
	return h.HipHeight + r.Size.Y * 0.5
end

local function tangent(v: Vector3, up: Vector3): Vector3
	return v - up * v:Dot(up)
end

----------------------------------------------------------------------------------------------------
-- enter / exit
local function destroyMovers()
	if diedConn then
		diedConn:Disconnect()
		diedConn = nil
	end
	if fx then
		fx.destroy()
		fx = nil
	end
	for _, inst in { lv, ao, att } :: { Instance? } do
		if inst then
			inst:Destroy()
		end
	end
	lv, ao, att = nil, nil, nil
end

local function restoreFov()
	if fovOffset ~= 0 then
		local cam = Workspace.CurrentCamera
		cam.FieldOfView -= fovOffset
		fovOffset = 0
	end
end

-- mode: "land" (placement given), "drop" (keep position/velocity), "dead" (no re-attach)
local function exitFlight(mode: string, placement: CFrame?)
	if not flying then
		return
	end
	flying = false
	autoDescentSince = nil
	lastThrust = 0
	local t = serverNow()
	if t < boostUntil then
		-- mirrors the server: landing mid-boost ends it, the meter keeps the rest, cooldown + recharge pause start now
		meterState = { meter = meterNow(), from = t, boostUntil = 0, regenAt = t + stats.boostRegenDelay }
		boostUntil = 0
		boostReadyAt = t + stats.boostCooldown
	end
	destroyMovers()
	restoreFov()
	local c, r, h = char, root, hum
	char, root, hum = nil, nil, nil
	player:SetAttribute("PFFlightLocal", nil)
	if mode ~= "dead" and c and r and h and c.Parent and h.Health > 0 and player.Character == c then
		if placement then
			r.CFrame = placement
			r.AssemblyLinearVelocity = Vector3.zero -- landing placement only (flight itself never sets velocity)
		end
		r.AssemblyAngularVelocity = Vector3.zero
		if gravity then
			gravity.attach(c)
			gravity.resetFacing()
		end
		if cameraCtl then
			cameraCtl.snapBehind()
		end
	end
	FlightController.Changed:Fire(false)
end

local function sendWalk(reason: string)
	task.spawn(function()
		ProfileClient.request("Flight_Toggle", { action = "walk", reason = reason })
	end)
end

local function enterFlight(data: any): boolean
	local c = player.Character
	local r = c and c:FindFirstChild("HumanoidRootPart") :: BasePart?
	local h = c and c:FindFirstChildOfClass("Humanoid")
	if not c or not r or not h or h.Health <= 0 then
		return false
	end
	local s = FlightConfig.stats(nil)
	for k in s do
		local v = data[k]
		if type(v) == "number" then
			(s :: any)[k] = v -- the server's effective stats (pets / upgrades)
		end
	end
	stats = s
	adoptMeter(data)
	local up = if gravity then gravity.getUp() else r.CFrame.UpVector
	local look = Workspace.CurrentCamera.CFrame.LookVector
	if gravity then
		gravity.detach() -- GravityController stops driving the character (public API; it is re-attached on landing)
	end
	CharacterAnimator.attach(c)
	char, root, hum = c, r, h
	h.EvaluateStateMachine = false
	ref = CFrame.identity
	rotateRefTowards(up, 1)
	setLook(look)
	pitch = math.clamp(pitch, math.rad(-35), math.rad(25))

	local a = Instance.new("Attachment")
	a.Name = "PF_FlightAttachment"
	a.Parent = r
	local l = Instance.new("LinearVelocity")
	l.Name = "PF_FlightVelocity"
	l.Attachment0 = a
	l.RelativeTo = Enum.ActuatorRelativeTo.World
	l.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	l.MaxForce = r.AssemblyMass * (Workspace.Gravity + stats.brake * FlightConfig.FORCE_HEADROOM)
	l.VectorVelocity = r.AssemblyLinearVelocity
	l.Parent = r
	local o = Instance.new("AlignOrientation")
	o.Name = "PF_FlightAlign"
	o.Mode = Enum.OrientationAlignmentMode.OneAttachment
	o.Attachment0 = a
	o.RigidityEnabled = false
	o.MaxTorque = 1e7
	o.Responsiveness = 12
	o.CFrame = r.CFrame.Rotation
	o.Parent = r
	att, lv, ao = a, l, o
	fx = FlightFX.attach(c)
	diedConn = h.Died:Connect(function()
		if flying then
			exitFlight("dead")
			h.EvaluateStateMachine = true
			h:ChangeState(Enum.HumanoidStateType.Dead)
		end
	end)

	rayParams.FilterDescendantsInstances = { c }
	vel = r.AssemblyLinearVelocity
	accelSmoothed = Vector3.zero
	takeoffAt = os.clock()
	levelUntil = takeoffAt + FlightConfig.TAKEOFF_LEVEL_TIME
	autoDescentSince = nil
	camPos = Workspace.CurrentCamera.CFrame.Position
	flying = true
	player:SetAttribute("PFFlightLocal", true)
	FlightController.Changed:Fire(true)
	return true
end

local function landOn(hitPos: Vector3, up: Vector3)
	local facing = tangent(viewRot().LookVector, up)
	if facing.Magnitude < 1e-3 then
		facing = tangent(ref.LookVector, up)
	end
	if facing.Magnitude < 1e-3 then
		facing = tangent(Vector3.xAxis, up)
	end
	facing = facing.Unit
	local pos = hitPos + up * hipTarget()
	exitFlight("land", CFrame.fromMatrix(pos, facing:Cross(up), up, -facing))
	sendWalk("land")
end

----------------------------------------------------------------------------------------------------
-- public actions
function FlightController.isFlying(): boolean
	return flying
end

function FlightController.getState(): any
	local t = serverNow()
	return {
		flying = flying,
		boostUntil = boostUntil,
		boostReadyAt = boostReadyAt,
		boosting = flying and t < boostUntil,
		meter = meterNow(),
		landing = autoDescentSince ~= nil,
		thrust = lastThrust,
		stats = stats,
	}
end

function FlightController.takeOff()
	if flying or busy then
		return
	end
	if player:GetAttribute("PFInRiftLocal") == true then
		notice(REASONS.IN_RIFT)
		return
	end
	busy = true
	task.spawn(function()
		local ok, code, data = ProfileClient.request("Flight_Toggle", { action = "fly" })
		busy = false
		if ok and type(data) == "table" then
			if not enterFlight(data) then
				sendWalk("toggle")
			end
		elseif code ~= "ALREADY_FLYING" then
			notice(reasonText(code, nil))
		end
	end)
end

-- F while flying: guided descent onto ground below; no ground in range (or deep space) = drop into walk mode.
function FlightController.land()
	if not flying then
		return
	end
	local r = root
	if not r then
		exitFlight("drop")
		sendWalk("toggle")
		return
	end
	local sample = GravityFields.sample(fields, r.Position)
	if sample.kind ~= "space" then
		local hit = Workspace:Raycast(r.Position, -sample.up * FlightConfig.MANUAL_LAND_RANGE, rayParams)
		if hit then
			autoDescentSince = os.clock()
			descentDeadline = os.clock() + FlightConfig.AUTO_DESCENT_TIMEOUT + hit.Distance / 20
			takeoffAt = -math.huge -- no take-off grace for a requested landing
			return
		end
	end
	exitFlight("drop")
	sendWalk("toggle")
end

function FlightController.toggle()
	if flying then
		if autoDescentSince then
			autoDescentSince = nil -- F again cancels the landing
		else
			FlightController.land()
		end
	else
		FlightController.takeOff()
	end
end

function FlightController.boost()
	if not flying or busy then
		return
	end
	local t = serverNow()
	if t < boostUntil then
		return
	end
	if t < boostReadyAt then
		notice(string.format("Boost ready in %d s.", math.ceil(boostReadyAt - t)))
		return
	end
	if meterNow() < FlightConfig.BOOST_MIN_METER then
		notice(REASONS.EMPTY, "warn")
		return
	end
	busy = true
	task.spawn(function()
		local ok, code, data = ProfileClient.request("Flight_Toggle", { action = "boost" })
		busy = false
		if ok and type(data) == "table" then
			boostUntil = data.boostUntil or 0
			adoptMeter(data)
			FlightController.BoostChanged:Fire()
		else
			adoptMeter(data)
			if code ~= "ACTIVE" then
				notice(reasonText(code, data))
			end
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- per-frame
local function step(dt: number)
	if not flying then
		return
	end
	local r, h, l, o = root, hum, lv, ao
	if not r or not r.Parent or not h or h.Health <= 0 or not l or not o then
		exitFlight("dead")
		return
	end
	local pos = r.Position
	local sample = GravityFields.sample(fields, pos)
	local inField = sample.kind ~= "space"
	if inField then
		rotateRefTowards(sample.up, 1 - math.exp(-CAM.UP_FOLLOW_RATE * dt))
	elseif autoDescentSince then
		autoDescentSince = nil -- drifted out of the field: controls back
	end
	local c = char
	if RunService:IsStudio() and c then
		local look = c:GetAttribute("PFTestFlyLook")
		if typeof(look) == "Vector3" then
			setLook(look)
			levelUntil = 0
		end
	end
	if os.clock() < levelUntil then
		-- take-off: the walking camera looked down at the character; ease the view up to level so W flies forward
		pitch = FlightConfig.levelPitch(pitch, dt)
	end
	local up = ref.UpVector
	local rot = viewRot()
	local boosting = serverNow() < boostUntil
	local target: Vector3
	local moveAmount, upAmount = 0, 0
	if autoDescentSince then
		local below = Workspace:Raycast(pos, -sample.up * FlightConfig.MANUAL_LAND_RANGE * 1.2, rayParams)
		target = -sample.up * FlightConfig.descentSpeed(if below then below.Distance - hipTarget() else nil)
	else
		local mv = readMove()
		local vert = readVertical()
		local wish = rot.RightVector * mv.X + rot.LookVector * -mv.Z + up * vert * FlightConfig.VERTICAL_FACTOR
		if wish.Magnitude > 1 then
			wish = wish.Unit
		end
		moveAmount = math.min(1, Vector3.new(mv.X, 0, mv.Z).Magnitude)
		upAmount = math.max(0, vert)
		target = wish * (if boosting then stats.boostSpeed else stats.speed)
	end
	local takingOff = os.clock() - takeoffAt < FlightConfig.LAND_GRACE
	if takingOff then
		target += up * FlightConfig.TAKEOFF_SPEED -- lift off the ground during the take-off grace
	end
	local real = r.AssemblyLinearVelocity
	if (real - vel).Magnitude > FlightConfig.SYNC_SLACK then
		vel = real -- a collision stopped / deflected the body: no velocity wind-up against the wall
	end
	local before = vel
	vel = FlightConfig.approach(vel, target, FlightConfig.rateFor(vel, target, stats), dt)
	local alt, outward = FlightConfig.nearestBody(pos)
	vel = FlightConfig.clampCeiling(vel, alt, outward, stats.maxAltitude)
	l.VectorVelocity = vel

	-- body: turns smoothly (AlignOrientation responsiveness) to face the camera look — view yaw and view pitch
	-- (clamped) — and leans into fast flight
	local face = ref * CFrame.Angles(0, yaw, 0) * CFrame.Angles(FlightConfig.bodyPitch(pitch), 0, 0)
	accelSmoothed = accelSmoothed:Lerp((vel - before) / math.max(dt, 1e-3), math.min(1, dt * 6))
	local leanP, leanR = FlightConfig.lean(face:VectorToObjectSpace(vel), face:VectorToObjectSpace(accelSmoothed), stats)
	o.CFrame = face.Rotation * CFrame.Angles(-leanP, 0, 0) * CFrame.Angles(0, 0, -leanR)
	CharacterAnimator.update(if vel.Magnitude > 12 then "fall" else "idle", vel.Magnitude)

	-- thruster flames: main exhaust with move input (full while boosting), lift exhaust going up / taking off,
	-- a faint hover flame inside a gravity field, nothing while coasting in deep space
	lastThrust = math.max(moveAmount, upAmount)
	local fxh = fx
	if fxh then
		local back = if boosting and moveAmount > 0 then 1 else moveAmount
		local down = if takingOff then 1 else upAmount
		if inField and down < 0.18 then
			down = if autoDescentSince then 0.3 else 0.18
		end
		fxh.set(back, down, boosting and moveAmount > 0)
	end

	-- landing
	if inField then
		local gUp = sample.up
		local hip = hipTarget()
		local hit = Workspace:Raycast(pos, -gUp * (hip + stats.landDistance + 2), rayParams)
		if hit and FlightConfig.shouldLand(hit.Distance, hit.Normal:Dot(gUp), hip, vel:Dot(gUp), os.clock() - takeoffAt, stats.landDistance) then
			landOn(hit.Position, gUp)
			return
		end
		if autoDescentSince and os.clock() > descentDeadline then
			local far = Workspace:Raycast(pos, -gUp * stats.landDistance * 4, rayParams)
			if far then
				landOn(far.Position, gUp)
			else
				exitFlight("drop")
				sendWalk("toggle")
			end
			return
		end
	end

	attrAcc += dt
	if attrAcc >= 0.2 then
		attrAcc = 0
		player:SetAttribute("PFFlightSpeed", math.floor(real.Magnitude + 0.5))
		player:SetAttribute("PFFlightMeter", math.floor(meterNow() * 100 + 0.5) / 100)
	end
end

local function renderCamera(dt: number)
	if not flying then
		return
	end
	if cameraCtl and cameraCtl.isShowcase and cameraCtl.isShowcase() then
		return
	end
	local r = root
	if not r then
		return
	end
	local cam = Workspace.CurrentCamera
	cam.CameraType = Enum.CameraType.Scriptable
	if gamepadLook.Magnitude > 0.15 then
		local spd = if cameraCtl then cameraCtl.CONFIG.GamepadSpeed else 2.6
		rotateView(gamepadLook.X * spd * dt, -gamepadLook.Y * spd * dt)
	end
	local rot = viewRot()
	local up = ref.UpVector
	local focus = r.Position + up * CAM.HEIGHT
	local offset = -rot.LookVector * camDist + up * 1.5
	local desired = focus + offset
	local hit = Workspace:Raycast(focus, offset, rayParams)
	if hit then
		desired = hit.Position - offset.Unit * 0.6
	end
	local cp = camPos or desired
	cp = cp:Lerp(desired, 1 - math.exp(-CAM.FOLLOW_RATE * dt))
	-- never trail further than 2.5x the zoom distance (high-speed boost)
	local lag = cp - focus
	if lag.Magnitude > camDist * 2.5 then
		cp = focus + lag.Unit * camDist * 2.5
	end
	camPos = cp
	-- the aim is the flight view itself (camera-relative steering: the screen centre is where W flies)
	cam.CFrame = CFrame.lookAt(cp, cp + rot.LookVector, up)
	cam.Focus = CFrame.new(focus)
	-- boost FOV, eased
	local want = if serverNow() < boostUntil and player:GetAttribute("PFReducedMotion") ~= true then CAM.BOOST_FOV_ADD else 0
	local nextOff = fovOffset + (want - fovOffset) * math.min(1, dt * 5)
	if math.abs(want - nextOff) < 0.05 then
		nextOff = want
	end
	cam.FieldOfView += nextOff - fovOffset
	fovOffset = nextOff
end

----------------------------------------------------------------------------------------------------
function FlightController.init(deps: { gravity: any, camera: any })
	gravity = deps.gravity
	cameraCtl = deps.camera
	FlightFX.init()
	ContextActionService:BindAction("PF_FlightToggle", function(_, state)
		if state == Enum.UserInputState.Begin then
			FlightController.toggle()
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.F, Enum.KeyCode.DPadDown)

	UserInputService.InputBegan:Connect(function(input, gpe)
		if input.UserInputType == Enum.UserInputType.Touch and not gpe then
			touches[input] = true
		end
		if not flying or UserInputService:GetFocusedTextBox() then
			return
		end
		if input.KeyCode == Enum.KeyCode.LeftShift or (input.KeyCode == Enum.KeyCode.ButtonL3 and not gpe) then
			FlightController.boost()
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		touches[input] = nil
	end)
	UserInputService.InputChanged:Connect(function(input, gpe)
		if not flying then
			return
		end
		local t = input.UserInputType
		local cfg = if cameraCtl then cameraCtl.CONFIG else nil
		if t == Enum.UserInputType.MouseMovement then
			if UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
				local s = if cfg then cfg.MouseSensitivity else 0.0045
				rotateView(input.Delta.X * s, input.Delta.Y * s)
			end
		elseif t == Enum.UserInputType.MouseWheel and not gpe then
			camDist = math.clamp(camDist - input.Position.Z * 2.5, CAM.MIN_DISTANCE, CAM.MAX_DISTANCE)
		elseif t == Enum.UserInputType.Touch and touches[input] then
			local n = 0
			for _ in touches do
				n += 1
			end
			if n == 1 then
				local s = if cfg then cfg.TouchSensitivity else 0.008
				rotateView(input.Delta.X * s, input.Delta.Y * s)
			end
		elseif t == Enum.UserInputType.Gamepad1 and input.KeyCode == Enum.KeyCode.Thumbstick2 then
			gamepadLook = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
	-- touch SPRINT button = boost while flying (momentary: the toggle is released again)
	SprintInput.ToggleChanged:Connect(function(on: boolean)
		if flying and on then
			FlightController.boost()
			SprintInput.setToggled(false)
		end
	end)
	-- server-ended flight (warp, rift, respawn) and warp transitions
	player:GetAttributeChangedSignal("PF_Flying"):Connect(function()
		if flying and player:GetAttribute("PF_Flying") ~= true then
			exitFlight("drop")
		end
	end)
	-- boost meter: the server's value wins whenever the prediction drifted (not during a boost)
	player:GetAttributeChangedSignal("PF_FlightBoost"):Connect(function()
		local m = player:GetAttribute("PF_FlightBoost")
		local t = serverNow()
		if type(m) == "number" and t >= boostUntil and math.abs(meterNow() - m) > 0.06 then
			meterState = { meter = m, from = t, boostUntil = 0, regenAt = meterState.regenAt or 0 }
		end
	end)
	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("PF_Remotes", 15)
		local tr = remotes and remotes:WaitForChild("Travel_Transition", 15)
		if tr and tr:IsA("RemoteEvent") then
			tr.OnClientEvent:Connect(function(msg)
				if flying and type(msg) == "table" and msg.phase == "out" then
					exitFlight("drop")
				end
			end)
		end
	end)
	player.CharacterAdded:Connect(function()
		if flying then
			exitFlight("dead")
		end
	end)
	if RunService:IsStudio() then
		player:GetAttributeChangedSignal("PFTestFlightCmd"):Connect(function()
			local cmd = player:GetAttribute("PFTestFlightCmd")
			if cmd == nil then
				return
			end
			player:SetAttribute("PFTestFlightCmd", nil)
			if cmd == "toggle" then
				FlightController.toggle()
			elseif cmd == "land" then
				FlightController.land()
			elseif cmd == "boost" then
				FlightController.boost()
			elseif cmd == "takeoff" then
				FlightController.takeOff()
			end
		end)
	end
	RunService.PreSimulation:Connect(step)
	RunService:BindToRenderStep("PF_FlightCamera", Enum.RenderPriority.Camera.Value + 2, renderCamera)
end

return FlightController
