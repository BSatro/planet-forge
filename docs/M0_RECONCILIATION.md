# M0 reconciliation — INTERFACES.md v1 (§1–4) vs the code in the place

Date: 2026-11-24 · Source: `src/` + `tests/` as extracted from `place/planet-forge.rbxl` (saved 2026-11-24 18:54) · Status: **decided 2026-11-24**: D-1 option (a); D-2…D-9 with the defaults in `docs/INTERFACES_v2_PROPOSAL.md` (now INTERFACES.md v2.0)

## Why this document exists
M0 (TASKS.md) was written on 2026-11-20 for an empty place. Phases 1–10 have since shipped a working game whose
code follows the *later* contract sections (INTERFACES §6–11, v1.1–v1.11), not the v1.0 sections §1–4, which are
still marked "specified, not yet implemented". Implementing B-0.x / A-0.x literally "exactly as INTERFACES.md §1–4"
would add a second, parallel networking/data layer or overwrite working code, and would break the 150-case suite.
Nothing has been changed in code. This document lists what exists, what is missing and where the two disagree.

## 1. Task-by-task status

| Task | Contract says | Code today | Status |
|---|---|---|---|
| B-0.1 `Contracts/Types` | `PublicPlanetState`, `PrivateState`, `MeteorDTO`… | No `Contracts/` folder. Real shapes: profile (ProfileSchema v2), planet slot attributes (§7, `PlanetVisualContract`), `Harvest_Event` payloads | **Missing; contract shapes are obsolete** |
| B-0.1 `Contracts/Remotes` | Table of 11 C→S + 10 S→C remotes with rates | 33 remotes (21 C→S, 12 S→C), created lazily by each service; rates in `src/server/Config/NetConfig.luau` | **Missing; names differ (see §2)** |
| B-0.1 `Contracts/ResultCodes` | 13 codes | ~100 distinct string codes returned by handlers (`NO_PLANET`, `COOLDOWN`, `BUSY_HARVESTING`, `STALE_REVISION`…), plus `INTERNAL_ERROR` / `FAILED` from RemoteGuard | **Missing; vocabulary diverged** |
| B-0.1 `Contracts/Version` | `CONTRACT_VERSION = 1`, `SCHEMA_VERSION = 1` | Contract log is at v1.11; `ProfileSchema.CURRENT_VERSION = 2`; `NetConfig.SNAPSHOT_VERSION = 1` | **Missing; numbers disagree** |
| B-0.2 `Util/Signal` | — | `src/shared/Util/Signal.luau` (+ `TableUtil`) | **Exists** |
| B-0.2 `Util/Trove` | cleanup helper | none (modules clean up by hand) | Missing |
| B-0.2 `Util/Validate` | payload validators | pure validators live in `RemoteGuard` (`isFiniteNumber`, `isInt`, `isRequestId`, `checkPayload`) | **Exists under another name** |
| B-0.2 `Util/Seed` | `Seed.derive(seed, salt): Random` | none; 19 modules call `Random.new(...)` directly (e.g. FormationArt, PlanetDecorator, PlanetBuilder, RiftLayout) | Missing |
| B-0.3 `Net` | creates remotes from the contract at boot; `Net.get` 10 s timeout; `Net.onRequest` | no `Net` module. Server: `RemoteGuard.getRemote/bind` (lazy). `CharacterService` creates its own 4 remotes + `Fx_Play`. Client: `WaitForChild("PF_Remotes", 15/30)` | **Missing** |
| B-0.3 `RemoteGuard` | data-loaded → rate limit (silent drop after 3×burst) → shape + def-id check → pcall → `INTERNAL` | `src/server/Net/RemoteGuard.luau`: rate limit → shape → requestId → pcall. No data-loaded step, no silent drop, def-id checks are done in each handler, error code `INTERNAL_ERROR` | **Exists, semantics differ (see §3)** |
| B-0.4 `TestRunner` + specs | clone-before-require, describe/it/expect; specs for Validate, RemoteGuard, contract self-check | `tests/TestRunner.luau` (fresh `loadstring` require). RemoteGuard covered in `Backend.spec`. **150 `it` cases across 14 specs** (counted statically). No contract self-check (no contract to check) | **Exists; self-check missing** |
| B-0.5 `Main.server.luau` | Init → Start, errors isolated | 19 services in a fixed order, pcall per require/Init/Start | **Done** |
| A-0.1 `WorldLayout` + spec | 8 distinct slots, no overlap, all above Y = 0 | `src/shared/Config/WorldLayout.luau` (contract API + more); `World.spec` checks 8 evenly spaced slots and non-overlapping gravity fields. Y > 0 is not asserted explicitly (true: station at Y = 3000) | **Done** (one assert could be added) |
| A-0.2 `Main.client.luau` + controllers with Init/Start | | Exists. Uses `module.init(deps)` with dependency injection, each subsystem in its own `task.spawn` + `pcall`, PlanetLabUI fallback if the UI fails. No Init/Start split | **Done, different pattern** |
| A-0.3 `VisualRegistry` / `IconRegistry` | `vis_*` / `ico_*` → asset, unit test def ↔ registry | Replaced by `FormationRegistry` (ids → placement data) + `FormationArt` (builders) + `PF_Assets`; icons are procedural (`UI/Kit/Icons`, no image assets). No `vis_`/`ico_` ids anywhere | **Superseded by a different design** |

