# INTERFACES.md — stable contracts between Developer A and Developer B

`CONTRACT_VERSION = 2`, `SCHEMA_VERSION = 2`, `SNAPSHOT_VERSION = 1`. Status: **v2.17** (v2.0 accepted 2026-11-24; v2.1 additive, 2026-11-27; v2.2 and v2.3 additive, 2026-11-30; v2.4 and v2.5 additive, 2026-12-01; v2.6 and v2.7 additive, 2026-12-02; v2.8 replaced the unpublished v2.7 flight contract, 2026-12-02; v2.9 restores it with a boost meter, 2026-12-03 — see TASKS FT-12; v2.10 camera-relative body + recharge after the cooldown, 2026-12-03 — see TASKS FC-12; v2.11 economy structures, additive, 2026-12-03; v2.12 base protection, 2026-12-07; v2.13 travel home / hub buttons, additive, 2026-12-08; v2.14 build menu, additive, 2026-12-08; v2.15 settlement progression replaces the unpublished structures and build menu, 2026-12-09 — see TASKS SE-11; v2.16 developer chat commands, additive, 2026-12-12; v2.17 God-Creator view phase 1 (Creator Stations, population-driven colony, lava, 50-stud planets), 2026-12-12 — see TASKS GC-14).
§1–4 describe the protocol that already runs (extracted from `src/` on 2026-11-24). Items marked **[NEW]** do not
exist yet: they are the M0 work (B-0.1…B-0.4 in TASKS.md). Items marked **[D-n]** record decision D-n from
`docs/M0_RECONCILIATION.md` §5, taken with the defaults drafted in `docs/INTERFACES_v2_PROPOSAL.md`.
The v1.0 text of §1–4 was never implemented and is superseded (it stays in the repo history; the differences are
listed in `docs/M0_RECONCILIATION.md` §2–4).
Any change to this document follows the rule in CLAUDE.md §2.8 (a contract PR first, both developers approve,
and a CHANGELOG entry). Additive changes such as a new optional field or a new remote bump the minor
version, which is noted in the change log at the bottom. Removing or renaming anything is a breaking
change that needs a `CONTRACT_VERSION` bump.

---
## 0. Versions (`PF_Shared/Contracts/Version.luau`) [NEW file] — [D-9]
- `CONTRACT_VERSION = 2`: v1.0 §1–4 were never implemented, but removing names is breaking by our own rule, so this is a major bump.
- `SCHEMA_VERSION = 2`: equals `ProfileSchema.CURRENT_VERSION`.
- `SNAPSHOT_VERSION = 1`: equals `NetConfig.SNAPSHOT_VERSION` (field `v` of `Profile_Snapshot`).
- §6–11 (gravity, planet visuals, rifts, events/social, analytics, quests) are unchanged by v2.0; §1–4 reference them.

## 1. Shared types (`PF_Shared/Contracts/Types.luau`) [NEW file, shapes are current]
```lua
--!strict
export type SlotIndex = number          -- integer 1..8 (WorldLayout.ACTIVE_SLOTS)
export type ResultCode = string         -- see §2.3
export type RequestId = number          -- integer 1..2^31, chosen by the client, echoed back, trusted for nothing

-- Every client→server request ends in exactly one Action_Result (unless requestId itself is invalid).
export type ActionResult = { requestId: RequestId, ok: boolean, code: ResultCode, data: any? }

-- Server handler signature used with RemoteGuard.bind (B-owned, current)
export type Handler = (Player, { [string]: any }) -> (boolean, ResultCode?, any?)  -- ok, code (nil → "OK"/"FAILED"), data

-- DNA v2 (PlanetConfig): four integer parameters 0..100
export type Dna = { Temperature: number, Water: number, Life: number, CosmicEnergy: number }

-- Owner-only, read-only view sent as Profile_Snapshot (ClientDataService, whitelist-built, deep-frozen on the client)
export type ProfileSnapshot = {
	v: number,                 -- SNAPSHOT_VERSION
	schemaVersion: number,
	environment: string,       -- "studio" | "test" | "production" (DataEnvironment)
	slot: SlotIndex?,
	level: number, xp: number, xpToNext: number, maxLevel: number,
	currencies: { [string]: number },   -- Credits, CosmicEnergy
	energyCap: number?,
	materials: { [string]: number },
	catalysts: { [string]: number },
	upgrades: { [string]: { level: number, maxLevel: number, nextCost: any? } },
	planet: {
		dna: Dna, branch: string, stage: number,           -- branch "None" | Living | Frozen | Volcanic | Crystal
		formations: { string }, formationCounts: { [string]: number },
		seed: number, revision: number,
		cosmetics: { [string]: string }, stageAt: { [string]: number }, respecs: number,
	},
	reactions: any,            -- Codex view (ClientDataService.reactionCodex)
	discoveries: { string }, codex: { string }, cosmetics: { string },
	monetization: { passes: any, fireworks: number, presets: any, presetSlots: number },
	expeditions: { totalCompleted: number, recent: { any } },
	stats: { [string]: number },
	quests: any,               -- QuestRules.view (§11)
	login: any,                -- LoginStreak.view (§11.1, v2.2)
	lastSaveAt: number, loginCount: number,
}
```
Public planet state is **not** a table type: it is the attribute set on `Workspace.PF_World.Planets.Slot_n`
defined in §7 (`PFOwnerUserId`, `PFStage`, `PFDna_*`, `PFFormations`, `PFRadius`, …) plus `Planet_Transformation` events.

## 2. Remote contracts (`PF_Shared/Contracts/Remotes.luau`) [NEW file, names are current]
All remotes live in `ReplicatedStorage.PF_Remotes`. Today each service creates its own remotes on first use
(`RemoteGuard.getRemote`, and `CharacterService` directly). **[D-5] [NEW]:** a `Net` module creates every name
in this table at server boot, and clients resolve with `Net.get(name)` (waits ≤ 10 s, then errors).
No RemoteFunctions. Every C→S request carries `requestId` and is answered with `Action_Result`.

### 2.1 Client → Server (RemoteEvent)
Rates = token bucket per player per remote, `burst / refill per s`, from `NetConfig.RATE_LIMITS` (default 5 / 2). **[D-2] [NEW]:** these rates move into `Contracts/Remotes`, and RemoteGuard reads them from there.

| Name | Payload (besides `requestId`) | Rate | Handler | Success `data` / notes |
|---|---|---|---|---|
| `Travel_Warp` | `destination: "station" \| "home" \| SlotIndex` | own: 1 s request cooldown, 2 s warp cooldown | A CharacterService | `{}`; then `Travel_Transition` out/in. Another player's slot only while its owner is on the server, else `NO_OWNER` (v2.5). Not yet on RemoteGuard |
| `Character_Recover` | `mode: "recover" \| "respawn"` | own: 1 s cooldown | A CharacterService | `{}`. Not yet on RemoteGuard |
| `Profile_RequestSnapshot` | — | 3 / 0.5 | B ClientDataService | re-sends `Profile_Snapshot` |
| `Economy_SellMaterial` | `materialId: string, amount: int` | 6 / 3 | B EconomyService | balances changed |
| `Economy_PurchaseUpgrade` | `upgradeId: string` | 4 / 2 | B EconomyService | new level |
| `Evolution_React` | `actionId, reactionId: string, expectedRevision: int?, slot: int?` | 4 / 2 | B EvolutionService | busy lock + actionId replay cache |
| `Evolution_Commit` | `actionId, branchId: string, confirm: boolean, expectedRevision: int?` | 2 / 0.2 | B EvolutionService | |
| `Evolution_Cosmetic` | `category: string, cosmeticId: string` | 3 / 1 | B EvolutionService | `"None"` unequips |
| `Harvest_Enter` | — | 3 / 0.5 | Gameplay HarvestService | `{slot, tutorial}` + `Harvest_Event{type="session"}` |
| `Harvest_Exit` | — | 3 / 0.5 | HarvestService | |
| `Harvest_Charge` | — | 4 / 1.5 | HarvestService | |
| `Harvest_Fire` | `targetId: int, fireTime: number, aimX, aimY, aimZ: number` (unit aim) | 3 / 1 | HarvestService | capture/miss result in `data` |
| `Expedition_Start` | — | 5 / 2 (default) | Mission RiftService | joins/creates the forming lobby |
| `Expedition_Action` | `action: "launch" \| "leave" \| "home" \| "restart"` | 5 / 2 (default) | RiftService | |
| `Expedition_Claim` | `runId` | 5 / 2 (default) | RiftService | stored summary, never re-grants |
| `Event_Action` | `action: "capture" \| "sync", id?` | 6 / 3 | Live WorldEventService | §9 |
| `Event_Dev` | `action: "start" \| "stop" \| "scheduler" \| "testMode", eventId?, value?, skipIncoming?` | 10 / 5 | WorldEventService | **bound only in Studio** (`RunService:IsStudio()`) |
| `Social_Action` | `action: "visit" \| "react" \| "showcase" \| "mine", slot?, kind?` | 4 / 1 | Live SocialService | §9 ("visit" = Planet_Visit rules, §15) |
| `Planet_Visit` | `targetUserId? \| targetSlot? \| action: "return"` | 3 / 0.25 | Live SocialService | `{slot, host, friend, arrival: CFrame, returnTo, readOnly}` / `{destination}`; codes §15 |
| `Flight_Toggle` | `action: "fly" \| "walk" \| "boost", reason?` | 6 / 1.5 | Gameplay FlightController | fly → effective stats + boost meter; boost → `{boostUntil, boostReadyAt, meter, meterFrom, regenAt}` (server time); codes §16 |
| `Settlement_Request` | `action: "advance"` (v2.15; any other action → `INVALID_PAYLOAD`) | 3 / 0.5 | Gameplay SettlementService | `{from, to, stageIndex, population}`; **v2.17: while `PopulationConfig.AUTOMATIC` (default) every request answers `AUTOMATIC {population, next, nextAt, capacity}` — stages follow the population, §22**; legacy codes `DNA_LOW {unmet}`, `INSUFFICIENT_FUNDS {unmet}`, `MAX_STAGE`, `UNKNOWN_STAGE`, `NOT_READY`; refused with `VISITING` while visiting; §21. (Replaced the unpublished `Structure_Build`, §17 / §20.) |
| `Protection_Request` | `action: "getState" \| "buyRobux"` (v2.12) | 4 / 1 | Live ProtectionService | getState → `{protected, newbie, protectedUntil, newbieUntil, protectedLeft, newbieLeft, canAttack, canBeAttacked, robuxAvailable, now}`; buyRobux → `PROMPTED` or `NOT_CONFIGURED` / MonetizationService codes; §18 |
| `Travel_HomeHub` | `action: "home" \| "hub"` (v2.13) | 3 / 0.5 + 3 s per-player cooldown | Live TravelService | `{destination: "creator" \| "station", slot?, cooldown}` (v2.17: "home" goes to the own Creator Station, §22; was the slot); then `Travel_Transition` out/in as for `Travel_Warp`; codes `INVALID_PAYLOAD`, `DEAD`, `IN_RIFT`, `HARVESTING`, `BUSY`, `COOLDOWN {retryIn}`, `NO_PLANET`, CharacterService `NOT_READY` / `NOT_FOUND` / `ALREADY_ACTIVE`; §19 |
| `Quest_Action` | `action: "claim", period: "day" \| "week" \| "once", index` · `action: "streak"` (v2.2) | 5 / 2 (default) | Live QuestService | §11, §11.1 |
| `Store_Action` | `action: "catalog" \| "refresh" \| "buyPass" \| "buyProduct" \| "launch" \| "savePreset" \| "applyPreset", key?, index?` | 6 / 1 | MonetizationService | never prompts unconfigured items |
| `LB_Request` (v2.4) | `key: "LB_PlanetStage" \| "LB_Reactions" \| "LB_Credits"` | 3 / 0.5 | Live LeaderboardService | §13; the answer comes on `LB_Response` (the `Action_Result` ack has no data) |
| `Dev_Command` | `command: string, args` | 10 / 5 | B DevCommandService | authorized users, Studio / TEST_UNIVERSE_IDS only |

### 2.2 Server → Client
| Name | Target | Payload | Producer | Consumer |
|---|---|---|---|---|
| `Action_Result` | requester | `ActionResult` | RemoteGuard, CharacterService | ProfileClient, EvolutionClient, controllers |
| `Profile_Snapshot` | owner | `ProfileSnapshot` (full, coalesced ≤ 1 per 0.25 s) | ClientDataService | ProfileClient → UI |
| `Planet_Transformation` | all | `{slot, ownerUserId, revision, transformation}` | PlanetVisualAdapter (§7.2) | EvolutionClient.Transformation |
| `Travel_Transition` | requester | `{phase: "out" \| "in", destination, duration?}` | CharacterService | TravelFX |
| `Fx_Play` *(UnreliableRemoteEvent)* | all | `{fxId: "warp_depart" \| "warp_arrive", position: Vector3}` | CharacterService | TravelFX |
| `Harvest_Event` | operator(s) of a harvester | `{type: "session", active, slot?, meteors?, visitor?, owner?, …}` \| `{type: "spawn", meteors}` \| `{type: "removed", ids}` \| `{type: "crew", names, owner?, slot}` \| `{type: "sync", materialId, amount, with}` (§14) | HarvestService | HarvestController |
| `Expedition_State` | rift members | `{phase: "forming", endsAt, members, max}` \| `RiftRules.publicState` (≤ 2 Hz) | RiftService | RiftHud |
| `Expedition_Event` | rift member | `{kind: "summary" \| "knockback" \| "detached" \| "error", …}` | RiftService | RiftHud |
| `Event_Notify` | owner / all | `{kind, …}`; owner: `hint, summary, surge, surgeCap, sync, task`; all: `incoming, started, stage, meteors, ended, gone` | WorldEventService | EventClient |
| `Social_Notify` | owner / visitor | `{kind: "reaction" \| "visitor" \| "visiting" \| "visit", …}` (§15) | SocialService | EventHud |
| `Store_Notify` | owner | `{kind: "passGranted" \| "productGranted" \| "cancelled", …}` | MonetizationService | StoreClient |
| `Store_Celebration` | all | `{slot, ownerUserId, ownerName, seed, duration}` | MonetizationService | CosmeticsFX |
| `LB_Response` (v2.4) | requester | `{requestId, key, ok, code, entries = {{userId, name, value, rank}} (≤ 10), me = {userId, name, value, rank?}, total, updatedAt, source}` | LeaderboardService (§13) | LeaderboardPanel |

Replicated state that is **not** a remote (read-only for clients, documented in §7–9): `PF_World.Planets.Slot_n`
attributes, `ReplicatedStorage.PF_WorldEvents`, `PF_Social`, `PF_Harvest`, rift arenas under `PF_Rifts`.

### 2.3 ResultCodes (`Contracts/ResultCodes.luau`) [NEW file] — [D-3]
Rule: codes are strings. Two tiers:
1. **Core codes** (any remote may return them; produced by RemoteGuard or shared checks):
   `OK`, `FAILED`, `RATE_LIMITED`, `INVALID_PAYLOAD`, `NOT_READY` (profile not loaded), `INTERNAL_ERROR`.
   `TIMEOUT` is client-local (no `Action_Result` within 10 s) and never sent by the server.
2. **Domain codes**, owned by the handler's service and listed per remote in its own section. The ones clients
   already map to player-facing text are **frozen** (renaming them is breaking):
   - EvolutionClient: `NO_PLANET, NOT_OWNER, NOT_ON_PLANET, BUSY, STALE_REVISION, UNKNOWN_REACTION, ALREADY_COMPLETED, MAX_COMPLETIONS, INSUFFICIENT_MATERIALS, REQUIREMENTS_NOT_MET, NO_EFFECT, UNKNOWN_BRANCH, SAME_BRANCH, BRANCH_UNAVAILABLE, NOT_CONFIRMED, NOT_OWNED`
   - StoreClient: `NOT_CONFIGURED, INFO_UNAVAILABLE, NOT_FOR_SALE, ALREADY_OWNED, BUSY_HARVESTING, BUSY_EXPEDITION, PROMPT_FAILED, NONE_LEFT, COOLDOWN, NO_PLANET, LOCKED, EMPTY, NOT_OWNED`
   - Other clients compare against: `TAKEN, CAP_REACHED, OUT_OF_RANGE, NOT_FOUND, MISS, CAPTURE, EXPIRED, ALREADY_CLAIMED`
