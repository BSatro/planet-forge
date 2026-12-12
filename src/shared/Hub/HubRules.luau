--!strict
-- HubRules — owner: Developer A. Pure rules + texts for THE FORGE social hub (2026-11-27 hub rework).
-- No Instance access: safe on server (HubService boards), client (HubAmbience zone) and in Edit-mode specs.

local WorldLayout = require(script.Parent.Parent.Config.WorldLayout)

local HubRules = {}

-- The hub volume: a cylinder around THE FORGE that covers plaza, docks, gate pillars and the masts.
HubRules.RADIUS = 130 -- horizontal studs from STATION_CENTER
HubRules.BELOW = 70 -- studs below STATION_CENTER (hull)
HubRules.ABOVE = 110 -- studs above STATION_CENTER (reactor spire, crew board)
HubRules.ROSTER_LINES = 8 -- names shown per list before "+N more"

function HubRules.isInHub(pos: Vector3): boolean
	if pos.X ~= pos.X or pos.Y ~= pos.Y or pos.Z ~= pos.Z then -- NaN guard (inf fails the range checks)
		return false
	end
	local c = WorldLayout.STATION_CENTER
	local dy = pos.Y - c.Y
	if dy < -HubRules.BELOW or dy > HubRules.ABOVE then
		return false
	end
	local dx, dz = pos.X - c.X, pos.Z - c.Z
	return dx * dx + dz * dz <= HubRules.RADIUS * HubRules.RADIUS
end

-- Names sorted case-insensitively (stable for equal keys), one per line, capped with "+N more".
function HubRules.roster(names: { string }, maxLines: number?): string
	local cap = maxLines or HubRules.ROSTER_LINES
	local list = table.clone(names)
	table.sort(list, function(a, b)
		local la, lb = string.lower(a), string.lower(b)
		if la == lb then
			return a < b
		end
		return la < lb
	end)
	if #list == 0 then
		return "—"
	end
	local out = {}
	local shown = if #list > cap then cap - 1 else #list
	for i = 1, shown do
		table.insert(out, list[i])
	end
	if #list > shown then
		table.insert(out, string.format("+%d more", #list - shown))
	end
	return table.concat(out, "\n")
end

function HubRules.hubHeader(count: number): string
	return string.format("IN THE HUB NOW (%d)", count)
end

-- Crew board status line. count/max = forming crew, secondsLeft = until launch, activeRuns = rifts in progress.
function HubRules.crewStatus(count: number, max: number, secondsLeft: number, activeRuns: number): string
	if count > 0 then
		local s = math.max(0, math.ceil(secondsLeft))
		if count >= max then
			return string.format("Crew full %d/%d · launching in %ds", count, max, s)
		end
		return string.format("Crew forming %d/%d · launching in %ds · step up to the portal to join", count, max, s)
	end
	if activeRuns > 0 then
		return string.format("%d rift%s in progress · step up to the portal to open a new one", activeRuns, if activeRuns == 1 then "" else "s")
	end
	return "Portal ready — step up to open a rift. Players in the hub can join you."
end

function HubRules.crewHeader(count: number, max: number): string
	return if count > 0 then string.format("CREW FORMING (%d/%d)", count, max) else "CREW FORMING"
end

function HubRules.crewList(names: { string }): string
	return if #names == 0 then "nobody yet" else HubRules.roster(names)
end

-- Planet registry texts. ownerName nil / "" = free slot.
function HubRules.registryOwner(ownerName: string?): string
	return if ownerName and ownerName ~= "" then ownerName else "open"
end

function HubRules.holoTag(slot: number, ownerName: string?): string
	return string.format("%02d · %s", slot, HubRules.registryOwner(ownerName))
end

return HubRules