## 2. Remote names: contract v1.0 → what ships

| Contract v1.0 | In code | Note |
|---|---|---|
| `Planet_Claim` | — | Slots are allocated automatically on join (`SlotAllocator`, `PlanetSlotService`) |
| `Travel_Warp`, `Character_Recover`, `Travel_Transition`, `Action_Result`, `Fx_Play` | same names | Created by `CharacterService` (v1.1/v1.2); `Fx_Play` payload changed in v1.2 |
| `Harvest_Collect` | `Harvest_Enter/Charge/Fire/Exit` + `Harvest_Event` | Cosmic Core Hunt redesign |
| `Dna_Experiment`, `Evolution_Apply`, `Planet_Customize` | `Evolution_React`, `Evolution_Commit`, `Evolution_Cosmetic` | DNA v2 (Water/Life/CosmicEnergy/Temperature) |
| `Upgrade_Buy` | `Economy_PurchaseUpgrade` (+ `Economy_SellMaterial`) | |
| `Expedition_Start/Claim` | `Expedition_Start/Claim/Action` + `Expedition_State/Event` | Cosmic Rifts (§8) |
| `Settings_Update` | — | Open as J-4.5 |
| `State_Snapshot` / `State_Patch` | `Profile_Snapshot` (whole snapshot, throttled 0.25 s) + `Profile_RequestSnapshot` | No patch stream |
| `Planet_AllStates` / `Planet_StateChanged` | slot attributes on `PF_World.Planets.Slot_n` (§7) + `Planet_Transformation` | |
| `Meteor_Spawned` / `Meteor_Removed` | `Harvest_Event` | |
| `Discovery_Unlocked`, `Notify` | per-domain `*_Notify` (`Event_`, `Social_`, `Store_`) | |
| — | `Event_Action`, `Event_Dev`, `Social_Action`, `Store_Action`, `Store_Celebration`, `Quest_Action`, `Dev_Command` | §9–11, monetization, dev tools |

## 3. RemoteGuard: contract vs code
| Check | Contract §2 | Code |
|---|---|---|
| Order | data loaded → rate → shape/ids → handler | rate → shape → requestId → handler |
| Data not loaded | `DATA_NOT_LOADED` centrally | handlers return `NOT_READY` themselves (about 25 places) |
| Rate limit | `RATE_LIMITED`, silent drop after 3 × burst | `RATE_LIMITED` reply every time, warning throttled to 1 per 10 s |
| Payload | string ≤ 64, table length ≤ 8 | string ≤ 64, ≤ 16 keys total, depth ≤ 2, key length ≤ 32 |
| Ids exist in defs | central | per handler (`RemoteGuard.isId` = `ItemCatalog.isValidIdString` + catalog lookups) |
| Handler error | `INTERNAL` | `INTERNAL_ERROR` |
| Handler signature | `(player, payload) -> (ResultCode, table?)` | `(player, payload) -> (ok: boolean, code: string?, data?)`; nil code → `OK` / `FAILED` |
| Bad requestId | — | dropped silently (no reply possible) |

