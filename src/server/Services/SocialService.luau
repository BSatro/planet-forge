--!strict
-- SocialService — owner: Live Gameplay. Lightweight social layer (no trading):
--   * visits: player-initiated warp to another player's planet (CharacterService:WarpTo; never forced)
--   * Friend Planet Visits (2026-12-02): Planet_Visit {targetUserId | targetSlot} / {action = "return"} — the
--     host must be online, on their planet, friends or in this server; 60 s cooldown; the visitor is READ-ONLY
--     while on another player's planet (RemoteGuard gate, NetConfig.VISIT_BLOCKED -> "VISITING"); "Return" warps
--     back to the visitor's own planet (if they left from it) or the station; host leaving sends visitors back
--   * presence: who is visiting which planet (1 Hz), owner + visitor notifications (throttled)
--   * reactions: Stellar / Wow / Inspiring on other players' planets with abuse protection (SocialRules)
--   * showcase tokens: a showcase view held for a few seconds counts as "viewing" a planet for reactions
-- Public planet data (owner, stage, branch, formations) is already published by PlanetVisualPublisher as slot
-- attributes; nothing private is exposed, nothing is persisted (session-only counts, see INTERFACES §9).
-- Remotes: Social_Action {requestId, action = "react"|"showcase"|"visit"|"mine", slot?, kind?} -> Action_Result;
--          Planet_Visit {requestId, targetUserId? | targetSlot? | action = "return"} -> Action_Result
--            OK data {slot, host, friend, arrival: CFrame, returnTo, readOnly = true}
--          Social_Notify (server -> client): kinds "visitor" {name, slot, friend, count}, "visiting", "reaction",
--            "visit" {active, slot?, host?, returnTo?, reason?}. Replication: ReplicatedStorage.PF_Social/Slot_<n>.
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.PF_Shared
local EventConfig = require(Shared.Events.EventConfig)
local WorldLayout = require(Shared.Config.WorldLayout)
local Server = script.Parent.Parent
local SocialRules = require(Server.Events.SocialRules)
local VisitRules = require(Server.Events.VisitRules)
local NetConfig = require(Server.Config.NetConfig)
local RemoteGuard = require(Server.Net.RemoteGuard)
local ProfileService = require(script.Parent.ProfileService)
local PlanetSlotService = require(script.Parent.PlanetSlotService)
local CharacterService = require(script.Parent.CharacterService)
local RiftService = require(script.Parent.RiftService)
local HarvestService = require(script.Parent.HarvestService)

local S = EventConfig.SOCIAL
local SocialService = {}

local st = SocialRules.new()
local folder: Folder = nil :: any
local nodes: { [number]: Configuration } = {}
local notify: RemoteEvent = nil :: any
local joinedAt: { [Player]: number } = {}
local viewing: { [Player]: { slot: number, at: number } } = {}
local presence: { [Player]: number } = {}
local lastOwnerNotify: { [number]: number } = {}
local lastVisitorNotify: { [string]: number } = {}
local lastVisit: { [Player]: number } = {}
local sessionOverride: { [Player]: number } = {} -- Studio hook only
-- Friend Planet Visits: active visits (visitor -> record), friendship cache, Studio-only simulated hosts
type VisitRecord = { slot: number, hostId: number, hostName: string, returnTo: any, at: number }
local visits: { [Player]: VisitRecord } = {}
local friendCache: { [string]: boolean } = {}
local fakeHosts: { [number]: any } = {} -- Studio hook only: slot -> { UserId, DisplayName, onPlanet, inRift, friends }

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function send(p: Player, kind: string, data: { [string]: any })
	data.kind = kind
	notify:FireClient(p, data)
end

local function slotAt(pos: Vector3): number?
	local reach = WorldLayout.PLANET_RADIUS + S.presenceExtra
	for slot = 1, WorldLayout.SLOT_COUNT do
		if WorldLayout.isActiveSlot(slot) and (pos - WorldLayout.getSlotCenter(slot)).Magnitude <= reach then
			return slot
		end
	end
	return nil
end

local function validSlot(slot: any): boolean
	return type(slot) == "number" and slot % 1 == 0 and WorldLayout.isActiveSlot(slot)
end

local function publish(slot: number)
	local node = nodes[slot]
	if not node then
		return
	end
	local owner = PlanetSlotService:GetOwner(slot)
	local counts = if owner then SocialRules.countsFor(st, owner.UserId) else nil
	node:SetAttribute("OwnerUserId", if owner then owner.UserId else 0)
	for _, k in S.reactionOrder do
		node:SetAttribute(k, if counts then counts[k] or 0 else 0)
	end
	node:SetAttribute("Total", if counts then counts.total or 0 else 0)
