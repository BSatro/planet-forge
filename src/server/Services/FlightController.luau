--!strict
-- FlightController (server) — owner: Gameplay (Flight System 2026-12-02; Astronaut EVA tune + boost meter
-- 2026-12-03, replacing the Jetpack; recharge after the cooldown 2026-12-03 evening). Authority for the flight mode.
--   * Flight_Toggle {requestId, action = "fly" | "walk" | "boost"} -> Action_Result
--       fly   : refused while dead / in a rift / harvesting / warping, or within TOGGLE_COOLDOWN of the last take-off
--               (ALREADY_FLYING, DEAD, IN_RIFT, HARVESTING, BUSY, COOLDOWN {retryIn}); OK data = effective stats
--               (FlightConfig.Stats incl. boostMeterMax / Drain / Regen) + the boost meter
--               { meter, meterFrom, boostUntil, boostReadyAt, regenAt }
--       walk  : always accepted while flying (NOT_FLYING otherwise); landing is client physics, the server only
--               records the mode
--       boost : flying only, one at a time, needs meter >= BOOST_MIN_METER (NOT_FLYING, ACTIVE,
--               COOLDOWN {boostReadyAt, retryIn}, EMPTY); lasts BOOST_DURATION or until the meter is empty, then
--               BOOST_COOLDOWN after it ends. OK data = { boostUntil, boostReadyAt, meter, meterFrom, regenAt } in
--               server time (Workspace:GetServerTimeNow)
--   * No fuel. The boost meter (0..1) drains while boosting, pauses for BOOST_REGEN_DELAY (= the cooldown) after a
--     boost, then recharges on its own (flying or walking).
--   * Player attributes (server-authored, replicated): PF_Flying (true while flying), PF_FlightBoost (meter 0..1,
--     refreshed 4x/s while it changes), PF_FlightBoostUntil (effects).
--   * The server ends flight on respawn / death, warps (CharacterService.Warped), rifts, and when the player leaves.
--   * While flying, CharacterService skips its deep-space recovery for that player (it reads PF_Flying), and
--     NetConfig.FLIGHT_BLOCKED remotes answer FLYING (harvesting, starting expeditions).
--   * Pets / upgrades later: FlightController:AddModifierProvider(fn(player) -> modifiers); FlightConfig.stats
--     combines them (speedMul, boostMul, boostDurationAdd, cooldownMul, rechargeMul).
-- Movement itself is client physics (network-owned character). No server speed validation yet (needed for raids).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.PF_Shared
local FlightConfig = require(Shared.Config.FlightConfig)
local Signal = require(Shared.Util.Signal)
local Server = script.Parent.Parent
local RemoteGuard = require(Server.Net.RemoteGuard)
local NetConfig = require(Server.Config.NetConfig)
local CharacterService = require(script.Parent.CharacterService)
local RiftService = require(script.Parent.RiftService)
local HarvestService = require(script.Parent.HarvestService)

local FlightController = {}
FlightController.Changed = Signal.new() -- (player, flying: boolean, reason: string)

type State = {
	flying: boolean,
	toggledAt: number?,
	boostUntil: number,
	boostReadyAt: number,
	meter: number, -- boost meter value at `from`
	from: number,
	regenAt: number, -- no recharge before this (boost end + regen delay)
	published: number?,
}
local states: { [Player]: State } = {}
local providers: { (Player) -> any } = {}

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function stateOf(p: Player): State
	local st = states[p]
	if not st then
		st = { flying = false, toggledAt = nil, boostUntil = 0, boostReadyAt = 0, meter = FlightConfig.BOOST_METER_MAX, from = now(), regenAt = 0, published = nil }
		states[p] = st
	end
	return st
end

local function inRift(p: Player): boolean
	local ok, run = pcall(RiftService.GetRun, RiftService, p)
	return ok and run ~= nil
end

