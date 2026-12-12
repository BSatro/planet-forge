--!strict
-- LavaService — owner: Gameplay (God-Creator view, 2026-12-12). Server authority for the planet's volcanism: the
-- owner's Temperature DNA (profile.planet.dna) -> World/LavaBuilder on their slot (LavaConfig tiers: none, cracks,
-- pools, cones, massive). Checked every CHECK_INTERVAL s while the owner is online; rebuilt only when the temperature
-- bucket (LavaConfig.BUCKET) changes. Removed when the slot is released or the owner leaves.
-- Instances: Workspace.PF_Lava.Slot_n.Lava (Model, attributes Tier, Temperature, Parts). Planet slot model attribute
-- PF_LavaTier. Public API: :GetLava(player) -> { tier, temperature, features }?; :Refresh(player).
-- Studio only: ServerStorage.PF_LavaHook (BindableFunction): state(player), refresh(player), build(slot, temp).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.PF_Shared
local WorldLayout = require(Shared.Config.WorldLayout)
local LavaConfig = require(Shared.Config.LavaConfig)
local SettlementLayout = require(Shared.Settlement.SettlementLayout)
local LavaBuilder = require(script.Parent.Parent.World.LavaBuilder)
local ProfileService = require(script.Parent.ProfileService)
local PlanetSlotService = require(script.Parent.PlanetSlotService)
local WorldService = require(script.Parent.WorldService)

local LavaService = {}

local CHECK_INTERVAL = 2

type Live = { slot: number, bucket: number, model: Model? }
local live: { [Player]: Live } = {}
local root: Folder

local function temperatureOf(player: Player): number?
	local d = ProfileService:GetData(player)
	local dna = d and d.planet and d.planet.dna
	return if dna then tonumber(dna.Temperature) or 0 else nil
end

-- Lava stays off the north pole's keep-clear zones and away from the colony.
function LavaService.avoidFor(slot: number): { { dir: Vector3, ang: number } }
	local avoid = table.clone(SettlementLayout.blockedZones(slot))
	table.insert(avoid, { dir = SettlementLayout.toWorldDir(slot, SettlementLayout.centerLocalDir()), ang = math.rad(LavaConfig.COLONY_CLEAR_DEG) })
	return avoid
end

local function slotFolder(slot: number): Folder
	local name = "Slot_" .. slot
	local f = root:FindFirstChild(name) :: Folder?
	if not f then
		local nf = Instance.new("Folder")
		nf.Name = name
		nf.Parent = root
		f = nf
	end
	return f :: Folder
end

local function clear(player: Player)
	local L = live[player]
	if not L then
		return
	end
	if L.model then
		L.model:Destroy()
	end
	local sm = WorldService:GetSlotModel(L.slot)
	if sm then
		sm:SetAttribute("PF_LavaTier", nil)
	end
	live[player] = nil
end

local function buildFor(player: Player, force: boolean?)
	local slot = PlanetSlotService:GetSlot(player)
	local temp = temperatureOf(player)
	if not slot or not WorldLayout.isActiveSlot(slot) or not temp then
		clear(player)
		return
	end
	local L = live[player]
	if L and L.slot ~= slot then
		clear(player)
		L = nil
	end
	local bucket = LavaConfig.bucket(temp)
	if L and L.bucket == bucket and not force then
		return
	end
	if L and L.model then
		L.model:Destroy()
	end
	local m = LavaBuilder.build(slot, temp, LavaService.avoidFor(slot))
	m:SetAttribute("OwnerUserId", player.UserId)
	m.Parent = slotFolder(slot)
	live[player] = { slot = slot, bucket = bucket, model = m }
	local sm = WorldService:GetSlotModel(slot)
	if sm then
		sm:SetAttribute("PF_LavaTier", LavaConfig.tierFor(temp))
	end
end

function LavaService:GetLava(player: Player): any?
	local temp = temperatureOf(player)
	if not temp then
		return nil
	end
	local L = live[player]
	return { tier = LavaConfig.tierFor(temp), temperature = temp, bucket = L and L.bucket, features = LavaConfig.features(temp), parts = L and L.model and #L.model:GetChildren() or 0 }
end

function LavaService:Refresh(player: Player)
	buildFor(player, true)
end

function LavaService:Init()
	root = (Workspace:FindFirstChild("PF_Lava") :: Folder?) or Instance.new("Folder")
	root.Name = "PF_Lava"
	root.Parent = Workspace
	ProfileService.ProfileLoaded:Connect(function(player: Player)
		task.defer(buildFor, player, true)
	end)
	PlanetSlotService.SlotReleased:Connect(function(player: Player)
		clear(player)
	end)
	Players.PlayerRemoving:Connect(clear)
end

function LavaService:Start()
	task.spawn(function()
		while true do
			task.wait(CHECK_INTERVAL)
			for _, p in Players:GetPlayers() do
				local ok, err = pcall(buildFor, p, false)
				if not ok then
					warn("[PF][Lava] " .. tostring(err))
				end
			end
		end
	end)
	if RunService:IsStudio() then
		local hook = (ServerStorage:FindFirstChild("PF_LavaHook") :: BindableFunction?) or Instance.new("BindableFunction")
		hook.Name = "PF_LavaHook"
		hook.Archivable = false;
		(hook :: BindableFunction).OnInvoke = function(cmd: string, a: any, b: any)
			if cmd == "state" then
				return LavaService:GetLava(a)
			elseif cmd == "refresh" then
				LavaService:Refresh(a)
				return LavaService:GetLava(a)
			elseif cmd == "build" then -- (slot, temperature): a preview model (unparented count only)
				local m = LavaBuilder.build(a, b, LavaService.avoidFor(a))
				local n = #m:GetChildren()
				m:Destroy()
				return n
			end
			return nil
		end
		hook.Parent = ServerStorage
	end
end

return LavaService
