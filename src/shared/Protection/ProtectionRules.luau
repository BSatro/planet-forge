--!strict
-- ProtectionRules — owner: Live Gameplay (Base Protection System, 2026-12-07). Pure rules for base protection, shared
-- by the server ProtectionService, the client HUD and the tests. No Instances, no clock: callers pass `now`.
--   state = { protectionUntil = unix s (0 = none), newbieUntil = unix s (0 = none) }  (persisted as profile.protection)
-- A newbie can neither attack nor be attacked (even in a war zone). Newbie status ends at newbieUntil or as soon as
-- the planet stage passes MAX_STAGE_FOR_NEWBIE. A protected base cannot be attacked outside war zones. Timers never
-- shorten: every grant is max(current end, now + seconds).
local ProtectionConfig = require(script.Parent.Parent.Config.ProtectionConfig)

local ProtectionRules = {}

local function isFinite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

---------------------------------------------------------------- durations

-- Protection seconds for a planet level (the planet card's LV): 60 by default, 75 from level 5, 90 from level 15.
function ProtectionRules.durationFor(level: any): number
	local C = ProtectionConfig
	local l = if isFinite(level) then level :: number else 1
	if l >= C.LEVEL15_THRESHOLD then
		return C.LEVEL15_DURATION
	elseif l >= C.LEVEL5_THRESHOLD then
		return C.LEVEL5_DURATION
	end
	return C.DEFAULT_DURATION
end

-- The brief's name for the same rule. view = { level = planet level } (a bare number works too). It reads the LEVEL,
-- not the planet stage: stages stop at 4, so stage 5 / 15 would never apply.
function ProtectionRules.durationForStage(view: any): number
	if type(view) == "table" then
		return ProtectionRules.durationFor(view.level)
	end
	return ProtectionRules.durationFor(view)
end

-- Never shortens: max(current end, now + seconds).
function ProtectionRules.extend(untilAt: number?, now: number, seconds: number): number
	return math.max(untilAt or 0, now + math.max(0, seconds))
end

---------------------------------------------------------------- state

function ProtectionRules.isNewbie(state: any, stage: number?, now: number): boolean
	return now < (state.newbieUntil or 0) and (stage or 0) <= ProtectionConfig.MAX_STAGE_FOR_NEWBIE
end

-- { isNewbie, newbieUntil, stage }
function ProtectionRules.newbieState(state: any, stage: number?, now: number): any
	return {
		isNewbie = ProtectionRules.isNewbie(state, stage, now),
		newbieUntil = state.newbieUntil or 0,
		stage = stage or 0,
	}
end

-- Timed protection only (login / raid / level / Robux).
function ProtectionRules.isProtected(state: any, now: number): boolean
	return now < (state.protectionUntil or 0)
end

-- When protection of any kind ends: the timed protection, or the newbie shield while it lasts (0 = unprotected).
function ProtectionRules.effectiveUntil(state: any, stage: number?, now: number): number
	local t = state.protectionUntil or 0
	if ProtectionRules.isNewbie(state, stage, now) then
		t = math.max(t, state.newbieUntil or 0)
	end
	return if t > now then t else 0
end

function ProtectionRules.canAttack(state: any, stage: number?, now: number): boolean
	return not ProtectionRules.isNewbie(state, stage, now)
end

function ProtectionRules.canBeAttacked(state: any, stage: number?, now: number): boolean
	return not ProtectionRules.isNewbie(state, stage, now) and not ProtectionRules.isProtected(state, now)
end

-- New TIMED protectionUntil for a grant. reason: "newbie" | "login" | "raid" | "level" | "stage" | "robux" | other.
-- Robux = ROBUX_DURATION; login / raid / level / stage = the level's duration; "newbie" changes nothing (the newbie
-- shield is newbieUntil itself, see effectiveUntil); anything else DEFAULT_DURATION. Never shortens the timer.
-- The newbie shield is deliberately NOT copied into protectionUntil: a newbie who leaves stage 0 early loses it at
-- once instead of keeping 10 minutes of protection while already able to attack.
function ProtectionRules.computeUntil(state: any, reason: string, level: number?, stage: number?, now: number): number
	local cur = state.protectionUntil or 0
	local _ = stage
	if reason == "newbie" then
		return cur
	elseif reason == "robux" then
		return ProtectionRules.extend(cur, now, ProtectionConfig.ROBUX_DURATION)
	elseif reason == "login" or reason == "raid" or reason == "level" or reason == "stage" then
		return ProtectionRules.extend(cur, now, ProtectionRules.durationFor(level))
	end
	return ProtectionRules.extend(cur, now, ProtectionConfig.DEFAULT_DURATION)
