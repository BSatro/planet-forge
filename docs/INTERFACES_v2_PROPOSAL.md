# PROPOSAL — INTERFACES.md §1–4, contract v2.0 (re-baseline to the shipped protocol)

Status: **ACCEPTED 2026-11-24** by the project owner and applied: INTERFACES.md §0–4 are now this text (v2.0), §5 has
the v2.0 row, and the M0 scope below is in TASKS.md. This file is kept as the decision record; edit INTERFACES.md, not this.
Drafted 2026-11-24 for decision D-1 option (a) in `docs/M0_RECONCILIATION.md`.

Everything below describes code that already runs (extracted 2026-11-24, `src/`). Items marked **[NEW]** do not
exist yet and are what M0 would add. Items marked **[D-n]** depend on an open decision; the proposed default is given.

- `CONTRACT_VERSION = 2` — v1.0 §1–4 were never implemented, but removing names is breaking by our own rule, so this is a major bump. [D-9]
- `SCHEMA_VERSION = 2` — equals `ProfileSchema.CURRENT_VERSION`. [D-9]
- `SNAPSHOT_VERSION = 1` — equals `NetConfig.SNAPSHOT_VERSION` (field `v` of `Profile_Snapshot`).
- §6–11 (gravity, planet visuals, rifts, events/social, analytics, quests) stay as they are; this proposal references them.

