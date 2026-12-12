--!strict
-- TravelConfig — owner: Live Gameplay (Travel Home & Hub buttons, 2026-12-08). Travel button configuration plus the
-- pure refusal rule shared by the server (TravelService) and the tests. No Instances, no clock (callers pass `now`).
-- The buttons are a convenience on top of the existing warp network: the server resolves the destination itself
-- ("home" = the player's own slot from PlanetSlotService, "hub" = THE FORGE station) and warps through
-- CharacterService:WarpTo, exactly like a warp pad. Travel_Warp (pads, panels) is unchanged.
local TravelConfig = {}

TravelConfig.REMOTE_NAME = "Travel_HomeHub" -- {requestId, action = "home" | "hub"}
TravelConfig.COOLDOWN = 3 -- seconds between uses (server-enforced, per player)
TravelConfig.WARP_OUT_TIME = 0.35 -- seconds before the character moves (CharacterService fades the client out)

TravelConfig.ACTIONS = { home = true, hub = true }

-- ctx = { action, alive, inRift, harvesting, warping, lastUse (seconds, nil = never) }, now in the same clock.
-- Returns ok, code, data. Order: INVALID_PAYLOAD, DEAD, IN_RIFT, HARVESTING, BUSY (already warping),
-- COOLDOWN { retryIn }. Newbies may travel; flying is fine (a warp ends flight).
function TravelConfig.check(ctx: any, now: number): (boolean, string, any?)
	if type(ctx.action) ~= "string" or not TravelConfig.ACTIONS[ctx.action] then
		return false, "INVALID_PAYLOAD", nil
	end
	if ctx.alive ~= true then
		return false, "DEAD", nil
	end
	if ctx.inRift == true then
		return false, "IN_RIFT", nil
	end
	if ctx.harvesting == true then
		return false, "HARVESTING", nil
	end
	if ctx.warping == true then
		return false, "BUSY", nil
	end
	local last = ctx.lastUse
	if type(last) == "number" and now - last < TravelConfig.COOLDOWN then
		return false, "COOLDOWN", { retryIn = math.ceil((TravelConfig.COOLDOWN - (now - last)) * 10) / 10 }
	end
	return true, "OK", nil
end

return TravelConfig
