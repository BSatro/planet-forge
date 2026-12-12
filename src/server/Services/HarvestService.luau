--!strict
-- HarvestService — owner: Gameplay (Cosmic Core Hunt). Server authority for the harvesting loop.
--   * builds one Gravity Harvester per planet slot (Workspace.PF_Harvest/Harvester_n)
--   * sessions: the slot OWNER operates their harvester; co-op (2026-12-01): any player standing at the console
--     of a planet whose owner is on the server may join (up to COOP.MAX_PARTICIPANTS per harvester)
--   * server-authored meteor stream per SLOT (HarvestSessionCore shared stream, Harvest_Event "spawn") sent
--     to every operator on it; a capture by anyone removes the meteor for everyone ("removed"); only the
--     shooter is rewarded; captures by different players within COOP_SYNC_WINDOW earn the sync bonus
--   * every capture claim is verified (HarvestSessionCore + HarvestRules) and rewarded ONLY through
--     EconomyService:RewardHarvest (energy cost, yield formula, XP) and InventoryService discoveries
--
-- Remotes (PF_Remotes; replies on Action_Result via RemoteGuard):
--   Harvest_Enter  {requestId}                     -> OK | NOT_READY | NO_HARVESTER | TOO_FAR | DEAD | HARVESTER_FULL
--   Harvest_Exit   {requestId}                     -> OK
--   Harvest_Charge {requestId}                     -> OK {readyAt} | COOLDOWN {readyAt} | SHOT_IN_FLIGHT |
--                                                     NOT_OPERATING | TOO_FAR   (server timestamps the charge)
--   Harvest_Fire   {requestId, targetId, fireTime, aimX, aimY, aimZ}
--        -> CAPTURE {result, targetId, kind, displayName, rarity, fragment, quality, materialId, amount, xp,
--                    energySpent, discoveries, cancelIds, readyAt, cooldown, ...}
--        -> MISS {result, targetId, reason, missStacks, readyAt, cooldown}
--        -> rejected {targetId, readyAt}: NOT_OPERATING | BAD_TIME | COOLDOWN | NOT_CHARGED | CHARGE_SHORT |
--                     SHOT_IN_FLIGHT | UNKNOWN_TARGET | ALREADY_CLAIMED | CAPTURE_LIMIT | NOT_ENOUGH_ENERGY |
--                     TOO_FAR | INVALID_PAYLOAD
--        readyAt is SERVER time (Workspace:GetServerTimeNow) when the pulse emitter can charge again.
--   Harvest_Event (server -> operating client)
--        {type="session", active, slot?, tutorial?, meteors?, missStacks?, captures?, readyAt?, resumed?, reason?,
--                         visitor?, owner?}       reason "owner_left" when a visited planet's owner leaves
--        {type="spawn", meteors = {spec...}}
--        {type="removed", ids = {id...}}          co-op: captured by another operator (cancelled fragments too)
--        {type="crew", names = {displayName...}, owner?, slot}   co-op: other operators on this harvester
--        {type="sync", materialId, amount, with}  co-op: sync-bonus top-up for an earlier capture
--   CAPTURE info adds: sync (bool), syncWith ({displayName}?) — the sync multiplier is already in `multiplier`
--
-- Public server API (quests / co-op / analytics later):
--   :IsOperating(player) -> boolean   :GetHarvester(slot) -> Model?   :EndSession(player, reason)
--   .CaptureCompleted(player, info)   .SessionChanged(player, active, reason)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.PF_Shared
local Signal = require(Shared.Util.Signal)
local WorldLayout = require(Shared.Config.WorldLayout)
local HarvestConfig = require(Shared.Config.HarvestConfig)
local HarvestLayout = require(Shared.Harvest.HarvestLayout)
local Formulas = require(Shared.Economy.EconomyFormulas)
local Server = script.Parent.Parent
local RemoteGuard = require(Server.Net.RemoteGuard)
local HarvesterBuilder = require(Server.Harvest.HarvesterBuilder)
local HarvestSessionCore = require(Server.Harvest.HarvestSessionCore)
local ProfileService = require(script.Parent.ProfileService)
local PlanetSlotService = require(script.Parent.PlanetSlotService)
local EconomyService = require(script.Parent.EconomyService)
local InventoryService = require(script.Parent.InventoryService)
local PlanetDataService = require(script.Parent.PlanetDataService)
local HarvestRules = require(Shared.Harvest.HarvestRules)
local MeteorRegistry = require(Shared.Harvest.MeteorRegistry)
local MeteorPath = require(Shared.Harvest.MeteorPath)
local EconomyConfig = require(Shared.Config.EconomyConfig)