end

local function publishAll()
	for slot in nodes do
		publish(slot)
	end
end

local function inRift(p: Player): boolean
	local ok, run = pcall(RiftService.GetRun, RiftService, p)
	return ok and run ~= nil
end

local function sessionSeconds(p: Player): number
	return sessionOverride[p] or (now() - (joinedAt[p] or now()))
end

----------------------------------------------------------------------------------------------------
-- Friend Planet Visits helpers
local function currentSlot(p: Player): number?
	local c = p.Character
	local r = c and c:FindFirstChild("HumanoidRootPart") :: BasePart?
	return if r then slotAt(r.Position) else nil
end

local function slotHost(slot: number): any
	return PlanetSlotService:GetOwner(slot) or fakeHosts[slot]
end

-- The other player's planet this player is standing on (nil on their own planet, the station or unowned slots).
local function foreignSlot(p: Player): number?
	local slot = currentSlot(p)
	local host = slot and slotHost(slot)
	return if host and host ~= p then slot else nil
end

local function isFriend(p: Player, userId: number): boolean
	if userId <= 0 then
		return false
	end
	local key = p.UserId .. ":" .. userId
	if friendCache[key] == nil then
		local ok, res = pcall(p.IsFriendsWith, p, userId)
		friendCache[key] = ok and res == true
	end
	return friendCache[key]
end

-- Host info for VisitRules from a payload (targetUserId or targetSlot). nil = neither given / malformed.
local function resolveHost(p: Player, payload: any): any
	local target: any = nil
	if type(payload.targetUserId) == "number" and payload.targetUserId % 1 == 0 then
		target = Players:GetPlayerByUserId(payload.targetUserId)
		if not target then
			for _, f in fakeHosts do
				if f.UserId == payload.targetUserId then
					target = f
				end
			end
		end
		if not target then
			return { userId = payload.targetUserId, online = false }
		end
	elseif payload.targetSlot ~= nil then
		if not validSlot(payload.targetSlot) then
			return nil
		end
		target = slotHost(payload.targetSlot)
		if not target then
			return { online = false, slot = payload.targetSlot }
		end
	else
		return nil
	end
	if typeof(target) == "Instance" then
		local h = target :: Player
		local slot = PlanetSlotService:GetSlot(h)
		return {
			player = h,
			userId = h.UserId,
			name = h.DisplayName,
			online = h.Parent == Players,
			slot = slot,
			activeSlot = slot ~= nil and WorldLayout.isActiveSlot(slot),
			onPlanet = slot ~= nil and currentSlot(h) == slot,
			inRift = inRift(h),
			friends = h ~= p and isFriend(p, h.UserId),
			sameServer = true, -- a target that resolves here is in this server session
		}
	end
	local slot = nil
	for s, f in fakeHosts do
		if f == target then
			slot = s
		end
	end
	return {
		userId = target.UserId,
		name = target.DisplayName,
		online = true,
		slot = slot,
		activeSlot = slot ~= nil and WorldLayout.isActiveSlot(slot),
		onPlanet = target.onPlanet ~= false,
		inRift = target.inRift == true,
		friends = target.friends == true,
		sameServer = true,
	}
end

local function countVisitors(slot: number): number
	local n = 0
	for v, rec in visits do
		if rec.slot == slot or presence[v] == slot then
			n += 1
		end
	end
	return n
end

local function notifyHost(owner: Player, visitorName: string, visitorId: number, slot: number, friend: boolean)
	local key = visitorId .. ":" .. owner.UserId
	local t = now()
	if lastVisitorNotify[key] and t - lastVisitorNotify[key] < S.visitorNotifyInterval then
		return
	end
	lastVisitorNotify[key] = t
	send(owner, "visitor", { name = visitorName, slot = slot, friend = friend, count = math.max(1, countVisitors(slot)) })
end

local function endVisit(p: Player, reason: string)
	if visits[p] then
		visits[p] = nil
		send(p, "visit", { active = false, reason = reason })
	end
end

