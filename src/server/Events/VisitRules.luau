--!strict
-- VisitRules — owner: Live Gameplay. Pure rules for Friend Planet Visits (2026-12-02): may `req` visit `host`'s
-- planet right now? No instances, no clock: the caller passes everything (SocialService, VisitRules tests).
--
-- req  = { userId, inRift, harvesting, warping, currentSlot?, lastVisitAt? }
-- host = { userId?, online, slot?, activeSlot, onPlanet, inRift, friends, sameServer }
-- Returns ok, code, info? — code is "OK" or the first failing check, in this order:
--   SELF          the target is the requester (no visiting your own planet)
--   NOT_ONLINE    the target is not on this server
--   NO_PLANET     the target has no active planet slot
--   NOT_ALLOWED   neither friends nor in the same server session
--   IN_RIFT       the requester is on an expedition
--   HARVESTING    the requester is operating a harvester
--   BUSY          the requester is mid-warp
--   HOST_AWAY     the host is not on their planet (in a rift, at the station / an event, mid-travel)
--   ALREADY_THERE the requester is already on that planet
--   COOLDOWN      a visit started less than `cooldown` seconds ago (info.retryIn)
local VisitRules = {}

function VisitRules.check(req: any, host: any, now: number, cooldown: number): (boolean, string, any?)
	if host.userId ~= nil and host.userId == req.userId then
		return false, "SELF", nil
	end
	if not host.online then
		return false, "NOT_ONLINE", nil
	end
	if type(host.slot) ~= "number" or not host.activeSlot then
		return false, "NO_PLANET", nil
	end
	if not (host.friends or host.sameServer) then
		return false, "NOT_ALLOWED", nil
	end
	if req.inRift then
		return false, "IN_RIFT", nil
	end
	if req.harvesting then
		return false, "HARVESTING", nil
	end
	if req.warping then
		return false, "BUSY", nil
	end
	if host.inRift or not host.onPlanet then
		return false, "HOST_AWAY", nil
	end
	if req.currentSlot == host.slot then
		return false, "ALREADY_THERE", nil
	end
	local last = req.lastVisitAt
	if type(last) == "number" and now - last < cooldown then
		return false, "COOLDOWN", { retryIn = math.ceil(cooldown - (now - last)) }
	end
	return true, "OK", nil
end

-- Where "Return" sends a visitor: the planet they left if it was their own, otherwise the station.
function VisitRules.returnTarget(ownSlot: number?, departedFrom: number?): any
	if ownSlot ~= nil and departedFrom == ownSlot then
		return ownSlot
	end
	return "station"
end

return VisitRules