local HarvestService = {}
HarvestService.CaptureCompleted = Signal.new()
HarvestService.SessionChanged = Signal.new()

local core: any = nil
local harvesters: { [number]: Model } = {}
local eventRemote: RemoteEvent
-- co-op: the last rewarded capture per player (sync top-ups), last crew signature sent per player
local rewardLog: { [any]: { t: number, materialId: string, multiplier: number } } = {}
local crewSig: { [any]: string } = {}

local function serverNow(): number
	return Workspace:GetServerTimeNow()
end

local function send(player: Player, msg: any)
	if player.Parent == Players then
		eventRemote:FireClient(player, msg)
	end
end

local function setConsoleStatus(slot: number, text: string)
	local m = harvesters[slot]
	local screen = m and m:FindFirstChild("Static") and m.Static:FindFirstChild("ConsoleScreen")
	local label = screen and screen:FindFirstChild("Screen") and screen.Screen:FindFirstChild("Status")
	if label then
		(label :: TextLabel).Text = string.format("PLANET %02d  •  %s", slot, text)
	end
end

local function setOwner(slot: number, player: Player?)
	local m = harvesters[slot]
	if not m then
		return
	end
	m:SetAttribute("PFOwnerUserId", if player then player.UserId else 0)
	m:SetAttribute("PFOwnerName", if player then player.DisplayName else "")
	local anchor = m.Static:FindFirstChild("LabelAnchor")
	local owner = anchor and anchor:FindFirstChild("HarvesterLabel") and anchor.HarvesterLabel:FindFirstChild("Owner")
	if owner then
		(owner :: TextLabel).Text = if player then ("Operator: " .. player.DisplayName) else "Unclaimed"
	end
	setConsoleStatus(slot, "STANDBY")
end

local function rootOf(player: Player): BasePart?
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not char or not hum or hum.Health <= 0 then
		return nil
	end
	return char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function consoleDistance(player: Player, slot: number): number?
	local root = rootOf(player)
	if not root then
		return nil
	end
	return (root.Position - HarvestLayout.forSlot(slot).console).Magnitude
end

local function meteorList(s: any): { any }
	local list = {}
	for _, spec in s.meteors do
		table.insert(list, spec)
	end
	return list
end

local function upgradeBonusDeg(data: any): number
	local bonus = 0
	for _, hook in HarvestConfig.UPGRADE_HOOKS do
		local lvl = data.upgrades[hook.upgradeId] or 0
		bonus += lvl * (hook.coneBonusDegPerLevel or 0)
	end
	return bonus
end

-- Session keys are Players; the Studio test hook may add a table key (simulated co-op peer).
local function isPlayer(k: any): boolean
	return typeof(k) == "Instance"
end

local function nameOf(k: any): string
	return if typeof(k) == "Instance" then (k :: Player).DisplayName else tostring(k.DisplayName or "?")
end

-- Every operator on a slot uses the slot OWNER's planet context (which matter the planet attracts).
local function slotContext(slot: number): any
	local owner = PlanetSlotService:GetOwner(slot)
	local view = owner and PlanetDataService:GetView(owner)
	return if view then HarvestRules.worldContext(view) else nil
end

local function operatorsOn(slot: number, except: any?): number
	local n = 0
	for key, s in core.sessions do
		if s.slot == slot and key ~= except then
			n += 1
		end
	end
	return n
end