end

-- Join. A brand-new profile at stage 0 starts NEWBIE_DURATION of newbie shield (newbieUntil; the timed protection
-- is left alone); every other login grants the level's protection unless the player is still a newbie or already
-- protected. Returns the new state + reason ("newbie" | "kept" | "login").
function ProtectionRules.onJoin(state: any, isNew: boolean, stage: number?, level: number?, now: number): (any, string)
	local s = { protectionUntil = state.protectionUntil or 0, newbieUntil = state.newbieUntil or 0 }
	if isNew and (stage or 0) <= ProtectionConfig.MAX_STAGE_FOR_NEWBIE then
		s.newbieUntil = now + ProtectionConfig.NEWBIE_DURATION
		s.protectionUntil = ProtectionRules.computeUntil(s, "newbie", level, stage, now)
		return s, "newbie"
	end
	if ProtectionRules.isNewbie(s, stage, now) or ProtectionRules.isProtected(s, now) then
		return s, "kept"
	end
	s.protectionUntil = ProtectionRules.computeUntil(s, "login", level, stage, now)
	return s, "login"
end

---------------------------------------------------------------- combat

-- params = { attackerId?, ownerId, warZone, protected (timed or newbie), ownerIsNewbie, attackerIsNewbie }.
-- Order: SELF, NEWBIE_PROTECTED (a newbie owner, even in a war zone), ATTACKER_NEWBIE (newbies cannot attack),
-- PROTECTED (outside a war zone), OK. A war zone overrides timed protection, never the newbie shield.
function ProtectionRules.damageCheck(params: any): (boolean, string)
	local attackerId, ownerId = params.attackerId, params.ownerId
	if attackerId ~= nil and ownerId ~= nil and attackerId == ownerId then
		return false, "SELF"
	end
	if params.ownerIsNewbie == true then
		return false, "NEWBIE_PROTECTED"
	end
	if params.attackerIsNewbie == true then
		return false, "ATTACKER_NEWBIE"
	end
	if params.warZone ~= true and params.protected == true then
		return false, "PROTECTED"
	end
	return true, "OK"
end

---------------------------------------------------------------- presentation

-- Client / HUD view (seconds left are whole seconds, never negative).
function ProtectionRules.view(state: any, stage: number?, now: number): any
	local newbie = ProtectionRules.isNewbie(state, stage, now)
	local untilAt = ProtectionRules.effectiveUntil(state, stage, now)
	return {
		newbie = newbie,
		protected = untilAt > now,
		protectedUntil = untilAt,
		newbieUntil = if newbie then state.newbieUntil or 0 else 0,
		protectedLeft = math.max(0, untilAt - now),
		newbieLeft = if newbie then math.max(0, (state.newbieUntil or 0) - now) else 0,
		canAttack = not newbie,
		canBeAttacked = not newbie and not ProtectionRules.isProtected(state, now),
	}
end

-- "9:41" / "0:58"
function ProtectionRules.formatLeft(seconds: number): string
	local s = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", s // 60, s % 60)
end

---------------------------------------------------------------- persistence

-- Repairs profile.protection: whole seconds, never negative, never further ahead than the longest protection (a
-- corrupt or hand-edited save cannot grant an endless shield). Unknown keys are dropped.
function ProtectionRules.reconcile(saved: any, now: number): any
	local out = { protectionUntil = 0, newbieUntil = 0 }
	if type(saved) ~= "table" then
		return out
	end
	local C = ProtectionConfig
	local cap = now + math.max(C.NEWBIE_DURATION, C.ROBUX_DURATION, C.LEVEL15_DURATION, C.LEVEL5_DURATION, C.DEFAULT_DURATION)
	for _, k in { "protectionUntil", "newbieUntil" } do
		local v = saved[k]
		if isFinite(v) then
			out[k] = math.clamp(math.floor(v), 0, cap)
		end
	end
	return out
end

return ProtectionRules
