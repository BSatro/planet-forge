--!strict
-- HubService — owner: Developer A (hub presentation). THE FORGE as the shared social hub (2026-11-27 rework):
--   * PLANET REGISTRY board + hologram owner tags: who owns each of the 8 planets (PlanetSlotService, live)
--   * RIFT CREW board over the portal: who is in the hub right now + the forming rift crew (RiftService)
-- Presentation only: no remotes, no profile/economy writes, no character moves. Texts come from HubRules (pure,
-- unit-tested). Boards are built by StationBuilder; if one is missing the service logs once and keeps running.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local WorldLayout = require(ReplicatedStorage.PF_Shared.Config.WorldLayout)
local HubRules = require(ReplicatedStorage.PF_Shared.Hub.HubRules)
local PlanetSlotService = require(script.Parent.PlanetSlotService)
local RiftService = require(script.Parent.RiftService)

local HubService = {}

local CREW_INTERVAL = 1 -- s between crew board refreshes
local REGISTRY_INTERVAL = 10 -- s safety refresh (slot signals drive the normal updates)

type Registry = { rows: { [number]: TextLabel }, tags: { [number]: TextLabel } }
type Crew = { status: TextLabel, hubHeader: TextLabel, hubList: TextLabel, crewHeader: TextLabel, crewList: TextLabel }

local registry: Registry? = nil
local crew: Crew? = nil

local function setText(l: TextLabel?, text: string)
	if l and l.Text ~= text then
		l.Text = text
	end
end

-- FindFirstChild chain: child(a, "B", "C") == a.B.C or nil
local function child(inst: Instance?, ...: string): Instance?
	local cur = inst
	for _, name in { ... } do
		if not cur then
			return nil
		end
		cur = cur:FindFirstChild(name)
	end
	return cur
end

local function findBoards(station: Instance)
	local districts = station:FindFirstChild("Districts")
	local holo = districts and districts:FindFirstChild("PlanetHologram")
	local regBody = child(holo, "RegistryBoard", "Board", "Body")
	if holo and regBody then
		local reg: Registry = { rows = {}, tags = {} }
		local orbit = holo:FindFirstChild("HoloPlanets")
		for slot = 1, WorldLayout.SLOT_COUNT do
			local row = regBody:FindFirstChild("Row_" .. slot)
			local owner = row and row:FindFirstChild("Owner")
			if owner and owner:IsA("TextLabel") then
				reg.rows[slot] = owner
			end
			local p = orbit and orbit:FindFirstChild("Holo_" .. slot)
			local tag = p and p:FindFirstChild("OwnerTag")
			local t = tag and tag:FindFirstChild("Text")
			if t and t:IsA("TextLabel") then
				reg.tags[slot] = t
			end
		end
		registry = reg
	else
		warn("[PF][Hub] PLANET REGISTRY board not found; registry display disabled")
	end
	local portal = districts and districts:FindFirstChild("RiftPortal")
	local crewBody = child(portal, "CrewBoard", "Board", "Body")
	if crewBody then
		crew = {
			status = crewBody:FindFirstChild("Status") :: TextLabel,
			hubHeader = crewBody:FindFirstChild("HubHeader") :: TextLabel,
			hubList = crewBody:FindFirstChild("HubList") :: TextLabel,
			crewHeader = crewBody:FindFirstChild("CrewHeader") :: TextLabel,
			crewList = crewBody:FindFirstChild("CrewList") :: TextLabel,
		}
	else
		warn("[PF][Hub] RIFT CREW board not found; crew display disabled")
	end
end

local function refreshRegistry()
	local reg = registry
	if not reg then
		return
	end
	for slot = 1, WorldLayout.SLOT_COUNT do
		local owner = PlanetSlotService:GetOwner(slot)
		local name = if owner and owner.Parent == Players then owner.DisplayName else nil
		setText(reg.rows[slot], HubRules.registryOwner(name))
		setText(reg.tags[slot], HubRules.holoTag(slot, name))
	end
end

local function hubNames(): { string }
	local out = {}
	for _, p in Players:GetPlayers() do
		local char = p.Character
		local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root and HubRules.isInHub(root.Position) then
			table.insert(out, p.DisplayName)
		end
	end
	return out
end

local function refreshCrew()
	local c = crew
	if not c then
		return
	end
	local inHub = hubNames()
	setText(c.hubHeader, HubRules.hubHeader(#inHub))
	setText(c.hubList, HubRules.roster(inHub))
	local okL, view = pcall(function()
		return RiftService:GetLobbyView()
	end)
	local lobby = if okL and type(view) == "table" then view else { names = {}, secondsLeft = 0, max = 8, activeRuns = 0 }
	setText(c.status, HubRules.crewStatus(#lobby.names, lobby.max, lobby.secondsLeft, lobby.activeRuns))
	setText(c.crewHeader, HubRules.crewHeader(#lobby.names, lobby.max))
	setText(c.crewList, HubRules.crewList(lobby.names))
end

function HubService:Init() end

function HubService:Start()
	PlanetSlotService.SlotAssigned:Connect(function()
		task.defer(refreshRegistry)
	end)
	PlanetSlotService.SlotReleased:Connect(function()
		task.defer(refreshRegistry)
	end)
	task.spawn(function()
		local world = Workspace:WaitForChild("PF_World", 30)
		local station = world and world:WaitForChild("Station", 30)
		if not station then
			warn("[PF][Hub] THE FORGE not found; hub boards disabled")
			return
		end
		findBoards(station)
		refreshRegistry()
		refreshCrew()
		local sinceRegistry = 0
		local warned = false
		while true do
			task.wait(CREW_INTERVAL)
			local ok, err = pcall(refreshCrew)
			if not ok and not warned then
				warned = true -- once per server: a broken board must not flood the console
				warn("[PF][Hub] crew board refresh failed:", err)
			end
			sinceRegistry += CREW_INTERVAL
			if sinceRegistry >= REGISTRY_INTERVAL then
				sinceRegistry = 0
				pcall(refreshRegistry)
			end
		end
	end)
end

return HubService
