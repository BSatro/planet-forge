--!strict
-- TravelService — owner: Live Gameplay (Travel Home & Hub buttons, 2026-12-08). Server side of the HUD travel
-- buttons (UI/Panels/TravelButtonsPanel).
--   Remote Travel_HomeHub {requestId, action = "home" | "hub"} -> Action_Result
--     home : the player's OWN Creator Station above their planet ("creator", God-Creator view 2026-12-12; was the
--            planet surface; needs a slot: PlanetSlotService:GetSlot — the client never names a destination)
--     hub  : THE FORGE station ("station")
--     then CharacterService:WarpTo (the same fade-out / move / arrival FX as a warp pad; a visit ends and flight
--     ends on the warp as usual).
--     Refused: INVALID_PAYLOAD, DEAD, IN_RIFT, HARVESTING, BUSY (already warping), COOLDOWN {retryIn} (TravelConfig
--     .COOLDOWN, 3 s per player), NO_PLANET, and CharacterService's NOT_READY / NOT_FOUND / ALREADY_ACTIVE.
--     OK data = { destination = "creator" | "station", slot?, cooldown }.
--   Travel_Warp (warp pads, panels) is unchanged. This lives outside CharacterService because the rift / harvest
--   checks need RiftService and HarvestService, which require CharacterService themselves (a cycle otherwise).
-- Public API: :Request(player, action) -> ok, code, data
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Shared = ReplicatedStorage.PF_Shared
local TravelConfig = require(Shared.Config.TravelConfig)
local WorldLayout = require(Shared.Config.WorldLayout)
local RemoteGuard = require(script.Parent.Parent.Net.RemoteGuard)
local CharacterService = require(script.Parent.CharacterService)
local PlanetSlotService = require(script.Parent.PlanetSlotService)
local RiftService = require(script.Parent.RiftService)
local HarvestService = require(script.Parent.HarvestService)

local TravelService = {}

local lastUse: { [Player]: number } = {}

local function alive(p: Player): boolean
	local c = p.Character
	local h = c and c:FindFirstChildOfClass("Humanoid")
	return h ~= nil and h.Health > 0 and c:FindFirstChild("HumanoidRootPart") ~= nil
end

function TravelService:Request(player: Player, action: any): (boolean, string, any?)
	local okR, run = pcall(RiftService.GetRun, RiftService, player)
	local okH, operating = pcall(HarvestService.IsOperating, HarvestService, player)
	local t = os.clock()
	local ok, code, info = TravelConfig.check({
		action = action,
		alive = alive(player),
		inRift = okR and run ~= nil,
		harvesting = okH and operating == true,
		warping = CharacterService:IsWarping(player),
		lastUse = lastUse[player],
	}, t)
	if not ok then
		return false, code, info
	end
	local slot: number? = nil
	local destination: any = "station"
	if action == "home" then
		slot = PlanetSlotService:GetSlot(player)
		if not slot or not WorldLayout.isActiveSlot(slot) then
			return false, "NO_PLANET", nil
		end
		destination = "creator"
	end
	local warp = CharacterService:WarpTo(player, destination)
	if warp ~= "OK" then
		return false, warp, nil
	end
	lastUse[player] = t
	return true, "OK", { destination = destination, slot = slot, cooldown = TravelConfig.COOLDOWN }
end

function TravelService:Init()
	Players.PlayerRemoving:Connect(function(player: Player)
		lastUse[player] = nil
	end)
end

function TravelService:Start()
	RemoteGuard.bind(TravelConfig.REMOTE_NAME, function(player: Player, p: any)
		return TravelService:Request(player, p.action)
	end)
end

return TravelService