---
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
	lastSaveAt: number, loginCount: number,
}
```
Public planet state is **not** a table type: it is the attribute set on `Workspace.PF_World.Planets.Slot_n`
defined in §7 (`PFOwnerUserId`, `PFStage`, `PFDna_*`, `PFFormations`, `PFRadius`, …) plus `Planet_Transformation` events.

## 2. Remote contracts (`PF_Shared/Contracts/Remotes.luau`) [NEW file, names are current]
All remotes live in `ReplicatedStorage.PF_Remotes`. Today each service creates its own remotes on first use
(`RemoteGuard.getRemote`, and `CharacterService` directly). **[D-5] proposed:** a `Net` module creates every name
in this table at server boot, and clients resolve with `Net.get(name)` (waits ≤ 10 s, then errors).
No RemoteFunctions. Every C→S request carries `requestId` and is answered with `Action_Result`.

### 2.1 Client → Server (RemoteEvent)
Rates = token bucket per player per remote, `burst / refill per s`, from `NetConfig.RATE_LIMITS` (default 5 / 2). **[D-2] proposed:** rates move into this table.

| Name | Payload (besides `requestId`) | Rate | Handler | Success `data` / notes |
|---|---|---|---|---|
| `Travel_Warp` | `destination: "station" \| "home" \| SlotIndex` | own: 1 s request cooldown, 2 s warp cooldown | A CharacterService | `{}`; then `Travel_Transition` out/in. Not yet on RemoteGuard |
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
| `Social_Action` | `action: "visit" \| "react" \| "showcase" \| "mine", slot?, kind?` | 4 / 1 | Live SocialService | §9 |
| `Quest_Action` | `action: "claim", period, index` | 5 / 2 (default) | Live QuestService | §11 |
| `Store_Action` | `action: "catalog" \| "refresh" \| "buyPass" \| "buyProduct" \| "launch" \| "savePreset" \| "applyPreset", key?, index?` | 6 / 1 | MonetizationService | never prompts unconfigured items |
| `Dev_Command` | `command: string, args` | 10 / 5 | B DevCommandService | authorized users, Studio / TEST_UNIVERSE_IDS only |

### 2.2 Server → Client
| Name | Target | Payload | Producer | Consumer |
|---|---|---|---|---|
| `Action_Result` | requester | `ActionResult` | RemoteGuard, CharacterService | ProfileClient, EvolutionClient, controllers |
| `Profile_Snapshot` | owner | `ProfileSnapshot` (full, coalesced ≤ 1 per 0.25 s) | ClientDataService | ProfileClient → UI |
| `Planet_Transformation` | all | `{slot, ownerUserId, revision, transformation}` | PlanetVisualAdapter (§7.2) | EvolutionClient.Transformation |
| `Travel_Transition` | requester | `{phase: "out" \| "in", destination, duration?}` | CharacterService | TravelFX |
| `Fx_Play` *(UnreliableRemoteEvent)* | all | `{fxId: "warp_depart" \| "warp_arrive", position: Vector3}` | CharacterService | TravelFX |
| `Harvest_Event` | owner | `{type: "session", active, slot?, meteors?, …}` \| `{type: "spawn", meteors}` | HarvestService | HarvestController |
| `Expedition_State` | rift members | `{phase: "forming", endsAt, members, max}` \| `RiftRules.publicState` (≤ 2 Hz) | RiftService | RiftHud |
| `Expedition_Event` | rift member | `{kind: "summary" \| "knockback" \| "detached" \| "error", …}` | RiftService | RiftHud |
| `Event_Notify` | owner / all | `{kind, …}`; owner: `hint, summary, surge, surgeCap, sync, task`; all: `incoming, started, stage, meteors, ended, gone` | WorldEventService | EventClient |
| `Social_Notify` | owner | `{kind: "reaction" \| "visitor" \| "visiting", …}` | SocialService | EventHud |
| `Store_Notify` | owner | `{kind: "passGranted" \| "productGranted" \| "cancelled", …}` | MonetizationService | StoreClient |
| `Store_Celebration` | all | `{slot, ownerUserId, ownerName, seed, duration}` | MonetizationService | CosmeticsFX |

Replicated state that is **not** a remote (read-only for clients, documented in §7–9): `PF_World.Planets.Slot_n`
attributes, `ReplicatedStorage.PF_WorldEvents`, `PF_Social`, `PF_Harvest`, rift arenas under `PF_Rifts`.

### 2.3 ResultCodes (`Contracts/ResultCodes.luau`) [NEW file] — [D-3]
Proposed rule: codes are strings. Two tiers:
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
- Rate: `RATE_LIMITED` reply each time; warnings throttled to one per player+remote per 10 s. **Proposed:** keep (no silent drop).
- Shape: payload must be a table; ≤ 16 keys in total, depth ≤ 2, key length ≤ 32, strings ≤ 64, numbers finite.
- `requestId` invalid → dropped without a reply (nothing to echo).
- Profile-loaded and id-exists checks are done by handlers (`NOT_READY`, `INVALID_PAYLOAD` / `UNKNOWN_*`). **Proposed:** keep in handlers; an optional `requireReady = true` flag on `bind` may centralize it later.
- Handler error → `INTERNAL_ERROR`, logged with the remote name.
- **Proposed [NEW]:** move `Travel_Warp` / `Character_Recover` onto RemoteGuard (the CharacterService header already says "replaced by Net/RemoteGuard in M0"), keeping their cooldowns inside the handler.

## 3. Module APIs that cross ownership boundaries (current)
### 3.1 Shared (pure, both read)
```lua
WorldLayout.STATION_CENTER, .PLANET_RADIUS (160), .ORBIT_RADIUS (1100), .ACTIVE_SLOTS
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
```
### 3.3 Server services (A exposes)
```lua
CharacterService:WarpTo(player, "station" | slot): ResultCode · :PlaceCharacter(player, target) · :GetSpawnTarget(player)   -- §6
WorldService (builds PF_World; slot models at Workspace.PF_World.Planets.Slot_<n>)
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
**Proposed:** formation ids in `FormationRegistry` are the visual ids; every formation must have a builder in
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
	quests = QuestRules.reconcile(...),                           -- §11
}
```
Rules (unchanged in spirit from v1.0): `slot` and `ownerUserId` are not persisted · `Migrations` steps are pure and never
edited once shipped · reconcile fills defaults, repairs malformed values and **keeps unknown-but-valid ids** ·
`schemaVersion > CURRENT_VERSION` → read-only session, no saves (`FUTURE_SCHEMA`).

## 5. What M0 becomes if this is accepted
| Task | New scope |
|---|---|
| B-0.1 | Add `Contracts/Types`, `Remotes` (the §2 tables as data), `ResultCodes` (§2.3), `Version` (§0). No behaviour change. |
| B-0.2 | Add `Util/Trove` and `Util/Seed` (unused by existing code); `Util/Validate` = RemoteGuard's pure validators, re-exported by RemoteGuard [D-7]. |
| B-0.3 | Add `Net` (eager creation from `Contracts/Remotes`, `Net.get`); RemoteGuard reads rates from the contract; CharacterService remotes move onto RemoteGuard. |
| B-0.4 | Add `Contract.spec`: every remote created at runtime is in the table, every client error-text key is a listed code, every FormationRegistry id has a FormationArt builder, Types/Version consistent; specs for Validate/Seed/Trove. |
| B-0.5 | Done. |
| A-0.1 | Done; add one assert (all slot centres have Y > 0). |
| A-0.2 | Done. |
| A-0.3 | Dropped (see §3.6). |
Exit criteria unchanged: Play shows 0 errors, the full suite passes (150 + new cases), `PF_Remotes` contains every name in §2.