-- Co-op sync bonus for EARLIER captures that a later one just paired with: their reward was already
-- granted at the base multiplier, so the difference to the synced multiplier is added (materials only, no
-- second energy cost). Returns the partners' display names.
local function grantSyncTopUps(shooter: any, partners: { any }?): { string }
	local names = {}
	local cap = EconomyConfig.HARVEST.MAX_MULTIPLIER
	for _, e in partners or {} do
		local p = e.key
		table.insert(names, nameOf(p))
		local rec = rewardLog[p]
		if isPlayer(p) and p.Parent == Players and rec and rec.t == e.t then
			rewardLog[p] = nil
			local d = ProfileService:GetData(p)
			if d then
				local upg = d.upgrades.HarvestYield or 0
				local synced = math.min(rec.multiplier * HarvestConfig.COOP_SYNC_MULTIPLIER, cap)
				local extra = Formulas.harvestYield(rec.materialId, d.level, upg, synced) - Formulas.harvestYield(rec.materialId, d.level, upg, math.min(rec.multiplier, cap))
				if extra > 0 then
					local ok = EconomyService:Transact(p, { materials = { [rec.materialId] = extra } }, "Harvest")
					if ok then
						send(p, { type = "sync", materialId = rec.materialId, amount = extra, with = nameOf(shooter) })
					end
				end
			end
		end
	end
	return names
end

-- readyAt for the wire (-math.huge = never fired -> nil)
local function finiteReadyAt(t: number): number?
	return if t > -math.huge then t else nil
end

function HarvestService:EndSession(player: Player, reason: string)
	local s = core:Get(player)
	if not s then
		return
	end
	core:Stop(player, serverNow()) -- dormant: re-entering resumes the same stream; the reload is kept
	crewSig[player] = nil
	if operatorsOn(s.slot) == 0 then
		setConsoleStatus(s.slot, "STANDBY")
	end
	send(player, { type = "session", active = false, reason = reason })
	if isPlayer(player) then
		HarvestService.SessionChanged:Fire(player, false, reason)
	end
end

function HarvestService:IsOperating(player: Player): boolean
	return core ~= nil and core:Get(player) ~= nil
end

function HarvestService:GetHarvester(slot: number): Model?
	return harvesters[slot]
end

---------------------------------------------------------------- handlers (also used by the Studio test hook)

local handlers = {}

function handlers.enter(player: Player, _p: any): (boolean, string, any?)
	if not ProfileService:IsReady(player) then
		return false, "NOT_READY"
	end
	if not rootOf(player) then
		return false, "DEAD"
	end
	-- the nearest harvester in reach whose planet owner is on the server: the player's own, or (co-op)
	-- another player's planet the player travelled to
	local own = PlanetSlotService:GetSlot(player)
	local slot, best = nil, math.huge
	for hs in harvesters do
		local owner = PlanetSlotService:GetOwner(hs)
		if owner and (owner == player or HarvestConfig.COOP.ENABLED) then
			local d = consoleDistance(player, hs)
			if d and d <= HarvestConfig.OPERATE.ENTER_RADIUS and (d < best or (d == best and hs == own)) then
				slot, best = hs, d
			end
		end
	end
	if not slot then
		return false, if own and harvesters[own] then "TOO_FAR" else "NO_HARVESTER"
	end
	local visitor = slot ~= own
	if not core:Get(player) and operatorsOn(slot, player) >= HarvestConfig.COOP.MAX_PARTICIPANTS then
		return false, "HARVESTER_FULL"
	end
	local data = ProfileService:GetData(player)
	local tutorial = not visitor and data.discoveries.FirstHarvest == nil -- the tutorial only runs at home
	local s = core:Start(player, slot, serverNow(), { tutorial = tutorial, worldContext = slotContext(slot) })
	core:TakeOutbox(player) -- everything is in the session snapshot below
	core:TakeRemoved(player)
	crewSig[player] = nil
	local owner = PlanetSlotService:GetOwner(slot)
	send(player, {
		type = "session",
		active = true,
		slot = slot,
		tutorial = s.tutorial,
		meteors = meteorList(s),
		missStacks = s.missStacks,
		captures = s.captures,
		readyAt = finiteReadyAt(core:ReadyAt(player)),
		resumed = s.resumed,
		visitor = visitor,
		owner = owner and owner.DisplayName,
	})
	setConsoleStatus(slot, "OPERATING")
	HarvestService.SessionChanged:Fire(player, true, "enter")
	return true, "OK", { slot = slot, tutorial = s.tutorial, visitor = visitor }