----------------------------------------------------------------------------------------------------
-- presence (who is visiting which planet)
local function presenceTick()
	local visitors: { [number]: { string } } = {}
	for _, p in Players:GetPlayers() do
		local c = p.Character
		local r = c and c:FindFirstChild("HumanoidRootPart") :: BasePart?
		local slot = r and slotAt(r.Position) or nil
		local owner = slot and PlanetSlotService:GetOwner(slot)
		local visiting = if slot and owner and owner ~= p then slot else nil
		if visiting then
			visitors[visiting] = visitors[visiting] or {}
			table.insert(visitors[visiting], p.DisplayName)
		end
		local prev = presence[p]
		if visiting ~= prev then
			presence[p] = visiting :: any
			if visiting and owner then
				notifyHost(owner, p.DisplayName, p.UserId, visiting, isFriend(p, owner.UserId))
				send(p, "visiting", { slot = visiting, owner = owner.DisplayName })
			end
		end
		-- a visit ends once the visitor is no longer on the host planet (after the arrival grace)
		local rec = visits[p]
		if rec and now() - rec.at > S.visitArrivalGrace and currentSlot(p) ~= rec.slot and not CharacterService:IsWarping(p) then
			endVisit(p, "left")
		end
	end
	for slot, node in nodes do
		local list = visitors[slot] or {}
		node:SetAttribute("Visitors", #list)
		local names = {}
		for i = 1, math.min(3, #list) do
			names[i] = list[i]
		end
		node:SetAttribute("VisitorNames", table.concat(names, ", "))
	end
end

----------------------------------------------------------------------------------------------------
-- actions
function SocialService:React(p: Player, slot: any, kind: any): (boolean, string, any?)
	if not validSlot(slot) then
		return false, "INVALID_PAYLOAD", nil
	end
	local owner = PlanetSlotService:GetOwner(slot)
	local t = now()
	local v = viewing[p]
	local present = presence[p] == slot or (v ~= nil and v.slot == slot and t - v.at >= S.showcaseHold and t - v.at <= S.showcaseValid)
	local ok, code, info = SocialRules.react(st, { userId = p.UserId, sessionSeconds = sessionSeconds(p), accountAge = p.AccountAge }, { ownerId = owner and owner.UserId, present = present }, kind, t)
	if not ok then
		return false, code, nil
	end
	publish(slot)
	if owner then
		local last = lastOwnerNotify[owner.UserId]
		if not last or t - last >= S.ownerNotifyInterval then
			lastOwnerNotify[owner.UserId] = t
			send(owner, "reaction", { name = p.DisplayName, reaction = kind, total = info.counts.total })
		end
	end
	return true, code, { counts = info.counts, mine = kind }
end

function SocialService:Showcase(p: Player, slot: any): (boolean, string, any?)
	if not validSlot(slot) then
		return false, "INVALID_PAYLOAD", nil
	end
	local owner = PlanetSlotService:GetOwner(slot)
	if not owner then
		return false, "NO_OWNER", nil
	end
	viewing[p] = { slot = slot, at = now() }
	local mine = SocialRules.mine(st, p.UserId)[owner.UserId]
	return true, "OK", { counts = SocialRules.countsFor(st, owner.UserId), mine = mine, own = owner == p }
end

-- Social_Action "visit" (Social panel / Showcase): the same rules as Planet_Visit.
function SocialService:Visit(p: Player, slot: any): (boolean, string, any?)
	if not validSlot(slot) then
		return false, "INVALID_PAYLOAD", nil
	end
	return SocialService:PlanetVisit(p, { targetSlot = slot })
end

-- Friend Planet Visits. Authorisation and the arrival point are decided here only.
function SocialService:PlanetVisit(p: Player, payload: any): (boolean, string, any?)
	if payload.action == "return" then
		return SocialService:ReturnHome(p)
	elseif payload.action ~= nil and payload.action ~= "visit" then
		return false, "INVALID_PAYLOAD", nil
	end
	local host = resolveHost(p, payload)
	if not host then
		return false, "INVALID_PAYLOAD", nil
	end
	local okH, operating = pcall(HarvestService.IsOperating, HarvestService, p)
	local here = currentSlot(p)
	local req = {
		userId = p.UserId,
		inRift = inRift(p),
		harvesting = okH and operating == true,
		warping = CharacterService:IsWarping(p),
		currentSlot = here,
		lastVisitAt = lastVisit[p],
	}
	local ok, code, info = VisitRules.check(req, host, now(), S.planetVisitCooldown)
	if not ok then
		return false, code, info
	end
	local ownSlot = PlanetSlotService:GetSlot(p)
	-- hopping from one visit to the next keeps the original way home
	local returnTo = if visits[p] then visits[p].returnTo else VisitRules.returnTarget(ownSlot, here)
	local wcode = CharacterService:WarpTo(p, host.slot, ownSlot)
	if wcode ~= "OK" then
		return false, wcode, nil
	end
	lastVisit[p] = now()
	visits[p] = { slot = host.slot, hostId = host.userId, hostName = host.name, returnTo = returnTo, at = now() }
	send(p, "visit", { active = true, slot = host.slot, host = host.name, returnTo = returnTo, friend = host.friends })
	if host.player then
		notifyHost(host.player, p.DisplayName, p.UserId, host.slot, host.friends)
	end
	return true, "OK", { slot = host.slot, host = host.name, friend = host.friends, arrival = WorldLayout.getPlanetSpawn(host.slot), returnTo = returnTo, readOnly = true }
end

-- "Return": back to the planet the visitor left (if it was their own) or the station.
function SocialService:ReturnHome(p: Player): (boolean, string, any?)
	local rec = visits[p]
	if not rec and not foreignSlot(p) then
		return false, "NOT_VISITING", nil
	end
	local dest = if rec then rec.returnTo else (PlanetSlotService:GetSlot(p) or "station")
	if type(dest) == "number" and PlanetSlotService:GetSlot(p) ~= dest then
		dest = PlanetSlotService:GetSlot(p) or "station"
	end
	local code = CharacterService:WarpTo(p, dest, rec and rec.slot)
	if code ~= "OK" then
		return false, code, nil
	end
	endVisit(p, "returned")
	return true, "OK", { destination = dest }
end

-- Read-only: on another player's planet (or inside an active visit) — used by the RemoteGuard gate.
function SocialService:IsVisiting(p: Player): boolean
	return visits[p] ~= nil or foreignSlot(p) ~= nil
end

function SocialService:GetVisit(p: Player): VisitRecord?
	return visits[p]
end

-- The host left / lost the planet: every visitor of that planet is sent back.
local function hostLeft(slot: number)
	for v, rec in table.clone(visits) do
		if rec.slot == slot then
			endVisit(v, "host_left")
			if v.Parent == Players then
				CharacterService:WarpTo(v, rec.returnTo, slot)
			end
		end
	end
end

function SocialService:GetCounts(slot: number): any
	local owner = PlanetSlotService:GetOwner(slot)
	return owner and SocialRules.countsFor(st, owner.UserId) or nil
end

----------------------------------------------------------------------------------------------------
function SocialService:Init()
	folder = ReplicatedStorage:FindFirstChild("PF_Social") :: Folder
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "PF_Social"
		folder.Parent = ReplicatedStorage
	end
	for slot = 1, WorldLayout.SLOT_COUNT do
		if WorldLayout.isActiveSlot(slot) then
			local node = Instance.new("Configuration")
			node.Name = "Slot_" .. slot
			node:SetAttribute("Slot", slot)
			node.Parent = folder
			nodes[slot] = node
		end
	end
	notify = RemoteGuard.getRemote("Social_Notify")
end

function SocialService:Start()
	publishAll()
	for _, p in Players:GetPlayers() do
		joinedAt[p] = now()
	end
	Players.PlayerAdded:Connect(function(p: Player)
		joinedAt[p] = now()
	end)
	Players.PlayerRemoving:Connect(function(p: Player)
		SocialRules.forgetOwner(st, p.UserId)
		joinedAt[p], viewing[p], presence[p], lastVisit[p], sessionOverride[p] = nil, nil, nil, nil, nil
		visits[p] = nil
		lastOwnerNotify[p.UserId] = nil
		for key in table.clone(friendCache) do
			local a, b = string.match(key, "^(%d+):(%d+)$")
			if a == tostring(p.UserId) or b == tostring(p.UserId) then
				friendCache[key] = nil
			end
		end
		-- visitor-notification throttles involving this player (as visitor or as owner)
		local id = tostring(p.UserId)
		for key in table.clone(lastVisitorNotify) do
			local a, b = string.match(key, "^(%d+):(%d+)$")
			if a == id or b == id then
				lastVisitorNotify[key] = nil
			end
		end
		task.defer(publishAll)
	end)
	PlanetSlotService.SlotAssigned:Connect(function(_p: Player, slot: number)
		publish(slot)
	end)
	PlanetSlotService.SlotReleased:Connect(function(_p: Player, slot: number)
		task.defer(publish, slot)
		hostLeft(slot)
	end)
	-- travelling anywhere else ends a visit
	CharacterService.Warped:Connect(function(p: Player, destination: any)
		local rec = visits[p]
		if rec and destination ~= rec.slot then
			endVisit(p, "travelled")
		end
	end)
	-- read-only visits: player actions that change planets or the economy are refused while visiting
	RemoteGuard.setGate(function(p: Player, remoteName: string): string?
		if NetConfig.VISIT_BLOCKED[remoteName] and SocialService:IsVisiting(p) then
			return "VISITING"
		end
		return nil
	end)
	RemoteGuard.bind("Planet_Visit", function(p: Player, payload: any)
		if not ProfileService:IsReady(p) then
			return false, "NOT_READY"
		end
		return SocialService:PlanetVisit(p, payload)
	end)
	RemoteGuard.bind("Social_Action", function(p: Player, payload: any)
		if not ProfileService:IsReady(p) then
			return false, "NOT_READY"
		end
		local a = payload.action
		if a == "react" then
			return SocialService:React(p, payload.slot, payload.kind)
		elseif a == "showcase" then
			return SocialService:Showcase(p, payload.slot)
		elseif a == "visit" then
			return SocialService:Visit(p, payload.slot)
		elseif a == "mine" then
			local out = {}
			local byOwner = SocialRules.mine(st, p.UserId)
			for slot = 1, WorldLayout.SLOT_COUNT do
				local owner = PlanetSlotService:GetOwner(slot)
				if owner and byOwner[owner.UserId] then
					out[tostring(slot)] = byOwner[owner.UserId]
				end
			end
			return true, "OK", { mine = out }
		end
		return false, "INVALID_PAYLOAD"
	end)
	task.spawn(function()
		while true do
			local ok, err = pcall(presenceTick)
			if not ok then
				warn("[PF][Social] presence tick failed: " .. tostring(err))
			end
			task.wait(1)
		end
	end)
	if RunService:IsStudio() then
		local hook = ServerStorage:FindFirstChild("PF_SocialHook") or Instance.new("BindableFunction")
		hook.Name = "PF_SocialHook"
		hook.Archivable = false;
		(hook :: BindableFunction).OnInvoke = function(cmd: string, a: any, b: any, c: any)
			local p = if typeof(a) == "Instance" and a:IsA("Player") then a else nil
			if cmd == "react" and p then
				return SocialService:React(p, b, c)
			elseif cmd == "showcase" and p then
				return SocialService:Showcase(p, b)
			elseif cmd == "visit" and p then
				return SocialService:Visit(p, b)
			elseif cmd == "session" and p then
				sessionOverride[p] = b
				return true
			elseif cmd == "viewAge" and p then
				local v = viewing[p]
				if v then
					v.at = now() - (b or 0)
				end
				return v ~= nil
			elseif cmd == "presence" then
				local out = {}
				for pl, s in presence do
					out[pl.Name] = s
				end
				return out
			elseif cmd == "rules" then
				return st
			elseif cmd == "fake_host" then
				-- simulated host (Studio Play has one real player): a = slot, b = { onPlanet?, inRift?, friends? } or nil to clear
				if b == nil then
					fakeHosts[a] = nil
				else
					fakeHosts[a] = { UserId = -100 - a, DisplayName = "Test Host " .. a, onPlanet = b.onPlanet, inRift = b.inRift, friends = b.friends }
				end
				return true
			elseif cmd == "fake_host_leave" then
				fakeHosts[a] = nil
				hostLeft(a)
				return true
			elseif cmd == "fake_visitor" and p then
				-- a simulated visitor arriving on the real player's planet: the host notification path
				local slot = PlanetSlotService:GetSlot(p)
				lastVisitorNotify[tostring(-7) .. ":" .. p.UserId] = nil
				notifyHost(p, b or "Test Visitor", -7, slot or 0, c == true)
				return slot
			elseif cmd == "planet_visit" and p then
				return table.pack(SocialService:PlanetVisit(p, b or {}))
			elseif cmd == "visit_state" and p then
				return { visiting = SocialService:IsVisiting(p), visit = visits[p], here = currentSlot(p), own = PlanetSlotService:GetSlot(p), lastVisit = lastVisit[p] }
			elseif cmd == "visit_cooldown" and p then
				lastVisit[p] = if b then now() - b else nil
				return true
			end
			return nil
		end
		hook.Parent = ServerStorage
	end
end

return SocialService