## 4. Persisted data
Contract §4 (schema v1: `currencies {matter, energy}`, `elements`, `branchAffinity` with verdant/oceanic/…, `features {uid, anchorSeed}`)
does not match `src/server/Data/ProfileSchema.luau` (schema **v2**: `currencies` Credits/CosmicEnergy, `materials`,
`planet.dna {T,W,L,C}`, `branch` Living/Frozen/Volcanic/Crystal, `formations`, `reactions`, `quests`, `purchases`).
Production DataStores are **not active** (D1 prepared, not active), so no live player data depends on either shape yet.

## 5. Decisions needed (H) — nothing in M0 should be implemented before D-1
> **Decided 2026-11-24 (project owner):** D-1 = (a) re-baseline. D-2…D-9 = the defaults drafted in `docs/INTERFACES_v2_PROPOSAL.md`, applied as INTERFACES.md v2.0.
- **D-1 Source of truth.** (a) *Re-baseline:* rewrite INTERFACES §1–4 to describe the shipped protocol and bump the contract to v2.0 (recommended: no gameplay code changes). (b) *Migrate the code* to v1.0 §1–4 (renames ~30 remotes, schema, every client consumer; weeks of work, high risk). (c) *Hybrid:* keep the shipped names but add the v1.0 infrastructure (contract table, ResultCodes registry, Net, Version).
- **D-2 Remote registry.** Should a joint `Contracts/Remotes.luau` become the single list of remote names + directions + rates (moving rates out of `NetConfig`, which is B-owned today), with a self-check spec that every remote created at runtime is listed?
- **D-3 ResultCodes.** Freeze the codes that clients actually branch on into `Contracts/ResultCodes.luau` and allow others as "detail" strings? Rename `INTERNAL_ERROR` → `INTERNAL` (breaking for any client code that checks it) or amend the contract?
- **D-4 RemoteGuard semantics.** Add a central data-loaded check (`DATA_NOT_LOADED` vs today's per-handler `NOT_READY`)? Silent drop after 3 × burst? Keep the 16-key / depth-2 payload limits or the contract's "table length ≤ 8"?
- **D-5 `Net` module.** Create all remotes eagerly at boot from the registry and give clients `Net.get` with a 10 s timeout (today 15–30 s `WaitForChild`)? `CharacterService` would then stop creating its own remotes.
- **D-6 `Seed`.** Add `Util/Seed` for new code only, or migrate the 19 `Random.new` sites? Migrating changes the random streams, so **existing planets would look different** (FormationArt / PlanetDecorator props, PlanetBuilder craters, RiftLayout arenas).
- **D-7 `Trove` / `Validate`.** Add `Trove` (new, unused at first)? Move RemoteGuard's pure validators into `Util/Validate` (RemoteGuard keeps re-exporting them so callers don't change)?
- **D-8 Registries (A-0.3).** Drop `VisualRegistry`/`IconRegistry` from M0 in favour of the shipped `FormationRegistry` + procedural `Icons`, or still introduce `vis_*`/`ico_*` ids?
- **D-9 Versions.** After D-1: `CONTRACT_VERSION` = 2 (re-baseline) or stays 1; `SCHEMA_VERSION` = 2 to match `ProfileSchema`.

## 6. Also blocking
- **`CLAUDE.md` is not in the repo.** INTERFACES.md says contract changes follow "CLAUDE.md §2.8", and TASKS Phase 0 says it was drafted. Please add it (or say where it is).
- **Running the suite needs Studio.** `TestRunner.run()` executes inside Studio. The code has to be synced there first with `rojo serve` + the plugin, into the **local** copy only (TASKS M0.0c). Until then, 150/150 is a static count of `it` cases, not a run.
- **Place file name.** The local copy is `place/planet-forge.rbxl` (binary); a recent prompt mentions `planet-forge.rbxlx`. Rojo works with either; confirm which one is canonical.