end

function handlers.exit(player: Player, _p: any): (boolean, string, any?)
	HarvestService:EndSession(player, "exit")
	return true, "OK"
end

-- Charge start: the server records ITS time, so the minimum charge cannot be faked by the client.
function handlers.charge(player: Player, _p: any): (boolean, string, any?)
	local s = core:Get(player)
	if not s then
		return false, "NOT_OPERATING"
	end
	local dist = consoleDistance(player, s.slot)
	if not dist or dist > HarvestConfig.OPERATE.SESSION_RADIUS then
		HarvestService:EndSession(player, if dist then "too_far" else "died")
		return false, "TOO_FAR"
	end
	local ok, code, readyAt = core:BeginCharge(player, serverNow())
	return ok, code, { readyAt = finiteReadyAt(readyAt) }
end

function handlers.fire(player: Player, p: any): (boolean, string, any?)
	local id, fireTime = p.targetId, p.fireTime
	if not RemoteGuard.isInt(id, 1, 2 ^ 31) or not RemoteGuard.isFiniteNumber(fireTime) then
		return false, "INVALID_PAYLOAD"
	end
	local ax, ay, az = p.aimX, p.aimY, p.aimZ
	if not (RemoteGuard.isFiniteNumber(ax) and RemoteGuard.isFiniteNumber(ay) and RemoteGuard.isFiniteNumber(az)) then
		return false, "INVALID_PAYLOAD"
	end
	local aim = Vector3.new(ax, ay, az)
	if aim.Magnitude < 0.5 or aim.Magnitude > 1.5 then
		return false, "INVALID_PAYLOAD"
	end
	local s = core:Get(player)
	if not s then
		return false, "NOT_OPERATING"
	end
	local dist = consoleDistance(player, s.slot)
	if not dist or dist > HarvestConfig.OPERATE.SESSION_RADIUS then
		HarvestService:EndSession(player, if dist then "too_far" else "died")
		return false, "TOO_FAR"
	end
	local data = ProfileService:GetData(player)
	if not data then
		return false, "NOT_READY"
	end
	local cost = Formulas.harvestEnergyCost(data.upgrades.HarvestEfficiency or 0)
	local energy = EconomyService:GetBalance(player, "currencies", "CosmicEnergy") or 0
	local res = core:Fire(player, { targetId = id, fireTime = fireTime, aim = aim.Unit }, {
		now = serverNow(),
		ping = player:GetNetworkPing(),
		canAfford = energy >= cost,
		bonusDeg = upgradeBonusDeg(data),
	})
	if not res.ok then
		return false, res.code, { targetId = id, readyAt = finiteReadyAt(res.readyAt or core:ReadyAt(player)) }
	end
	if res.outcome == "miss" then
		return true, "MISS", { result = "miss", targetId = id, reason = res.reason, missStacks = res.missStacks, readyAt = res.readyAt, cooldown = res.cooldown }
	end
	local spec = res.spec
	local def = MeteorRegistry.get(spec.kind)
	-- rewards only through the existing economy API (shooter only); a throw or failure gives the target back
	local multiplier = math.min(res.multiplier, EconomyConfig.HARVEST.MAX_MULTIPLIER)
	local okCall, ok, code, reward = pcall(EconomyService.RewardHarvest, EconomyService, player, def.resource, multiplier)
	if not okCall or not ok then
		core:Unclaim(player, spec, res.cancelled)
		if not okCall then
			warn("[PF][Harvest] reward error: " .. tostring(ok))
		end
		return false, if okCall then code else "INTERNAL_ERROR", { targetId = id, readyAt = res.readyAt }
	end
	core:Settle(player)
	-- co-op sync bonus: this capture already carries it (multiplier); earlier partners get their top-up now
	rewardLog[player] = { t = res.syncT, materialId = def.resource, multiplier = res.baseMultiplier or res.multiplier }
	local syncWith = if res.sync then grantSyncTopUps(player, res.syncPartners) else nil
	local discoveries = {}
	for _, discoveryId in { "FirstHarvest", def.discovery } do
		if discoveryId then
			local _, _, isNew = InventoryService:RecordDiscovery(player, discoveryId)
			if isNew then
				table.insert(discoveries, discoveryId)
			end
		end
	end
	local tutorialComplete = s.tutorial
	if s.tutorial then
		core:CompleteTutorial(player, serverNow())
	end
	local info = {
		result = "capture",
		targetId = id,
		kind = spec.kind,
		displayName = def.displayName,
		rarity = def.rarity,
		fragment = spec.fragment == true,
		cancelIds = res.cancelIds,
		readyAt = res.readyAt,
		cooldown = res.cooldown,
		quality = res.quality,
		multiplier = multiplier,
		sync = res.sync == true,
		syncWith = syncWith,
		materialId = def.resource,
		amount = reward.amount,
		xp = reward.xp,
		energySpent = reward.energySpent,
		discoveries = discoveries,
		tutorialComplete = tutorialComplete,
		captures = s.captures,
	}
	HarvestService.CaptureCompleted:Fire(player, info)
	return true, "CAPTURE", info