local function alive(p: Player): boolean
	local c = p.Character
	local h = c and c:FindFirstChildOfClass("Humanoid")
	return h ~= nil and h.Health > 0 and c:FindFirstChild("HumanoidRootPart") ~= nil
end

function FlightController:AddModifierProvider(fn: (Player) -> any)
	table.insert(providers, fn)
end

function FlightController:GetStats(p: Player): FlightConfig.Stats
	local mods = {}
	for _, fn in providers do
		local ok, m = pcall(fn, p)
		if ok and type(m) == "table" then
			table.insert(mods, m)
		end
	end
	return FlightConfig.stats(mods)
end

function FlightController:IsFlying(p: Player): boolean
	local st = states[p]
	return st ~= nil and st.flying
end

-- current boost meter (0..1)
function FlightController:GetBoostMeter(p: Player): number
	return FlightConfig.meterAt(stateOf(p), FlightController:GetStats(p), now())
end

local function publishMeter(p: Player, st: State, s: FlightConfig.Stats, force: boolean?)
	local m = math.floor(FlightConfig.meterAt(st, s, now()) * 1000 + 0.5) / 1000
	-- a change of 0.005+, or reaching a bound (full / empty) exactly, is published
	local atBound = (m >= s.boostMeterMax or m <= 0) and st.published ~= m
	if force or atBound or st.published == nil or math.abs(m - (st.published :: number)) >= 0.005 then
		st.published = m
		p:SetAttribute("PF_FlightBoost", m)
	end
end

function FlightController:SetFlying(p: Player, on: boolean, reason: string)
	local st = stateOf(p)
	if st.flying == on then
		return
	end
	local t = now()
	local s = FlightController:GetStats(p)
	if not on and t < st.boostUntil then
		-- landing mid-boost ends the boost here: the meter keeps what is left; cooldown and recharge pause start now
		st.meter, st.from = FlightConfig.meterAt(st, s, t), t
		st.boostUntil = 0
		st.boostReadyAt = t + s.boostCooldown
		st.regenAt = t + s.boostRegenDelay
	end
	st.flying = on
	if not on then
		p:SetAttribute("PF_FlightBoostUntil", nil)
	end
	p:SetAttribute("PF_Flying", if on then true else nil)
	publishMeter(p, st, s, true)
	FlightController.Changed:Fire(p, on, reason)
end

local function meterData(st: State, s: FlightConfig.Stats, t: number): { [string]: any }
	return { meter = FlightConfig.meterAt(st, s, t), meterFrom = t, boostUntil = st.boostUntil, boostReadyAt = st.boostReadyAt, regenAt = st.regenAt }
end

function FlightController:Request(p: Player, payload: any): (boolean, string, any?)
	local action = payload.action
	local st = stateOf(p)
	local t = now()
	if action == "fly" then
		local okH, operating = pcall(HarvestService.IsOperating, HarvestService, p)
		local ok, code, info = FlightConfig.canFly(st, {
			alive = alive(p),
			inRift = inRift(p),
			harvesting = okH and operating == true,
			warping = CharacterService:IsWarping(p),
		}, t)
		if not ok then
			return false, code, info
		end
		st.toggledAt = t
		FlightController:SetFlying(p, true, "toggle")
		local s = FlightController:GetStats(p)
		local data = meterData(st, s, t)
		for k, v in (s :: any) do
			data[k] = v -- effective stats (speed, boostSpeed, boostDuration, boostCooldown, boostMeterMax, ...)
		end
		return true, "OK", data
	elseif action == "walk" then
		if not st.flying then
			return false, "NOT_FLYING", nil
		end
		FlightController:SetFlying(p, false, if payload.reason == "land" then "land" else "toggle")
		return true, "OK", meterData(st, FlightController:GetStats(p), t)
	elseif action == "boost" then
		local s = FlightController:GetStats(p)
		local ok, code, untilT, readyAt, regenAt = FlightConfig.boost(st, s, t)
		if not ok then
			local data = meterData(st, s, t)
			data.retryIn = if readyAt then math.max(0, readyAt - t) else nil
			return false, code, data
		end
		-- close the meter at the boost start; it drains from here until `untilT`, pauses until `regenAt`, recharges
		st.meter, st.from = FlightConfig.meterAt(st, s, t), t
		st.boostUntil, st.boostReadyAt, st.regenAt = untilT :: number, readyAt :: number, regenAt :: number
		p:SetAttribute("PF_FlightBoostUntil", untilT)
		publishMeter(p, st, s, true)
		return true, "OK", { boostUntil = untilT, boostReadyAt = readyAt, meter = st.meter, meterFrom = t, regenAt = regenAt }
	end
	return false, "INVALID_PAYLOAD", nil
