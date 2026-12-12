# TASKS.md — work queue

Legend: `[ ]` todo · `[~]` in progress · `[x]` done · `(H)` needs the human (not Claude)

## Phase 0 — Architecture (this phase)
- [x] Read-only inspection of the place and the MCP capabilities (2026-11-20)
- [x] PROJECT_SPEC.md, INTERFACES.md, CLAUDE.md, TASKS.md, CHANGELOG.md drafted
- [ ] (H) Both developers review and accept the contracts (INTERFACES.md v1)
- [ ] (H) Decide U-1…U-8 in CHANGELOG.md "Open decisions"

## Human setup (blocking M0 with Rojo)
- [ ] (H) Create a private GitHub repo `planet-forge` and commit these 5 docs
- [ ] (H) Install Rokit (or Aftman) + Rojo 7 + the Rojo Studio plugin on both machines
- [ ] (H) Save a local copy of the place (File > Save to File) for Rojo sync. Don't sync into the published place.
- [ ] (H) Game Settings: set Max Players to 8 (publishing setting, so the human does it)
- [ ] (H) In the Claude desktop app, connect the repo folder ("Add folder") so Claude can edit files directly

## M0 — Skeleton
Repo bootstrap (2026-11-24, see CHANGELOG)
- [x] M0.0a `default.project.json` (Rojo 7.5.1 via rokit.toml): code containers only; every other instance stays place-owned
- [x] M0.0b Extracted all 163 scripts from `place/planet-forge.rbxl` (saved 2026-11-24 18:54) into `src/` + `tests/`, verified byte-for-byte
- [ ] (H) M0.0c First `rojo serve` + Studio plugin Connect against the **local** place copy: the initial diff should show 0 changes. Then commit
- [ ] (H) M0.0d Export `ReplicatedStorage.PF_Assets` to `assets/*.rbxm` (ADR-002) — still place-owned for now
- [x] M0.0e Reconcile B-0.x / A-0.x with the code that already exists → `docs/M0_RECONCILIATION.md` (2026-11-24). Already done in code: B-0.5, A-0.1, A-0.2; partly: B-0.2 (Signal), B-0.3 (RemoteGuard), B-0.4 (TestRunner); superseded: A-0.3
- [x] M0.0h Draft contract v2.0 for D-1 option (a): `docs/INTERFACES_v2_PROPOSAL.md` (2026-11-24) — §1–4 rewritten to the shipped protocol (33 remotes, rates, result-code tiers, schema v2) + the new M0 scope. Verified against `src/` (remote names both ways, rates vs NetConfig)
- [x] M0.0f D-1…D-9 decided 2026-11-24 by the project owner: D-1 = (a) re-baseline; D-2…D-9 = the drafted defaults. Contract v2.0 applied to INTERFACES.md §0–4 (+ §5 row). M0 scope below follows v2.0 (INTERFACES_v2_PROPOSAL §5)
- [ ] (H) M0.0g Add `CLAUDE.md` to the repo (INTERFACES.md refers to its §2.8 contract-change rule)
Developer B (scope = INTERFACES v2.0; items marked [NEW] there)
- [ ] B-0.1 Add `Contracts/Types`, `Remotes` (the §2 tables as data), `ResultCodes` (§2.3), `Version` (§0). No behaviour change
- [ ] B-0.2 Add `Util/Trove` and `Util/Seed` (unused by existing code); `Util/Validate` = RemoteGuard's pure validators, re-exported by RemoteGuard [D-7]. `Signal` already exists
- [ ] B-0.3 Add `Net` (eager creation from `Contracts/Remotes`, `Net.get`); RemoteGuard reads rates from the contract; `Travel_Warp`/`Character_Recover` move onto RemoteGuard
- [ ] B-0.4 Add `Contract.spec` (every runtime remote is in the table, every client error-text key is a listed code, every FormationRegistry id has a FormationArt builder, Types/Version consistent) + specs for Validate/Seed/Trove. TestRunner already exists
- [x] B-0.5 `Main.server.luau` boot (Init → Start, with errors isolated per service): already in code (M0.0e)
Developer A
- [x] A-0.1 `WorldLayout` + spec (`World.spec`); the "all slot centres above Y = 0" assert was added 2026-11-27
- [x] A-0.2 `Main.client.luau` boot with `module.init(deps)` per subsystem: already in code (M0.0e)
- [x] A-0.3 Dropped by contract v2.0 §3.6 (D-8): no `VisualRegistry`/`IconRegistry`; formation ids are the visual ids, icons are procedural
Exit: Play shows 0 errors; the full suite passes (150 + new cases); `PF_Remotes` contains every name in INTERFACES §2.