end

---------------------------------------------------------------- lifecycle

function HarvestService:Init()
	core = HarvestSessionCore.new({ seed = math.floor(os.clock() * 1000) % 100000 })
	local folder = (Workspace:FindFirstChild("PF_Harvest") :: Folder?) or Instance.new("Folder")
	folder.Name = "PF_Harvest"
	for _, slot in WorldLayout.ACTIVE_SLOTS do
		local existing = folder:FindFirstChild("Harvester_" .. slot) :: Model?
		local m = existing or HarvesterBuilder.build(slot)
		m.Parent = folder
		harvesters[slot] = m
	end
	folder.Parent = Workspace
	eventRemote = RemoteGuard.getRemote("Harvest_Event")
	PlanetSlotService.SlotAssigned:Connect(function(player: Player, slot: number)
		setOwner(slot, player)
	end)
	PlanetSlotService.SlotReleased:Connect(function(player: Player, slot: number)
		core:Forget(player)
		rewardLog[player], crewSig[player] = nil, nil
		-- co-op: visitors can't keep harvesting a planet whose owner left
		local visitors = {}
		for key, s in core.sessions do
			if s.slot == slot then
				table.insert(visitors, key)
			end
		end
		for _, key in visitors do
			HarvestService:EndSession(key, "owner_left")
		end
		setOwner(slot, nil)
	end)
	ProfileService.ProfileReleasing:Connect(function(player: Player)
		core:Forget(player) -- disconnect mid-session: nothing pending, rewards are granted synchronously
		rewardLog[player], crewSig[player] = nil, nil
	end)
	-- the owner's planet decides which matter it attracts (Spore clouds need Water, comets need Stage 2...),
	-- for every operator on that planet's harvester
	PlanetDataService.PlanetChanged:Connect(function(player: Player)
		local slot = PlanetSlotService:GetSlot(player)
		if slot then
			core:SetSlotContext(slot, slotContext(slot))
		end
	end)
end