end

function FlightController:Init() end

function FlightController:Start()
	local function watch(p: Player)
		local st = stateOf(p)
		publishMeter(p, st, FlightController:GetStats(p), true)
		p.CharacterAdded:Connect(function()
			FlightController:SetFlying(p, false, "respawn")
		end)
	end
	for _, p in Players:GetPlayers() do
		watch(p)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(function(p)
		states[p] = nil
	end)
	-- a warp places the character on a pad / spawn: flight ends there
	CharacterService.Warped:Connect(function(p: Player)
		FlightController:SetFlying(p, false, "warp")
	end)
	-- harvesting and starting expeditions are walk-mode actions
	RemoteGuard.addGate(function(p: Player, remoteName: string): string?
		if NetConfig.FLIGHT_BLOCKED[remoteName] and FlightController:IsFlying(p) then
			return "FLYING"
		end
		return nil
	end)
	RemoteGuard.bind("Flight_Toggle", function(p: Player, payload: any)
		return FlightController:Request(p, payload)
	end)
	-- boost meter replication (4x/s while it changes)
	task.spawn(function()
		while true do
			task.wait(0.25)
			for p, st in states do
				if p.Parent then
					publishMeter(p, st, FlightController:GetStats(p))
				end
			end
		end
	end)
	-- safety net: a flying player who ends up in a rift (portal, crew start) or dead lands
	task.spawn(function()
		while true do
			task.wait(1)
			for p, st in states do
				if st.flying then
					if not alive(p) then
						FlightController:SetFlying(p, false, "dead")
					elseif inRift(p) then
						FlightController:SetFlying(p, false, "rift")
					end
				end
			end
		end
	end)
	if RunService:IsStudio() then
		local hook = ServerStorage:FindFirstChild("PF_FlightHook") or Instance.new("BindableFunction")
		hook.Name = "PF_FlightHook"
		hook.Archivable = false;
		(hook :: BindableFunction).OnInvoke = function(cmd: string, p: Player?, arg: any)
			if cmd == "state" and p then
				local st = stateOf(p)
				return {
					flying = st.flying,
					toggledAt = st.toggledAt,
					boostUntil = st.boostUntil,
					boostReadyAt = st.boostReadyAt,
					meter = FlightController:GetBoostMeter(p),
					now = now(),
					attr = p:GetAttribute("PF_Flying"),
					meterAttr = p:GetAttribute("PF_FlightBoost"),
				}
			elseif cmd == "request" and p then
				return table.pack(FlightController:Request(p, arg or {}))
			elseif cmd == "set" and p then
				FlightController:SetFlying(p, arg == true, "test")
				return true
			elseif cmd == "meter" and p then
				local st = stateOf(p)
				st.meter, st.from, st.regenAt = math.clamp(tonumber(arg) or 1, 0, 1), now(), 0
				publishMeter(p, st, FlightController:GetStats(p), true)
				return true
			elseif cmd == "resetCooldowns" and p then
				local st = stateOf(p)
				st.toggledAt, st.boostUntil, st.boostReadyAt = nil, 0, 0
				return true
			end
			return nil
		end
		hook.Parent = ServerStorage
	end
end

return FlightController