- `INTERNAL_ERROR` stays (v1.0's `INTERNAL` is dropped): EvolutionClient already shows text for it.
- `ResultCodes.luau` lists both tiers; a spec (B-0.4 self-check) fails if a client text table maps a code that is not listed.

### 2.4 RemoteGuard (current semantics, `src/server/Net/RemoteGuard.luau`) — [D-4]
Order: rate limit → payload shape → `requestId` → handler in `pcall` → `Action_Result`.
- Rate: `RATE_LIMITED` reply each time; warnings throttled to one per player+remote per 10 s. **[D-4]:** keep (no silent drop).
- Shape: payload must be a table; ≤ 16 keys in total, depth ≤ 2, key length ≤ 32, strings ≤ 64, numbers finite.
- `requestId` invalid → dropped without a reply (nothing to echo).
- Profile-loaded and id-exists checks are done by handlers (`NOT_READY`, `INVALID_PAYLOAD` / `UNKNOWN_*`). **[D-4]:** keep in handlers; an optional `requireReady = true` flag on `bind` may centralize it later.
- Handler error → `INTERNAL_ERROR`, logged with the remote name.
- **[NEW]:** move `Travel_Warp` / `Character_Recover` onto RemoteGuard (the CharacterService header already says "replaced by Net/RemoteGuard in M0"), keeping their cooldowns inside the handler.

## 3. Module APIs that cross ownership boundaries (current)
### 3.1 Shared (pure, both read)
```lua
WorldLayout.STATION_CENTER, .PLANET_RADIUS (50 since v2.17; was 160), .ORBIT_RADIUS (1100), .ACTIVE_SLOTS
WorldLayout.getSlotCenter(slot): Vector3  · isActiveSlot(slot) · getPlanetSpawn(slot) · getStationArrival(slot)
GravityFields.*                            -- §6
FormationDensity.*, PlanetVisualContract.* -- §7.10 / §7
EvolutionRules.*, ReactionRegistry, FormationRegistry, ItemCatalog, EconomyConfig, PlanetConfig, HarvestConfig, EventConfig, QuestConfig/QuestRules, RiftConfig
Signal.new(), TableUtil.*
[NEW] Net.get(name) / Net.server(name)     -- [D-5]
[NEW] Seed.derive(seed, salt): Random      -- [D-6] new code only
[NEW] Trove.new()                          -- [D-7]
```
### 3.2 Server services (B exposes, others consume)
```lua
ProfileService:IsReady(player) · :GetData(player) · :WaitForData(player, timeout?) · :MarkChanged(player, section)
ProfileService.ProfileLoaded / .ProfileReleasing / .ProfileChanged / .SaveFailed : Signal
PlanetSlotService:GetSlot(player): SlotIndex? · :GetOwner(slot): Player? · :IsOwner(player, slot)
PlanetSlotService.SlotAssigned(player, slot) / .SlotReleased : Signal
PlanetDataService:GetView(player) · :GetPlanetStateBySlot(slot) · :IsOnOwnPlanet(player) ; .PlanetChanged : Signal
EconomyService:Grant/Spend/Transact/GrantXp/RewardHarvest(...) -> (ok, code, data?) ; .TransactionCompleted / .LevelUp
InventoryService:AddCatalyst/ConsumeCatalyst/Unlock/RecordDiscovery/RecordExpedition(...)
AchievementService.BadgeAwarded(player, badgeKey, badgeId) : Signal   -- v2.3, Roblox badges (§12); no remotes
LeaderboardService:GetBoard(player, key) -> LB_Response payload (yields; cached reads)   -- v2.4, leaderboards (§13)
```
### 3.3 Server services (A exposes)
```lua
CharacterService:WarpTo(player, "station" | "creator" | slot): ResultCode · :PlaceCharacter(player, target) · :GetSpawnTarget(player) · :GetHomeTarget(player)   -- §6
CharacterService.Warped: Signal(player, destination "station" | slot)   -- v2.2, fires after a successful WarpTo placed the character (quest metric "hub")
WorldService (builds PF_World; slot models at Workspace.PF_World.Planets.Slot_<n>)
HubService (v2.1): THE FORGE hub boards (planet registry, rift crew). Presentation only: no remotes, no public API
```
### 3.4 Client (B exposes, A consumes)
```lua
ProfileClient.get() · .waitForSnapshot(timeout?) · .refresh() · .Changed : Signal(snapshot)
ProfileClient.sellMaterial(materialId, amount) / .purchaseUpgrade(upgradeId) -> ok, code, data   -- yields ≤ 10 s
EvolutionClient.view/reactions/branches/stage/codex/dna/materials/cosmetics()
EvolutionClient.react(id) / .commit(branchId) / .setCosmetic(category, id) -> ok, code, data
EvolutionClient.describeError(code, data) · .Changed · .Transformation : Signal
```
### 3.5 Client (A owns)
`Main.client.luau` boots subsystems with `module.init(deps)`, each in its own `task.spawn` + `pcall`; UIController
falls back to PlanetLabUI if the interface fails. Visuals: PlanetVisualController / FormationArt / PlanetDecorator (§7).
### 3.6 Registry contract (replaces v1.0 §3.6) — [D-8]
Formation ids in `FormationRegistry` are the visual ids; every formation must have a builder in
`FormationArt` (A). No spec enforces this yet (A-3.2 checked it live); **[NEW]** `Contract.spec` adds the check. Icons are procedural (`UI/Kit/Icons`).
`VisualRegistry` / `IconRegistry` and `vis_*` / `ico_*` ids are dropped.

## 4. Persisted data schema v2 (`src/server/Data/ProfileSchema.luau`, owner B)
```lua
{
	schemaVersion = 2,
	createdAt, lastSaveAt, lastLoginAt, loginCount, playSeconds,  -- unix seconds / counters
	level = 1, xp = 0,
	currencies = { Credits, CosmicEnergy }, energyUpdatedAt,       -- starting kit: EconomyConfig.STARTING_BALANCES
	materials = { [materialId] = int }, catalysts = { [catalystId] = int },
	upgrades = { [upgradeId] = level },
	planet = {                                                     -- PlanetStateValidator.reconcilePlanet
		dna = { Temperature, Water, Life, CosmicEnergy },          -- ints 0..100
		stage = 0..4 (recomputed), branch = "None" | branchId,
		formations = { [formationId] = { n = count, t = firstUnlockedAt } },
		seed (from userId, never the slot), rev, cosmetics = { Atmosphere?, PlanetRing? },
		stageAt = { s1..s4 }, branchLog = { committedAt, respecs, history }, legacy?,
	},
	reactions = { [reactionId] = { n, d, m?, f? } },              -- Codex
	discoveries / codex / cosmetics = { [id] = unlockedAt },
	expeditions = { history, active, totalCompleted },
	stats = { [statId] = int },
	monetization = MonetizationData.reconcile(...),               -- passes, receipts ledger, presets, fireworks
	quests = QuestRules.reconcile(...),                           -- §11 (v2.2: + once = { q } starter quests)
	login = LoginStreak.reconcile(...),                           -- §11.1 daily login streak (v2.2, additive)
	badgesAwarded = { ["<badge id>"] = unixTime },                -- §12 badge ids Roblox confirmed (v2.3, additive)
	badgesEarned = { [badgeKey] = unixTime },                     -- §12 event badges reached (v2.3, additive)
	leaderboard = { [boardKey] = value },                         -- §13 last value confirmed written per leaderboard (v2.4, additive)
	colony = { stage, population, hp, maxHp, storedCredits, storedMaterials = { [materialId] = n } }, -- §21 the colony (v2.15); population §22 (v2.17, additive)
	-- structures (§17, v2.11) is retired: SettlementService refunds what an old save still holds once and removes it
	protection = { protectionUntil, newbieUntil },                -- §18 base protection timers, unix s (v2.12, additive)
}
```
Rules (unchanged in spirit from v1.0): `slot` and `ownerUserId` are not persisted · `Migrations` steps are pure and never
edited once shipped · reconcile fills defaults, repairs malformed values and **keeps unknown-but-valid ids** ·
`schemaVersion > CURRENT_VERSION` → read-only session, no saves (`FUTURE_SCHEMA`).

## 5. Contract change log
| Version | Date | Change |
|---|---|---|
| 1.0 | 2026-11-20 | Initial contract (Phase 0). Not yet implemented. |
| 1.2 | 2026-11-21 | Added S→C `Travel_Transition {phase: "out"\|"in", destination, duration?}`. `Fx_Play` payload is `{fxId: "warp_depart"\|"warp_arrive", position: Vector3}`. Planet ownership attributes on `PF_World.Planets.Slot_n`: `PFOwnerUserId` (0 = unclaimed), `PFOwnerName`, `PFClaimState`, `PFTheme` ("barren"), `PFStage`. Label TextLabels `PlanetLabel.Title`/`Owner` and dock sign `Dock_n.GateBeam.Sign` may be updated by PlanetService (B). `SpawnPoint` part per slot (`PFSpawnFor`). |
| 1.1 | 2026-11-20 | Added `Character_Recover`. Implemented in the prototype: `Travel_Warp`, `Character_Recover`, `Action_Result` (without RemoteGuard; see ADR-018). Added the gravity interfaces in §6. |
| 2.0 | 2026-11-24 | **Breaking.** §1–4 re-baselined to the shipped protocol (D-1 option a): §0 versions, 33 remotes with payloads, rates, producers and consumers, result codes in two tiers (core + frozen domain codes), RemoteGuard semantics, ProfileSnapshot v1, persisted schema v2. The v1.0 names (never implemented) are removed. `Contracts/*`, `Net`, `Seed` and `Trove` are specified as [NEW] for M0. D-1…D-9 decided with the drafted defaults. Accepted by the project owner 2026-11-24 (draft: `docs/INTERFACES_v2_PROPOSAL.md`). |
| 2.1 | 2026-11-27 | Additive. Planet-first spawn: `CharacterService:GetHomeTarget`, (re)spawns land on the own planet (`Slot_n.SpawnPoint` is now a `SpawnLocation`, Enabled = true, used as `Player.RespawnLocation`); hub fallback without a slot. `RiftService:GetLobbyView()` (read-only). New `HubService` (no remotes) and pure `PF_Shared/Hub/HubRules`. No remote, payload or schema change. |
| 2.2 | 2026-11-30 | Additive (retention #1/#2). `Quest_Action` gains `action = "streak"` and `period = "once"` (starter quests); its OK data gains optional `materials` / `catalysts`. Snapshot field `login` (`LoginStreak.view`) and `quests.once`; quest list entries may carry `materials` / `catalysts`. Persisted `profile.login` and `profile.quests.once` (reconcile fills defaults; no `SCHEMA_VERSION` bump, so older servers still accept the saves). Economy reason `Streak`. `CharacterService.Warped` signal; `QuestService.StreakClaimed` signal. Quest metrics `matter`, `rare`, `hub`, `stage`. No new remote, no rename, no removal. |
| 2.3 | 2026-11-30 | Additive (retention #3). Roblox badges: `PF_Shared/Config/BadgesConfig` (7 badges, ids 0 until the owner sets them), server `AchievementService` (no remotes, `BadgeAwarded` signal), persisted `profile.badgesAwarded` / `profile.badgesEarned` (reconcile, no `SCHEMA_VERSION` bump), telemetry custom event `BadgeEarned`. Behaviour change in §11.1 (owner decision): an unclaimed login-streak reward is lost at the end of its day instead of being paid the next day; `LoginStreak.ensure` now returns only `changed`. No remote or payload change. |
| 2.4 | 2026-12-01 | Additive (leaderboards). Remotes `LB_Request` (C→S, rate 3 / 0.5) and `LB_Response` (S→C). Server `LeaderboardService` + `Data/MockOrderedDataStore`; shared `Config/LeaderboardConfig`. OrderedDataStores `LB_PlanetStage`, `LB_Reactions`, `LB_Credits` (scope `global` in production, `test` on the test environment, in-memory in Studio). Persisted `profile.leaderboard` (reconcile, no `SCHEMA_VERSION` bump). Client: `LeaderboardPanel` (dock "Ranks", hotkey G, prompt at THE FORGE's Planet Registry); panels may now export an optional `init()` that UIController runs at registration. No existing remote changed. |
| 2.5 | 2026-12-01 | Additive (co-op harvest, §14). `Harvest_Event` gains types `removed`, `crew`, `sync` and session fields `visitor`, `owner`, reason `owner_left`; `Harvest_Enter` gains `HARVESTER_FULL` and may enter a visited planet's harvester (reply data `visitor`); `Harvest_Fire` CAPTURE data gains `sync`, `syncWith`. `Travel_Warp` gains `NO_OWNER`. `HarvestConfig.COOP` enabled + `COOP_SYNC_WINDOW` / `COOP_SYNC_MULTIPLIER`. `HarvestSessionCore`: `Peers`, `Crew`, `TakeRemoved`, `SetSlotContext`. No new remote, no schema change. |
| 2.6 | 2026-12-02 | Additive (Friend Planet Visits, §15). New remote `Planet_Visit` (C→S, rate 3 / 0.25) → Action_Result; `Social_Notify` kind `visit` and `visitor` fields `friend`, `count`; `Social_Action "visit"` now uses the Planet_Visit rules. `NetConfig.VISIT_BLOCKED` + `RemoteGuard.setGate` (read-only visits: listed remotes answer `VISITING`). `Travel_Warp` to another player's slot → `USE_PLANET_VISIT` (was `NO_OWNER`). `CharacterService:IsWarping`. Owner decision: `HarvestConfig.COOP.ENABLED = false` (visitors never harvest; §14 code kept behind `HarvestSessionCore` `coop` option). |
| 2.7 | 2026-12-02 | Additive (Flight System, §16). New remote `Flight_Toggle` (C→S, rate 4 / 1) → Action_Result. Server `Services/FlightController` (Main ORDER after SocialService), shared `Config/FlightConfig`, client `Controllers/FlightController` + `UI/FlightHud`. Server-authored player attributes `PF_Flying`, `PF_FlightBoostUntil`. `NetConfig.FLIGHT_BLOCKED` + `RemoteGuard.addGate` (walk-mode actions answer `FLYING`). CharacterService skips deep-space recovery and warp pads for `PF_Flying` players. GravityController and PlanetBuilder unchanged. |
| 2.8 | 2026-12-02 | Astronaut Jetpack replaces the Flight System (§16). `Flight_Toggle` kept (rate 6 / 1.5) with actions `equip` / `unequip` / `boost` / `sync` (fuel reports) instead of `fly` / `walk` / `boost`; new codes `ALREADY_EQUIPPED`, `NOT_EQUIPPED`, `NO_FUEL`, `LOW_FUEL`. Attributes `PF_Flying` / `PF_FlightBoostUntil` → `PF_Jetpack` / `PF_JetpackBoostUntil` + `PF_JetpackFuel`. Server `Services/JetpackService` (Main ORDER after SocialService), shared `Config/JetpackConfig`, client `Controllers/JetpackController` + `JetpackFX`, `UI/JetpackHud`; the v2.7 flight modules are removed. Renames are breaking under §2.8; v2.7 was never published and client + server changed together, so this is logged as v2.8 pending the owner's confirmation (TASKS JP-12). Other remotes unchanged. |
| 2.9 | 2026-12-03 | Flight restored with an astronaut EVA tune (§16), replacing the v2.8 Jetpack (owner brief). `Flight_Toggle` actions `fly` / `walk` / `boost` again (rate 6 / 1.5); new code `EMPTY` (boost meter); boost replies carry `meter`, `meterFrom`. Attributes `PF_Flying`, `PF_FlightBoostUntil` (as v2.7) + `PF_FlightBoost` (meter 0..1). No fuel. Server `Services/FlightController` (Main ORDER after SocialService), shared `Config/FlightConfig`, client `Controllers/FlightController` + `FlightFX`, `UI/FlightHud`; the Jetpack modules are removed. Neither v2.7 nor v2.8 was published; logged as v2.9 pending the owner's confirmation (TASKS FT-12). Other remotes unchanged. |
| 2.10 | 2026-12-03 | Flight (§16), camera-relative + recharge after the cooldown. Fly reply stats renamed `meterDrain` / `meterRegen` → `boostMeterDrain` / `boostMeterRegen`, plus `boostMeterMax`, `boostRegenDelay`; meter data and boost replies carry `regenAt` (no recharge before it). `boost` answers `EMPTY` below `BOOST_MIN_METER` 0.2. Client only: the body faces the camera look (yaw + pitch), the camera aim is the flight view, take-off levels a downward view. No remote, attribute or code added or removed. v2.9 was never published and client + server changed together; logged as v2.10 pending the owner's confirmation (TASKS FC-12). |
| 2.11 | 2026-12-03 | Additive (Base Structures & Economy, §17). New remote `Structure_Build` (C→S, rate 3 / 0.5, in `NetConfig.VISIT_BLOCKED`) → Action_Result. Persisted `profile.structures` (StructureRules.reconcile; no `SCHEMA_VERSION` bump). Economy reasons `StructureBuild`, `StructureIncome`, `StructureRaid`. Server `Services/StructureService` (Main ORDER after FlightController) + `World/StructureBuilder`, shared `Config/StructureConfig` + `Structures/StructureRules`. Workspace `PF_Structures/Slot_n` models tagged `Structure`. Dev commands `build`, `structures`, `demolish`, `structdamage`, `warzone`. No rename, no removal; decorative formations (FormationRegistry, PlanetVisualAdapter) untouched. |
| 2.12 | 2026-12-07 | Base protection (§18). New remote `Protection_Request` (C→S, rate 4 / 1) → Action_Result. Persisted `profile.protection = { protectionUntil, newbieUntil }` (ProtectionRules.reconcile; no `SCHEMA_VERSION` bump). Player attributes `PF_ProtectedUntil`, `PF_NewbieUntil`. Server `Services/ProtectionService` (Main ORDER after MonetizationService), shared `Config/ProtectionConfig` + `Protection/ProtectionRules`, client `UI/Panels/ProtectionPanel` (HUD chip) + icon `shield`. StructureService (additive): `:SetAttackGate(fn)`, the protection provider may return a second value `absolute` (newbie: protected even in a war zone). **Renamed (unpublished v2.11) damage code `PEACEFUL` → `PROTECTED`**; new damage codes `NEWBIE_PROTECTED`, `ATTACKER_NEWBIE`, `NOT_READY` / `NOT_ALLOWED` (attack gate). MonetizationConfig: product `Protection90s` (productId nil, `listed = false`), grant key `protectionSeconds`, `sortedProducts()` skips `listed = false`. Dev command `protection`. |
| 2.13 | 2026-12-08 | Additive (Travel Home & Hub buttons, §19). New remote `Travel_HomeHub` (C→S, rate 3 / 0.5) → Action_Result. Server `Services/TravelService` (Main ORDER after ProtectionService), shared `Config/TravelConfig` (pure `check`), client `UI/Panels/TravelButtonsPanel` (HUD widget). `Travel_Warp` and CharacterService unchanged. |
| 2.14 | 2026-12-08 | Additive (Build Menu, §20). `Structure_Build` accepts an optional `action = "build"` (other actions → `INVALID_PAYLOAD`). Shared pure `Structures/BuildMenuModel`, client `UI/Panels/BuildMenuPanel` (HUD widget, hotkey N). No new remote, no schema change. |
| 2.15 | 2026-12-09 | Settlement progression (§21) replaces the placeable structures (§17) and the Build menu (§20). New remote `Settlement_Request` (C→S, rate 3 / 0.5, in `NetConfig.VISIT_BLOCKED`) → Action_Result. Persisted `profile.colony = { stage, hp, maxHp, storedCredits, storedMaterials }` (SettlementRules.reconcile; no `SCHEMA_VERSION` bump); `profile.structures` is retired and refunded once (reason `ColonyRefund`). Economy reasons `ColonyAdvance`, `ColonyIncome`, `ColonyRaid`, `ColonyRefund`. Player attributes `PF_ColonyStage`, `PF_ColonyHp`, `PF_ColonyMaxHp`; planet slot attributes `PF_SettlementStage`, `PF_SettlementTag`, `PF_SettlementPopulation` (`PlanetVisualPublisher:PublishSettlement`). Server `Services/SettlementService` (Main ORDER where StructureService was) + `World/ColonyBuilder`, shared `Config/SettlementStageConfig` + `Settlement/SettlementRules`, `SettlementLayout`, `SettlementView`, client `UI/Panels/SettlementPanel` (hotkey N). ProtectionService now gates SettlementService (provider, attack gate, `ColonyDestroyed` → raid protection). Dev commands `colony`, `colonyadvance`, `colonystage`, `colonydamage` (`warzone` kept). **Removed (never published):** remote `Structure_Build`, reasons `StructureBuild` / `StructureIncome` / `StructureRaid`, dev commands `build` / `structures` / `demolish` / `structdamage`, damage code `OWN_STRUCTURE` (now `OWN_COLONY`), StructureService / StructureConfig / StructureRules / StructureBuilder / BuildMenuModel / BuildMenuPanel. Client and server changed together; logged as v2.15 pending the owner's confirmation (TASKS SE-11). |
| 2.16 | 2026-12-12 | Additive, developer tooling only. Chat commands (`/colonystage`, `/colony`, `/colonyadvance`, `/colonydamage`, `/warzone`, `/protection`, `/dna`, `/help`): `DevCommandService` creates `TextChatService.PF_DevChatCommands` (TextChatCommands) only when developer commands are enabled; client `Controllers/DevChatController` turns each into the unchanged `Dev_Command` request; shared pure `Dev/DevChatCommands`. No remote, payload or schema change. |
| 2.17 | 2026-12-12 | God-Creator view phase 1 (§22). **Changed:** `WorldLayout.PLANET_RADIUS` 160 → 50 (formation art scaled by R/160, `SettlementStageConfig.COLONY_POLAR_DEG` 30 → 42); `Travel_HomeHub` "home" and (re)spawns go to the owner's Creator Station (`destination = "creator"`; `Travel_Warp` "home" still the planet surface); colony stage follows `profile.colony.population` and `Settlement_Request` / `:Advance` answer `AUTOMATIC` (no cost). **Added:** `profile.colony.population` (reconcile: saved value, else the stage band's low end; no `SCHEMA_VERSION` bump); player attributes `PF_ColonyPopulation`, `PF_ColonyCapacity`, `PF_ColonyGrowth`; slot attribute `PF_LavaTier`; `Workspace.PF_CreatorStation.Slot_n`, `Workspace.PF_Lava.Slot_n`; gravity field `creator_<slot>` (uniform); CharacterService target "creator"; shared `Config/PopulationConfig`, `Config/LavaConfig`; server `World/CreatorStationBuilder`, `World/LavaBuilder`, `Services/LavaService` (Main ORDER after SettlementService); SettlementService `:SetPopulation`, `:SetHold`; `PlanetVisualPublisher:PublishSettlement(slot, stageId?, population?)`; camera "god" mode; dev commands `population`, `colonygrow`, `lava` (+ chat). No new remote. Pending the owner's confirmation (TASKS GC-14). |

- **v1.11 (2026-11-23)** §7 planet scale: no attribute changes. New shared pure module `PF_Shared.Planet.FormationDensity` (only copy of the DNA → element-count formula, tier scales, site counts, variants); `PlanetVisualProfile.build` adds `spec.dna = {Life, Water, Temperature, CosmicEnergy}`; formation models carry `PFElements` (client-side, informational). `WorldLayout.PLANET_RADIUS = 160` (ADR-014 revised); `PFRadius` slot attribute is authoritative for renderers.
- **v1.10 (2026-11-22)** DataConfig: `PRODUCTION_UNIVERSE_IDS = {}` + `PRODUCTION_UNIVERSE_ID_PENDING` (production prepared, not active); `TEST_UNIVERSE_IDS` now also gates developer commands on live servers (`DevCommandService.decideEnabled`). Tool: `ServerStorage.PF_PersistenceProbe.run({mode = "mock" | "test"})`.
- **v1.9 (2026-11-22)** §11 Daily/weekly quests (`Quest_Action`, `profile.quests`, `Profile_Snapshot.quests`, QuestService signals). §9: `WorldEventService.RewardGranted(player, instanceId, key)`. §10: custom event `QuestClaimed`.
- **v1.8 (2026-11-21)** §10 Analytics (TelemetryService, server-only AnalyticsService events). `MonetizationService.StoreFunnel` signal (analytics hook only).
- **v1.7 (2026-11-21)** §9 Cosmic world events + lightweight social (Event_Action/Event_Notify/Event_Dev, Social_Action/Social_Notify, `PF_WorldEvents`/`PF_Social` replication, EventFx registry for Developer A).
- **v1.6 (2026-11-21)** §8 Cosmic Rifts (expedition backend, remotes, CharacterService/GravityFields hooks).
- **v1.5 (2026-11-21)** §7.9 interface (PF_UI) — consumers of ProfileClient/EvolutionClient; requests to B for Settings_Update, expeditions, reduced motion.
- **v1.4 (2026-11-21)** §7.5 asset library (`ReplicatedStorage.PF_Assets`), §7.6 audio, §7.7 future-branch art stubs, §7.8 lighting key. No change to the attribute contract.
- **v1.3 (2026-11-21)** Planet visual contract (§7) accepted in code: A = attribute producer, B = `Planet_Transformation` events; `PFFormations` = `"Id:count"`.

## 6. Gravity and character interfaces (v1.1, owner A)
```lua
-- Shared, pure: ReplicatedStorage.PF_Shared.Gravity.GravityFields
GravityFields.buildDefault(): {Field}                     -- station + WorldLayout.ACTIVE_SLOTS
GravityFields.sample(fields, position): Sample            -- {id, kind: "planet"|"uniform"|"space", up, strength, altitude, center?, radius?, slot?}
GravityFields.planetField(slot, center, radius): Field    -- B may use this to reason about "on which planet is this player"
-- Server: PF_Server.Services.CharacterService
CharacterService:WarpTo(player, "station" | "creator" | slot): ResultCode   -- "creator" = own Creator Station (v2.17, §22)
CharacterService:PlaceCharacter(player, target): boolean  -- single CFrame move + velocity reset
CharacterService:GetSpawnTarget(player): ("station" | "creator" | number)?   -- the world the player is in (last warp, else home); recovery target
CharacterService:GetHomeTarget(player): "station" | "creator" | number   -- v2.17: (re)spawns land on the own Creator Station ("creator"); "station" only without a slot
-- v2.1 planet-first spawn: join, death and Character_Recover "respawn" load the character at home (own planet;
-- Slot_n.SpawnPoint is a SpawnLocation, Enabled = true, set as Player.RespawnLocation before every load, then placed at
-- WorldLayout.getPlanetSpawn(slot)). Character_Recover "recover" and automatic recovery use GetSpawnTarget.
-- SpawnOverride (rifts) still wins over both.
-- Character attributes written by the owning client at 10 Hz (debug/telemetry, NOT authoritative):
--   PFState, PFField, PFGrounded, PFAltitude, PFUpDot, PFSpeed
-- Studio-only test hooks on the character (ignored outside Studio):
--   PFTestMove (Vector3, camera-relative), PFTestMoveWorld (Vector3), PFTestGreatCircleAxis (Vector3), PFTestJump (bool)
```
B rule: never trust `PF*` character attributes for gameplay. Use the server-side root position with `GravityFields.sample`.


## 7. Planet visual contract (v1.3 — ACCEPTED in code by both sides, 2026-11-21; Q2/Q3 confirmations still welcome)
Purpose: every client renders the evolution of all 8 planets from ONE public, replicated state per planet.

### 7.1 Transport
Attributes on `Workspace.PF_World.Planets.Slot_n`. This is a Persistent model, so it replicates to all clients, including late joiners, and no new remote is needed.
| Attribute | Type | Source (B's model as of 2026-11-21) |
|---|---|---|
| `PFOwnerUserId` | number (0 = unclaimed) | PlanetSlotService owner |
| `PFOwnerName` | string | owner DisplayName |
| `PFClaimState` | "unclaimed" \| "claimed" | derived |
| `PFBranch` | string | `profile.planet.branch`: None \| Living \| Frozen \| Volcanic \| Crystal (\| future Astral/Void/Desert/Mechanical) |
| `PFStage` | int 0..`PlanetConfig.MAX_EVOLUTION_STAGE` (now 4) | `profile.planet.stage` |
| `PFDna_<Param>` | number | one per `PlanetConfig.DNA_PARAMS` (now Temperature, Water, Life, CosmicEnergy; 0..100) |
| `PFFormations` | string `"Id:count,Id:count"` | `GetPlanetState().formations` = `{[id]=count}` (verified 2026-11-21), ids from `Evolution.FormationRegistry`. A bare `Id` still parses as count 1 |
| `PFLastEffect` | string (optional) | effect id of the reaction/stage that caused the last change ("ocean", "volcanic", ...), used to pick the transformation FX |
| `PFTheme` | string | `PlanetConfig.BRANCHES[branch].theme` (informational) |
| `PFVisualRevision` | int, +1 per publish | consumers re-render when it changes |

Code: `PF_Shared.Planet.PlanetVisualContract` (pure: `defaultState`, `normalize`, `toAttributes`, `fromInstance`).

### 7.2 Producer (RESOLVED: Q1)
- **Single attribute producer: A's `PF_Server.Services.PlanetVisualPublisher`.** It reads only B's public `PlanetDataService` API
  (`PlanetReady`, `PlanetChanged`, `GetPlanetState`, `PlanetSlotService.SlotReleased`) and writes 7.1. B's `PlanetVisualAdapter` header confirms
  this and writes **no** planet attributes.
- **Once-only events: B's `PlanetVisualAdapter`** fires `PF_Remotes.Planet_Transformation` `{slot, ownerUserId, revision, transformation={id, kind,
  reactionId?, effect, formations, stageFrom, stageTo, newStages, branch, branchFrom?}}`. Its consumer is B's `PF_Client.Evolution.TransformationFX`
  (overlay plus the owner banner `PF_TransformationBanner`).
- Division of the stage-up moment: B draws the owner's text banner. A draws the planet geometry cinematic (pulse, recolour, growth) and the
  **Skip** control. On the owner's own planet A's overlay is compact (Skip only, top-right). Visitors see A's full banner.

### 7.3 Consumer (A, client)
`PF_Client.Planet.PlanetVisualController` → `PF_Shared.Planet.PlanetVisualProfile` (pure state→spec) → `PF_Client.Planet.PlanetDecorator`.
- Uses `FormationRegistry` fields as the placement authority: `zones` (polar bands), `footprint`, `maxCount`, `landmark` (kept in far LOD),
  `dormantOutsideBranch`, `archetype`. Each instance's position is deterministic from seed(ownerUserId) + formationId + index, independent of the slot.
  Also respects `EvolutionConfig.VISUAL` (POLAR_EXCLUSION_DEG, PATCHES_BY_STAGE, ATMOSPHERE_FROM_STAGE, RING_FROM_STAGE).
- Development mock: `ServerStorage.PF_DevTools.PlanetVisualMock` (Studio-only, unclaimed slots only, writes 7.1). Never required by production code.

### 7.4 Questions for Developer B (status 2026-11-21)
- **Q1 resolved:** A publishes attributes, B fires transformation events (7.2).
- **Q2 implemented, renderer-side:** `"Id:count"` is live. The renderer drops a formation when `dormantOutsideBranch` is true and its branch ≠ the planet's branch.
  It caps instances at `maxCount`. Please confirm, or tell us if B would rather filter.
- **Q3 open (low priority):** A still triggers its cinematic from the PFStage increase (works for late joiners and the mock). A could listen to
  `Planet_Transformation.effect` instead, to theme the cinematic per effect. `PFLastEffect` is optional and currently unused.
- **Q4 resolved:** `GetPlanetState().formations` returns `{[id]=count}`.
- **Q5 resolved:** ReactionRegistry compiles.

### 7.5 Asset library (v1.4, owner A) — `ReplicatedStorage.PF_Assets`
Replicated, so every client can clone the templates. Only the renderer (`PlanetDecorator`) and `Sfx` read it. **B never needs to require it.**
| Template (`PF_Assets.Models`) | Source asset (as inserted by the user) | Used for |
|---|---|---|
| `TreeDefault` | `LowPolyTree` (Trunk + Leaves) | default broadleaf tree (2 of 3 picks) |
| `TreeVariant` | `Low Poly Tree` (Trunk + Leaves1 + Leaves2) | variant tree (1 of 3), World Tree / Ancient Tree landmark (scaled) |
| `TreePine` | `Model` (2 MeshParts, identified as a conifer) | trees on Frozen planets and in polar bands of capped planets (frosted needles) |
| `Volcano` | `Valcano` (textured MeshPart) | `volcano` builder (VolcanicMountain, EternalCore, Mega Volcano landmark) + neon caldera + lava rivers |
| `CrystalBase` | `Crystal` (Union + Poison/PoisonSparkles emitters) | Crystal theme crystals, tinted to the accent colour, soft neon; emitters kept inside the budget |
| `CrystalIce` | `Ice Crystal` | ice spikes / ice clusters, every 3rd crystal on Crystal worlds, Astral/Mechanical stubs |
| `CrystalRed` | `Red Crystal` | crystals on Volcanic worlds |
| `CrystalGreen` | `Green Crystal` | crystals on Primordial/Living worlds |
Rules for templates (checked when they were imported):
- A Model with a PrimaryPart and **pivot = bottom centre**, upright (+Y). Attributes `PFHeight`, `PFWidth` and `PFSourceName`.
- All parts are Anchored, with CanCollide, CanQuery and CanTouch false (movement and gravity probes are unaffected).
- **No scripts.** The importer verified that none of the inserted assets contained any.
- `placeAsset` scales with `ScaleTo(tpl:GetScale() * h / PFHeight)`, seats the clone with `PivotTo(surface frame)`, registers parts for the emergence FX,
  and keeps ParticleEmitters only within the per-planet budget (rate capped at 10).
- To swap art: replace a template under the same name and re-run the pivot/flag prep. No code change is needed.
- The original Workspace objects were **moved and renamed, not deleted**. The primitive placeholder trees, volcano cones and box crystals were removed from the decorator code.

### 7.6 Audio (v1.4, owner A) — `ReplicatedStorage.PF_Assets.Sounds` + `PF_Client.Audio.Sfx`
| Sound | When | How |
|---|---|---|
| `Transformation` | start of A's stage-up cinematic | 2D for the owner, positional at the planet core for visitors (roll-off 40–900 studs) |
| `Power_Up` | the stage "lands": end of the cinematic, or immediately on Skip | same as above |
| `Whoosh` | warp departure (full) and arrival (0.3 vol, 0.8 pitch) in `TravelFX` | 2D |
- Every sound goes through the `SoundService.PF_SFX` SoundGroup, which will become the hook for a future volume setting. A missing template is silent and never errors.
- B's `TransformationFX` plays no sounds, so nothing doubles. If B adds audio for reaction events (no stage change), use `Sfx.play` with another template.

### 7.7 Future branches — art stubs (v1.4)
`PlanetVisualProfile.ART_STUBS` covers astral, void, desert and mechanical. Each has a placeholder palette plus an existing builder set (`base`):
astral/void/mechanical → crystal builders, desert → primordial builders. The spec carries `themeLabel` (shown in the banner) and `artStub = true`.
Replacing a stub with real art means adding a real theme. **The attribute contract does not change.** The branches stay disabled in B's PlanetConfig.

### 7.8 Lighting key (v1.4, owner A)
Native stars need night, so `ClockTime` stays 20.5 and the sky is unchanged. The key light is the **moon**: `Lighting.Brightness` went from 3 to 10.
Screenshots: Living and Frozen surfaces and the tree meshes became readable on the lit hemisphere, and the station looks the same.
The moon direction is fixed, so each planet has a lit and a shadowed hemisphere.

### 7.9 Player interface (v1.5, owner A) — `PF_Client.UI`
One persistent ScreenGui `PF_UI` (ResetOnSpawn = false, ScreenInsets = CoreUISafeInsets, DisplayOrder 25). It is built once and reused.
**Data/actions consumed (Developer B's client contracts, read-only):**
| Screen | Reads | Sends |
|---|---|---|
| HUD | `ProfileClient.get()` (currencies, energyCap, level/xp), `EvolutionClient.stage()/materials()/reactions()` | — |
| DNA Lab | `EvolutionClient.dna()/materials()/reactions()/branches()/stage()/isOnOwnPlanet()` | `EvolutionClient.react(id)`, `EvolutionClient.commit(id)` (after a confirm dialog), `Travel_Warp {destination = slot}` |
| Inventory | snapshot materials/catalysts, `ItemCatalog`, `EconomyFormulas.sellValue` | `ProfileClient.sellMaterial(id, n)` |
| Harvester | snapshot energy/upgrades/stats, `EconomyConfig`, `EconomyFormulas` | `ProfileClient.purchaseUpgrade(id)`, `Travel_Warp` |
| Codex | `EvolutionClient.codex()`, `FormationRegistry`, `EvolutionConfig.STAGES`, snapshot stats/expeditions | — |
| Evolution screen | `EvolutionClient.Transformation` (own slot; stage-up / branch → full screen, formations → card) | — |
| Onboarding | snapshot stats.harvests / reactions / planet.formations / stage, `isOnOwnPlanet()` | `Travel_Warp` |
- **B's PlanetLabUI** is no longer started; the new DNA Lab replaces it, as its header allows. Main falls back to PlanetLabUI if the interface fails to boot. The B module file is untouched.
- **Harvest mode:** while `PF_HarvestHUD.Enabled` is true (Cosmic Core Hunt operating), the HUD hides and the hotkeys are off.
- **Prompts:** every ProximityPrompt is set to `Style = Custom` on the client and rendered by WorldUI. Behaviour, keys and hold duration are unchanged.
- **Hotkeys:** L DNA Lab · H Harvester · I Inventory · K Codex · O Settings · X Expedition (once available).
  Gamepad: DPad Up / Left / Right = DNA / Codex / Inventory, B = back.
**Requests to Developer B (blocking honest features, not UI work):**
- **Settings persistence:** add a `Settings_Update` remote plus `profile.settings`. Until then Settings are session-only, and the panel says so.
  The keys come from Prefs: EffectsVolume, ReducedMotion, UiScale, CameraSensitivity, InvertY.
- **Expeditions:** ExpeditionService plus the `Expedition_Start` / `Expedition_Claim` remotes and `snapshot.expeditions.active = {id, name, objective, startedAt, endsAt, team = {{name, contribution}}, rewards = {text}}`.
  The Expedition panel is built but dormant. Its dock button appears automatically when the remotes exist.
- **Reduced motion:** TransformationFX reads only `GuiService.ReducedMotionEnabled` / PFEffects. Please also honour the player attribute `PFReducedMotion` (set by Settings).
- **`Travel_Warp {destination = "home"}`** maps to the first active slot, not the player's slot (CharacterService prototype). The UI sends the slot number instead.

### 7.10 Planet scale and DNA-driven density (v1.11, 2026-11-23, owner A)
- `PFFormations` keeps meaning **purchases** (`"FirstForest:1"`). How many elements a purchase shows (trees in a forest, seas, cracks...) is
  derived on every client from the published `PFDna_*` by `PF_Shared.Planet.FormationDensity` — the only copy of the formula; servers and B
  never compute it. Same attributes → same visuals on every client.
- `FormationDensity` API (pure): `SPEC[id]` ({mode "cluster"|"spread", dna, from, lo, hi, perCluster?, maxSites}), `isDensity(def)`,
  `scaleFor(def)`, `footprintStuds(def)`, `siteCount(def)`, `growth(spec, dnaValue)`, `elements(def, owned, dna) -> (n, g)`,
  `layout(def, owned, dna) -> {{elements, level}}` per site, `variants(kind, level)`, `maxElements(def)`; constants `TIER_SCALE`,
  `GENERIC_PROP_SCALE`, `REFERENCE_RADIUS = 96` (zone sizes authored there are kept in studs).
- Formations not in `SPEC` (uniques / landmarks) still use `maxCount` as the hard cap.
- B impact: none (no new remotes, no attribute changes). If B ever wants to show element counts in UI, require the same module.

## 8. Cosmic Rifts — expedition system (v1.6, owner: Mission Systems; uses B's economy APIs read-only/through public methods)
**Files:** `PF_Shared/Rift/RiftConfig` (all tuning), `PF_Shared/Rift/RiftLayout` (pure seeded generator),
`PF_Server/Rift/RiftRules` (pure objective + reward rules), `PF_Server/Rift/RiftBuilder` (prototype art),
`PF_Server/Services/RiftService` (runtime; Main ORDER after HarvestService), client `PF_Client/UI/RiftHud` + `Panels/ExpeditionPanel`.

**Flow:** station portal (ProximityPrompt on `Station…RiftPortal.RiftSurface`, or `Expedition_Start`) → forming lobby (8 s; others within
34 studs of the portal may join; max 8) → arena in a free slot (max 8 concurrent, 1400 studs apart) → fragments → nodes 1→2→3 (in order) → core →
escape portal → rewards at escape.

**Remotes** (RemoteGuard, Action_Result, NetConfig default rate limit):
| Name | Payload | Codes |
|---|---|---|
| `Expedition_Start` | `{requestId}` | OK, ALREADY_IN_LOBBY, ALREADY_ACTIVE, OUT_OF_RANGE, BUSY, LOBBY_FULL, NOT_READY |
| `Expedition_Action` | `{requestId, action = "launch" \| "leave" \| "restart" \| "home"}` | OK, NOT_IN_LOBBY, NOT_IN_RUN, NO_RECENT_RUN, IN_RUN, NO_PLANET |
| `Expedition_Claim` | `{requestId, runId?}` | OK + `{summary, alreadyGranted = true}` (never grants), NOT_FOUND |
| `Expedition_State` (S→C) | forming: `{phase, endsAt, members, max}`; run: `RiftRules.publicState` (phase, timeLeft, nodes, pool/cost, secondaries, team…) | |
| `Expedition_Event` (S→C) | `{kind, …}`: fragment, node_done, final_open, core_sealed, fall, need_fragments, secondary_done/failed, knockback, escaped, summary, detached, error, left, ended | |
Portal attributes (public): `PFRiftLobbyCount`, `PFRiftLobbyEndsAt` (server time), `PFRiftActiveRuns`.
Read-only view for hub displays (v2.1): `RiftService:GetLobbyView() -> {names: {string}, secondsLeft, max, activeRuns}` (HubService's RIFT CREW board).

**Rewards** (server-only, `RiftRules.rewardsFor`, seeded per run+player, granted once per run+player at escape through
`EconomyService:Transact(…, "Expedition")` (fallback per-line `Grant`), `GrantXp`, `InventoryService:RecordExpedition` for completed runs).
Credits, Harvest Energy (clipped to the player's cap), XP, catalyst (chance), rift component = `CosmicCatalyst` (Hidden Prism or rare roll), matter cache.
Co-op bonus +8 %/extra explorer (max +24 %). Failure: 20 credits per stabilized node. Participation: ≥ 45 s active in the arena + escaped.

**Security:** objectives observed server-side only (10 Hz root sampling, server Touched for pickups, zone checks); node order enforced by the rules;
speed check (80 studs/s horizontal/up + tolerance) snaps back, 6 violations → removed; leaving the arena without a server move (e.g. a warp request) = leaving
the run; non-members inside an arena are sent to the station; claims are idempotent.

**Hooks in Developer A modules:** `CharacterService:PlaceAt`, `:WarpToCFrame(player, cf, label, onArrive)` (streams first), `CharacterService.SpawnOverride`
(respawn/recovery → rift checkpoint); `GravityFields.riftFields()` included in `buildDefault()`; TravelFX labels `rift` / `rift_exit`.

**Requests to Developer B:** (1) optional rift discovery ids in `ItemCatalog.DISCOVERIES` (components currently use `CosmicCatalyst`);
(2) `RecordExpedition` increments `totalCompleted` for any outcome — rifts only record completed runs; (3) consider a `NetConfig.RATE_LIMITS` entry
for `Expedition_*` (default 5 / 2 per s is used).

## 9. Cosmic world events + lightweight social (v1.7, owner: Live Gameplay; effects: Developer A)
**Files.**
- Shared: `PF_Shared/Events/EventConfig` (all tuning: scheduler, events, SHOWER/STORM/CONVERGENCE/SOCIAL, FX budgets and palette), `ShowerMath` (meteor paths, shared by client and server).
- Server rules (pure, Events.spec 16 cases): `EventScheduler`, `ShowerRules`, `StormRules`, `ConvergenceRules`, `SocialRules`.
- Server runtime: `Services/WorldEventService`, `Events/ConvergenceRig`, `Services/SocialService`.
- Client: `PF_Client/Events/EventClient` (state mirror), `EventFx` (effects registry), `Fx/<EventId>Fx` (default effects), `EventInteract` (capture input, reticle, markers), `UI/EventHud`, `Panels/EventsPanel` (J), `Panels/SocialPanel` (P, dock "Planets"), `Social/PlanetInfo`, `Social/Showcase`.

**Events** (EventConfig; durations in s, cooldown per event, global gap 210–420 s between events, max 2 concurrent, compatibility matrix):
| Id | Duration / cooldown | What players do | Reward path |
|---|---|---|---|
| `MeteorShower` | 150 / 540 | capture glowing meteors in occupied orbital zones (first valid capture wins, per-player cap) | matter at capture, `EconomyService` once per meteor |
| `SolarStorm` | 180 / 660 | complete energy reactions during the storm | 50 % of the reaction's matter refunded (floored, capped per player; catalysts never refunded) |
| `CosmicConvergence` | 240 / 780 | stabilize conduits (hold E) and carry flux cells into the reactor at THE FORGE | proportional, capped shares at the end; a leaver's settlement never exceeds a finisher's |
Phases: `incoming` (announced, 20 s) → `active` → `ending` (6 s wrap-up) → cleanup. No forced teleports, nothing touches player planets.

**Remotes** (RemoteGuard → `Action_Result`):
| Name | Payload | Notes |
|---|---|---|
| `Event_Action` | `{requestId, action = "capture" \| "sync", ...}` | rate 6 burst / 3 per s; captures validated against ShowerMath server-side |
| `Event_Notify` (S→C) | `{kind, ...}` feedback (captures, surges, tasks, catalyst info, summaries) | toasts + summary card |
| `Event_Dev` | `{requestId, action = "start" \| "stop" \| "testMode", eventId?, skipIncoming?, value?}` | **bound only in Studio** (F3 developer strip) |
| `Social_Action` | `{requestId, action = "react" \| "showcase" \| "visit" \| "mine", slot?, kind?}` | rate 4 burst / 1 per s; reactions Stellar / Wow / Inspiring |
| `Social_Notify` (S→C) | visitor / reaction notifications (throttled) | |

**Replication.** `ReplicatedStorage.PF_WorldEvents/<EventId>` (Configuration) attributes: `EventId, InstanceId, Name, Phase, PhaseEndsAt, ActiveAt, EndsAt, Outcome, TestMode, Version` + event-specific counters (late joiners get the state for free). Convergence rig: `Workspace.PF_Events.PF_Convergence` (conduit `PFState`, folder `PFStage`). Player attribute `PFConvCarrying` while carrying a flux cell. Social: `ReplicatedStorage.PF_Social/Slot_<n>` attributes (session-only counts; nothing persisted).

**Server signal (v1.9):** `WorldEventService.RewardGranted(player, instanceId, rewardKey)` fires after every event reward grant (used by quests: the rewarding instance counts, not every event that happens to be running).

**Studio test hooks** (ServerStorage, Studio only, not archivable): `PF_EventHook:Invoke("start", id, {force, skipIncoming})`, `("stop", id, outcome?)`, `("state", id)`, `("pickup", player, cellIndex)`; `PF_SocialHook`.

### 9.1 Developer A — replacing the event visuals (VFX integration guide)
1. **Never touch gameplay.** Capture input, the reticle and markers live in `EventInteract`; rewards, phases and timing are server-side. Effects are local and optional — the game must play identically with every handler removed.
2. **Register a handler** from any client module after `EventHud.init` (e.g. your own `EventArt` module required by `UIController`):
   ```lua
   local EventFx = require(PF_Client.Events.EventFx)
   EventFx.register("SolarStorm", {
       start = function(ctx) ... end,            -- event became visible (incoming or active)
       phase = function(ctx, phase) ... end,     -- "incoming" | "active" | "ending"
       update = function(ctx, dt) ... end,       -- per frame while running (keep it cheap)
       notify = function(ctx, msg) ... end,      -- Event_Notify payloads for this event
       meteorAdded = function(ctx, meteor) ... end,              -- MeteorShower only
       meteorRemoved = function(ctx, id, capturedByUserId, pos) ... end,
       stop = function(ctx) ... end,             -- optional: everything tracked is cleaned anyway
   })
   ```
   `register` stops the current handler and starts yours immediately if the event is running.
3. **Use the ctx helpers so cleanup is guaranteed:** `ctx.track(instance)`, `ctx.connect(signal, fn)`, `ctx.tween(obj, t, props, style?, dir?)`, `ctx.setLighting({Prop = value})` (restored to `ctx.original(prop)` at the end), `ctx.onCleanup(fn)`, `ctx.folder` (local Workspace folder), `ctx.data` (scratch). Everything tracked is destroyed, every connection/tween cancelled and Lighting restored when the event ends, the handler is replaced, or the handler errors.
4. **Respect the budgets and settings:** `ctx.quality` ("full" | "reduced" | "minimal"), `ctx.budget` (EventConfig.FX: max particles, render distance), `ctx.palette`, `ctx.reducedMotion()` (skip flashes/shake), `ctx.inRift()` (suspend inside a Cosmic Rift).
5. **Asset hooks without code:** a Model at `ReplicatedStorage.PF_Assets.Events.Meteor` (PrimaryPart required; `PivotTo` is used) replaces the default meteor. Meteor positions must come from `ShowerMath` (the same path the server validates), so do not animate meteors along your own paths.
6. **Convergence:** read the rig's attributes (`PFState` per conduit, `PFStage` on the folder) for authoritative state; add polish only.
7. **Verify:** Studio Play → F3 (Event_Dev strip) → start each event (Shift = skip the incoming phase) → end it; check the output for errors, that `Workspace.PF_ClientEvents` is empty and Lighting is restored afterwards, and repeat once with Settings → Effects = Minimal and Reduced motion on.

## 10. Analytics (v1.8, owner: Release / Live Ops)
**File:** `PF_Server/Services/TelemetryService` (Main ORDER after MonetizationService). Server-only, through Roblox `AnalyticsService`; every call is `pcall`-wrapped and logged only **after** the server committed the state change. Built-in dashboards already cover DAU, retention, session length, revenue and sales — not re-logged.

| Metric | Event | Fields |
|---|---|---|
| Tutorial completion | Onboarding funnel (`LogOnboardingFunnelStepEvent`): 1 Joined · 2 ReachedOwnPlanet · 3 FirstMeteorCapture · 4 FirstReaction · 5 TutorialComplete (second discovery or first stage-up) | — (earlier steps back-filled in order; returning players pre-marked from saved progress) |
| First meteor capture / evolution / expedition, second session | Custom `Milestone` | CF01 = FirstMeteorCapture \| FirstEvolution \| FirstExpedition \| SecondSession |
| Discovery counts | Custom `ReactionDiscovered` (value 1) | CF01 = reaction id, CF02 = "Total - N" |
| Monetization funnel | Funnel `Store` (`LogFunnelStepEvent`, session id = random GUID per store visit): 1 StoreOpened · 2 PurchasePrompted · 3 PurchaseCompleted | CF01 = "Item - <key>" |
| Economy health | `LogEconomyEvent`, currency "Credits", Source/Sink, ending balance after the change | CF01 = "Reason - <reason>"; Dev grants excluded |
| Quest completion | Custom `QuestClaimed` (value 1) | CF01 = "Daily - <questId>" \| "Weekly - <questId>", CF02 = "Manual" \| "Auto" (paid at period rollover); quest credits are economy Source type `TimedReward` |

**Hooks used:** `HarvestService.CaptureCompleted`, `EvolutionService.ReactionCompleted` / `StageChanged`, `ProfileService.ProfileLoaded` / `ProfileChanged`, `EconomyService.TransactionCompleted` / `LevelUp`, `MonetizationService.StoreFunnel (player, "opened" | "prompted" | "completed", kind?, key?)`, `PlanetDataService:IsOnOwnPlanet` (1 Hz).
**Privacy:** no names, chat, free text or device data; only fixed ids, small counts and enum-like labels; the player is attached by AnalyticsService itself. Limits used: 2 custom event names (of 100), 1 custom funnel + onboarding, 1 currency (of 10).
**Studio:** AnalyticsService records nothing from Studio; calls are mirrored into a bounded (300) Studio-only log: `ServerStorage.PF_TelemetryHook:Invoke("log" | "clear" | "stats")`.

## 11. Daily, weekly and starter quests (v1.9; v2.2 2026-11-30, owner: Live Gameplay)
**Files:** `PF_Shared/Quests/QuestConfig` (pool + tuning), `PF_Shared/Quests/QuestRules` (pure rules, Quests.spec),
`PF_Server/Services/QuestService` (Main ORDER after MonetizationService), client `UI/Panels/QuestPanel` (dock "Quests", hotkey **Y**),
`UI/QuestNotifier` (toasts), Hud dock badge = claimable quests + 1 for an unclaimed login-streak reward (§11.1).

**Rules.** 6 daily quests (reset 00:00 UTC) and 6 weekly quests (reset Monday 00:00 UTC), picked deterministically per player and period
(`QuestRules.pick(userId, kind, periodIndex, level)`: seed = user id + period index), one quest per metric, rift quests from level 3
(pools: 9 daily / 10 weekly, so a level-1 player still gets 6). Every daily quest is solo-completable in one session
(no events, no other players). A quest finished but not claimed when its period ends is **granted automatically** at rollover (nothing is lost).
Periods only roll **forward** (a lagging server clock never re-issues yesterday's quests). Rewards: credits + optional materials / catalysts in
one EconomyService transaction (reason `Quest`, overflow clamp) + XP (`GrantXp`, reason `Quest`); a failed grant undoes the claim.
**Starter quests** (period `"once"`, v2.2): First capture, First reaction, First stage-up, First rift — every player has all four, they never
roll over, and on first sight they are seeded from what the profile already did (`stats.harvests`, discovered reactions, `planet.stage`,
`expeditions.totalCompleted`), so existing players can claim the ones they already earned. The claimed starter section hides in the UI.
The older display-only quest streak (`quests.streak`) is still computed and persisted but no longer shown (the login streak §11.1 replaces it in the UI).

| Metric | Source (server only) |
|---|---|
| capture / perfect | `HarvestService.CaptureCompleted` (info.quality == "perfect") |
| matter (v2.2) | `HarvestService.CaptureCompleted` info.amount (matter units collected) |
| rare (v2.2) | `HarvestService.CaptureCompleted` with `HarvestConfig.RARITIES[info.rarity].order` ≥ uncommon |
| reaction | `EvolutionService.ReactionCompleted` |
| stage (v2.2) | `EvolutionService.StageChanged(player, before, after)`, adds `after − before` when it increased |
| hub (v2.2) | `CharacterService.Warped(player, "station")` (a real trip to THE FORGE; warps home do not count) |
| sell | `EconomyService.TransactionCompleted` reason `Sell` (matter units) |
| earn | any positive Credits change except reasons `Quest` / `Streak` / `Dev` |
| rift | `expeditions.totalCompleted` increase (completed runs only) |
| event | `WorldEventService.RewardGranted` — each event instance counts once |

**Persisted** (`profile.quests`, additive, repaired by `ProfileSchema.reconcile` → `QuestRules.reconcile`; no schema bump):
`{ v, day = { p, q = { {id, n, c} } }, week = {…}, once = { q = {…} }, ev = {instanceId…≤8}, streak = { d, n }, claimed }`. Unknown quest ids are kept but never shown/paid.

**Snapshot** (`Profile_Snapshot.quests` = `QuestRules.view`): `{ claimable, streak, claimed, day = { endsAt, list = { {index, id, title, detail, target, progress, complete, claimed, credits, xp, materials?, catalysts?} } }, week = {…}, once = { endsAt = 0, list = {…} } }`.

**Remote:** `Quest_Action {requestId, action = "claim", period = "day" | "week" | "once", index}` → `Action_Result` OK `{id, credits, xp, materials?, catalysts?}` |
NOT_COMPLETE | ALREADY_CLAIMED | UNKNOWN_QUEST | INVALID_PAYLOAD | NOT_READY. `Quest_Action {requestId, action = "streak"}` → §11.1.
RemoteGuard default rate limit (5 burst / 2 per s).

**Signals:** `QuestService.QuestCompleted(player, kind, questId)`, `QuestService.QuestClaimed(player, kind, questId, auto)` (TelemetryService logs
`QuestClaimed`, CustomField01 `Daily - id` | `Weekly - id` | `Starter - id`), `QuestService.StreakClaimed(player, trackDay, streak, auto)` (v2.2).
**Studio hook:** `ServerStorage.PF_QuestHook:Invoke("state" | "raw" | "reset" | "streak", userId)`, `("progress", userId, {metric, amount})`,
`("setStreak", userId, {d, n, c, best, total})`, `("offset", nil, seconds)` (test clock; also moves the login streak).

### 11.1 Daily login streak (v2.2, 2026-11-30, owner: Live Gameplay)
**Files:** pure rules `PF_Shared/Quests/LoginStreak` (Streak.spec), server `QuestService` (no new service, no new remote), client `QuestPanel`
(streak card at the top), `QuestNotifier` (one "Daily reward ready" toast per streak day), Hud dock badge.

**Rules.** A login day is a UTC day (same clock as the daily quests). The first time the server sees the player on a new day (join, or the
30 s rollover check while online) the streak advances: the day after the previous one → `n + 1`, any gap → `n = 1`; never backwards.
The reward of the current streak day is claimed once per day (`Quest_Action "streak"`); a reward left unclaimed is **lost** when the
UTC day ends (owner decision 2026-11-30, v2.3; v2.2 paid it automatically). The UI shows "expires in …" and the toast says
"before 00:00 UTC". Missing a claim does not break the streak; missing a login does. The reward track has 14 days and then starts again at day 1 while `n` keeps counting (`trackDay = ((n−1) % 14) + 1`).

| Track day | Reward (credits + items, reason `Streak`) |
|---|---|
| 1 / 2 / 4 / 5 / 6 | 100 / 120 / 140 / 150 / 170 credits |
| 3 (milestone) | 200 credits + 1 Frost Seed |
| 7 (milestone) | 500 credits + 1 Cosmic Catalyst + cosmetic **Devoted Orbit** (`Ring_Devoted`, PlanetRing) |
| 8 / 9 / 11 / 12 | 180 / 190 / 200 / 210 credits |
| 10 / 13 | 220 credits + 1 Ember Core / 240 credits + 1 Ion Spark |
| 14 (milestone) | 1000 credits + cosmetic **Starlit Mantle** (`Atmosphere_Starlit`, Atmosphere) |

Cosmetics are granted once (`profile.cosmetics[id]`, equippable through `Evolution_Cosmetic`, never premium); a player who already owns
one gets `LoginStreak.DUPLICATE_CREDITS` (300) extra credits instead. Credits and items go through one `EconomyService:Transact` (overflow clamp);
a failed grant undoes the claim. Streak credits do not count toward the `earn` quest metric.

**Persisted** `profile.login = { v, d = last streak day index, n = streak length, c = day index whose reward was paid (−1 none), best, total }`
(`LoginStreak.reconcile`: clamps every field, `c ≤ d`, `best ≥ n`; never invents a streak).
**Snapshot** `Profile_Snapshot.login = { streak (0 once a day was missed), day (track day), claimable, claimedToday, best, total, cycle = 14,
nextAt (next 00:00 UTC), track = { {day, credits, materials?, catalysts?, cosmetic?, milestone} ×14 } }`.
**Remote** `Quest_Action {requestId, action = "streak"}` → OK `{day, streak, credits, materials?, catalysts?, cosmetic?, duplicate}` | NO_STREAK | ALREADY_CLAIMED | NOT_READY.

## 12. Roblox badges (v2.3, 2026-11-30, owner: Live Gameplay)
**Files:** `PF_Shared/Config/BadgesConfig` (badge list, Creator Hub ids, pure conditions, `due`, reconcile; Badges.spec),
server `PF_Server/Services/AchievementService` (Main ORDER after QuestService, before TelemetryService). **No remotes**: nothing on the
client can request or influence a badge.

| Badge (key) | Earned when (server only) | Trigger |
|---|---|---|
| First World Forged (`FirstWorldForged`) | `planet.stage >= 1` | `EvolutionService.StageChanged` + every profile load |
| Terraformer (`Terraformer`) | `planet.stage >= 3` (a committed branch) | same |
| Advanced World (`AdvancedWorld`) | `planet.stage >= 4` | same |
| Rift Master (`RiftMaster`) | `expeditions.totalCompleted >= 1` | `ProfileChanged("expeditions")` (`RecordExpedition`, completed runs only) |
| Solar Survivor (`SolarSurvivor`) | 60 s (`SOLAR_SURVIVOR_SECONDS`) on a planet during one active Solar Storm (storm 180 s) | `WorldEventService.EventActivated("SolarStorm")`, checked every 2 s while active |
| Cosmic Collector (`CosmicCollector`) | 15 reactions discovered in the Codex (`reactions[id].d`, any of the 30) | `EvolutionService.ReactionCompleted` + load |
| Week Warrior (`WeekWarrior`) | a login-streak payout at streak >= 7 (normally the day-7 payout) | `QuestService.StreakClaimed` |

"On a planet" = the player's current world is a planet slot (`CharacterService:GetSpawnTarget` is a number), not in a rift run
(`RiftService:GetRun`), alive, and within `PFRadius × 2` of that planet's centre. THE FORGE hub does not count.

**Award rules.** `badgeId = 0` (or any non-positive / non-integer value) = not configured: no BadgeService call, nothing shown.
For a configured id the server calls `BadgeService:AwardBadge(userId, id)` in `pcall`; the badge is recorded in
`profile.badgesAwarded[tostring(id)] = time` only after Roblox confirms it (`AwardBadge` true, or `UserHasBadgeAsync` true), so a failed
call is retried at the next check (profile load or the next qualifying event) and a recorded id is never called again. Event badges
(Solar Survivor, Week Warrior) are recorded in `profile.badgesEarned[key] = time` when reached, so they are still awarded after the
owner fills in an id later. Checks run one at a time per player (AwardBadge yields).

**Telemetry:** custom event `BadgeEarned` (CustomField01 = badge id, CustomField02 = badge name) after Roblox confirmed the badge.
**Studio hook:** `ServerStorage.PF_BadgeHook:Invoke("mock" | "real" | "calls")`, `("ids", nil, {key = testId})`, `("fail", nil, bool)`,
`("state" | "check" | "reset", userId)`, `("earn", userId, key)`. The mock replaces BadgeService, so tests never award real badges.
**Owner setup:** create the 7 badges on Creator Hub (names above), then paste each id into `BadgesConfig.BADGES[...].badgeId`.

## 13. Global leaderboards (v2.4, 2026-12-01, owner: Live Gameplay)
**Files:** `PF_Shared/Config/LeaderboardConfig` (boards, limits, pure value / rank / write-gating functions; Leaderboard.spec),
server `PF_Server/Services/LeaderboardService` (Main ORDER after AchievementService) and `PF_Server/Data/MockOrderedDataStore`,
client `UI/Panels/LeaderboardPanel` (dock "Ranks", hotkey **G**, "View leaderboards" prompt at THE FORGE's Planet Registry board).

| OrderedDataStore | Value (server profile only) |
|---|---|
| `LB_PlanetStage` | highest stage ever reached: `max(planet.stage, k with planet.stageAt["s"..k])` (a respec does not lower it) |
| `LB_Reactions` | reactions discovered in the Codex: entries of `ReactionRegistry.ORDER` with a discovery date (`reactions[id].d`) |
| `LB_Credits` | lifetime credits: `stats.creditsEarned` (every positive Credits change; no Robux credit packs exist; Dev grants only in test environments) |

**Environments** (same switch as profiles, `DataEnvironment`): Studio → in-memory `MockOrderedDataStore` (nothing saved; the panel says
"Studio test data · not saved"); live test → `GetOrderedDataStore(name, "test")`; production → default scope `global`. Entry key =
profile key prefix + user id (`u_123`). Values are whole numbers; entries with value 0 are not written.

**Writes** (never from the client): the queue is refreshed from the profile after committed changes (`EvolutionService.StageChanged`,
`ReactionCompleted`, `EconomyService.TransactionCompleted` / `LevelUp`, session end = `ProfileService.ProfileReleasing`); a sweep every 5 s
writes an entry only when its value grew, at most once per **60 s** per player per board (`WRITE_INTERVAL`), lifetime credits at most every
**5 min** while online (`CREDITS_INTERVAL`) plus once after the player leaves. `UpdateAsync` keeps the higher value (never lowers an entry);
the request budget is checked first (`BUDGET_RESERVE`); a failed write is retried at the next interval. The last confirmed value per board
is stored in `profile.leaderboard`, so rejoining does not rewrite unchanged entries. At shutdown (`BindToClose`) due entries are written
within 10 s; entries written less than a minute earlier wait for the next session.

**Reads:** one `GetSortedAsync(false, 100)` page per board per server per minute (`CACHE_SECONDS`), shared by every request; players in the
server are merged in with their live values (an entry only goes up). Ranks are competition ranks ("1224"). A player who ties just past
row 10 is shown first in their tie group. Own rank is exact inside the fetched 100; otherwise `me.rank` is nil (panel: "100+").
Store unavailable → last good list (`source = "stale"`) or this server's players only (`"unavailable"`), retried after 15 s, logged once
per 10 min. Names: in-server players, then one `UserService:GetUserInfosByUserIdsAsync`, then `Players:GetNameFromUserIdAsync`.

**Client:** requests on panel open and on tab change only (a board fetched in the last 20 s is reused); `refresh()` (snapshot changes)
re-renders without a request. No polling.
**Studio hook:** `ServerStorage.PF_LeaderboardHook:Invoke("state" | "flush" | "reload" | "clear")`, `("age", seconds)` (test clock),
`("seed", {key, entries = {{userId, value}}})`, `("fail", {key, n})`, `("peek", key)` (seed / clear / fail / peek on the mock store only).

## 14. Co-op Harvest Session (v2.5, 2026-12-01, owner: Gameplay)
**Files:** `PF_Server/Harvest/HarvestSessionCore` (shared stream), `PF_Server/Services/HarvestService` (entry, broadcast, rewards),
`PF_Server/Services/CharacterService` (`Travel_Warp` owner check), `PF_Shared/Config/HarvestConfig` (`COOP`, `COOP_SYNC_*`),
client `Harvest/HarvestController` + `Harvest/HarvestHUD` (crew strip); tests `CoopHarvest.spec`. No new remote.

**Who may operate:** the nearest harvester console within `OPERATE.ENTER_RADIUS` whose planet owner is on the server — the player's own,
or (co-op) one they travelled to. At most `COOP.MAX_PARTICIPANTS` (4) operators per harvester (`HARVESTER_FULL`). The first-capture
tutorial only runs on the own planet and is solo until it completes. Every operator uses the slot **owner's** planet context (which kinds
spawn). When the owner leaves, every other operator's session ends with reason `owner_left`.

**One stream per slot:** sessions on the same slot alias the same stream tables (`meteors`, `issued`, `claimed`, `children`, `spawnTimes`,
`recentKinds`, `syncLog`). The first session hosts and spawns; every issued spec goes to every operator's outbox (`{type="spawn"}`); a
late joiner gets the live stream in its `session` snapshot. If the host stops, a follower takes over the same stream.
**Per player:** reload / charge / in-flight lock (`ready`, `charge`, `inFlightAt`), focus stacks, capture cap, and the shot check itself
(fireTime window, charge, aim + timing through `HarvestRules.evaluateShot` with the shooter's own aim and focus).
**Capture:** server-authoritative. The first valid capture claims the meteor (and cancels its split fragments) for the whole stream; the
other operators get `{type="removed", ids}` and a later claim on it is `ALREADY_CLAIMED`. If the shooter's reward fails, `Unclaim` puts it
back for everyone. Only the shooter is rewarded (`EconomyService:RewardHarvest`).

**Sync bonus:** captures by **different** operators of one stream whose (validated) fireTimes are within `COOP_SYNC_WINDOW` (1.5 s) each
get `COOP_SYNC_MULTIPLIER` (1.25×) on that capture's yield: the later capture's `multiplier` already includes it (CAPTURE `sync = true`,
`syncWith = {names}`); an earlier capture that becomes synced gets the difference as a materials-only top-up through
`EconomyService:Transact(..., "Harvest")` (no second energy cost) and a `{type="sync", materialId, amount, with}` message. Each capture is
paired at most once; a failed reward undoes its pairing.

**Crew strip:** every `OPERATE.POLL_INTERVAL` the server sends `{type="crew", names, owner, slot}` when the list of other operators on the
player's harvester changed (sessions on the slot = owner present + character at the console). The HUD shows "CO-OP <names>" (and
"· <owner>'s planet" when visiting) and hides it when alone.

**Travel:** `Travel_Warp {destination = slot}` to another player's planet is accepted only while that slot has an owner on the server
(`NO_OWNER` otherwise); arrival is the normal pad placement. `Social_Action "visit"` keeps working as before.
**Studio hook** (`PF_HarvestTestHook`, Studio only): `ghost_start {slot?}` / `ghost_fire {wait?, skip?}` / `ghost_end` simulate a second
operator in the core (Studio Play has one real player); `autofire {wait?}` runs the real player's charge + fire handlers at an open window;
`state` adds `crew`, `host`, `sharedWithGhost`.

## 15. Friend Planet Visits (v2.6, 2026-12-02, owner: Live Gameplay)
**Files:** server `PF_Server/Events/VisitRules` (pure rules), `PF_Server/Services/SocialService` (Planet_Visit, visit state, gate,
host notification), `PF_Server/Net/RemoteGuard` (`setGate`), `PF_Server/Config/NetConfig` (`VISIT_BLOCKED`, rate),
`PF_Server/Services/CharacterService` (`IsWarping`, Travel_Warp own/station only), `PF_Shared/Events/EventConfig.SOCIAL`
(`planetVisitCooldown = 60`, `visitArrivalGrace = 8`); client `Social/PlanetInfo` (`visit`, `visitUser`, `returnHome`, `visitText`),
`Social/Showcase` (station hologram click → showcase → "Visit this planet"), `UI/EventHud` (visit bar with Return, host toast),
`UI/Panels/SocialPanel`; tests `Visit.spec`.

**Planet_Visit `{targetUserId | targetSlot}`** — the server resolves the host and checks, in this order (`VisitRules.check`):
`SELF` (own planet) → `NOT_ONLINE` → `NO_PLANET` → `NOT_ALLOWED` (neither friends — `Player:IsFriendsWith`, cached — nor in the same
server; a host who resolves is always in this server) → `IN_RIFT` → `HARVESTING` → `BUSY` (mid-warp) → `HOST_AWAY` (host not on their
own planet: in a rift, at the station / an event, travelling) → `ALREADY_THERE` → `COOLDOWN` (60 s since the last successful visit,
data `{retryIn}`). On success: `CharacterService:WarpTo(visitor, hostSlot, visitorOwnSlot)`; arrival = `WorldLayout.getPlanetSpawn(slot)`
(returned as `arrival`); the visit record keeps `returnTo` = the visitor's own slot if they left from it, else `"station"` (kept when
hopping to another planet). Social_Action `"visit"` goes through the same path.
**Planet_Visit `{action = "return"}`** — warps to `returnTo` (`NOT_VISITING` when not on another player's planet); not on cooldown.
**Visit ends** on Return, on any other warp (`CharacterService.Warped`), when the visitor is off the host planet for longer than the
arrival grace, or when the host leaves (`SlotReleased` → visitors are warped back, reason `host_left`).
**Read-only:** while a visit is active or the player stands on another player's planet, `RemoteGuard` answers `VISITING` (handler not
called) for `NetConfig.VISIT_BLOCKED`: Harvest_Enter / Charge / Fire, Evolution_React / Commit / Cosmetic, Economy_PurchaseUpgrade /
SellMaterial, Store_Action, Quest_Action, Expedition_Start / Claim. Allowed: Harvest_Exit, Profile_RequestSnapshot, Social_Action
(reactions), Planet_Visit, LB_Request, travel. Co-op harvesting is off (§14, `HarvestConfig.COOP.ENABLED = false`).
**What visitors see:** the host planet is rendered from the same public slot attributes every client uses (PlanetVisualPublisher), so
it looks exactly as the host sees it.
**Notifications (Social_Notify):** host `{kind="visitor", name, slot, friend, count}` → toast "[Player] / Your friend [Player] is
visiting your planet. (n visitors now)", throttled per visitor/host pair (`visitorNotifyInterval`); visitor `{kind="visit", active,
slot, host, returnTo, friend}` / `{active=false, reason = "returned" | "left" | "travelled" | "host_left"}` → visit bar
"VISITING <host>'s planet · read-only" with a Return / Station button. Visitor counts per planet stay on `PF_Social/Slot_n.Visitors`.
**Studio hook** (`PF_SocialHook`): `fake_host (slot, {onPlanet?, inRift?, friends?} | nil)`, `fake_host_leave (slot)`,
`fake_visitor (player, name, friend)`, `planet_visit (player, payload)`, `visit_state (player)`, `visit_cooldown (player, ageSeconds | nil)`.

## 16. Flight (v2.10, 2026-12-03, owner: Gameplay; v2.7 Flight System with an astronaut EVA tune, replacing the v2.8 Jetpack)
**Files:** shared `PF_Shared/Config/FlightConfig` (tuning + pure rules), server `PF_Server/Services/FlightController`, client
`PF_Client/Controllers/FlightController` (movement + chase camera), `PF_Client/Controllers/FlightFX` (thruster flames),
`PF_Client/UI/FlightHud` (boost meter, status, touch FLY button); tests `Flight.spec`. GravityController and PlanetBuilder are not
modified. Removed (v2.8): `JetpackConfig`, `JetpackService`, `JetpackController`, `JetpackFX`, `JetpackHud`, `Jetpack.spec`.

**Modes:** Walk = GravityController. Fly = the client controller detaches GravityController through its public API
(`detach` / `attach` / `resetFacing`) and adds to the root `PF_FlightAttachment`, `PF_FlightVelocity` (LinearVelocity, world; its
target ramps towards the camera-relative wished velocity at `ACCELERATION` and back at `BRAKE`, so speed never snaps; `MaxForce` =
mass × (Workspace.Gravity + BRAKE × `FORCE_HEADROOM`)) and `PF_FlightAlign` (AlignOrientation, Responsiveness 12: the body turns
smoothly to face the camera look — view yaw and view pitch, clamped to `BODY_PITCH_MAX` 75°; lean = `FlightConfig.lean` — pitch with forward speed up to `MAX_LEAN` at boost speed, a kick while
accelerating, back while braking, roll into strafes). Only the root collides. While flying, CameraController idles and the flight
camera (RenderPriority.Camera + 2) aims exactly along the flight view (the screen centre is where W flies); only its position trails
behind with smoothing, occlusion and a boost FOV kick. The flight frame's up follows the nearest gravity only to keep the horizon level;
yaw / pitch are measured in that frame. On take-off a view below the horizon eases up to level (`TAKEOFF_LEVEL_RATE` 60°/s for at
most `TAKEOFF_LEVEL_TIME` 1.2 s) unless the player turns the camera.

**FlightConfig:** `BASE_SPEED` 45, `BOOST_SPEED` 110, `ACCELERATION` 80 / `BRAKE` 130 studs/s², `VERTICAL_FACTOR` 0.7, `TAKEOFF_SPEED`
15, `MAX_LEAN` 45°, `LAND_DISTANCE` 6, `MAX_ALTITUDE` 700 (soft ceiling, never accumulating), `TOGGLE_COOLDOWN` 1 s; boost:
`BOOST_DURATION` 3 s, `BOOST_COOLDOWN` 6 s after the boost ends (also the recharge pause: `BOOST_REGEN_DELAY` = `BOOST_COOLDOWN`;
0 = recharge at once), `BOOST_MIN_METER` 0.2 to start a boost, `BOOST_METER_MAX` 1, `BOOST_METER_DRAIN` 0.33/s, `BOOST_METER_REGEN`
0.2/s × `BOOST_RECHARGE_RATE` (1, a multiplier for pets / upgrades), HUD thresholds `BOOST_METER_LOW` 0.3 / `BOOST_METER_EMPTY` 0.05;
landing: F reaches `MANUAL_LAND_RANGE` 320 studs down, descent `LAND_DESCENT_GAIN` × ground distance clamped 14…45 studs/s;
`THRUSTER_FLAME_COLOR`, `BACKPACK_OFFSET`, camera block. **No fuel.**
`FlightConfig.stats(mods)` combines `{speedMul, boostMul, boostDurationAdd, cooldownMul, rechargeMul}` (clamped by `LIMITS`); a longer
boost drains the same full meter over its whole duration.

**Boost meter:** `FlightConfig.meterAt({meter, from, boostUntil, regenAt}, stats, now)` — drains during the boost, pauses until
`regenAt` (boost end + `boostRegenDelay`), then recharges (flying or walking), 0..`boostMeterMax`. The server owns it; the client predicts it with the same function and adopts `PF_FlightBoost` when the prediction
drifts by more than 0.06 (not during a boost). Landing mid-boost ends the boost: the meter keeps the rest, the cooldown and the recharge pause start then.

**Flight_Toggle** `{action, reason?}` (server validates; client physics):
`fly` → `ALREADY_FLYING`, `DEAD`, `IN_RIFT`, `HARVESTING`, `BUSY` (warping), `COOLDOWN {retryIn}`; OK data = effective stats
(`speed, boostSpeed, boostDuration, boostCooldown, boostMeterMax, boostMeterDrain, boostMeterRegen, boostRegenDelay, acceleration,
brake, landDistance, maxAltitude` — `FlightConfig.Stats`) + meter (`meter, meterFrom, boostUntil, boostReadyAt, regenAt`). `walk {reason? "land"}` → `NOT_FLYING` or OK (meter data).
`boost` → `NOT_FLYING`, `ACTIVE`, `COOLDOWN {boostReadyAt, retryIn}`, `EMPTY` (below `BOOST_MIN_METER`); OK
`{boostUntil, boostReadyAt, meter, meterFrom, regenAt}`
(server time; the boost lasts `boostDuration` or until the meter is empty). Other actions → `INVALID_PAYLOAD`.
**Server state:** player attributes (server-authored) `PF_Flying` (true while flying), `PF_FlightBoost` (meter 0..1, 4×/s while it
changes, exact at 0 / 1), `PF_FlightBoostUntil`; `FlightController.Changed(player, flying, reason)`, `FlightController:GetBoostMeter(p)`.
Flight ends on respawn / death, any warp (`CharacterService.Warped`), entering a rift, leaving. While `PF_Flying`, the CharacterService
poll skips deep-space recovery and warp pads; `NetConfig.FLIGHT_BLOCKED` (Harvest_Enter / Charge / Fire, Expedition_Start) answer
`FLYING` through `RemoteGuard.addGate`. `Character_Recover` is not blocked and does not end flight (TASKS FT-13).
**Pets later:** `FlightController:AddModifierProvider(fn(player) -> modifiers)`.
**Landing (client):** auto when descending (≥ 2 studs/s) onto landable ground (slope ≤ ~56°) within `hip + LAND_DISTANCE`, after a
0.8 s take-off grace; F = guided descent onto ground within 320 studs (F again cancels); no ground in range inside a field, or deep
space = drop to walk mode (GravityController catches it; in deep space CharacterService recovery brings the player back). The
character is placed upright on the surface normal, velocity zeroed, GravityController re-attached.
**Controls:** F / DPadDown fly / land; WASD / left stick move relative to the view (pitch included); Space / ButtonA / ButtonR2 /
touch jump = up; LeftControl / C / ButtonL2 = down; LeftShift / ButtonL3 / touch SPRINT = boost; right-drag / touch drag / right stick
look; wheel zoom; touch FLY / LAND button. F while a meteor is highlighted during a shower captures it (EventInteract binds F on top).
**Visuals:** `FlightFX` nozzles (`PF_FlightNozzle1/2`, `PF_FlightGlow`) — main flame with move input, lift flame going up / taking off,
faint hover flame in a field, none while coasting in deep space; boost = bigger flames + smoke + FOV +8. Other players: client-side
flames estimated from their replicated motion.
**HUD:** `FlightHud` boost panel while flying (and after landing until the meter is full): status (BOOST READY [Shift] / BOOST 1.6s / COOLDOWN 5s /
BOOST CHARGING below 20 %) + meter bar / % — white ≥ 30 %, yellow below, red ≤ 5 %.
**Not yet:** server-side speed / position validation (needed before raids and dogfights).
**Studio hooks:** server `PF_FlightHook` (`state`, `request`, `set`, `meter`, `resetCooldowns`); client player attribute
`PFTestFlightCmd` (`toggle` / `land` / `boost` / `takeoff`), character attributes `PFTestMove`, `PFTestFlyVertical`, `PFTestFlyLook`;
local read-outs `PFFlightLocal`, `PFFlightSpeed`, `PFFlightMeter`.

## 17. Base structures & economy (v2.11, 2026-12-03, owner: Gameplay)
> **Superseded 2026-12-09 by §21 (Settlement progression).** The modules, remote, Studio hook and persisted section below were removed
> (never published); old `profile.structures` sections are refunded once. Kept for history.

**Files:** shared `PF_Shared/Config/StructureConfig` (types + limits), `PF_Shared/Structures/StructureRules` (pure rules:
placement, limits, generation, damage, raid reward, reconcile); server `PF_Server/Services/StructureService`,
`PF_Server/World/StructureBuilder` (part visuals + label); tests `Structure.spec`. Separate from the decorative formations:
FormationRegistry, PlanetVisualAdapter and PlanetVisualPublisher are not touched.

**Types** (`StructureConfig.TYPES`, shape `{ id, displayName, costCredits, costMaterials, hp, generatePerSecond, generateType,
buildTime }` + `footprint`, `maxPerPlayer`, `materialWeights`, `protectionSeconds`, `color`):
| id | cost | HP | output | build | max |
|---|---|---|---|---|---|
| `CreditGenerator` | 400 Credits + 10 IceMatter + 10 MagmaMatter | 300 | 0.5 Credits/s | 10 s | 4 |
| `MaterialExtractor` | 600 Credits + 15 PlasmaMatter + 5 CrystalFragments | 250 | 0.1 random material/s (Ice 3, Magma 3, Plasma 2, Crystal 1, Bio 1) | 15 s | 4 |
| `ShieldProjector` | 1500 Credits + 20 CrystalFragments + 20 PlasmaMatter | 600 | +1800 s base protection (read by the Protection feature later) | 30 s | 1 |
Per player: `MAX_TOTAL` 8 structures; `MAX_RATE` Credits 1.5/s, Material 0.3/s (above it every structure of that kind is scaled
by cap / total).

**Build** (`StructureService:Build(player, typeId, {pos?, instant?})`, remote `Structure_Build`, dev command `build`): own home
slot only; limits → one `EconomyService:Transact` (`StructureBuild`) → record in `profile.structures` (same thread). An explicit
`pos` must be within 12 studs of the own planet's surface and clear exactly there; without it the structure goes in front of the
player (when on their planet) or 32° from the north pole on the far side from the station, moved to the nearest clear site.
Clear = outside the formation renderer's exclusion zones (return pad, spawn, harvester + walking corridor; same rule as
FormationArt.blockedFor), not overlapping another structure (footprint + 1.5 studs) and no PlanetBuilder detail (boulders,
craters) or harvester under the footprint (9 raycasts). Codes: `UNKNOWN_TYPE`, `LIMIT {typeId?, limit}`, `INSUFFICIENT_FUNDS`,
`NOT_READY`, `NO_SLOT`, `WRONG_PLANET`, `BLOCKED`, `OCCUPIED`, `OBSTRUCTED`, `NO_SPACE`, `VISITING` (gate), `INVALID_PAYLOAD`.

**Generation:** every 1 s, for online owners only: built (now ≥ build start + buildTime) and standing structures add their
(capped) rate to their own store (`s`, at most 300 s of output). Every `DEPOSIT_INTERVAL` 30 s the whole units are deposited to
the owner in one transaction (`StructureIncome`, overflow clamp); a Material unit is a weighted random material. Structures only
exist on the owner's home slot, so a visited planet never generates for the visitor. No offline generation.

**Damage / destruction:** `StructureService:Damage(attacker?, structureKey, amount 1..1000, source?)` →
`StructureRules.damageCheck`, asked on every attempt: `DESTROYED` (HP 0), `OWN_STRUCTURE` (owners never damage their own),
`NEWBIE_PROTECTED` (owner is a newbie, even in a war zone), the attack gate's code (`ATTACKER_NEWBIE`, `NOT_READY`, `NOT_ALLOWED`),
`PROTECTED` unless the slot is a war zone (`:SetWarZone(slot, on)`, dev command `warzone`; raids will set it) or the owner has no
active protection (`:SetProtectionProvider(fn(ownerUserId, owner?) -> protected, absolute?)`, `:SetAttackGate(fn(attacker) -> ok,
code?)` — both set by ProtectionService §18; without a provider every owner counts as protected). `attacker = nil` is environment
/ dev damage, same zone rule (v2.12: `PEACEFUL` renamed `PROTECTED`). At HP 0: the record leaves the owner's profile, the model is removed, and the
destroyer gets `RAID_COST_SHARE` 0.3 × costCredits + the whole stored output (Credits, or material units) — `StructureRaid`.
OK data `{key, id, typeId, ownerUserId, slot, hp, maxHp, destroyed, reward?, stored?}`; other codes `NOT_FOUND`, `INVALID_AMOUNT`.
Signals `Built(player, data)`, `Damaged(key, info)`, `Destroyed(ownerUserId, info, attacker?)`. No attack remote yet (raids).

**Persistence:** `profile.structures = { nextId, items = { ["S<n>"] = { t = typeId, d = { x, y, z }, hp, at, s } } }` — `d` is
the unit direction in the planet's station-relative frame (local +X away from the station, +Y north pole), so the layout follows
the player to any slot; a saved site that is not clear on the new slot moves to the nearest clear one. `StructureRules.reconcile`
keeps unknown-but-valid type ids (not built), drops HP ≤ 0 and malformed records, clamps HP / stored, keeps at most 32.

**Instances:** `Workspace.PF_Structures.Slot_n.Structure_<userId>_<id>` (Model, ModelStreamingMode Atomic, CollectionService
tag `Structure`); attributes `StructureKey`, `StructureId`, `TypeId`, `OwnerUserId`, `Slot`, `HP`, `MaxHP`, `Building`,
`BuildEndsAt` (unix s), `Stored`; BillboardGui `Label` (name, owner · HP or UNDER CONSTRUCTION, HP bar). Folder attribute
`WarZone`. Models are removed when the owner's slot is released and rebuilt on the next join.
**Other API:** `:GetStructures(player)`, `:GetProtectionBonus(player)` (seconds from built Shield Projectors), `:Demolish(player,
id)` (no refund; dev command `demolish`), `:IsWarZone(slot)`.
**Studio hook:** `ServerStorage.PF_StructureHook` (`state`, `spawnTest(slot, typeId, ownerId, built?)`, `setStored`, `damage`,
`warzone`, `reload` (JSON round trip + reconcile + rebuild), `clearTest`).

## 18. Base protection (v2.12, 2026-12-07, owner: Live Gameplay)
**Files:** shared `PF_Shared/Config/ProtectionConfig` (durations), `PF_Shared/Protection/ProtectionRules` (pure: durations, newbie
state, grants, damage policy, view, reconcile); server `PF_Server/Services/ProtectionService`; client `PF_Client/UI/Panels/ProtectionPanel`
(a HUD chip, not a registered modal panel; UIController inits it) + Kit icon `shield`; tests `Protection.spec`.

**Durations** (`ProtectionConfig`): `DEFAULT_DURATION` 60 s, `LEVEL5_DURATION` 75 s from planet **level** 5, `LEVEL15_DURATION` 90 s
from level 15 (the planet card's LV = `profile.level`; the planet stage only goes 0..4), `NEWBIE_DURATION` 600 s, `ROBUX_DURATION` 90 s,
`MAX_STAGE_FOR_NEWBIE` 0. `ProtectionRules.durationFor(level)` (`durationForStage(view)` reads `view.level`).

**Rules:**
* **Newbie** — a brand-new profile (`ProfileLoaded` isNew) at stage 0: `newbieUntil = now + 600`. While `now < newbieUntil` and stage
  ≤ 0 the player can neither attack (`ATTACKER_NEWBIE`) nor be attacked (`NEWBIE_PROTECTED`, war zones included). Reaching stage 1 ends
  it at once (`NewbieExpired`); the shield is not copied into the timed protection.
* **Timed protection** (`protectionUntil`, never shortened: `max(current, now + seconds)`): login (unless still a newbie or already
  protected), raid end (`SettlementService.ColonyDestroyed`, the owner; v2.15), level-up (`EconomyService.LevelUp`) and stage change
  (`EvolutionService.StageChanged`) grant the level's duration; a verified Robux purchase grants 90 s. Outside a war zone a protected
  owner's colony answers `PROTECTED` (v2.15; was structures); a war zone overrides timed protection, never the newbie shield.
* Offline or not-yet-loaded owners count as protected; attackers without a loaded profile get `NOT_READY`.

**Server API:** `:GetProtectionUntil(player)` (end of protection of any kind, 0 = none), `:IsProtected`, `:IsNewbie`, `:CanAttack`,
`:CanBeAttacked` (raid target selection), `:ActivateProtection(player, seconds)` (≤ 600 s, never shortens), `:ActivateRobuxProtection
(player)` (no-op while the product has no id), `:GetView(player)`; signals `ProtectionChanged(player, protected, reason)` (reasons
`newbie`, `login`, `kept`, `raid`, `level`, `stage`, `robux`, `timed`, `expired`, `protected`) and `NewbieExpired(player)`.
**Replicated:** player attributes `PF_ProtectedUntil` (unix s, 0 = vulnerable) and `PF_NewbieUntil` (0 = not a newbie), updated
every second; the client counts down against `Workspace:GetServerTimeNow()`.
**Remote** `Protection_Request` (§1): `getState` → the view + `robuxAvailable`; `buyRobux` → MonetizationService:PromptProduct
(`PROMPTED`, `NOT_FOR_SALE`, …) or `NOT_CONFIGURED` with no prompt.
**Robux:** `MonetizationConfig.PRODUCTS.Protection90s` (`productId = nil` until configured on Creator Hub, `listed = false` so it is
never in the store catalog, grant `protectionSeconds = 90` — the one gameplay-touching paid grant, by owner request). The receipt goes
through the single ProcessReceipt handler (idempotent by PurchaseId, saved before acknowledging); `ProductGranted` → +90 s. The HUD shows
the "+90s" button only when the client's config has an id and the server reports `robuxAvailable`.
**HUD:** top-centre chip: shield + "NEWBIE SHIELD m:ss" / "PROTECTED m:ss" (green) or "VULNERABLE" (red), a toast when the newbie shield
ends.
**Persistence:** `profile.protection = { protectionUntil, newbieUntil }`; `ProtectionRules.reconcile` floors, drops negatives and caps
both at now + 600 s.
**Dev / Studio:** dev command `protection {clear?, seconds?}`; Studio hook `ServerStorage.PF_ProtectionHook` (`state`, `set`,
`grant`, `clear`, `robux`).

## 19. Travel home & hub buttons (v2.13, 2026-12-08, owner: Live Gameplay)
**Files:** shared `PF_Shared/Config/TravelConfig` (`REMOTE_NAME` `Travel_HomeHub`, `COOLDOWN` 3 s, `WARP_OUT_TIME` 0.35 s, `ACTIONS`,
pure `check(ctx, now)`); server `PF_Server/Services/TravelService`; client `PF_Client/UI/Panels/TravelButtonsPanel` (a HUD widget, not a
registered modal panel; UIController inits it); tests `Travel.spec`.

**Remote** `Travel_HomeHub {requestId, action}` (§1) → Action_Result. The server resolves the destination: `"home"` = the caller's own
slot (`PlanetSlotService:GetSlot`, else `NO_PLANET`), `"hub"` = `"station"`; then `CharacterService:WarpTo` (same `Travel_Transition`,
`Fx_Play` warp FX and `CharacterService.Warped` as a warp pad: a visit ends, flight ends). Refusal order: `INVALID_PAYLOAD`, `DEAD`,
`IN_RIFT` (`RiftService:GetRun` non-nil; a forming lobby is not a run), `HARVESTING` (`HarvestService:IsOperating`), `BUSY`
(`CharacterService:IsWarping`, pad warps included), `COOLDOWN {retryIn}` (3 s per player, started only by a warp that went through).
Newbies, flying players and visitors may travel.
**Server API:** `TravelService:Request(player, action) -> ok, code, data`.
**HUD:** bottom-right, left of the hex dock and its Systems fan (above the jump / sprint buttons on touch tablets; one compact row on phones):
"MY PLANET" + "Planet Slot N" and "THE FORGE", tooltips "Return to your own planet" / "Return to THE FORGE station"; both disabled with the
seconds left during the cooldown; Power_Up on success (TravelFX plays the warp Whoosh); a toast per refusal. Hidden with the HUD and while a
modal panel is open.

## 20. Build menu (v2.14, 2026-12-08, owner: Gameplay)
> **Superseded 2026-12-09 by §21:** the colony card (`SettlementPanel`, same hotkey N) replaced this card. Kept for history.

**Files:** shared `PF_Shared/Structures/BuildMenuModel` (pure view model: rows, disable reasons, toast text); client
`PF_Client/UI/Panels/BuildMenuPanel` (a HUD widget, not a registered modal panel; UIController inits it); tests `BuildMenu.spec`.

**Flow:** a BUILD button (hotkey N) shows only while the player is on their own planet (`UIData.onOwnPlanet`), the HUD is visible and no
modal panel is open. The card lists `StructureConfig.ORDER`: name, output per minute, HP, build time, cost (missing parts in red), builds
left ("3/4 left"), and a Build button. Build → `Structure_Build { action = "build", typeId }` with no position (the server places it in
front of the player, §17). OK → Discovery_Reveal + toast "Structure placed: <name> (ready in Ns)"; refusal → `BuildMenuModel.message(code,
data)` toast.
**Client disable reasons** (`BuildMenuModel.view`, first that applies): `LOADING`, `WRONG_PLANET`, `BUSY` (request in flight), `BASE_FULL`
(`StructureConfig.MAX_TOTAL`), `LIMIT` (type `maxPerPlayer`), `FUNDS`. They mirror `StructureRules.canBuild`; the server re-checks
everything. War zones, the newbie shield and protection do not block building.
**Data:** counts from the replicated structure models (CollectionService tag `Structure`, attributes `OwnerUserId`, `TypeId`); Credits and
materials from the profile snapshot.
**HUD placement:** bottom-centre, above the TravelButtons, dock, Systems fan, flight boost bar, convergence card and touch controls,
below the ProtectionChip; ForgeBot's tip avoided when there is room. Compact layout on phones ("short" canvas).

## 21. Settlement progression (v2.15, 2026-12-09, owner: Gameplay)
Replaces §17 (placeable economy structures) and §20 (Build menu): each planet has ONE colony that grows through stages; its
buildings are the result of the stage, not placed by the player.
**Files:** shared `PF_Shared/Config/SettlementStageConfig` (the ladder + tuning), `PF_Shared/Settlement/SettlementRules` (pure: advance
check, costs, production, deposits, HP, damage policy, raid reward, reconcile, legacy refund), `PF_Shared/Settlement/SettlementLayout`
(surface sites), `PF_Shared/Settlement/SettlementView` (HUD view model); server `PF_Server/Services/SettlementService`,
`PF_Server/World/ColonyBuilder` (part visuals + label); client `PF_Client/UI/Panels/SettlementPanel` (a HUD widget, not a registered modal
panel; UIController inits it); tests `Settlement.spec`.

**Stages** (`STAGES[0..6]` keyed by stage number; `ORDER`, `getStageIndex(id)` 1-based, `stageNumber(id)` 0-based; `getNextStage(id)` /
`getPreviousStage(id)` look up by id — `STAGES[getStageIndex(id) + 1]` would skip a stage):
| # | id | minDna (to enter) | produces / s | costToAdvance (from it) | pop. | look | buildings |
|---|---|---|---|---|---|---|---|
| 0 | `LoneSurvivor` | — | 0.1 Credits | free | 1 | barren | 1 |
| 1 | `Hamlet` | Life 10, Water 5 | 0.5 Credits + 0.05 Ice | 500 + 20 Ice | 12 | hamlet | 4 |
| 2 | `Village` | Life 30, Water 20 | 1.5 Credits + 0.1 Bio | 2,000 + 10 Bio + 5 Crystal | 60 | village | 9 |
| 3 | `Town` | Life 60, Water 45, CE 10 | 4 Credits + 0.2 Crystal | 8,000 + 40 Crystal + 10 Plasma | 300 | town | 16 |
| 4 | `City` | Life 90, Water 70, CE 40 | 10 Credits + 0.4 Plasma | 25,000 + 80 Plasma + 2 Catalyst | 1,500 | city | 25 |
| 5 | `Metropolis` | Life 100, Water 100, CE 80 | 25 Credits + 0.05 Catalyst | 100,000 + 20 Catalyst | 8,000 | metropolis | 36 |
| 6 | `Province` | Life 100, Water 100, CE 100 | 50 Credits + 0.1 Catalyst | (500,000 + 100 Catalyst, reserved for a stage 7) | 40,000 | province | 49 |

**Advance** (`:Advance(player)`, remote `Settlement_Request {action = "advance"}`, dev command `colonyadvance`): `SettlementRules.canAdvance`
checks the NEXT stage's `minDna` against `profile.planet.dna`, then THIS stage's `costToAdvance` against Credits and materials. Codes in
order: `UNKNOWN_STAGE`, `MAX_STAGE`, `DNA_LOW {unmet}`, `INSUFFICIENT_FUNDS {unmet}` (unmet lists every gap: `{kind = "dna" | "currency" |
"material", id, have, need}`). Then one `EconomyService:Transact` (reason `ColonyAdvance`, overflow reject; its refusal code wins), then the
stage is written in the same thread with no yield. Never automatic (Lone Survivor → Hamlet is free but still a button press). HP refills and
the surface is rebuilt. OK data `{from, to, stageIndex, population}`; other codes `NOT_READY`, `INVALID_PAYLOAD`, `VISITING` (gate),
`RATE_LIMITED`.
**Production:** every `TICK` 1 s while the owner is online, the stage's `generatePerSecond` goes into the colony's store (cap
`STORE_CAP_SECONDS` 600 s of output). Every `DEPOSIT_INTERVAL` 10 s the whole units go to the owner in one transaction (`ColonyIncome`,
overflow clamp; what a full stack can't take is lost). HP regenerates `HP_REGEN_PER_SECOND` 0.05. No offline production.
**Damage / raids:** `:DamageColony(attacker?, owner (Player | userId), amount 1..1000, source?)` → `SettlementRules.damageCheck`, asked on
every attempt: `DESTROYED`, `OWN_COLONY`, `NEWBIE_PROTECTED` (even in a war zone), the attack gate's code (`ATTACKER_NEWBIE`, `NOT_READY`,
`NOT_ALLOWED`), `PROTECTED` unless the slot is a war zone (`:SetWarZone(slot, on)`) or the owner has no active protection. The provider and
gate come from ProtectionService §18 (`:SetProtectionProvider(fn(ownerUserId, owner?) -> protected, absolute?)`, `:SetAttackGate(fn(attacker)
-> ok, code?)`); without a provider every owner counts as protected. `attacker = nil` = environment / dev damage
(`:DamageStructure(owner, amount)` is the environment shorthand). At HP 0 (`ON_DESTROYED = "drop"`): the colony drops ONE stage (Lone
Survivor stays), loses everything stored, and HP refills. The raider gets the stored whole units + `RAID_COST_SHARE` 0.1 × the Credits the
lost stage cost (`ColonyRaid`, overflow clamp). OK data `{ownerUserId, slot, stage, hp, maxHp, destroyed, source, newStage?, reward?}`;
other codes `NOT_FOUND`, `INVALID_AMOUNT`. Signals `StageChanged(player, from, to, reason)` (reasons `advance`, `raid`, `dev`, `test`),
`ColonyDamaged(ownerUserId, info)`, `ColonyDestroyed(ownerUserId, info, attacker?)` (ProtectionService grants the owner raid protection).
No attack remote yet: raids will call `DamageColony`.
**Surface:** `SettlementLayout.sites(slot, maxStructuresOnSurface, look, isFree?)` gives an n × n grid centred `COLONY_POLAR_DEG` 30° from
the north pole on the far side from the station (station-relative frame, so every slot looks the same); the first site is the landmark.
Cells inside the formation renderer's exclusion zones (return pad, spawn, harvester + corridor) are skipped for up to 3 backup rings, and
`isFree` raycasts for boulders, craters and the harvester. `ColonyBuilder.build(look, sites, info)` builds every building from parts (no
assets); the landmark carries the label "<OWNER>'S <STAGE>", "pop. N · HP x / y" and an HP bar. The surface is rebuilt when the look changes.
**Instances / attributes:** `Workspace.PF_Colonies.Slot_n` (Folder, attribute `WarZone`) `.Colony_<userId>` (Model, ModelStreamingMode
Atomic, CollectionService tag `Colony`, attributes `OwnerUserId`, `Slot`, `Look`, `Buildings`, `Stage`, `HP`, `MaxHP`) with `Building_NN`
sub-models. Player attributes `PF_ColonyStage`, `PF_ColonyHp`, `PF_ColonyMaxHp`. Planet model `PF_World.Planets.Slot_n` attributes
`PF_SettlementStage`, `PF_SettlementTag` (the look), `PF_SettlementPopulation`, set by `PlanetVisualPublisher:PublishSettlement(slot, stageId?)`
(nil clears them when the slot is released).
**Persistence:** `profile.colony = { stage, hp, maxHp, storedCredits, storedMaterials }`. `SettlementRules.reconcile` keeps an unknown stage
id that is a valid string (a rolled-back future stage), resets a non-string to `LoneSurvivor`, refills hp 0 / invalid to max and drops
negative or NaN stores. No `SCHEMA_VERSION` bump. A retired `profile.structures` (§17) is refunded once at load (`LEGACY_STRUCTURE_REFUND`
= the build cost of each standing structure; destroyed ones nothing; reason `ColonyRefund`) and removed. If the refund transaction fails,
it is kept for the next session.
**Other API:** `:GetStage(player)`, `:GetStageIndex(player)` (1-based; 0 = not loaded), `:CanAdvance(player)`, `:GetProduction(player)`,
`:GetPopulation(player)`, `:GetColony(player)` (full state), `:IsProtected(player)`, `:IsWarZone(slot)`, `:SetStage(player, stageId,
reason?)` (dev / tests: no cost, no DNA check).
**HUD** (`SettlementPanel`, hotkey N): a COLONY button only on your own planet with the HUD visible and no modal panel open; leaving the
planet closes the card. The card shows stage + population, description, colony HP bar, protection status (the shield chip's wording),
production per second and the next stage: progress (DNA + cost), its production, DNA requirements and cost (missing parts in red), and
"Advance to <stage>" (disabled with a reason tooltip). Success → Transformation sound + toast "Your colony grew into a <stage>! (pop. N)".
`SettlementView.describe` mirrors `SettlementRules`; the server re-checks everything. Placement: bottom-centre; never over the HUD's controls
(travel buttons, dock / Systems fan, boost bar, convergence card, visit bar, touch controls). Informational HUD (event chips, protection
chip, planet column, ForgeBot's tip, the phone thumbstick zone) is covered only when nothing else fits, as on narrow phones. Compact on
phones.
**Dev / Studio:** dev commands `colony`, `colonyadvance`, `colonystage {stage}`, `colonydamage {amount, env?, ownerUserId?}`, `warzone {on,
slot?}`. Studio hook `ServerStorage.PF_SettlementHook` (`state`, `setStage`, `damage(attacker?, owner, amount)`, `tick(seconds)`,
`deposit`, `legacy(player, structures)`, `warzone`, `setHp`, `reload` = JSON round trip + reconcile + rebuild).

## 22. God-Creator view & colony growth — phase 1 (v2.17, 2026-12-12, owner: Gameplay)
The player looks down at a tiny planet from a Creator Station above it; the colony grows by itself with the population; Temperature
turns the surface volcanic. Phase 2 (not built): the comet launcher replacing the harvester, `Comet.spec`, and the raid / economy
rewiring around comets.
**Scale:** `WorldLayout.PLANET_RADIUS = 50` (brief: at most 80). `FormationDensity` multiplies every formation scale by `R / 160`.
Colony buildings are at most 1 stud (`PopulationConfig.BUILDING_MAX` / `LANDMARK_MAX` 1.0; `Population.spec` builds every look and theme
and checks it). Characters keep their normal size.
**Creator Station** (one per slot): `WorldLayout.CREATOR_HEIGHT` 210 (deck top above the planet centre), `CREATOR_DECK_RADIUS` 22,
`getCreatorDeckCenter(slot)`, `getCreatorSpawn(slot)`, `getCreatorPadPosition(slot, "surface" | "forge")`, `isOnCreatorStation(slot, pos)`.
Built at runtime by `WorldService` with `World/CreatorStationBuilder` into `Workspace.PF_CreatorStation.Slot_n` (deck, glass centre,
railing, `SurfacePad`, `ForgePad`, SpawnLocation `CreatorSpawn`). Gravity: `GravityFields.creatorField(slot)` = uniform box
`creator_<slot>` (half size `CREATOR_FIELD_HALF` 30 × 50 × 30) in `buildDefault`. `EvolutionClient.isOnOwnPlanet` and
`PlanetDataService:IsOnOwnPlanet` count the own station as the own planet.
**Travel:** CharacterService target `"creator"` (needs a slot): `GetHomeTarget` = "creator" for a player with a slot, so join and respawn
land on the station; `WarpTo(player, "creator")`. Pads: station `SurfacePad` → own planet surface, station `ForgePad` → THE FORGE, the
planet's pole pad → the Creator Station. `Travel_HomeHub {action = "home"}` → "creator" (MY PLANET, tooltip "Return to your Creator
Station above your planet"). `Travel_Warp` is unchanged ("home" = planet surface).
**God camera** (client `CameraController`, mode `"god"`): orbits the own planet centre at 230 studs (zoom 120–420 with wheel / pinch),
pitch −58° (−85° to −12°), right-drag / touch / right stick to turn, slow idle drift. On automatically when the character's gravity field
is `creator_<PF_Slot>`, off when it leaves; V / ButtonR3 toggles god ↔ follow on the station. `snapBehind()` (called after every warp)
re-detects the station so a warp that lands there re-enters god view. `getMoveBasis()` in god mode is the camera yaw. API `setGod(on)`,
`isGod()`.
**Population** (`Config/PopulationConfig`, pure): bands `THRESHOLDS` 0 / 11 / 51 / 201 / 1001 / 5001 / 20001 → LoneSurvivor … Province,
`MAX` 50,000; `stageFor(p)`, `bandLow(id)`, `bandTop(id)`. Capacity: `unlockedStage(dna)` = highest stage whose `minDna` (§21) the planet
meets (a gap stops the ladder); `capacity(dna)` = inside that band, filled `BAND_FILL_MIN` 0.25 + 0.75 × (Life + Water) / 200. Growth per
second while the owner is online: `step(p, cap, dna, dt)` = logistic `BASE_RATE 0.02 × (0.4 + 0.6 × Life/100) × (p + 1) × (1 − p/cap)`
below capacity; above it lose `DECLINE_RATE` 1 % of the excess per second (at least `DECLINE_MIN` 0.05), never past capacity.
`buildingCount(p)` = round(√p), max 200; `themeFor(dna, seed, i)` = "home" or a DNA theme ("water" / "life" / "energy" / "heat", about
40 %, weighted by Water / Life / Cosmic Energy / Temperature; building 1 is always a home); `afterRaid(p)` = top of the band below
(Lone Survivor halves); `progressToNext(p)`.
**SettlementService** (changes to §21): every TICK the population steps (unless held), the stage follows the band (`StageChanged` reason
`"population"`, HP kept), and the surface grows: `SettlementLayout.growthSites(slot, count, isFree?)` is a prefix-stable spiral (CELL 1.15
studs) centred on the colony site, so buildings are only added / removed at the end (`ColonyBuilder.addBuildings` / `removeAbove`); the
whole colony is rebuilt only when the look changes. `:Advance` → `false, "AUTOMATIC", {population, next, nextAt, capacity}`. `:SetStage`
(dev / tests) sets the population to the band's low end and HOLDS it for the session; `:SetPopulation(player, value 1..MAX, hold?)`
(`INVALID_AMOUNT`, `NOT_READY`); `:SetHold(player, on)`. A raid sets `afterRaid(population)` and the stage that goes with it.
`:GetPopulation` returns the live count; `:GetColony` adds `population`, `capacity`, `growthPerSecond`, `unlockedStage`, `hold`.
Player attributes `PF_ColonyPopulation` (whole people), `PF_ColonyCapacity`, `PF_ColonyGrowth` (people / s, 2 decimals; 0 while held);
republished when the whole count or the capacity changes. `PlanetVisualPublisher:PublishSettlement(slot, stageId?, population?)` sets
`PF_SettlementPopulation` to the live count.
**Colony look** (`World/ColonyBuilder`): every building is authored at full size, pivoted on its site and `ScaleTo` min(0.16, 0.97 ×
cap / size); Fire removed; lights kept only on the landmark and every 6th building. Theme structures: water (pond + stilt hut, dock and
beacon from Town), life (grove, field), energy (crystal spires, ring), heat (basalt forge, lava channel, cone). Model names
`Building_NNN`, attributes `Look`, `Theme`, `Landmark`, `Scale`.
**HUD** (`SettlementPanel`): with population attributes present the card shows "pop. N", "Growing +X people/s · DNA allows N" /
"Stable · …" / "Shrinking … · DNA allows only N" / "Held at …", the next stage "at N people" with progress, "Needs DNA …" and no Advance
button. Every automatic stage change: toast "Your colony grew into a <stage>! (pop. N)" + Transformation sound, or a warning toast "Your
colony shrank to a <stage> (pop. N)".
**Lava** (`Config/LavaConfig` pure, `World/LavaBuilder`, `Services/LavaService`): Temperature tiers 0–20 none, 21–40 cracks, 41–60 + pools,
61–80 + volcano cones (smoke), 81–100 + massive volcanoes, rivers and ash; counts and volcano size grow inside a tier (`features(temp)`,
`volcanoScale(temp)`). Sites: golden spiral, prefix-stable, `SITE_MIN_SEP_DEG` 9° apart, clear of the pole / spawn / harvester zones and
`COLONY_CLEAR_DEG` 24° around the colony (`LavaService.avoidFor(slot)`). LavaService rebuilds `Workspace.PF_Lava.Slot_n.Lava` when the
temperature crosses a `BUCKET` of 5 (checked every 2 s), builds on ProfileLoaded, clears on slot release / leave; slot attribute
`PF_LavaTier`; `:GetLava(player)` → `{temperature, tier, features, bucket, parts}`, `:Refresh(player)`. All lava parts are anchored and
non-colliding (decoration; no damage in phase 1).
**Dev / Studio:** dev commands `population {value, hold?}`, `colonygrow` (release the hold), `lava` (report); chat `/population <n>`,
`/colonygrow`, `/lava`. `/colonystage` now replies "Colony set to <stage> (stage n) · population N, held (/colonygrow releases)". Hooks:
`PF_SettlementHook` adds `population(player, value, hold?)`, `hold(player, on)`; `ServerStorage.PF_LavaHook` (`state(player)`,
`refresh(player)`, `build(slot, temp)` → part count). Tests: `Population.spec` (6), `Lava.spec` (4); `Settlement.spec`, `Travel.spec`,
`DevChat.spec`, `Harvest.spec`, `PlanetScale.spec` updated.