function HarvestService:Start()
	RemoteGuard.bind("Harvest_Enter", handlers.enter)
	RemoteGuard.bind("Harvest_Exit", handlers.exit)
	RemoteGuard.bind("Harvest_Charge", handlers.charge)
	RemoteGuard.bind("Harvest_Fire", handlers.fire)
	for _, p in Players:GetPlayers() do
		local slot = PlanetSlotService:GetSlot(p)
		if slot then
			setOwner(slot, p)
		end
	end
	Players.PlayerRemoving:Connect(function(p)
		core:Forget(p)
		rewardLog[p], crewSig[p] = nil, nil
	end)

	local tickAcc, pollAcc = 0, 0
	RunService.Heartbeat:Connect(function(dt)
		tickAcc += dt
		pollAcc += dt
		if tickAcc >= HarvestConfig.SPAWN.TICK_INTERVAL then
			tickAcc = 0
			local ended = core:Tick(serverNow())
			for player, reason in ended do
				crewSig[player] = nil
				send(player, { type = "session", active = false, reason = reason })
				if isPlayer(player) then
					HarvestService.SessionChanged:Fire(player, false, reason)
				end
			end
			for player in core.sessions do
				local specs = core:TakeOutbox(player)
				if #specs > 0 then
					send(player, { type = "spawn", meteors = specs })
				end
				local gone = core:TakeRemoved(player)
				if #gone > 0 then
					send(player, { type = "removed", ids = gone })
				end
			end
		end
		if pollAcc >= HarvestConfig.OPERATE.POLL_INTERVAL then
			pollAcc = 0
			for player, s in core.sessions do
				if not isPlayer(player) then
					continue -- Studio test peer
				end
				if player.Parent ~= Players then
					core:Forget(player)
					continue
				end
				-- co-op crew strip: the other operators on this harvester (sent when it changes)
				local names = {}
				for _, k in core:Crew(player) do
					table.insert(names, nameOf(k))
				end
				table.sort(names)
				local sig = table.concat(names, "\n")
				if crewSig[player] ~= sig then
					crewSig[player] = sig
					local owner = PlanetSlotService:GetOwner(s.slot)
					send(player, { type = "crew", names = names, slot = s.slot, owner = owner and owner.DisplayName })
				end
				local dist = consoleDistance(player, s.slot)
				if not dist then
					HarvestService:EndSession(player, "died")
				elseif dist > HarvestConfig.OPERATE.SESSION_RADIUS then
					HarvestService:EndSession(player, "too_far")
				end
			end
		end
	end)

	-- Studio-only server test hook (MCP / command bar run in a separate VM). Not reachable by clients.
	if RunService:IsStudio() then
		local ServerStorage = game:GetService("ServerStorage")
		local hook = (ServerStorage:FindFirstChild("PF_HarvestTestHook") :: BindableFunction?) or Instance.new("BindableFunction")
		hook.Name = "PF_HarvestTestHook"
		local ghost: any = nil
		hook.Archivable = false
		hook.OnInvoke = function(command: string, userId: number, arg: any): any
			local player = Players:GetPlayerByUserId(userId)
			if not player then
				return { error = "NO_PLAYER" }
			end
			if command == "state" then
				local s = core:Get(player)
				local slot = PlanetSlotService:GetSlot(player)
				return {
					operating = s ~= nil,
					slot = slot,
					sessions = core:SessionCount(),
					meteors = if s then meteorList(s) else {},
					missStacks = s and s.missStacks,
					captures = s and s.captures,
					tutorial = s and s.tutorial,
					consoleDistance = slot and consoleDistance(player, slot),
					serverNow = serverNow(),
					readyAt = finiteReadyAt(core:ReadyAt(player)),
					charge = s and s.charge,
					inFlight = s ~= nil and s.inFlightAt ~= nil,
					dormant = core.dormant[player] ~= nil,
					resumed = s and s.resumed,
					footprint = core:Footprint(),
					crew = (function()
						local names = {}
						for _, k in core:Crew(player) do
							table.insert(names, nameOf(k))
						end
						return names
					end)(),
					host = s and s.host and nameOf(s.host),
					sharedWithGhost = s ~= nil and ghost ~= nil and core:Get(ghost) ~= nil and core:Get(ghost).meteors == s.meteors,
				}
			elseif command == "teleport" then
				local slot = PlanetSlotService:GetSlot(player)
				local char = player.Character
				if not slot or not char then
					return { error = "NO_SLOT_OR_CHAR" }
				end
				local L = HarvestLayout.forSlot(slot)
				local offset = if type(arg) == "number" then arg else 0
				local pos = L.toWorld(HarvestConfig.DEVICE.OPERATOR + Vector3.new(0, 4, -offset))
				char:PivotTo(CFrame.lookAt(pos, pos + L.base.LookVector, L.base.UpVector))
				return { ok = true }
			elseif command == "call" then
				local fn = handlers[arg.handler]
				return table.pack(fn(player, arg.payload or {}))
			elseif command == "end" then
				HarvestService:EndSession(player, arg or "test")
				return { ok = true }
			elseif command == "ghost_start" then
				-- simulated second operator (Studio Play has one real player): a server-side co-op peer on the
				-- player's current harvester slot (or arg.slot), going through the same HarvestSessionCore
				local cur = core:Get(player)
				local slot = (type(arg) == "table" and arg.slot) or (cur and cur.slot) or PlanetSlotService:GetSlot(player)
				ghost = ghost or { DisplayName = "Co-op Test Pilot", Name = "PF_CoopGhost", UserId = -1 }
				local gs = core:Start(ghost, slot, serverNow(), { tutorial = false, worldContext = slotContext(slot) })
				core:TakeOutbox(ghost)
				return { ok = true, slot = slot, host = gs.host and nameOf(gs.host), shared = cur ~= nil and cur.meteors == gs.meteors }
			elseif command == "ghost_fire" then
				-- waits (<= arg.wait s) for a meteor whose capture window is open, then charges + fires a
				-- perfect-aim pulse for the peer; capture bookkeeping + sync top-ups use the service path
				local gs = ghost and core:Get(ghost)
				if not gs then
					return { error = "NO_GHOST" }
				end
				local deadline = os.clock() + (if type(arg) == "table" and arg.wait then arg.wait else 6)
				local skip = if type(arg) == "table" then arg.skip else nil
				repeat
					local t = serverNow()
					for id, spec in gs.meteors do
						if id ~= skip and not gs.claimed[id] and MeteorPath.evaluate(spec, t) and not MeteorPath.isPhased(spec, t) and HarvestRules.timingQuality(spec, t, gs.missStacks) then
							local aim = (gs.layout.toWorld(MeteorPath.evaluate(spec, t) :: Vector3) - gs.layout.origin).Unit
							core:BeginCharge(ghost, t - HarvestConfig.SHOT.MIN_CHARGE - 0.05)
							gs.charge = t - HarvestConfig.SHOT.MIN_CHARGE - 0.05
							local res = core:Fire(ghost, { targetId = id, fireTime = t, aim = aim }, { now = t, canAfford = true })
							if res.ok and res.outcome == "capture" then
								core:Settle(ghost)
								return { ok = true, outcome = "capture", id = id, sync = res.sync, partners = grantSyncTopUps(ghost, res.syncPartners), t = t }
							end
							return { ok = res.ok, outcome = res.outcome, code = res.code, reason = res.reason, id = id }
						end
					end
					task.wait(0.03)
				until os.clock() > deadline
				return { error = "NO_WINDOW" }
			elseif command == "ghost_end" then
				if ghost then
					core:Forget(ghost)
				end
				return { ok = true }
			elseif command == "autofire" then
				-- the REAL player's shot through the real handlers (charge -> hold -> fire) at an open window
				local s = core:Get(player)
				if not s then
					return { error = "NOT_OPERATING" }
				end
				local c = table.pack(handlers.charge(player, {}))
				if not c[1] then
					return { error = "CHARGE", code = c[2], data = c[3] }
				end
				task.wait(HarvestConfig.SHOT.MIN_CHARGE + 0.05)
				local deadline = os.clock() + (if type(arg) == "table" and arg.wait then arg.wait else 6)
				local skip = if type(arg) == "table" then arg.skip else nil
				repeat
					local t = serverNow()
					for id, spec in s.meteors do
						if id ~= skip and not s.claimed[id] and MeteorPath.evaluate(spec, t) and not MeteorPath.isPhased(spec, t) and HarvestRules.timingQuality(spec, t, s.missStacks) then
							local aim = (s.layout.toWorld(MeteorPath.evaluate(spec, t) :: Vector3) - s.layout.origin).Unit
							return table.pack(handlers.fire(player, { targetId = id, fireTime = t, aimX = aim.X, aimY = aim.Y, aimZ = aim.Z }))
						end
					end
					task.wait(0.03)
				until os.clock() > deadline
				return { error = "NO_WINDOW" }
			end
			return { error = "UNKNOWN_COMMAND" }
		end
		hook.Parent = ServerStorage
	end
end

return HarvestService