## P0 surgical hotfix (2026-11-24, see CHANGELOG) — local place copy only, not published
- [x] H-1 Space backdrop: nebula / galaxy / key-light glow spheres removed (`SpaceBackdrop`); stars, shooting stars, gas giant, distant world, belt and dust kept; old objects cleaned on rebuild
- [x] H-2 Harvester reticle: status + reload bar placed inside the safe area, away from FIRE / NEXT / EXIT / info panel (`HarvestHUD`); aim point untouched
- [x] H-3 Mobile landscape: compact objective card + "Discoveries" popover, action dock kept between the touch controls (`Hud`)
- [x] H-4 Studio tests at 1920×1080, 1280×720, 844×390, 740×360; suite 149/150 on the local copy (D1's GameId/PlaceId assertion needs the published place; the rest of D1 passes)
- [ ] (H) H-5 Check on a real phone (notch / safe area, thumb reach), then decide whether to sync into the published place and publish
- [ ] H-6 Pre-existing, not touched: in the 844×390 / 740×360 layouts `SprintButton` overlaps `JumpButton` and sits 7 px below the bottom edge
- [ ] H-7 Reticle reload bar not yet exercised on a phone resolution; 9 of the 12 meteor variants not viewed live (all 12 covered by `MeteorV2.spec`)
- [x] H-8 2026-11-27: superseded in the Studio place: SpaceBackdrop / HarvestHUD / Hud there carry their own "P0 2026-11-27" versions (plus SprintButton, UIRoot, SurfaceSkin, EventHud). The repo now mirrors the place; the 11-24 local-file versions are kept in `Claude outputs/superseded-2026-11-24/`

## Spawn & hub rework (2026-11-27, see CHANGELOG) — worked in the Studio place (Team Create), saved as version 183, not published
- [x] R-1 Planet-first spawn: join, death and "respawn" load the character on the player's OWN planet (`CharacterService`, own slot via `PlanetSlotService`, lazy); THE FORGE hub only without a slot; "recover" returns to the world the player is in; `SpawnOverride` (rifts) still wins
- [x] R-2 `Slot_n.SpawnPoint` is a `SpawnLocation` (Enabled = true, set as `Player.RespawnLocation` before every load) at the exact deterministic `WorldLayout.getPlanetSpawn(slot)`; spawn area verified clear of solid detail
- [x] R-3 THE FORGE as a spaceship hangar: Neon 455 → 0 parts (steel / gunmetal / diamond-plate, painted markings), hangar frame (8 light masts + truss, warm SpotLights), COSMIC STORE signage; deck / dock / pad geometry unchanged
- [x] R-4 Social points: RIFT CREW board over the portal (players in the hub + forming crew) + "meet here" muster ring; PLANET REGISTRY board + owner tags on the hologram (`HubService`, pure texts in `PF_Shared/Hub/HubRules` + `Hub.spec`)
- [x] R-5 Hub-only hangar grade on the client (`HubAmbience`, `Lighting.PF_HubGrade`); planets keep the night look; no global Lighting writes
- [x] R-6 Studio checks: compile 167/0, require sweep 79/79, specs 156/156, Play T1–T10 (spawn, warps both ways, recover, death, SpawnOverride, no-slot fallback, boards, rift crew lobby), console clean
- [ ] R-7 "After" screenshots of the hub — Studio's 3D viewport stopped rendering mid-session (2D UI still rendered); retake once Studio renders again
- [ ] (H) R-8 Confirm: death anywhere (also in the hub) respawns on the own planet; "recover" stays in the current world
- [ ] (H) R-9 Two-player check (Test > Clients and Servers): see each other in the hub, crew board lists both, registry shows two owners
- [ ] (H) R-10 Publish when happy (Claude saves versions, never publishes)

## Retention & engagement #1 + #2 (2026-11-30, see CHANGELOG) — Studio place (Team Create), checkpoint version 190, saved as version 195, not published
- [x] RE-0 Drift re-sync before editing: 9 place scripts newer than the repo (sky / space backdrop, harvest, client Main, new `PlanetImpostors`, `SpaceSkyConfig`, `SpaceSky.spec`) pulled byte-exact into the repo; the 13 files this change touches were identical to the repo
- [x] RE-1 **#1 Daily login streak** (INTERFACES §11.1): pure `PF_Shared/Quests/LoginStreak` (UTC days, +1 / reset on a gap, never backwards, 14-day track then cycles), `profile.login` (additive, reconcile), claim via `Quest_Action "streak"` (server-only grant, reason `Streak`), unclaimed day auto-paid at the next day, day 1/3/7/14 rewards as specified + cosmetics `Ring_Devoted` (day 7) / `Atmosphere_Starlit` (day 14), duplicate → +300 credits; streak card + 14-day track + Claim in the Quests panel, "Daily reward ready" toast, dock badge +1
- [x] RE-2 **#2 Quest rewards & visibility** (INTERFACES §11): 6 daily + 6 weekly per period (still `QuestRules.pick`, deterministic), new metrics matter / rare / hub / stage (`CharacterService.Warped`), quest rewards may carry materials / catalysts (one transaction), 4 starter quests (period `once`: first capture / reaction / stage-up / rift) seeded from what the profile already did; claim toast lists items; telemetry labels `Starter - id` and `Streak` = TimedReward
- [x] RE-3 Tests: `Streak.spec` (6, new) + `Quests.spec` (+2 → 9); full suite 17 specs **172/172**; compile 172 scripts / 0 errors; require sweep **81/81** in a running server
- [x] RE-4 Play (mock store): streak advance on join, claim once (ALREADY_CLAIMED after), next day +1, auto-pay of a forgotten day (incl. FrostSeed), gap reset, day 7 cosmetic + equip, duplicate path, day 14 cosmetic, save → stored JSON → reconcile keeps `login` / `quests.once` / cosmetics; quests: real warp to THE FORGE → hub, capture → capture / matter / rare, stage-up → starter; claims grant credits + XP + CosmicCatalyst; UI claim buttons, toasts, badge, panel screenshots; console: no new errors
- [x] RE-5 Owner confirmed the decisions (2026-11-30, #3 prompt): reward values, cycle after day 14, retroactive starters (no players yet) and the economy stay; **changed: an unclaimed streak reward is now LOST at the end of its day** (no auto-payout) — done in BA-2
- [x] RE-6 Week Warrior badge wired with the day-7 streak payout (feature #3, see BA-1)
- [ ] RE-7 Features #4–#10 of the retention set: waiting for the owner's per-feature prompts
- [ ] (H) RE-8 Publish when happy (Claude saves versions, never publishes)

## Retention & engagement #3 Roblox badges (2026-11-30, see CHANGELOG) — Studio place (Team Create), saved as version 197, not published
- [x] BA-0 Drift check before editing: all 172 place scripts byte-identical to the repo (no other session changed anything)
- [x] BA-1 **Badges** (INTERFACES §12): `PF_Shared/Config/BadgesConfig` (7 badges, ids **0** until the owner creates them, pure conditions + `due` + reconcile), server `AchievementService` (no remotes; AwardBadge in pcall, `profile.badgesAwarded[id]` guard, `badgesEarned` for event badges, retry on failure, re-check on load): First World Forged / Terraformer / Advanced World (stage 1 / 3 / 4), Rift Master (completed rift), Solar Survivor (60 s on a planet during an active storm), Cosmic Collector (15 Codex discoveries), Week Warrior (with the day-7 streak payout); telemetry `BadgeEarned`
- [x] BA-2 Streak rule change (owner): unclaimed login-streak reward is lost at 00:00 UTC; panel shows "expires in …", toast says "before 00:00 UTC"
- [x] BA-3 Tests: `Badges.spec` (4, new), `Streak.spec` AUTO → LOST; full suite 18 specs **176/176**; compile 175 scripts / 0 errors; require sweep **83/83** in a running server
- [x] BA-4 Play (mock badge backend, test ids): placeholder ids → 0 BadgeService calls after a real stage-up; ids set → retroactive award; stage 3/4; Rift Master via `RecordExpedition`; Cosmic Collector at 15 (not 14) via a real reaction; Week Warrior with a real day-7 claim; Solar Survivor in a real storm (timer paused at THE FORGE, awarded at 60 s); failed call retried; no repeat calls; telemetry; save → stored JSON keeps both maps; streak "lost" live; console: no new errors
- [ ] (H) BA-5 Owner: create the 7 badges on Creator Hub (Badges → Create Badge, names as in INTERFACES §12) and send the ids; Claude pastes them into `BadgesConfig` (until then nothing is awarded or shown)
- [ ] BA-6 After the ids are in: one check in a live private test server that a real badge is awarded (Studio cannot award real badges reliably) — see Q-7.8a for the private test experience
- [ ] (H) BA-7 Publish when happy (Claude saves versions, never publishes)

## Global leaderboards (2026-12-01, see CHANGELOG) — Studio place (Team Create), saved as version 203, not published
- [x] LB-0 Drift check before editing: 4 client visual scripts had been edited directly in the place on 2026-12-01 ("Project Ascension": MeteorVisuals, FormationArt, PlanetDecorator, CosmeticsFX) and were pulled byte-exact into the repo; the other 171 scripts matched
- [x] LB-1 **LeaderboardService** + `LeaderboardConfig` + `MockOrderedDataStore` (INTERFACES §13): OrderedDataStores `LB_PlanetStage` (highest stage ever), `LB_Reactions` (Codex discoveries), `LB_Credits` (`stats.creditsEarned`); server values only; writes only when a value grew, after committed changes / session end, ≤ 1 per 60 s per player per board (credits ≤ 1 per 5 min online), UpdateAsync never lowers, budget check, retry; reads cached 60 s per server (top 100, own rank inside it); unavailable store → last list / in-server players, logged once
- [x] LB-2 Remotes `LB_Request` (rate 3 / 0.5) → `LB_Response` (top 10 + own row, source live / mock / stale / unavailable)
- [x] LB-3 **LeaderboardPanel**: tabs Planet Stage | Reactions | Credits, top 10 with gold / silver / bronze, own row highlighted (YOU) + own-rank card; refresh on open / tab change only; dock "Ranks" (podium icon), hotkey G, "View leaderboards" prompt at THE FORGE's Planet Registry board (panels may export `init()`, run by UIController at registration)
- [x] LB-4 Tests: `Leaderboard.spec` (5, new); full suite 19 specs **181/181**; compile 180 scripts / 0 errors; require sweep **86/86** in a running server
- [x] LB-5 Play (mock store): real reactions → one coalesced write per board; growth inside 60 s waits, then written; credits wait 5 min; session end writes credits; top 10 + own rank on all three boards; cache (no second read within a minute); store failure → stale list / in-server players, recovery after 15 s; rate limit and invalid key; tied viewer shown in their rank group; dock button and hub prompt open the panel (screenshots); console: no new errors
- [ ] LB-6 Live check in the private test experience with real OrderedDataStores (with Q-7.8): two accounts, two servers, entries visible across servers, budget never exhausted

## Co-op Harvest Session (2026-12-01, see CHANGELOG) — Studio place (Team Create), saved as version 205, not published
- [x] CO-0 Drift check before editing: all 178 scripts in the place matched the repo (collaborators BortzPortami and CysioToSzefu in Team Create; every push base-hash guarded)
- [x] CO-1 **Shared stream** (`HarvestSessionCore`): sessions on the same slot share one stream (meteors / issued / claimed / children / spawn bookkeeping); the first session hosts and spawns, followers get every spec in their own outbox; late joiners get the live stream; host leaves → a follower takes over; tutorial stays solo and joins when it completes; per-slot planet context (`SetSlotContext`)
- [x] CO-2 **Capture removal**: any capture claims the meteor (and its cancelled fragments) for the whole stream; peers get `Harvest_Event {type="removed", ids}`; a second claim is `ALREADY_CLAIMED`; a failed reward (Unclaim) gives it back to everyone. Reload, charge, focus, capture cap and aim/timing verification stay per player (HarvestRules)
- [x] CO-3 **Rewards**: only the shooter, through `EconomyService:RewardHarvest` (multiplier capped at `EconomyConfig.HARVEST.MAX_MULTIPLIER`)
- [x] CO-4 **Sync bonus**: `HarvestConfig.COOP_SYNC_WINDOW = 1.5` s, `COOP_SYNC_MULTIPLIER = 1.25`; captures by different players with fireTimes within the window: the later capture carries ×1.25, the earlier one gets the difference as a materials top-up (`{type="sync"}`), once per capture
- [x] CO-5 **Entry + travel**: `Harvest_Enter` picks the nearest harvester in reach whose planet owner is on the server (own or visited; `HARVESTER_FULL` at 4 operators; tutorial only at home); visitors leave with `owner_left` when the owner leaves; `Travel_Warp` to another player's slot needs that owner on the server (`NO_OWNER`), arrival = existing pad logic
- [x] CO-6 **HUD**: crew strip "CO-OP <names>" in the harvester panel (+ "· <owner>'s planet" when visiting), from `{type="crew"}` (sessions on the slot, sent on change); co-op notice on entering a visited planet; "SYNC x1.25 with …" on the capture flash; prompt enabled on every harvester whose owner is on the server
- [x] CO-7 Tests: `CoopHarvest.spec` (10, new); full suite 20 specs **201/201**; compile 156 modules / 0 errors; require sweep **86/86**
- [x] CO-8 Play (one real player + a simulated server-side peer through the Studio hook): same stream (shared tables, same ids on the client), peer capture removed the meteor from the player's client in 0.17 s, sync both ways (player ×1.25 = 2.0 on Plasma/good with "Co-op Test Pilot"; player's earlier capture topped up +1 with the client notice), crew strip shown and cleared (screenshot), `Travel_Warp` to an unowned slot → `NO_OWNER`; console: no new errors
- [x] CO-10 2026-12-02 owner decision (Friend Planet Visits): visits are fully read-only → co-op harvesting switched OFF (`HarvestConfig.COOP.ENABLED = false`); the shared-stream code and CoopHarvest.spec stay (core option `coop = true`)
- [ ] CO-9 (on hold while co-op is off) Two-real-player check (Studio "Test → Clients and Servers" with 2 players, or a private server): visitor warps to the owner's planet, enters the console, both shoot the same stream, owner leaves → visitor gets "owner_left"; also watch the shooter's "SYNC x1.25" flash on screen (the server result was verified, the on-screen flash text was not driven by real input)
- [ ] (H) LB-7 Publish when happy (Claude saves versions, never publishes)

## Phase 1 — Spherical planet prototype (done 2026-11-20, see CHANGELOG)
- [x] A-1.1 Gravity controller (ADR-004 accepted): walk, jump and the poles verified numerically through MCP
- [x] A-1.2 Camera with parallel-transported up, plus orbit view
- [x] Spawn, respawn and recovery (CharacterService); warp pads; debug panel; PlanetBuilder; 9 unit tests
- [ ] (H) **Manual check by a human**: play on PC and check the camera feel. Open the Device Emulator (phone) and check the
      thumbstick and jump button. Run Test > Clients and Servers with 2 players and watch each other on the lower hemisphere.
- [ ] A-1.3 Gamepad test (right stick camera, ButtonY orbit)
- [ ] A-1.4 Step-up onto small boulders (currently they block; decide whether ≤2-stud boulders should be walk-over)
- [ ] A-1.5 Camera: pull-in on collision is instant; add a smooth return

## Phase 2 — Visual foundation (2026-11-21, see CHANGELOG)
- [x] 8 barren planets with LOD split, metadata, spawn points and labels; THE FORGE; teleport network; lighting; client backdrop
- [ ] (H) **File > Save** the place. All Phase 1–2 code exists only inside the place, and no repo is connected yet.
- [x] A-2.1 (done 2026-11-21, measured: camera exactly behind the character on arrival, ≤0.3° rotation during fade-in) **Fix "camera jumps after arrival"**: add `CameraController.snapBehind()` (align `ref` to the new up instantly and set yaw so the
      camera is behind the root's LookVector) and `GravityController.resetFacing()` (facing = root.CFrame.LookVector). Call both from
      TravelFX on `Travel_Transition{phase="in"}` while the screen is still white.
- [x] A-2.2 (superseded 2026-11-24 by P0 hotfix H-1: the glow balls were removed, not replaced; particle clouds would be a new task) (images uploaded; SkyActivator switches automatically once moderation approves them; then check Up/Dn orientation and seams) **Fix "nebulae look like balls"**: replace the glow balls in the camera-locked shell with ParticleEmitters (bundled
      smoke texture, LockedToPart = true, large sizes, Rate = count/Lifetime). Particles are made for soft clouds. Keep the shell within 1400 studs.
- [ ] A-2.3 Smooth planet horizon: the Ball tessellation shows as a polygonal horizon at player height. Option: a high-poly sphere MeshPart
      uploaded by the team (owned asset) as the visual layer, with the Ball kept as invisible exact collision.
- [ ] A-2.4 Decide whether ≤2-stud boulders should be walk-over instead of blocking (carried over from A-1.4).
- [ ] A-2.5 Device Simulator check on a phone, after fixing the orientation call (only call SetOrientationAsync after SetDeviceAsync on a phone).
- [ ] A-2.6 **Measure render distance on a real low-end phone**: are all 8 planets visible from the far side? If not, either shrink
      ORBIT_RADIUS (e.g. 750, which keeps the gravity fields 480+ apart) or add camera-locked impostors for far planets.
- [ ] J-2.7 Integration check with Developer B's new profile/dev-command scripts (seen in the console: `[PF][Profile] ... -> slot 1`).
      Confirm PlanetService writes `PFOwnerUserId`/`PFOwnerName` and the label/dock sign texts.

## Phase 10 — Planet scale rework (2026-11-23, see CHANGELOG)
- [x] S-10.1 ADR-014 revised: `PLANET_RADIUS = 160` (180 would overlap gravity fields at ORBIT_RADIUS 1100)
- [x] S-10.2 Real-scale props: virtual-sphere build + `ScaleTo` by tier; decorator props 0.62
- [x] S-10.3 `FormationDensity`: DNA-driven, bounded, deterministic counts + variety; contract unchanged (`spec.dna`)
- [x] S-10.4 Per-instance cost cuts (lean / satellite art), then ShallowOcean 5→4 and PlasmaFissures 3→2 sites; planet visuals inside the old budget (worst case +4682 parts / +5319 instances vs +4778 / +5328)
- [x] S-10.5 PlanetScale.spec (7 cases); full suite 150/150; compile 157/0; live walk, harvester capture, LOD
- [ ] (H) S-10.6 Decide on barren-detail streaming (total Workspace still ~10% over the old total because 4 `PlanetDetail` models stream in at the station): non-atomic streaming vs fewer craters
- [ ] (H) S-10.7 Slot 1: harvester straight across the pole from spawn — the direct walk crosses the return pad (pre-existing); approve the azimuth rule change
- [ ] S-10.8 Visual pass from the station and the surface on a focused Studio (station screenshot not possible from tooling); consider fading the atmosphere shell in near LOD

## Phase 9 — Controlled private test (2026-11-22, see QA doc "Private-test readiness pass")
- [x] P-9.1 Checkpoint version 126; identity + visibility verified (PRIVATE)
- [x] P-9.2 D1 prepared-not-active; dev commands on live need TEST_UNIVERSE_IDS; D1.spec updated
- [x] P-9.3 Skybox loader fixed (images Approved); store notice (I6); Cosmic Events gamepad focus (I3)
- [x] P-9.4 PF_PersistenceProbe (mock 12/12; refuses on the production universe)
- [ ] (H) P-9.5 Create the private test experience (Publish As → new experience), list it in TEST_UNIVERSE_IDS, set STUDIO_BACKEND="test" in that copy, enable Studio API access there, run the probe in test mode (expect 12 PASS)
- [ ] (H) P-9.6 Multiplayer plan M1–M12 with 2 then 8 clients
- [ ] (H) P-9.7 Visual check of the baked sky; rift final-phase playtest; device + gamepad pass
- [ ] (H) P-9.8 After P-9.5–9.7: owner confirms → activate production (one line) → D1.spec → save → owner publishes

## Phase 8 — Retention and content (2026-11-22, priority list from the automated session)
- [x] F-8.1 Skybox: native night sky default, single attempt for the baked images (no retry loop)
- [x] F-8.2 "Plugin icon" 125921838360800: not in the place (Studio plugin), nothing to fix in the game
- [x] F-8.3 Scene/performance analysis + far-LOD ring segments 96 → 64 per ringed planet (−17 % client parts with 7 developed planets)
- [ ] (H) Q-7.8a **Real DataStore test** needs a separate PRIVATE test experience (owner action):
      1. File → Publish to Roblox As… → *new* experience (e.g. "PLANET FORGE TEST"), keep it private
      2. Put its universe id in `DataConfig.TEST_UNIVERSE_IDS` and set `DataConfig.STUDIO_BACKEND = "test"` *in that copy only*
      3. Its Game Settings → Security → enable Studio Access to API Services (never on the production universe)
      4. Play: the console must say `environment=test … store=PF_TEST_Profiles_v1`. Then run Q-7.8: load/save/rejoin, slot allocation, migration (seed an old profile with the DataStore editor), shutdown save, a two-server session lock (published test experience, same account on 2 devices)
- [x] L-8.4 **Daily/weekly quests** (INTERFACES §11): config, pure rules + spec, QuestService, panel, notifier, badge, telemetry (2026-11-30: 6 + 6, item rewards, starter quests, login streak — RE-1 / RE-2)
- [ ] L-8.5 Friend planet visits + leaderboards (server leaderboards first; global OrderedDataStore boards after the real-DataStore test)
- [~] (H) L-8.6 Badges: wiring done 2026-11-30 (BA-1, ids in `BadgesConfig`, nothing awarded while 0); the owner still creates the badges on Creator Hub (BA-5)
- [ ] L-8.7 Co-op harvesting (`HarvestConfig.COOP.ENABLED`): wire + test (rifts are already co-op)
- [ ] L-8.8 Harvest expansions: the comet `redirect` behaviour and "Anomaly" targets are design-only today (no code yet)
- [ ] C-8.9 Future branches Astral / Void / Desert / Mechanical; C-8.10 music layer; C-8.11 wire the PF_Assets models + Transformation / Power_Up / Whoosh sounds
- [ ] Q-8.12 Device Simulator + real-device pass (Q-7.7); Q-8.13 add `Rift.spec` (RiftRules is the only untested rules module)

## Phase 7 — QA, security and release (2026-11-21, report: Claude Doc "PLANET FORGE — QA Audit & Release Checklist")
- [x] Q-7.1 Full audit: world, evolution, harvesting, rifts, events, interface, security, persistence, performance, monetization
- [x] Q-7.2 Fixed and retested D3–D7. Specs 109/109, compile check 141/0
- [x] Q-7.3 Analytics: TelemetryService (onboarding funnel, milestones, discoveries, Store funnel, Credits economy)
- [~] (H) Q-7.4 **D1:** production PREPARED, not active (`PRODUCTION_UNIVERSE_ID_PENDING = 10778085398`). Activate only after owner confirmation + Q-7.8 pass: set `PRODUCTION_UNIVERSE_IDS = { PRODUCTION_UNIVERSE_ID_PENDING }`, run D1.spec, save, publish
- [x] Q-7.5 **D2:** server size is 8 on Roblox (Open Cloud place read, 2026-11-22). Re-check: Creator Dashboard → Creations → PLANET FORGE → Places → start place → Access → Server Size = 8
- [ ] (H) Q-7.6 Multi-client pass (Studio Test → Clients and Servers, 2 then 8): own planets, home warp (D6), co-op rift, convergence, reactions, rejoin
- [ ] (H) Q-7.7 Real devices (low-end Android, iPhone, iPad, PC, gamepad): layout, controller navigation, MicroProfiler with 8 developed planets + an event
- [ ] (H) Q-7.8 Live DataStore pass in a separate private test experience (never production): leave/rejoin, shutdown, two-server session lock, crash recovery
- [ ] (H) Q-7.9 Create passes/products on Creator Hub, enter their IDs in MonetizationConfig, then repeat the purchase tests. Otherwise hide the Store until something is for sale (I6)
- [ ] Q-7.10 After a private publish: check the analytics dashboards (onboarding + Store funnels, custom events, economy)
- [ ] Q-7.11 Polish: Cosmic Events panel first controller selection (I3); skybox moderation (I2); human playtest of the rift final-phase sweepers (I5)

## Phase 6 — Cosmic world events + social (2026-11-21)
- [x] L-6.1 Meteor Shower, Solar Storm, Cosmic Convergence: config, pure rules, scheduler, server runtime, client mirror/HUD/panel
- [x] L-6.2 Visits, presence, reactions (abuse-protected), Planet Showcase camera, read-only Planets panel. No trading (needs scam protection + economy review)
- [x] L-6.3 Developer test mode (F3 strip, PF_EventHook, test-mode scaling) and the Developer A VFX guide (INTERFACES §9.1)
- [ ] A-6.4 Developer A: production effects via `EventFx.register` (meteor model at `PF_Assets.Events.Meteor`)
- [ ] L-6.5 Multi-client checks of events and social (covered by Q-7.6)

## Phase 5 — Cosmic Rifts (2026-11-21)
- [x] M-5.1 The Fractured Nebula: config, seeded layout, rules, builder, RiftService, HUD/summary/briefing
- [x] M-5.2 Tests: pure sims (1/2/8), live solo, claims, restart, exploit, death, leave, timeout, home, 8-arena stress
- [ ] M-5.3 Human checks: 2-player and 8-player sessions (Studio Test → Clients), jump feel on real stones, the arena look
- [ ] A-5.4 Production art pass on the arena (Developer A): asteroid meshes, portal VFX, chamber
- [ ] J-5.5 B: rift discovery ids, RecordExpedition outcome semantics, Expedition_* rate limits

## Phase 4 — Player interface (2026-11-21)
- [x] A-4.1 Design system (Theme, Components, Icons, Motion, Prefs) + UIRoot (responsive canvas, panels, input, toasts, confirm)
- [x] A-4.2 HUD, DNA Lab (replaces PlanetLabUI), Inventory (+sell), Codex, Harvester (+upgrades), Settings (session), Expedition (dormant)
- [x] A-4.3 Evolution screen (before/after), onboarding (state-derived), world UI (waypoints, hover cards, owner avatars, custom prompts)
- [ ] A-4.4 Human checks: phone + controller hardware, mouse hover card, prompt look in the world
- [ ] J-4.5 B: Settings_Update + profile.settings; ExpeditionService + remotes; honour PFReducedMotion in TransformationFX (Travel_Warp "home" → player's slot: done in the QA audit, D6)

## Phase 3 — Planet visual evolution (tested 2026-11-21)
- [x] A-3.1 Profile on B's DNA v2 (Water/Life/CosmicEnergy/Temperature 0..100), `None` → primordial, stages 0..4, EvolutionConfig.VISUAL respected.
- [x] A-3.2 FormationRegistry: all 29 archetypes → builders. Zones, footprint, maxCount, landmark (far LOD), dormantOutsideBranch; seed = owner + id + index.
- [x] A-3.3 Mock SHOWCASE on the v2 ids (slot 1 = real owner is refused by the mock, as designed).
- [x] A-3.4 Tests: unit (0 failures), deterministic rebuild, all 8 planets built at full/reduced/minimal (part counts, build ms), LOD near/far,
      the real path through B's `PF_DevHook` (reactions → stages 1, 2, branch → 3, capstone → 4) with the client re-render and cinematic.
- [ ] A-3.6 **User check (needs a focused Studio window):** look at the planets in Play, press Skip during a stage-up, and read the FPS (Shift+F5) at each Effects level.
      FPS could not be measured: an unfocused Studio throttles to 15 fps.
- [x] A-3.8 Sounds + meshes wired (PF_Assets), future-branch stubs, moon key light (Brightness 10). See CHANGELOG 18:10.
- [ ] A-3.7 Art pass (partly done by A-3.8): under the night lighting (ClockTime 20.5) dark themes (Volcanic, Living, Crystal) read dark from orbit. Options:
      a dedicated key light / ClockTime decision with the user, or authored textures/meshes (see "needs source assets" in the CHANGELOG).
- [ ] J-3.5 Q2/Q3 confirmation from B (INTERFACES §7.4).

## M1 — Spikes (original plan)
- [ ] A-1.1 **Gravity spike**: one test sphere with R = 180 in a scratch place or `ServerStorage.PF_Spikes`.
      Evaluate `ControllerManager` with `UpDirection` against VectorForce plus AlignOrientation.
      Watch out for AirController ignoring UpDirection (see ADR-004).
      Pass criteria: walk around the whole sphere, jump at the equator AND the "south pole", no camera flip at the poles, works on phone touch controls,
      and the other client sees smooth motion. Record the result as an ADR.
- [ ] A-1.2 Camera prototype for a spherical surface (up vector follows the surface normal)
- [ ] B-1.1 `Schema` v1, `Migrations` (identity v1), and reconcile, with tests
- [ ] B-1.2 `MockStore` + `DataService` (load, session lock simulation, autosave, BindToClose) with tests,
      including: a failed load never saves, and a future schemaVersion is read-only
- [ ] B-1.3 `PlayerStateService` snapshot/patch + `ClientState` (Get/Observe/Request)

## Later milestones
See PROJECT_SPEC.md §14 (M2–M11). Tasks get broken out here when a milestone starts.

## Friend Planet Visits (2026-12-02, see CHANGELOG) — Studio place (Team Create), saved as version 214, not published
- [x] FV-0 Drift check: 3 scripts changed in the place since yesterday by other work ("Meteor Models 3.0": `MeteorVisuals`, `Kit/Theme`, new `MeteorModels.spec`) — pulled byte-exact into the repo; the rest matched
- [x] FV-1 **Planet_Visit** remote (targetUserId | targetSlot | action "return"), server-only authorisation via `VisitRules` (own planet, online, active slot, friends or same server, requester free, host on their planet, already there, 60 s cooldown), arrival CFrame decided by the server, `WarpTo(visitor, slot, ownSlot)`; Social_Action "visit" uses the same rules
- [x] FV-2 **Read-only visits**: `RemoteGuard.setGate` + `NetConfig.VISIT_BLOCKED` → `VISITING` for harvesting, reactions, planet changes, purchases, quests and upgrades/selling while on another player's planet; co-op harvest off (owner decision); Travel_Warp to another player's planet → `USE_PLANET_VISIT`
- [x] FV-3 **Return**: visit bar "VISITING <host>'s planet · read-only" with a Return / Station button; returns to the own planet if the visit started there, else the station; host leaving sends visitors back
- [x] FV-4 **Host notification**: "[Player] / Your friend [Player] is visiting your planet. (n visitors now)" toast (throttled per pair)
- [x] FV-5 **Showcase integration**: clicking / tapping a holo planet at the station's PLANET HOLOGRAM opens its showcase ("Visit this planet" shown only when the owner is online and it isn't yours); unclaimed planets get a toast
- [x] FV-6 Tests: `Visit.spec` (11, new); `CoopHarvest.spec` updated (co-op off by default); full suite 22 specs **217/217**; compile 182 / 0 errors; require sweep **87/87**
- [x] FV-7 Play (one real player + simulated hosts via `PF_SocialHook`): SELF / NOT_ONLINE / HOST_AWAY / rate limit / NOT_VISITING / USE_PLANET_VISIT; visit to slot 3 arrived 0.5 studs from the server's arrival CFrame; 8 blocked remotes → VISITING, snapshot + social allowed; ALREADY_THERE; COOLDOWN "in 36 s"; real mouse click on Return → back on the own planet; visit from the station → Return → station; host-left → warped back; host toast "Your friend Test Visitor is visiting your planet." (screenshot); hologram click picks the holo planet under the cursor (unclaimed toast seen); console: no new errors from visits
- [ ] FV-8 Two-real-player check (Test → Clients and Servers with 2 players, or a private server): visit a real host, host sees the toast, visitor sees the host's planet exactly as the host does, Showcase "Visit this planet" for an online owner, host leaves mid-visit; and `IsFriendsWith` for a real friend pair ("Your friend …")
- [ ] (H) FV-9 Optional from the spec, not done: visitor count inside PlanetLabUI (the fallback UI). The count is already on the Social panel ("n visiting") and in the host toast

## Flight System (2026-12-02, see CHANGELOG) — Studio place (Team Create), saved as version 216, not published
Superseded the same evening by the Astronaut Jetpack (next section): its modules were removed from the place; FL-8 / FL-9 carry over as JP-9 / JP-10.
- [x] FL-0 Drift check: all 182 scripts matched the repo before editing
- [x] FL-1 **FlightConfig** (`BASE_SPEED` 60, `BOOST_SPEED` 120, `BOOST_DURATION` 3, `BOOST_COOLDOWN` 10, `ACCELERATION` 90, `BRAKE` 140, `LAND_DISTANCE` 6, `MAX_ALTITUDE` 700 + camera) with pure rules shared by client, server and tests; pet / upgrade modifier hook (`stats(mods)`)
- [x] FL-2 **Server FlightController** + `Flight_Toggle` remote (fly / walk / boost): take-off validation (dead, rift, harvesting, warping, 1 s cooldown), boost cooldown, server-authored `PF_Flying`; flight ends on respawn, warp, rift; `AddModifierProvider` for pets; harvest / expedition refused with `FLYING` (`RemoteGuard.addGate`)
- [x] FL-3 **CharacterService integration**: no deep-space recovery and no warp-pad triggers while `PF_Flying`
- [x] FL-4 **Client FlightController**: F toggles; free 3D movement relative to the view (pitch included), up / down keys, acceleration / braking, boost, soft ceiling, body lean; GravityController detached / re-attached through its public API (not modified); auto-landing + F guided landing on the surface normal; chase camera with smoothing, occlusion and boost FOV
- [x] FL-5 **FlightHud**: status pill (boost ready / time left / cooldown, land hint), touch FLY / LAND button above SPRINT (SPRINT = boost in flight), one-time "press F to fly" hint
- [x] FL-6 Tests: `Flight.spec` (9, new; includes a per-frame ceiling regression); full suite 23 specs **226/226**; compile 187 / 0 errors; require sweep **89/89**
- [x] FL-7 Play: take-off (GravityController movers gone, flight movers on, rose to ~19 studs); 60 studs/s along the view including pitch; boost 120 → back to 60 after 3 s, re-boost refused with a 10 s cooldown (pill "BOOST in 9s"); harvest enter while flying → FLYING; 5 s hovering in deep space without recovery; F in deep space refused; soft ceiling pulls back from 794 to ~716 while climbing; auto-landing from 40 studs in 1.05 s (altitude 3.0, upright, walk speed 23 after); F guided landing from 33 studs in 0.93 s; a warp ends flight and walking resumes; chase camera behind the character (screenshot); console: no new errors
- [x] FL-8 → moved to JP-9
- [x] FL-9 → moved to JP-10

## Astronaut Jetpack (2026-12-02, see CHANGELOG) — Studio place (Team Create), saved as version 225, not published
Reverted on 2026-12-03 at the owner's request ("overcomplicated", unwanted fuel): the Flight architecture is back with an EVA tune (next section). The open JP items moved there.
- [x] JP-0 Drift check: 180 of 187 scripts matched; 7 UI scripts had collaborator edits in progress (Hud, Kit.Theme, Kit.Components, Panels.DnaPanel, Panels.CodexPanel, Panels.QuestPanel, HarvestHUD). None of them was touched; they were pulled into the repo at the end
- [x] JP-1 **JetpackConfig** (replaces FlightConfig): every spec field (`THRUST_FORCE` 34, `REVERSE_THRUST` 0.6, `STRAFE_THRUST` 24, `UP_THRUST` 30, `DOWN_THRUST` 24, `ROTATION_TORQUE`, `FUEL_CAPACITY` 100, `FUEL_CONSUMPTION` 7/s, `FUEL_REGEN` 12/s on foot, `FUEL_LOW_THRESHOLD` 25, `HOVER_FORCE` 230, `DAMPING` 0.42, `MAX_SPEED` 130, `TAKEOFF_FORCE` 90, `MAX_ALTITUDE` 700, `THRUSTER_FLAME_COLOR`, `INPUT_DEADZONE`, `MAX_LEAN` 28°) + pure rules (thrust, fuel step, stabiliser, turn rate, lean, landing, equip / boost validation, fuel reconciliation) shared by client, server and tests; pet / upgrade modifier hook kept
- [x] JP-2 **Server JetpackService** (replaces the server FlightController; same `Flight_Toggle` remote): equip / unequip / boost / sync, validated (dead, rift, harvesting, warping, 1 s cooldown, minimum fuel); boost cooldown + minimum fuel on the server; client-predicted fuel reconciled so a client can report less fuel, never more (no refuel in the air); `PF_Jetpack`, `PF_JetpackFuel`, `PF_JetpackBoostUntil`; off on respawn, death, warp, rift, leave; harvest / expedition answer `FLYING`
- [x] JP-3 **Client JetpackController** (replaces the client FlightController): forces and torque only — backpack attachment with four thruster VectorForces (main, reverse, strafe, vertical) in the body frame + a world stabiliser force (gravity, hover, drag, limits) + AlignOrientation turning the body at most 200°/s towards the view, with lean; hover near planets / pure inertia in deep space; fuel loop (thrust and hover drain, refuel only on foot, out of fuel = no thrust and a slow fall, out of fuel in deep space = jetpack off so recovery applies); auto-landing + F guided descent (fast high up, slow final approach); Shift boost; chase camera
- [x] JP-4 **JetpackFX**: two nozzles, flame emitters in `THRUSTER_FLAME_COLOR` scaled by thrust (none while coasting, faint while hovering), bigger flames + smoke while boosting, glow light; other players' flames estimated from their replicated motion
- [x] JP-5 **JetpackHud** (replaces FlightHud): fuel bar + % (warning colour below 25, "OUT OF FUEL"), boost / land status, shown while refuelling on foot; touch JET / LAND button above SPRINT
- [x] JP-6 Integration: CharacterService skips deep-space recovery / warp pads for `PF_Jetpack`; Main ORDER `JetpackService`; client Main requires JetpackController; UIController loads JetpackHud; `Flight_Toggle` rate 6 / 1.5; old FlightConfig, FlightController ×2, FlightHud and Flight.spec removed from the place
- [x] JP-7 Tests: `Jetpack.spec` (14, new; Flight.spec removed); full suite 23 specs **231/231**; require sweep **89/89**; client compile 74/74
- [x] JP-8 Play (one real player, Studio test inputs through the real controller): equip → take-off to ~21 studs and hover (vertical speed 0.0); thrust builds speed (8.6 → 46 studs/s over 2 s) and coasting decays it (46 → 23 in 1.5 s); flames on only while thrusting; 180° turn takes ~1 s and thrust keeps pushing the old way until the body has turned; lean 6.8° at 32 studs/s; boost doubles fuel use (14 vs 6/s), FOV +8, smoke, re-boost on a 10 s cooldown (HUD "BOOST in 10s"); out of fuel: no thrust, slow fall (≤ 7.4 studs/s), auto-landed, equip refused on an empty tank, refuelled to 100 % on foot; F from 168 studs: guided descent at up to 40 studs/s, landed in 6.9 s, walking at 22 studs/s; deep space: velocity unchanged over 2 s (64.35 → 64.35), no recovery while equipped, out of fuel there → jetpack off after 3 s → recovered to the planet; Harvest_Enter / Expedition_Start → FLYING; Travel_Warp to THE FORGE while equipped → OK and jetpack off; hover on THE FORGE (196.2 gravity) holds; death → off, respawn, walk + re-equip fine; console: no new errors
- [x] JP-9 … JP-13 → moved to FT-9 … FT-13 (Flight restored)

## Flight restored + astronaut EVA tune (2026-12-03, see CHANGELOG) — Studio place (Team Create), saved as version 244, not published
- [x] FT-0 Drift check: server, shared and test scripts all matched the repo. 28 client UI / harvest scripts had collaborator edits (Galactic / HYPERNOVA UI: new `Presenter`, `Kit.Instruments`, `Kit.HoloPlanet`; edited `JetpackHud`, `UIController`, `SprintButton`, …). `FlightHud` carries over the collaborator's `JetpackHud` change (touch button hidden while a panel is open); `UIController` was edited on top of their version. Everything was pulled into the repo at the end
- [x] FT-1 **FlightConfig** restored with the brief's values: `BASE_SPEED` 45, `BOOST_SPEED` 110, `BOOST_DURATION` 3, `BOOST_COOLDOWN` 6, `BOOST_RECHARGE_RATE` 1 (multiplier on the regen), `ACCELERATION` 80, `BRAKE` 130, `VERTICAL_FACTOR` 0.7, `TAKEOFF_SPEED` 15, `LAND_DISTANCE` 6, `MAX_ALTITUDE` 700, `MAX_LEAN` 45°, `BOOST_METER_MAX` 1, `BOOST_METER_DRAIN` 0.33/s, `BOOST_METER_REGEN` 0.2/s (+ HUD thresholds `BOOST_METER_LOW` 0.3, `BOOST_METER_EMPTY` 0.05, flame colours, guided descent from the jetpack work). Pure rules: `meterAt`, `boost` (needs meter > 0, ends with the meter), `lean` (speed + acceleration kick, roll), plus the existing ones. No fuel
- [x] FT-2 **Server FlightController** restored (fly / walk / boost): take-off validation (dead, rift, harvesting, warping, 1 s cooldown); boost server-validated (flying, meter > 0 → `EMPTY`, one at a time, 6 s cooldown after it ends; landing mid-boost ends it); `PF_Flying`, `PF_FlightBoost` (0–1, 4×/s while changing, exact 1 / 0 at the bounds), `PF_FlightBoostUntil`; ends on respawn / death / warp / rift / leave; FLYING gate
- [x] FT-3 **Client FlightController** restored: LinearVelocity (target ramps at 80 / 130 studs/s², MaxForce limited to mass × (gravity + 1.6 × BRAKE)) + AlignOrientation (smooth yaw follow, Responsiveness 12; lean up to 45° at boost speed, thrust kick while accelerating, lean back while braking, roll into strafes); boost meter predicted with `meterAt` and reconciled from `PF_FlightBoost`; F guided descent anywhere in a field (up to 45 studs/s, 14 on the final approach), F with no ground in range or in deep space = drop to walk mode; chase camera unchanged
- [x] FT-4 **FlightFX** (from JetpackFX): backpack nozzles, flame rate scaled by thrust input, lift flame for up / take-off, faint hover flame in a field, bigger flames + smoke while boosting; other players' flames from their replicated motion (`PF_Flying`)
- [x] FT-5 **FlightHud**: status line (FLYING · BOOST READY [Shift] / BOOST 1.8s / BOOST in 5s / BOOST EMPTY · LAND [F]) + boost meter bar and % — white ≥ 30 %, yellow below, red ≤ 5 %; stays after landing until the meter is full; touch FLY / LAND above SPRINT (hidden while a panel is open)
- [x] FT-6 Integration: CharacterService reads `PF_Flying` again; Main ORDER `FlightController`; client Main requires FlightController; UIController loads FlightHud; NetConfig / RemoteGuard comments; Jetpack modules (JetpackConfig, JetpackService, JetpackController, JetpackFX, JetpackHud, Jetpack.spec) removed from the place
- [x] FT-7 Tests: `Flight.spec` (11, new; Jetpack.spec removed); full suite 23 specs **228/228**; require sweep **89/89**; client compile 77/77
- [x] FT-8 Play (one real player, Studio test inputs through the real controller): take-off to ~15 studs and hold; 0 → 45 studs/s in ~0.55 s (10.5 / 21 / 31.6 / 42.3 at 0.13 s steps), release → 32 / 19 / 6.5 / 0 in 0.4 s; lean 18° at cruise (relative to the flight frame), roll 10° strafing; boost to 110.0 studs/s, meter 1.00 → 0.01 over 3 s, smoke + FOV +8, "BOOST in 6s" cooldown, re-boost refused; HUD white → yellow → red → yellow → white and `PF_FlightBoost` back to exactly 1; Ctrl descent auto-landed in 0.4 s (upright, walking 21.7 studs/s after); F from 125 studs landed in 5.5 s (max 44 studs/s); 4 s flying in deep space without recovery, F there → walk mode → recovered to the planet in 2.4 s; Harvest_Enter / Expedition_Start → FLYING; Travel_Warp to THE FORGE while flying → OK, flight ends; hover on THE FORGE holds; death → off, respawn, walk + fly again; screenshot of boost flight with flames; console: no new errors
- [ ] FT-9 Feel pass with a person at the controls (keyboard + gamepad + phone): acceleration / brake, lean amount, camera, touch FLY button placement (was JP-9 / FL-8)
- [ ] FT-10 Server-side movement validation (speed / teleport checks for flying players) before raids and dogfights (was JP-10 / FL-9)
- [ ] FT-11 Two-real-player check: another player's flames and boost smoke look right (was JP-11)
- [ ] FT-12 (H) Contract: §16 is back to `fly` / `walk` / `boost` and `PF_Flying` (v2.7 names) plus the boost meter (`PF_FlightBoost`, `EMPTY`); v2.8 (Jetpack) and v2.7 were never published. Logged as v2.9; confirm, or ask for a `CONTRACT_VERSION` bump (was JP-12)
- [ ] FT-13 `Character_Recover` while flying moves the character but leaves flight on. Decide whether recovery should end flight like a warp (was JP-13)
- [ ] FT-14 The flight "up" follows gravity at `CAMERA.UP_FOLLOW_RATE` 1.5/s, so cruising fast around a planet the body leans back ~10° against the local surface (the frame lags the curvature). Raise the rate in the feel pass if it looks wrong

## Camera-relative flight + boost meter recharge after the cooldown (2026-12-03 evening, see CHANGELOG) — Studio place (Team Create), saved as version 246, not published
- [x] FC-0 Drift check: all 191 scripts in Studio matched the repo (no collaborator edits since v244). The repo folder on disk had one newer local edit, never pushed to Studio: client `FlightController` (an attempt at this brief — yaw / pitch read straight from the world camera look, mouse look turning the camera directly, Studio test hook removed). Its line `ref.UpVector = sample.up` fails in Luau ("UpVector member of CFrame is read-only"), so flight would have stopped working in any gravity field. Superseded by this implementation; the edited file was saved as `Claude outputs/FlightController.client.local-edit-2026-12-03.luau` before the repo copy was replaced
- [x] FC-1 Cause of "the character doesn't face where I look": measured in the owner's Play session, body·camera look was 0.23–0.5 and velocity·camera look as low as 0.23. The body only followed the view yaw, and the camera aimed at a point in front of the character from a trailing position, so the screen centre was not the flight direction
- [x] FC-2 **FlightConfig**: `BODY_PITCH_MAX` 75° + `bodyPitch`; `BOOST_REGEN_DELAY` = `BOOST_COOLDOWN` (the brief: "seconds after boost ends before meter recharges"); `BOOST_MIN_METER` 0.2 to start a boost; take-off levelling `TAKEOFF_LEVEL_TIME` 1.2 s / `TAKEOFF_LEVEL_RATE` 60°/s + `levelPitch`. `Stats` uses the brief's names: `boostMeterMax`, `boostMeterDrain`, `boostMeterRegen` (were `meterDrain` / `meterRegen`) + `boostRegenDelay` (never longer than the cooldown). `meterAt` pauses the recharge until `regenAt`; `boost` returns `regenAt` and answers `EMPTY` below `BOOST_MIN_METER`
- [x] FC-3 **Server FlightController**: state `regenAt` (boost end + 6 s; landing mid-boost starts it then); the fly reply copies every effective stat; boost reply + meter data carry `regenAt`
- [x] FC-4 **Client FlightController**: the body faces the camera look — view yaw AND view pitch (clamped ±75°), lean on top; the camera aim is exactly the flight view (`CFrame.lookAt(cp, cp + look)`), only its position trails; the flight "up" still follows the nearest gravity, which only keeps the horizon level; take-off eases a downward view up to level unless the player turns the camera; meter prediction with `regenAt`; boost refused locally below `BOOST_MIN_METER`
- [x] FC-5 **FlightHud** status: BOOST READY [Shift] / BOOST 1.6s / COOLDOWN 5s / BOOST CHARGING (below 20 %)
- [x] FC-6 Tests: `Flight.spec` 12 (body pitch, take-off levelling, recharge pause, `BOOST_MIN_METER`, renamed stats, long-run boost: ≥ 8 full boosts in 2 min, ~14 s per cycle); full suite 23 specs **229/229**; require sweep **89/89**; client compile 77/77
- [x] FC-7 Play (one real player, Studio test inputs through the real controller): hovering with four different looks (yaw 0 / 90 / −60°, pitch 0 / 35 / −40°) → camera look matched the wanted look (1.000) and body·camera look **1.000**; W at pitch +25° and −20° → velocity·camera look **1.000**, 45 studs/s, body·camera look 0.946 (the 19° cruise lean); boost to **109.8** studs/s, meter 1.00 → 0.01 in 3 s, **held at 1 % for the 6 s cooldown** (HUD "COOLDOWN 6s…1s"), then "BOOST CHARGING", "BOOST READY" at 20 %, full 5 s later; local prediction within 0.04 of `PF_FlightBoost`; flames: lift flame at hover, bigger with boost; looking 55° down + W → auto-landed in 2.1 s, upright; F from 107 studs → landed in 5.1 s; F at 368 studs (out of range) → walk mode, fell back and landed, 100/100 health; server: `walk` grounded → `NOT_FLYING`, fly reply has all 12 stats + meter + `regenAt`, `ALREADY_FLYING`, boost reply `regenAt` = `boostUntil` + 6, `ACTIVE`, walk mid-boost → meter frozen at 0.67 for 3 s; death while flying → off (within the 1 s safety poll), respawn → walk; console: no script errors (only engine "ContentId … failed" asset warnings at boot, from no script or instance in the place)
- [x] FC-8 Found in Play and fixed: the walking camera looks ~20° down at the character, so F then W flew straight back into the ground and auto-landed in under 1 s. Take-off now eases the view up to level (0.33 s from −20°); retested: F + W climbed steadily, flying, velocity·camera look 1.00
- [ ] FC-9 (H) Owner: confirm the two readings of the brief — the 6 s cooldown also pauses the recharge (a full cycle is ~14 s: 3 s boost + 6 s pause + 5 s recharge; set `BOOST_REGEN_DELAY = 0` for the old 9 s cycle), and the 20 % minimum to start a boost (`BOOST_MIN_METER`)
- [ ] FC-10 FT-14 is more visible now that the camera aim is the flight view: cruising "level" round a planet the view is ~9° above the local horizon and W climbs ~6 studs/s (the flight frame lags the curvature at `UP_FOLLOW_RATE` 1.5/s). Raise the rate in the feel pass if players notice
- [ ] FC-11 Death ends flight through the 1 s safety poll (plus respawn). Connect `Humanoid.Died` if a quicker end is wanted
- [ ] FC-12 (H) Contract v2.10 (INTERFACES): fly reply stats renamed `meterDrain` / `meterRegen` → `boostMeterDrain` / `boostMeterRegen` (+ `boostMeterMax`, `boostRegenDelay`, `regenAt`). Unpublished and client + server changed together; confirm with FT-12

## Base Structures & Economy (2026-12-03, see CHANGELOG) — Studio place (Team Create), saved as version 249, not published
> **Superseded 2026-12-09 by the Settlement Progression (SE-\*):** these modules were removed; open items that still apply moved to SE-\*.
- [x] ST-0 Drift check: all 191 scripts in Studio matched the repo before editing
- [x] ST-1 **StructureConfig** (`PF_Shared.Config`): `CreditGenerator` (400 Credits + 10 Ice + 10 Magma, 300 HP, 0.5 Credits/s, 10 s, max 4), `MaterialExtractor` (600 Credits + 15 Plasma + 5 Crystal, 250 HP, 0.1 random material/s, 15 s, max 4), `ShieldProjector` (1500 Credits + 20 Crystal + 20 Plasma, 600 HP, +1800 s protection for the future Protection feature, 30 s, max 1); per player max 8 structures, rate cap Credits 1.5/s and Material 0.3/s; deposit every 30 s; raid share 30 % of costCredits
- [x] ST-2 **StructureRules** (`PF_Shared.Structures`, pure): station-relative directions (the layout follows the player to any slot), exclusion zones (return pad, spawn, harvester + corridor — the same rule as FormationArt.blockedFor), footprint spacing, nearest clear site, limits + cost, rates with the per-player cap, storage, weighted material pick, damage check, raid reward, protection bonus, reconcile
- [x] ST-3 **StructureService** (server): build on the own home slot (explicit position, or in front of the player / default spot moved to the nearest clear site, also clear of boulders / craters / the harvester by raycast); 1 s generation loop for online owners, deposits via EconomyService (`StructureIncome`); damage only in a war zone or without protection (`PEACEFUL` by default, `OWN_STRUCTURE`), HP 0 = removed from the owner's profile + destroyer reward (`StructureRaid`); remote `Structure_Build`; Studio hook `PF_StructureHook`
- [x] ST-4 **StructureBuilder**: simple-part models (PF_Assets.Models only has formation art), translucent while under construction, BillboardGui with owner · HP / UNDER CONSTRUCTION and an HP bar; CollectionService tag `Structure`, attributes HP / MaxHP / OwnerUserId / TypeId / Building / BuildEndsAt / Stored
- [x] ST-5 Integration: `profile.structures` (ProfileSchema reconcile, no schema bump); EconomyConfig reasons `StructureBuild` / `StructureIncome` / `StructureRaid`; NetConfig `Structure_Build` rate 3 / 0.5 + `VISIT_BLOCKED`; Main ORDER `StructureService`; dev commands `build {typeId, instant?}`, `structures`, `demolish {id}`, `structdamage {key, amount, env?}`, `warzone {on, slot?}`
- [x] ST-6 Tests: `Structure.spec` (9 tests); full suite 24 specs **238/238**; require sweep **93/93** (was 89: + StructureConfig, StructureRules, StructureBuilder, StructureService); client compile 77/77
- [x] ST-7 Play (one real player, dev commands + hooks + the real remote): 250 starting Credits → `INSUFFICIENT_FUNDS`; after a grant a generator cost exactly 400 Credits + 10 Ice + 10 Magma, appeared 160.35 studs from the planet centre, tagged, translucent "UNDER CONSTRUCTION", built after 10 s; deposits every 30 s: +15 Credits per generator, +3 materials per extractor (ledger reason `StructureIncome`); 4 generators scaled to 1.49 Credits/s (cap 1.5); per-type `LIMIT 4`, shield `LIMIT 1`, total `LIMIT 8`; 8 structures placed with ≥ 0.89 studs between footprints and none in an exclusion zone; shield protection bonus 1800 after it was built; own structure → `OWN_STRUCTURE` (also in a war zone); other owner's generator → `PEACEFUL`, then in a war zone 100 damage (HP 300 → 200, label updated), destroyed with 7.6 stored → destroyer +127 Credits (120 + 7), model removed, next hit `NOT_FOUND`; extractor destroyed → +180 Credits + 3 materials; environment destruction of an own structure in a war zone → removed from the saved profile, nobody rewarded, rebuild allowed again; `save` OK; saved section (840 bytes) through JSON + reconcile + rebuild → all 8 identical in type / HP / position / state, generation continued; client saw all 8 models with labels; remote `Structure_Build`: `WRONG_PLANET`, `BLOCKED` (pad), `OCCUPIED`, `INVALID_PAYLOAD`, OK (in front), `LIMIT`, and `RATE_LIMITED` when spammed; console: no script errors
- [x] ST-8 Found in Play and fixed: three extractors (3 × 0.1 = 0.30000000000000004/s in floating point) were scaled by the 0.3 cap; the cap now allows a 1e-9 margin (spec + Play: scale 1, 1.52 materials in 5 s)
- [x] ST-9 (superseded, → SE-14) Real cross-session persistence is untested in Studio: the Studio mock store lives only for one Play session. Tested instead: profile save OK + the saved section's JSON round trip, reconcile and rebuild. Check a leave / rejoin in the private test experience
- [x] ST-10 (superseded, → SE-13) Visual review: the screen capture tool only returns the UI in this Studio session, so the part models were checked by attributes / replication, not by eye. Look at them in Studio and adjust StructureBuilder
- [x] ST-11 (superseded, → SE-15) Client decorative formations (FormationArt / PlanetDecorator) do not know about structures and can overlap one visually. Pass structure sites to the renderer as blocked zones, or hide decor under a structure
- [x] ST-12 (superseded, replaced by SE-11) (H) Owner decisions: no offline generation (structures only run while the owner is online); deposits every 30 s (unclaimed output a raider can take is at most ~30 s worth); default protection = home planets are peaceful until raids / the Protection feature set a war zone or turn protection off; numbers in StructureConfig are first guesses
- [x] ST-13 (superseded, → SE-16) Raids: attack remote / weapon, server-side range checks, war-zone rules, Protection feature using `GetProtectionBonus`; Build UI on top of `Structure_Build` (+ a demolish remote)

## Base Protection System (2026-12-07, see CHANGELOG) — Studio place (Team Create), saved as version 253, not published
- [x] PR-0 Drift check: all 196 scripts in Studio matched the last commit; the only local differences were this feature's own unpushed drafts from 2026-12-03
- [x] PR-1 **ProtectionConfig** (`PF_Shared.Config`): DEFAULT_DURATION 60, LEVEL5_DURATION 75, LEVEL15_DURATION 90, NEWBIE_DURATION 600, ROBUX_DURATION 90, MAX_STAGE_FOR_NEWBIE 0, LEVEL5/15 thresholds, Protection_Request remote name, Robux product key
- [x] PR-2 **ProtectionRules** (`PF_Shared.Protection`, pure): durationFor / durationForStage (planet LEVEL — stages stop at 4), newbieState, isNewbie / isProtected / effectiveUntil, computeUntil (never shortens), onJoin, damageCheck (SELF, NEWBIE_PROTECTED, ATTACKER_NEWBIE, PROTECTED, OK), view, formatLeft, reconcile
- [x] PR-3 **ProtectionService** (server): newbie shield for brand-new stage-0 profiles; protection on login, raid end (StructureService.Destroyed), level-up, stage change and a verified Robux purchase; replicated `PF_ProtectedUntil` / `PF_NewbieUntil`; ProtectionChanged / NewbieExpired; Protection_Request (getState / buyRobux); Studio hook `PF_ProtectionHook`
- [x] PR-4 **StructureService wiring** (additive): `SetProtectionProvider` answers (protected, absolute = newbie), new `SetAttackGate` (newbies → ATTACKER_NEWBIE); both asked on every `Damage`; code `PEACEFUL` renamed `PROTECTED` (unpublished v2.11)
- [x] PR-5 **Robux placeholder**: `MonetizationConfig.PRODUCTS.Protection90s` (productId nil, `listed = false`, grant `protectionSeconds = 90`), `sortedProducts()` skips unlisted products, StoreEntry no longer shows the fireworks text for non-fireworks products
- [x] PR-6 **ProtectionPanel** HUD chip (UI.Panels, inited by UIController) + Kit icon `shield`: NEWBIE SHIELD / PROTECTED countdown in green, VULNERABLE in red, "+90s" button only when the product is configured, toast when the newbie shield ends
- [x] PR-7 Integration: `profile.protection` (ProfileSchema reconcile, no schema bump); NetConfig `Protection_Request` 4 / 1; Main ORDER `ProtectionService`; dev command `protection {clear?, seconds?}`
- [x] PR-8 Tests: `Protection.spec` (9 tests, including a 32-case check that StructureRules applies the same damage order); `Structure.spec` updated; full suite 25 specs **247/247**; require sweep **96/96** (was 93: + ProtectionConfig, ProtectionRules, ProtectionService); client compile 78/78
- [x] PR-9 Play (one real player, hooks + dev commands + the real remote): new profile → newbie 585 s left, can't attack / be attacked; newbie attacking another owner's generator → ATTACKER_NEWBIE (also in a war zone); damage on the newbie's own generator in a war zone → NEWBIE_PROTECTED; offline owner → PROTECTED; after the newbie shield: unprotected own generator takes damage, 60 s protection → PROTECTED, war zone → damage goes through; destroying an own structure → owner protected 60 s; login / raid grants 60 / 75 / 90 s at LV 1 / 5 / 15; a real XP level-up → 90 s; a 60 s grant on top of 300 s keeps 300 s; Robux with no product id → no-op; with a fake product id (fake marketplace, this session only): not in the store catalog, buyRobux → PROMPTED for that id, receipt → PurchaseGranted and 90 s protection; two real reactions → stage 1 → newbie shield ended, stage protection 89 s; HUD chip seen in all three states (screenshots) + the newbie-ended toast; "+90s" stayed hidden (the client's config has no id); console: no script errors
- [ ] PR-10 (H) Owner decisions: the Robux protection is the first paid item that touches gameplay (MonetizationConfig's fairness rule had allowed cosmetics only) — confirm before giving it a product id; "Level 5 / 15" read as the planet card's LV (profile.level) because stages stop at 4; every structure destroyed counts as a raid end (one structure per raid outside war zones)
- [ ] PR-11 Newbie time is wall-clock from the first join (10 minutes even if the player leaves after 2); count play time instead if wanted
- [ ] PR-12 Real leave / rejoin (login protection on a returning profile, newbie kept across sessions) needs the private test experience: the Studio mock store lasts one Play session (covered by the onJoin unit tests)
- [ ] PR-13 Raids: attack remote + target selection must call `ProtectionService:CanAttack` / `:CanBeAttacked` (SettlementService:DamageColony already enforces both since 2026-12-09)

## Travel Home & Hub buttons (2026-12-08, see CHANGELOG) — Studio place (Team Create), saved as version 256, not published
- [x] TR-0 Drift check: all 201 scripts in Studio matched the last commit
- [x] TR-1 **TravelConfig** (`PF_Shared.Config`): REMOTE_NAME `Travel_HomeHub`, COOLDOWN 3, WARP_OUT_TIME 0.35, ACTIONS home / hub, pure `check(ctx, now)` (INVALID_PAYLOAD, DEAD, IN_RIFT, HARVESTING, BUSY, COOLDOWN {retryIn})
- [x] TR-2 **TravelService** (server, new): `Travel_HomeHub` on RemoteGuard → Action_Result; "home" = `PlanetSlotService:GetSlot` (else NO_PLANET), "hub" = "station"; warps through `CharacterService:WarpTo`; 3 s per-player cooldown starts only after a warp that went through; newbies and flying players may travel. A separate service because RiftService and HarvestService require CharacterService (a require cycle otherwise); **CharacterService and Travel_Warp are unchanged**
- [x] TR-3 **TravelButtonsPanel** HUD widget (UI.Panels, inited by UIController): MY PLANET (+ "Planet Slot N") and THE FORGE, tooltips, both disabled with the seconds left during the cooldown, Power_Up on success (TravelFX already plays the warp Whoosh), a toast for each refusal; bottom-right left of the hex dock, above the touch controls on tablets, one compact row on phones (clear of ForgeBot); hidden with the HUD and while a modal panel is open
- [x] TR-4 Wiring: NetConfig `Travel_HomeHub` 3 / 0.5 (not visit- or flight-blocked); Main ORDER `TravelService` after ProtectionService
- [x] TR-5 Tests: `Travel.spec` (6 tests: config, refusal order, cooldown, TravelService with stubbed services, wiring); full suite 26 specs **253/253**; require sweep **98/98** (+ TravelConfig, TravelService); client compile 79/79
- [x] TR-6 Play (one real player): THE FORGE click → station; MY PLANET click → slot 1 surface; buttons show "2S" / "1S" then re-enable; tooltip seen; sounds on a warp: Whoosh (out), Power_Up, Whoosh (in); remote during the warp → BUSY, 0.8 s later → COOLDOWN retryIn 2.1; `action = "station"` / `5` → INVALID_PAYLOAD; Travel_Warp pad warp still OK, Travel_HomeHub during it → BUSY; dead → DEAD; operating the harvester → HARVESTING; inside a launched rift → IN_RIFT; UI click during a server cooldown → toast "Travel is ready again in 2s." and the buttons adopt the countdown; layouts checked at desktop, 1024×768 touch and 844×390 phone (screenshots); console: no script errors (only the known boot-time `203785492` asset lines)
- [ ] TR-7 A forming rift lobby is not "in rift" (RiftService:GetRun is nil until launch), so travel works there and simply drops the player from the lobby — same rule as flight
- [ ] TR-8 Visitor → MY PLANET ends the visit through `CharacterService.Warped` (SocialService); not Play-tested here (needs two players)

## Build Menu (2026-12-08, see CHANGELOG) — Studio place (Team Create), saved as version 259, not published
> **Superseded 2026-12-09 by the Settlement Progression (SE-\*):** the colony card replaced the Build menu (same hotkey N).
- [x] BM-0 Drift check: all 205 scripts in Studio matched the last commit
- [x] BM-1 **BuildMenuModel** (`PF_Shared.Structures`, pure): one row per `StructureConfig.ORDER` type (name, cost parts with have / need, HP, output per minute, build time, builds left "3/4 left"), client disable reasons LOADING / WRONG_PLANET / BUSY / BASE_FULL / LIMIT / FUNDS (same limits as `StructureRules.canBuild`), toast text for every Structure_Build code, success text
- [x] BM-2 **BuildMenuPanel** HUD widget (UI.Panels, inited by UIController): BUILD button (hotkey N) only on your own planet; card "BUILD STRUCTURES" with close (X), base count, three rows with a Build button each (disabled with a reason tooltip), missing costs in red; Build → `Structure_Build { action = "build", typeId }` (server places it in front of you); Discovery_Reveal + "Structure placed: … (ready in Ns)" toast on success, reason toast on refusal; refreshes on snapshot changes, structure models added / removed and every 0.25 s
- [x] BM-3 Placement: bottom-centre, rises above the TravelButtons, dock / Systems fan, flight boost bar, convergence card and touch controls; never reaches the ProtectionChip; avoids ForgeBot's tip when there is room; compact card on phones (no status line, tighter rows, no build time, short material names)
- [x] BM-4 **StructureService** (additive): `Structure_Build` accepts an optional `action = "build"` (any other action → INVALID_PAYLOAD); no position still means automatic placement. Build itself unchanged
- [x] BM-5 Decisions: building is allowed in a war zone (war zones only change damage), during the newbie shield and while protected
- [x] BM-6 Tests: `BuildMenu.spec` (5 tests, including all 50 limit combinations checked against `StructureRules.canBuild`); full suite 27 specs **258/258**; require sweep **99/99** (+ BuildMenuModel); client compile 80/80
- [x] BM-7 Play (one real player, dev grants): BUILD button only on your planet (hidden at the station, back on return); N opens / closes; card hides while Inventory is open and comes back; fresh profile → all three disabled with red costs; after grants each type built from the UI (toast, Discovery_Reveal, model on the planet, "3/4 left", Credits and materials taken); Shield Projector → 0/1 left and disabled; 350 Credits → Credit Generator / Material Extractor disabled; 8/8 → every button disabled and "Base full: 8/8 structures." (server count 8: 4 / 3 / 1); real remote: INSUFFICIENT_FUNDS, LIMIT {typeId, 1}, LIMIT {8}, `action = "demolish"` → INVALID_PAYLOAD, `typeId = "Castle"` → UNKNOWN_TYPE; a UI click refused by the server (RATE_LIMITED) → toast "Slow down a little." and nothing built; build in a war zone → OK; layouts at desktop 1280×720, touch 1024×720 and phone 844×390: no overlap with the ProtectionChip, TravelButtons, dock, planet card or objective (screenshots); console: no script errors
- [x] BM-8 (superseded, new placement in SE-10) Phones: while a ForgeBot tip is showing there is no room for both, so the tip bubble covers the card's top-right corner until it closes; and toasts (bottom-centre on phones) briefly cover the card's last row
- [x] BM-9 (superseded, → SE-17) Not Play-tested: VISITING (needs two players) and NO_SPACE / OBSTRUCTED / BLOCKED / OCCUPIED (automatic placement searches up to 70° for a clear site); their toasts are covered by `BuildMenu.spec`
- [x] BM-10 (superseded, no Shield Projector any more) Shield Projector output shows "+30 min protection (soon)": ProtectionService does not read `StructureService:GetProtectionBonus` yet

## Settlement Progression System (2026-12-09, see CHANGELOG) — Studio place (Team Create), saved as version 264, not published
- [x] SE-0 Safety: every pushed edit was hash-guarded (each edited Studio script matched its base before the write); final drift check after the work: 208 scripts in Studio = repo working copy, 0 differences
- [x] SE-1 **SettlementStageConfig** (`PF_Shared.Config`): the brief's 7 stages `STAGES[0..6]` (LoneSurvivor → Province: minDna, generatePerSecond, costToAdvance, population, visualTag, maxStructuresOnSurface), `ORDER`, `getStageIndex` (1-based), `stageNumber`, `get`; **`getNextStage` / `getPreviousStage` look up by id** — the brief's `STAGES[idx + 1]` would skip a stage because STAGES is keyed 0..6 while the index is 1-based; tuning TICK 1, DEPOSIT_INTERVAL 10, STORE_CAP_SECONDS 600, MAX_HP 100, HP_REGEN_PER_SECOND 0.05, MAX_DAMAGE_PER_HIT 1000, ON_DESTROYED "drop", RAID_COST_SHARE 0.1, COLONY_POLAR_DEG 30; per-look layout spacing / footprint; `LEGACY_STRUCTURE_REFUND`
- [x] SE-2 **SettlementRules** (`PF_Shared.Settlement`, pure): canAdvance (next stage's DNA, then this stage's cost; every gap listed), advanceCost / costTx, productionForStage, populationForStage, visualTagForStage, maxStructuresForStage, progress, accrue / depositTx / takeDeposit (store cap), regen, damageCheck (DESTROYED, OWN_COLONY, NEWBIE_PROTECTED, attack gate, PROTECTED, OK), applyDamage, dropTarget, raidReward, reconcile, legacyRefund
- [x] SE-3 **SettlementLayout** (pure surface sites: n × n grid 30° from the north pole on the far side from the station, station-relative so every slot looks the same; clear of pad / spawn / harvester zones, 3 backup rings, optional rock test) + **ColonyBuilder** (server, parts only: survivor pod + campfire, tents, round huts + fields + well, brick houses + market stalls + garrison tower, glass towers + factories + spaceport, arcologies + orbital tether, towers + arcologies around a capital spire; label "<OWNER>'S <STAGE>", population, HP bar)
- [x] SE-4 **SettlementService** (server, replaces StructureService): GetStage, GetStageIndex, CanAdvance, Advance (one ColonyAdvance transaction, then the stage, no yield between), GetProduction, GetPopulation, GetColony, IsProtected, DamageColony / DamageStructure, SetStage (dev), SetWarZone; signals StageChanged, ColonyDamaged, ColonyDestroyed; 1 s tick (online owners), deposits every 10 s (ColonyIncome), HP regen; HP 0 → one stage down, store lost, raider reward (ColonyRaid); colony models in `Workspace.PF_Colonies`; Studio hook `PF_SettlementHook`
- [x] SE-5 Integration: `profile.colony` (ProfileSchema reconcile, no schema bump; `profile.structures` retired); EconomyConfig reasons ColonyAdvance / ColonyIncome / ColonyRaid / ColonyRefund (Structure* removed); NetConfig `Settlement_Request` 3 / 0.5 + VISIT_BLOCKED (Structure_Build removed); Main ORDER `SettlementService` where StructureService was; ProtectionService provider + attack gate + `ColonyDestroyed` → raid protection; dev commands colony / colonyadvance / colonystage / colonydamage / warzone; `PlanetVisualPublisher:PublishSettlement` (slot attributes PF_SettlementStage / Tag / Population)
- [x] SE-6 **SettlementPanel** HUD widget (replaces BuildMenuPanel, hotkey N) + **SettlementView** (pure view model): COLONY button only on your own planet; card with stage, population, description, colony HP, protection status, production/s, next stage progress, its production, DNA requirements + cost (missing in red), "Advance to <stage>" with a reason tooltip, maxed note at Province; Transformation sound + toast on success
- [x] SE-7 Removed from Studio (hash-guarded) and the repo working copy: StructureService, StructureConfig, StructureRules, StructureBuilder, BuildMenuModel, BuildMenuPanel, Structure.spec, BuildMenu.spec, folder `PF_Shared.Structures`. Nothing else referenced them
- [x] SE-8 Tests: `Settlement.spec` (12 tests: config, advance, production, raids, persistence + legacy refund, surface on 3 slots × 7 stages, card, SettlementService with stubbed services incl. a raid by a second (stub) player, wiring); `Protection.spec` updated to SettlementRules; full suite 26 specs **256/256** (was 27 / 258: −Structure.spec, −BuildMenu.spec, +Settlement.spec); require sweep **100/100**; client compile 80/80
- [x] SE-9 Play (one real player, UI clicks + real remote + dev hooks): new profile = Lone Survivor, 1 building, slot attributes set; Advance → DNA_LOW {Water 0/5, Life 0/10} (remote), bad action → INVALID_PAYLOAD; DNA raised → advanced to Hamlet from the card button (toast, pop. 12, 4 buildings); Village DNA without funds → INSUFFICIENT_FUNDS {Credits 288/500, Ice 13/20} on both client and server; Hamlet → Village from the UI took exactly 500 Credits + 20 Ice; then Town, City, Metropolis, Province from the UI (49 buildings, "Province is the highest stage."); deposits every ~10 s (+505 Credits, +1 Catalyst at Province); war zone + newbie → NEWBIE_PROTECTED, own colony → OWN_COLONY, 0 / −5 / 1.5 / 1001 → INVALID_AMOUNT; protection cleared → 10 damage (label, attribute, card updated), 90 more → Province → Metropolis, store emptied, HP 100, raid protection 60 s granted; then PROTECTED; war zone over timed protection → damage went through; HP regenerated 80 → 95; legacy section (2 standing + 1 destroyed structure) → refunded 1900 Credits + materials once, section removed; JSON round trip + rebuild kept stage / HP; at THE FORGE the button and card are hidden and can't be opened, back home the button returns; geometry: every stage builds its full count, no roof slab inverted (30 slabs), nothing sunk or floating (except the half-buried survivor pod, intended), no part within 8 studs of the spawn, in the harvester or on the 4 pads; console: no script errors (only the known boot-time `203785492` asset lines)
- [x] SE-10 Found in Play and fixed: on phones narrower than ~860 px the card sat on the travel buttons. Placement now never covers controls (travel buttons, dock, Systems fan, boost bar, convergence card, visit bar, touch controls) and only covers informational HUD (event chips, protection chip, planet column, ForgeBot tip, the thumbstick zone) when nothing else fits, choosing the least covered; compact min width 260. Checked at 1231×801, 1024×720, 896×414, 812×375, 740×360, 667×375: no control covered; 740 / 667 cover part of the planet column
- [ ] SE-11 (H) Owner decisions: contract v2.15 removes the unpublished `Structure_Build`, Structure* reasons and dev commands (pending confirmation, like v2.8 – v2.10); `minDna` = to enter a stage, `costToAdvance` = paid to leave it (so Lone Survivor → Hamlet is free; Province's cost is unused); HP 0 drops ONE stage and the raider gets 10 % of what that stage cost + the store; deposits every 10 s (one economy analytics event per online player every 10 s — raise DEPOSIT_INTERVAL to 30 if that budget matters); retired structures refunded at their build cost; no offline production
- [ ] SE-12 (H) Delete from the device repo (no delete tool here): `src/server/Services/StructureService.luau`, `src/shared/Config/StructureConfig.luau`, `src/shared/Structures/StructureRules.luau`, `src/shared/Structures/BuildMenuModel.luau`, `src/server/World/StructureBuilder.luau`, `src/client/UI/Panels/BuildMenuPanel.luau`, `tests/Structure.spec.luau`, `tests/BuildMenu.spec.luau` (+ the 6 Jetpack files from 2026-12-03). A Rojo sync would bring them back into the place
- [ ] SE-13 Visual review by eye: the screen capture returned no 3D at all this session (Edit and Play), so the colony looks were checked by geometry only. Look at each stage in Studio (`colonystage`) and tune ColonyBuilder
- [ ] SE-14 Real cross-session persistence is untested in Studio (the mock store lasts one Play session); tested: saved section JSON round trip + reconcile + rebuild. Check leave / rejoin in the private test experience
- [ ] SE-15 Client decorative formations (FormationArt / PlanetDecorator) don't know the colony's sites and can overlap a building visually. Pass the sites as blocked zones or hide decor under buildings
- [ ] SE-16 Raids: an attack remote / weapon must call `SettlementService:DamageColony(attacker, ownerUserId, amount)` (protection, gate and war-zone rules are enforced there); the raider-reward path is covered by the stubbed two-player spec only (solo Play has one player)
- [ ] SE-17 Not Play-tested: `Settlement_Request` → VISITING while visiting (needs two players); covered by NetConfig.VISIT_BLOCKED + the wiring spec
- [ ] SE-18 Seen while testing, not caused by this change: on desktop the Resources chip row runs under the top-centre ProtectionChip once the player holds 5+ material types

## Dev Command Chat Integration (2026-12-12, see CHANGELOG) — Studio place (Team Create), saved as version 267, not published
- [x] DC-1 **DevChatCommands** (`PF_Shared.Dev`, pure): parse / format / helpText for /colonystage, /colony, /colonyadvance, /colonydamage, /warzone, /protection, /dna, /help
- [x] DC-2 **DevCommandService** (additive): creates the TextChatCommands on the server when enabled (typed lines never reach public chat), disables Roblox's `/help` there; `Dev_Command` unchanged
- [x] DC-3 **DevChatController** (client, init from Main): connects Triggered, sends Dev_Command, shows the reply as a system message
- [x] DC-4 Tests: `DevChat.spec` 4 tests; suite 27 specs **260/260**; require **101/101**; client compile 81/81
- [x] DC-5 Play in the real chat: every DoD command worked; no command line was delivered to the channel; console clean
- [ ] DC-6 Not tested: a live test experience with a non-developer (expect "ERROR: NOT_AUTHORIZED"); chat window look checked only through the channel (CoreGui is not captured)

## God-Creator View & Colony Growth — phase 1 (2026-12-12, see CHANGELOG) — Studio place (Team Create), saved as version 271, not published
- [x] GC-0 Safety: hash-guarded pushes; final drift check 218 scripts in Studio = repo, 0 differences; nothing deleted (built alongside); no new remote; Travel_Warp / Travel_Transition / Character_Recover / Action_Result / Fx_Play / Dev_Command unchanged
- [x] GC-1 **Scale**: `WorldLayout.PLANET_RADIUS` 160 → 50; FormationDensity × R/160; `COLONY_POLAR_DEG` 30 → 42; buildings ≤ 1 stud (BUILDING_MAX / LANDMARK_MAX 1.0, tested)
- [x] GC-2 **Creator Station** per slot (WorldLayout creator API, `CreatorStationBuilder`, WorldService builds `PF_CreatorStation.Slot_n`, uniform gravity field `creator_<slot>`); counts as the own planet (EvolutionClient, PlanetDataService)
- [x] GC-3 **Spawn / travel**: CharacterService target "creator" (home target, respawn), pads SurfacePad → surface, ForgePad → hub, pole pad → station; `Travel_HomeHub` home → "creator"; MY PLANET tooltip
- [x] GC-4 **God camera** (CameraController "god"): auto on the own station, V / R3 toggle, zoom 120–420, idle drift; re-armed after warps (bug found in Play)
- [x] GC-5 **PopulationConfig** (bands from the brief, DNA capacity, logistic growth / decline, building count, themes, raids)
- [x] GC-6 **SettlementService**: population tick, stage follows the band, prefix-stable growth (add / remove at the edge), `:Advance` → AUTOMATIC, `:SetPopulation`, `:SetHold`, attributes PF_ColonyPopulation / Capacity / Growth, `profile.colony.population`
- [x] GC-7 **ColonyBuilder**: tiny scaled buildings, DNA theme structures (water / life / energy / heat), `addBuildings` / `removeAbove`
- [x] GC-8 **Lava**: LavaConfig tiers 0-20 / 21-40 / 41-60 / 61-80 / 81-100, LavaBuilder (cracks, pools, cones + smoke, massive volcanoes, rivers, ash), LavaService (bucket rebuild, `PF_LavaTier`, hook)
- [x] GC-9 **SettlementPanel**: live population, growth / cap line, "at N people", no Advance button, automatic grew / shrank toasts
- [x] GC-10 Dev: commands + chat `/population`, `/colonygrow`, `/lava`; hooks `population`, `hold`, `PF_LavaHook`
- [x] GC-11 Tests: `Population.spec` 6, `Lava.spec` 4; updated Settlement, Travel, DevChat, Harvest, PlanetScale; suite **29 specs 270/270**; require **106/106**; client compile **81/81**
- [x] GC-12 Play: station spawn + god view, V toggle, all three pads, MY PLANET, growth with DNA, `/population` toast, `/colonygrow` shrink, every band's building count + themes, five lava tiers, panel text, harvester on the surface, console clean
- [x] GC-13 Fixed from Play: god view lost after warps; capacity attribute lag; NaN population; buildings up to 1.6 / 3 studs
- [ ] GC-14 (H) Owner: confirm contract v2.17 (radius 50, home = Creator Station, `Settlement_Request` → AUTOMATIC, `profile.colony.population`)
- [ ] GC-15 Visual review by eye: the screen capture returned no 3D this session (HUD only, Edit and Play). Look at the station, the god view, the colony at each stage (`/population 11 … 20001`) and lava at Temperature 30 / 50 / 70 / 95, and tune CreatorStationBuilder / ColonyBuilder / LavaBuilder art
- [ ] GC-16 Phase 2: comet launcher replacing the harvester (the harvester still works on the 50-stud planet; its 230-stud lane is unchanged), `Comet.spec`, raid / economy rewiring
- [ ] GC-17 The shrink toast and `growthText` "Held at …" were seen only indirectly (the stage dropped City → Town; the toast had faded by the time it was read)
- [ ] GC-18 Real cross-session persistence of `profile.colony.population` untested (mock store lasts one Play session)
- [ ] GC-19 At 1-stud scale a Metropolis tower is a thin needle (authored ~60 studs tall, scaled ×0.03). Consider wider, lower authored shapes for the tall looks
- [ ] GC-20 Walking at normal size, the character is about 5× taller than a building and can stand among the colony; buildings have collision. Decide whether colony parts should be non-colliding

