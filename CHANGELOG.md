# CHANGELOG.md — architectural decisions and project history

Format: newest first. ADR = Architecture Decision Record (Accepted / Proposed / Pending-human).

## 2026-12-12 (evening) — God-Creator View & Colony Growth, phase 1
### Where and safety
- Studio place (Team Create). Every pushed edit was hash-guarded against its Studio base. Final drift check: 218 scripts in Studio = repo working copy, 0 differences. Saved as **version 271**. **Nothing was published.**
- Scope agreed with the owner before starting: **phase 1** = Creator Station + spawn + orbital camera + tiny planet with population, automatic buildings and lava. **Phase 2** (not built) = comet launcher replacing the harvester, `Comet.spec`, raid / economy rewiring. Owner's choices: one station per slot; population drives the stage (automatic, no cost, no Advance button); the surface keeps walking at normal size.
- New: `PopulationConfig`, `LavaConfig` (shared), `CreatorStationBuilder`, `LavaBuilder`, `LavaService` (server), `Population.spec`, `Lava.spec`.
- Changed: WorldLayout, GravityFields, FormationDensity, EvolutionClient, SettlementLayout, SettlementStageConfig, SettlementRules, SettlementView, DevChatCommands (shared); CharacterService, WorldService, PlanetDataService, TravelService, PlanetVisualPublisher, SettlementService, ColonyBuilder, DevCommandService, Main (server); CameraController, SettlementPanel, TravelButtonsPanel (client); Settlement / Travel / DevChat / Harvest / PlanetScale specs.
- Built alongside, nothing deleted: the harvester, Flight, ProtectionService, EconomyService, PlanetSlotService and the TravelButtons keep working; `Travel_Warp`, `Travel_Transition`, `Character_Recover`, `Action_Result`, `Fx_Play` and `Dev_Command` are unchanged. No new remote.

### Decision: the Creator Station is home
- Each slot has a small orbital deck 210 studs above its planet's centre, with a flat (uniform) gravity box. Joining, respawning and MY PLANET land there; its pads go down to the surface or across to THE FORGE, and the planet's pole pad comes back up. `Travel_Warp "home"` still means the surface, so older callers are unaffected.
- The god camera comes on by itself on your own station (detected from the character's gravity field) and goes off when you leave it. V / R3 switches to the normal camera while on the deck.

### Decision: population drives the stage
- The colony's stage is the band its population is in (0-10 … 20001+, from the brief). The population grows logistically while the owner is online, towards a capacity. The stage ladder's existing `minDna` decides which band is reachable, and Life + Water fill it. Province takes about 9 minutes online at full DNA (tuning comment; the spec pins it between 2 and 20 minutes).
- Above capacity (DNA lowered) the colony shrinks slowly and can drop a stage; HP is kept on automatic changes. A raid sets the population to the top of the band below.
- The paid Advance is retired but the contract is kept: `Settlement_Request` / `:Advance` answer `AUTOMATIC` with the population picture. `PopulationConfig.AUTOMATIC = false` would bring the old path back.
- Dev `SetStage` / `/colonystage` puts the population at the band's low end and **holds** it (otherwise low DNA would pull it straight back); `/colonygrow` releases it.

### Decision: scale
- Planet radius 160 → **50** (brief: 40–60, max 80). Formation art is scaled by R/160 so nothing outgrows the planet. The colony sits 42° from the pole (was 30°) to stay clear of the pad on the smaller sphere.
- Buildings: one per √population (max 200) on a prefix-stable spiral 1.15 studs apart, so a growing colony only adds buildings at its edge. Every building, the landmark included, is **at most 1 stud** (brief). Play first measured up to 1.6 / 3 studs; I lowered the caps to 1.0 and added 3 % headroom for Roblox's minimum part size. About 40 % are DNA theme structures (water, life, energy, heat) weighted by the planet's DNA.
- Lava follows Temperature in the brief's five tiers and is rebuilt when Temperature crosses a 5-point bucket. It is decoration only in phase 1 (anchored, no collision, no damage).

### Found in Play and fixed
- After any warp the god camera stayed off on arrival: `snapBehind()` (called after every warp) forced follow mode after the arrival had already been detected. It now re-arms the station detection; the V toggle uses an internal snap that doesn't.
- The capacity attribute lagged up to ~8 s behind a DNA change (it only refreshed when the whole-number population changed). It now also republishes when the capacity changes.
- `PopulationConfig.step` let a NaN population through (corrupt save); guarded.
- Buildings over 1 stud (see Scale).

### Verification
- Unit: `Population.spec` 6 tests, `Lava.spec` 4; full suite **29 specs, 270/270**; require sweep **106/106**; client compile **81/81**. Updated for the new radius / home: Harvest (the base-to-spawn clearance is now 12 studs = base disk + margin, was 20), PlanetScale (R = 50), Travel (home → "creator"), Settlement (growth sites, AUTOMATIC, raid population), DevChat (new replies).
- Play, one player, real UI clicks and chat:
  - Spawn on the own station with the god camera on (230 studs, 58° down). V → follow, V → god.
  - SurfacePad → surface; pole pad → station; ForgePad → THE FORGE; MY PLANET → station, god view back on.
  - Population: full DNA → capacity 50,000 and growth. `/population 1200` → City + toast "Your colony grew into a City! (pop. 1,200)". `/colonygrow` with a DNA capacity of 2 → shrinking −11/s, City → Town by itself. Panel shows "Shrinking … · DNA allows only 2", "Needs DNA …", no Advance button.
  - Every stage band via the hook: 3 / 7 / 14 / 32 / 71 / 141 buildings with all four themes.
  - Lava at Temperature 10 / 30 / 50 / 70 / 95: none / cracks / pools 66 parts / cones 112 / massive 238; `/lava` replies.
  - Harvester foundation sits on the 50-stud surface.
  - Console: no new errors (only the known `203785492` and `81504106` asset lines).
- **Not verified by eye:** the screen capture showed only the HUD (no 3D) in both Play and Edit this time, so the station, planet, colony and lava were checked by geometry and counts, not visually. See TASKS GC-15.

### Rollback
- Revert to **version 267** (Dev Command Chat, the last save before this work). The brief says version 264, but that would also drop the developer chat commands (v267). Versions 268–270 were not saved by me and may hold part of this change.

## 2026-12-12 — Dev Command Chat Integration
### Where and safety
- Studio place (Team Create). Drift check first: all 208 scripts matched the repo; after the work 211 matched. Saved as **version 267**. **Nothing was published.**
- New: `DevChatCommands` (pure, `PF_Shared.Dev`: chat line → `Dev_Command` payload, reply → chat line, help text), `DevChatController` (`PF_Client.Controllers`), `DevChat.spec`.
- Changed: `Main.client` (one isolated init block), `DevCommandService` (additive: creates the chat commands when enabled). The `Dev_Command` remote, its payload, handler and the server commands are unchanged.

### Commands
- `/colonystage <0-6 | name>`, `/colony`, `/colonyadvance`, `/colonydamage <amount> [env]`, `/warzone [slot] <on | off>`, `/protection <clear | seconds>`, `/dna <param> <value>`, `/help`. Each becomes one `Dev_Command { command, args }`; the reply ("Colony set to Village (stage 2, pop. 60)", "ERROR: NOT_AUTHORIZED — …") appears as a system message in the player's own chat.
- A stage number is the stage NUMBER 0–6 (2 = Village, as in the stage table); names ignore case and spaces ("lone survivor"). DNA params ignore case (`ce` = CosmicEnergy). Bad input is answered locally with the usage line and sends nothing.

### Decision: the chat commands are created on the server
- First version created the `TextChatCommand`s on the client. Play showed that the typed lines were still sent to the server and delivered to the public channel, so other players would see every "/colony". Commands created on the server are swallowed instead, and the client's `Triggered` still fires (checked with a probe). So `DevCommandService:Start` creates `TextChatService.PF_DevChatCommands` — only when developer commands are enabled (Studio or a listed test universe, never production) — and disables Roblox's own `/help` there so `/help` lists the developer commands. The client controller only connects `Triggered` and does nothing when the folder is absent.
- In a live test experience a non-developer's "/colony" is swallowed too and answered "ERROR: NOT_AUTHORIZED".

### Verification
- Unit: `DevChat.spec` 4 tests; full suite 27 specs **260/260**; require sweep **101/101**; client compile 81/81.
- Play, typed in the real chat: `/colonystage 2` → Village (server stage Village, 9 buildings), `/colony`, `/warzone 1 on` (slot attribute WarZone = true), `/protection clear` (chip VULNERABLE), `/dna Water 25`, `/colonydamage 30 env` (HP 70/100), `/help`, `/colonystage 9` → local error. The server channel delivered none of the command lines; ordinary chat ("hello crew") still delivered. Console: no script errors.
- The chat window itself is Roblox CoreGui, which the screen capture does not include; the replies were checked through the RBXSystem channel's `MessageReceived`.

## 2026-12-09 — Settlement Progression System (replaces structures + Build menu)
### Where and safety
- Studio place (Team Create). Every pushed edit was hash-guarded against its Studio base; the final drift check found 208 scripts in Studio identical to the repo. Saved as **version 264**. **Nothing was published.**
- New: `SettlementStageConfig` (`PF_Shared.Config`), `SettlementRules`, `SettlementLayout`, `SettlementView` (`PF_Shared.Settlement`), `SettlementService` (server), `ColonyBuilder` (server World), `SettlementPanel` (HUD widget), `Settlement.spec`.
- Changed: ProfileSchema (`colony` section), ProtectionService (now gates SettlementService), DevCommandService, NetConfig, Main ORDER, EconomyConfig reasons, ProtectionConfig comment, PlanetVisualPublisher (`PublishSettlement`, additive), UIController (one init block), `Protection.spec`.
- Removed: StructureService, StructureConfig, StructureRules, StructureBuilder, BuildMenuModel, BuildMenuPanel, Structure.spec, BuildMenu.spec, the `Structure_Build` remote. Not touched: EconomyService, PlanetSlotService, Flight, TravelButtons and every other remote.

### Decision: one service, not a wrapper
- The brief allowed either; StructureService was replaced, not kept as a thin wrapper, so there is one code path for colony state. Its useful parts (station-relative surface sites, the raycast rock test, the protection provider / attack gate, the dev war zone) moved into SettlementService and SettlementLayout.

### Decision: stage fields read as named
- `minDna` is what the planet must reach to be at a stage, so it gates advancing **into** it; `costToAdvance` is paid to advance **from** a stage. Lone Survivor → Hamlet is therefore free once Life 10 / Water 5 are reached (still a button press, never automatic), and Province's cost is unused until a stage 7 exists.
- **getNextStage:** the brief's fix (`STAGES[idx + 1]`) would skip a stage, because `STAGES` is keyed by stage number 0..6 and `getStageIndex` is 1-based. Next / previous stages are looked up by id; the spec checks every step.

### Decision: raids drop one stage
- At HP 0 the colony falls one stage (Lone Survivor can't fall), loses its undeposited store and refills HP. The raider gets that store plus 10 % of the Credits the lost stage cost (`ColonyRaid`). `ColonyDestroyed` gives the owner raid protection through ProtectionService (as `StructureService.Destroyed` did).
- Protection rules are unchanged from §18: a protected colony can't be damaged outside war zones, the newbie shield holds even in a war zone, newbies can't attack, owners can't damage their own colony. HP regenerates slowly (0.05/s) while the owner is online.

### Decision: production and old saves
- Production runs only while the owner is online, is stored (capped at 10 minutes of output) and deposited every 10 s as whole units (`ColonyIncome`).
- A retired `profile.structures` section is refunded once at load: each standing structure's build cost (destroyed ones nothing), reason `ColonyRefund`, and the section is removed. The structures were never published, so this only affects Studio and test saves.

### Decision: the colony card on phones
- Play showed the card on top of the travel buttons on phones narrower than ~860 px. Placement now never covers controls (travel buttons, dock, Systems fan, boost bar, convergence card, visit bar, touch controls). It covers informational HUD only when nothing else fits, choosing the position that covers least. The informational items are event chips, the protection chip, the planet column, ForgeBot's tip and the thumbstick zone.

### Verification
- Unit: `Settlement.spec` 12 tests, including a raid by a second (stub) player; full suite 26 specs **256/256**; require sweep **100/100**; client compile 80/80.
- Play (one player): refusals DNA_LOW and INSUFFICIENT_FUNDS through the real remote; Lone Survivor → Province from the card button with exact payments; deposits every ~10 s; every damage rule incl. a fall Province → Metropolis with raid protection; HP regen; legacy refund; JSON round trip; card hidden off-planet; six viewports without covering a control. Console clean apart from the known boot asset lines. Details in TASKS SE-9 / SE-10.
- Not verified by eye: the screen capture returned no 3D this session, so the buildings were checked by geometry (counts, surface contact, roof orientation, clearance from spawn / pads / harvester). See TASKS SE-13.

### Rollback
- Revert to **version 259** (the Build Menu save, the last one before this work; versions 260–263 were saved in between and may hold part of this change). Version 256, as the brief says, would also drop the Build Menu. Restore the removed files from git.

## 2026-12-08 (evening) — Build Menu: place structures on your planet
### Where and safety
- Studio place (Team Create). Drift check first: all 205 scripts matched the last commit. Saved as **version 259**. **Nothing was published.**
- New: `BuildMenuModel` (pure, `PF_Shared.Structures`), `BuildMenuPanel` (HUD widget, `PF_Client.UI.Panels`), `BuildMenu.spec`.
- Changed (additive): `StructureService` (the `Structure_Build` handler accepts `action = "build"`), `UIController` (one init block).
- Not touched: `StructureService:Build`, `StructureConfig`, `StructureRules`, `EconomyService:Transact`, every other remote.

### Decision: a HUD card, not a modal panel
- The planet stays visible while building, like the other HUD widgets. A BUILD button (hotkey N) appears only on your own planet; it opens the card, and leaving the planet closes it. The card hides while a modal panel is open.

### Decision: the client mirrors the server's limits
- `BuildMenuModel.view` disables a row for the same reasons the server would refuse it: base full (8), type limit, cost not payable, plus not loaded / not on your planet / a request in flight. A spec checks all 50 count combinations against `StructureRules.canBuild`.
- The server is still the authority. Counts come from the replicated structure models (tag `Structure`, `OwnerUserId`, `TypeId`), Credits and materials from the profile snapshot.

### Decision: war zones, newbies and protection don't block building
- Building is always on your own planet, so all three are allowed. War zones only change who can damage structures.

### Decision: placement
- Bottom-centre, rising above anything under it (TravelButtons, dock, Systems fan, flight boost bar, convergence card, touch controls), never up to the top-centre ProtectionChip.
- ForgeBot's tip is avoided when there is room. On phones there is none, so the card gets a compact layout and sits just above the bottom dock; a ForgeBot tip then covers its top-right corner until the tip closes (TASKS BM-8).

### Verification
- Unit: `BuildMenu.spec` 5 tests; full suite 27 specs **258/258**; require sweep **99/99**; client compile 80/80.
- Play: every type built from the UI with toast, sound and the model on the planet; limits, funds and base-full disabling; real server refusals (INSUFFICIENT_FUNDS, both LIMIT forms, INVALID_PAYLOAD, UNKNOWN_TYPE, RATE_LIMITED through the UI); building in a war zone; three layouts with no overlaps. Console clean apart from the known boot asset lines. Details in TASKS BM-7.

## 2026-12-08 — Travel Home & Hub buttons
### Where and safety
- Studio place (Team Create). Drift check first: all 201 scripts matched the last commit. Saved as **version 256**. **Nothing was published.**
- New: `TravelConfig`, `TravelService`, `TravelButtonsPanel` (HUD widget), `Travel.spec`.
- Changed (additive): `NetConfig` (one rate limit), `Main` (ORDER), `UIController` (one init block).
- Not touched: CharacterService, `Travel_Warp`, `Travel_Transition`, `Character_Recover`, `Action_Result`, `Fx_Play`.

### Decision: a new TravelService instead of editing CharacterService
- The brief allowed "CharacterService (or a binding in Main)". The refusal checks need RiftService and HarvestService, and both already require CharacterService, so CharacterService cannot require them back.
- `TravelService` binds `Travel_HomeHub` on RemoteGuard and calls `CharacterService:WarpTo`, so the fade, the warp FX, the end of a visit and the end of flight all behave exactly as with a warp pad.

### Decision: the server picks the destination
- The payload is only `{ action = "home" | "hub" }`. "home" is the player's own slot from `PlanetSlotService:GetSlot` (none → `NO_PLANET`); "hub" is "station". Any destination in the payload is ignored.
- Refused in this order: `INVALID_PAYLOAD`, `DEAD`, `IN_RIFT`, `HARVESTING`, `BUSY` (already warping, pad warps included), `COOLDOWN {retryIn}`. CharacterService codes (`NOT_READY`, …) pass through.
- The 3 s cooldown is per player and starts only after a warp that went through. Newbies and flying players may travel; visitors may go home (not in `VISIT_BLOCKED`).

### Decision: HUD placement and sound
- Bottom-right, left of the hex dock and its Systems fan, far from the top-centre ProtectionChip. Above the jump / sprint buttons on touch tablets; one compact row on phones, because ForgeBot owns the top-right corner there.
- TravelFX already plays Whoosh on every warp, so the panel adds a short Power_Up (volume 0.25) as the confirmation instead of a second Whoosh.

### Verification
- Unit: `Travel.spec` 6 tests; full suite 26 specs **253/253**; require sweep **98/98**; client compile 79/79.
- Play: both buttons warp to the right place; countdown, tooltip and sounds; BUSY, COOLDOWN, INVALID_PAYLOAD, DEAD, HARVESTING and IN_RIFT from the real remote; Travel_Warp still works; three layouts. Console clean apart from the known boot asset lines. Details in TASKS TR-6.

## 2026-12-07 — Base protection (newbie shield, timed protection, Robux placeholder)
### Where and safety
- Studio place (Team Create). Drift check first: Studio matched the last commit. Saved as **version 253**. **Nothing was published.**
- New: `ProtectionConfig`, `ProtectionRules`, `ProtectionService`, `ProtectionPanel` (HUD chip), `Protection.spec`.
- Changed (additive): `StructureService` / `StructureRules` (attack gate, newbie code, `PEACEFUL` → `PROTECTED`), `ProfileSchema` (one reconcile line), `MonetizationConfig` (Protection90s placeholder), `NetConfig`, `Main`, `DevCommandService`, `UIController` (one init block), `Icons` (`shield`), `StoreEntry` (toast text).
- Not touched: EconomyService, MonetizationService, MonetizationData, every existing remote.

### Decision: "Level 5 / 15" is the planet card's LV
- The brief says planet Level 5 → 75 s and Level 15 → 90 s, but its sample code compared the planet stage, which only goes 0..4: those durations could never apply.
- The planet card shows "LV n" (`profile.level`), so the thresholds use that. `durationForStage(view)` keeps the brief's name and reads `view.level`.

### Decision: the newbie shield is separate from the timed protection
- New stage-0 profiles get `newbieUntil = now + 600`: they cannot attack and cannot be attacked, even in a war zone.
- The shield is not copied into `protectionUntil` (the brief's sample did that). Otherwise a newbie who reaches stage 1 after two minutes could attack at once while staying protected for eight more.
- Reaching stage 1 ends the shield immediately; the stage change then grants the normal level protection.
- Newbie time is wall-clock from the first join.

### Decision: timers never shorten
- Every grant is max(current end, now + duration): login (unless still a newbie or already protected), raid end (a structure of yours destroyed), level-up, stage change, Robux.
- A 60 s raid grant can never cut a longer protection short. Offline owners count as protected.

### Decision: Robux protection exists but is off
- `Protection90s` has no product ID, so it can never be prompted or shown.
- It is `listed = false`: it never appears in the store catalog. The HUD button only shows once an ID is set and the server confirms.
- The purchase goes through the existing receipt handler (idempotent, saved before acknowledging); `ProductGranted` then adds 90 s.
- This is the first paid item that affects gameplay. MonetizationConfig's fairness rule allowed cosmetics only, so the exception is written into that file and flagged for the owner (TASKS PR-10).

### Verification
- Unit: `Protection.spec` 9 tests; full suite 25 specs **247/247**; require sweep **96/96**; client compile 78/78.
- Play: newbie shield, newbie attacker, war-zone rules, offline owners, timed protection blocking and expiring, raid-end protection, 60 / 75 / 90 s by level, a real level-up, never-shortening, the Robux no-op, a fake-marketplace purchase end to end, stage 1 ending the newbie shield, the HUD chip in all three states plus the newbie-ended toast. Console clean.
- Details in TASKS PR-9.

## 2026-12-03 (night) — Base structures & economy (CreditGenerator, MaterialExtractor, ShieldProjector)
### Where and safety
- Studio place (Team Create). Drift check first: all 191 scripts matched the repo. Saved as **version 249**. **Nothing was published.**
- New: `StructureConfig`, `StructureRules`, `StructureService`, `StructureBuilder`, `Structure.spec`.
- Changed: `ProfileSchema` (one reconcile line), `EconomyConfig` (3 reasons), `NetConfig` (one remote), `Main` (ORDER), `DevCommandService` (5 commands).
- Not touched: FormationRegistry, PlanetVisualAdapter, PlanetVisualPublisher, the client, every existing remote.

### Decision: structures are real server objects, separate from formations
- The decorative formations stay client-rendered art. A structure is a server Model on the owner's planet slot, tagged `Structure`, with `HP`, `OwnerUserId` and other attributes, so every player sees the same thing and the server can damage it.
- MVP visuals are simple parts (PF_Assets.Models only holds formation art: trees, crystals, a volcano), with a label showing the owner, HP or "under construction".
- Saved as a direction in the planet's station-relative frame (the frame the formation site plan uses), so the layout follows the player to whichever slot they get. A saved site that is not clear on the new slot moves to the nearest clear one.

### Decision: placement
- Only on the player's own home slot. Kept clear: return pad, spawn, harvester and the walking corridor (the formation renderer's exclusion zones), other structures, and PlanetBuilder's boulders and craters (raycasts).
- Without a position the structure goes in front of the player, or to a default spot on the far side from the station, then to the nearest clear site. The `Structure_Build` remote also accepts an exact surface position for a future Build UI.

### Decision: generation and the inflation cap
- Every second, built structures of online owners add their output to their own store. Every 30 s the whole units go to the owner in one economy transaction (`StructureIncome`).
- Not every second: each Credits transaction is also an analytics economy event and a client snapshot push.
- Per player: 8 structures at most (4 generators, 4 extractors, 1 shield) and an output cap of 1.5 Credits/s and 0.3 materials/s. Four generators make 2.0/s raw and are scaled to 1.5/s.
- No offline generation: structures exist only while the owner is online.

### Decision: destruction is PvP-only and off by default
- Others may damage a structure only in a war zone or when its owner has no active protection. Neither exists yet: home planets are peaceful by default.
- `SetWarZone` (dev command `warzone`) and `SetProtectionProvider` are the hooks for raids and the Protection feature. Owners never damage their own structures.
- At 0 HP the structure leaves the owner's save and the destroyer gets 30 % of its Credit cost plus everything stored in it (≤ 30 s of output). Destroying is never worth more than building.
- There is no attack remote yet: raids will add the weapon and its range checks. Damage is a server API plus a dev command.

### Verification
- Unit: `Structure.spec` 9 tests; full suite 24 specs **238/238**; require sweep **93/93**; client compile 77/77.
- Play: build costs, construction, 30 s deposits (+15 Credits per generator, +3 materials per extractor), the rate cap, all limits, placement clearances, peaceful / war-zone / own-structure rules, destruction rewards (+127 and +180 Credits + 3 materials), profile removal, save, JSON round trip + rebuild, client replication, the remote's codes, console clean.
- Found and fixed in Play: 3 × 0.1 in floating point is above 0.3, so three extractors were scaled by the cap. The cap now has a 1e-9 margin.
- Not testable here: a real leave / rejoin (the Studio mock store lasts one Play session) and a visual check (the screen capture returns only the UI). See TASKS ST-9 / ST-10.

## 2026-12-03 (evening) — Camera-relative flight, boost meter recharges after the cooldown
### Where and safety
- Studio place (Team Create). Drift check first: all 191 scripts matched the repo. Saved as **version 246**. **Nothing was published.**
- The repo folder on disk had a newer local edit of the client `FlightController` that was never in Studio (an attempt at this brief). Its `ref.UpVector = sample.up` line fails in Luau (CFrame fields are read-only), so it would have broken flight in every gravity field. It is superseded here and kept as `Claude outputs/FlightController.client.local-edit-2026-12-03.luau`.
- Changed: `FlightConfig`, server and client `FlightController`, `FlightHud`, `Flight.spec`. `FlightFX`, `GravityController`, `CameraController` and `PlanetBuilder` are untouched; no remote was added or removed.

### Why: the character did not face where the player looked
- Measured in the owner's Play session: body·camera look was 0.23–0.5, and the flight direction was as far as 77° off the camera look.
- Two causes. The body only followed the view yaw (no pitch). The camera aimed at a point in front of the character from a trailing position, so the screen centre was not the direction W flies.

### Decision: the camera look is the flight direction
- The camera aim is now exactly the flight view; only its position trails behind with smoothing. W flies to the screen centre.
- The body turns smoothly to face that look: yaw and pitch, pitch clamped to ±75° (`BODY_PITCH_MAX`) so it never flips. The speed / acceleration lean is added on top.
- The flight "up" still follows the nearest gravity, only to keep the horizon level. Right-drag, touch drag and the right stick turn the camera and the flight view together.
- Yaw and pitch are measured in that gravity-aligned flight frame, not in world space, so they stay correct anywhere on a round planet.

### Found in Play: take-off flew back into the ground
- The walking camera looks ~20° down at the character. With W following the camera look, F then W dived straight back down and auto-landed in under a second.
- On take-off a view below the horizon now eases up to level (60°/s, at most 1.2 s), unless the player turns the camera first. A view above the horizon is kept.

### Decision: the cooldown also pauses the recharge (owner brief)
- The brief says `BOOST_COOLDOWN = 6 -- seconds after boost ends before meter recharges`. So after a boost the meter now waits 6 s, then recharges at 0.2/s. Earlier it recharged at once.
- A full cycle is ~14 s: 3 s boost, 6 s pause, 5 s recharge. Still unlimited; no fuel. Set `BOOST_REGEN_DELAY = 0` to go back to the 9 s cycle.
- A boost now needs 20 % meter (`BOOST_MIN_METER`, ~0.6 s of boost). Without it, the first tap after the cooldown would start a 1 % boost and a new 6 s cooldown. The brief only says "meter > 0", so this is flagged for the owner (TASKS FC-9).
- HUD status shows "COOLDOWN 5s", then "BOOST CHARGING" below 20 %, then "BOOST READY [Shift]".

### Contract (v2.10, unpublished)
- The fly reply stats use the brief's names: `boostMeterMax`, `boostMeterDrain`, `boostMeterRegen` (were `meterDrain` / `meterRegen`), plus `boostRegenDelay`. Boost replies and meter data carry `regenAt`.
- Client and server changed together and v2.9 was never published. Logged as v2.10 pending the owner's confirmation (TASKS FC-12).

### Verification
- Unit: `Flight.spec` 12 tests; full suite 23 specs **229/229**; require sweep **89/89**; client compile 77/77.
- Play (Studio test inputs through the real controller):
  - hovering with four different looks: body·camera look 1.000;
  - W at pitch +25° and −20°: velocity·camera look 1.000;
  - boost 109.8 studs/s; meter held at 1 % for the 6 s cooldown, then recharged;
  - landing (auto, F guided, out of range), death and respawn, server replies;
  - console: no script errors.
- Details in TASKS FC-7 / FC-8.

## 2026-12-03 — Flight restored with an astronaut EVA tune (replaces the Jetpack)
### Where and safety
- Studio place (Team Create). Studio was in Play mode when the session started; it was stopped to edit. Saved as **version 244**. **Nothing was published.**
- Drift check first:
  - Server, shared and test scripts matched the repo.
  - 28 client UI / harvest scripts had collaborator edits (the Galactic / HYPERNOVA UI work, including new `Presenter`, `Kit.Instruments` and `Kit.HoloPlanet`).
  - Two of them were in the flight path. `JetpackHud`: their change (touch button hidden while a panel is open) is carried into `FlightHud`. `UIController`: edited on top of their version.
  - All collaborator files were pulled into the repo at the end.
- `GravityController` and `PlanetBuilder` are untouched.

### Decision (owner brief): back to the Flight architecture, no fuel
The owner called the Jetpack overcomplicated and did not want fuel.
- The v216 Flight modules come back: `FlightConfig`, server and client `FlightController`, `FlightHud`, `Flight_Toggle` `fly` / `walk` / `boost`, `PF_Flying`.
- Tuned to the brief: 45 studs/s cruise, 110 boost, acceleration 80, brake 130, vertical 0.7, take-off 15, lean 45°.
- The Jetpack modules are removed from the place.
- Kept from the Jetpack work:
  - the flame visuals (`FlightFX`);
  - the guided F descent that works from anywhere in a planet field (fast high up, slow final approach). The v216 version only reached 60 studs down.

### Decision: boost meter instead of fuel
- A normalised meter (0–1) drains 0.33/s while boosting and recharges 0.2/s otherwise. It recharges in flight and on foot.
- Boost needs meter > 0 and lasts 3 s or until the meter is empty; the cooldown is 6 s after it ends.
- With the brief's numbers, a full boost ends at ~1 % and the meter is full again before the cooldown ends. In practice that is a 3 s boost every 9 s, forever. A simulated 2 minutes of boosting is in the tests.
- `BOOST_RECHARGE_RATE` (1) and `BOOST_METER_REGEN` (0.2/s) both appear in the brief, with overlapping meanings. The rate is treated as a multiplier on the regen (pets / upgrades can raise it), so the regen stays 0.2/s.
- The server owns the meter: boost reply data plus `PF_FlightBoost`, refreshed 4×/s while it changes. The client predicts it with the same pure function, so the HUD bar is smooth.
- HUD: white ≥ 30 %, yellow below, red ≤ 5 %. Red covers the end of a full boost, because the meter never reaches exactly 0 then.

### Movement: velocity constraint with limited force
- The brief asks for LinearVelocity + AlignOrientation, not direct velocity setting.
- The LinearVelocity target ramps towards the wished velocity at 80 studs/s² (and at 130 when slowing), so speed never snaps.
- `MaxForce` is limited to mass × (gravity + 1.6 × BRAKE) instead of v216's very stiff value, so collisions push back physically.
- The body turns smoothly to the camera yaw and leans:
  - pitch with speed (full 45° at boost speed);
  - an extra kick while accelerating, and back while braking;
  - roll into strafes.
- F in deep space now drops to walk mode, as the brief asks. v216 refused it. CharacterService's recovery then brings the player back.

### Bug found and fixed in Play
- The server only republished the meter on changes of 0.005+, so the attribute stuck at 0.998 and never reached 1.
- The bounds (exactly 1 and 0) are now always published. Re-tested: `PF_FlightBoost` returns to exactly 1.

### Verified
- `Flight.spec` (11). Full suite: 23 specs, 228/228. Require sweep 89/89; client compile 77/77.
- Play: every DoD item (TASKS FT-8). Console: no new errors.

### Not covered
- How it feels in a person's hands (FT-9).
- Server-side movement validation before raids (FT-10).
- A second real player's flames (FT-11).
- The contract version question (FT-12).
- Recovery while flying (FT-13).
- Frame lag around planets (FT-14).

## 2026-12-02 (night) — Astronaut Jetpack (replaces the Flight System)
### Where and safety
- Studio place (Team Create). Saved as **version 225**. **Nothing was published.**
- Drift check first: 180 of 187 scripts matched the repo. Seven UI scripts were being edited by a collaborator during the session (`Hud`, `Kit.Theme`, `Kit.Components`, `Panels.DnaPanel`, `Panels.CodexPanel`, `Panels.QuestPanel`, `HarvestHUD`). They were not touched, and the jetpack HUD only uses the Theme / Components APIs that were confirmed to still exist. Those seven were pulled into the repo at the end, as they were at that moment.
- All pushes were hash-guarded. `GravityController` and `PlanetBuilder` are still untouched; the jetpack uses GravityController's public `detach` / `attach` / `resetFacing`.

### Decision (ADR, Accepted by the brief): forces and torque only
The free-flight controller set a target velocity (LinearVelocity). The jetpack never sets velocity while flying. It uses:
- **four thruster VectorForces** in the body frame: main (W), reverse (S), strafe (A / D) and vertical (Space / Ctrl);
- **one world-space stabiliser VectorForce**, which cancels `Workspace.Gravity`, applies the planet / station field, carries the weight (hover) and holds altitude when there is no vertical input, adds drag (`DAMPING`) inside fields, and applies the soft speed limit and ceiling. Deep space has no gravity, hover or drag, so motion there is pure inertia;
- **an AlignOrientation** that turns the body towards the view at most `TURN_RATE` (200°/s), with lean. Thrust follows the body, so you must turn before you can push somewhere new.

The only direct velocity write left is zeroing it when the character is placed on the ground at landing (walk mode resumes).

### Decision: the fuel loop
- Thrust drains fuel at 7/s at full thrust (×2 boosting). The hover drains 1.5/s in a gravity field. Coasting in deep space is free.
- Fuel refills **only with the jetpack off** (12/s on foot). That is the "land and refuel" loop: hovering forever is impossible.
- Out of fuel, the thrusters stop and the hover carries 97 % of the weight, giving a slow fall that ends in an auto-landing.
- Out of fuel in deep space there is no way to steer, so after 3 s the jetpack switches off and CharacterService's normal deep-space recovery brings the player back.
- The server mirrors the rule: the client reports its predicted fuel on equip, every 2 s, on boost and on unequip. The server clamps it to its own estimate, which never rises while equipped. A client can report less fuel, never more. Boost needs 15 fuel and equipping needs 8.

### What changed (INTERFACES §16 v2.8)
- **New:** shared `Config/JetpackConfig`, server `Services/JetpackService`, client `Controllers/JetpackController`, `Controllers/JetpackFX`, `UI/JetpackHud`, tests `Jetpack.spec` (14).
- **Removed from the place:** `Config/FlightConfig`, server `Services/FlightController`, client `Controllers/FlightController`, `UI/FlightHud`, `Flight.spec`.
- **Kept:** the `Flight_Toggle` remote name, now with actions `equip` / `unequip` / `boost` / `sync` and rate 6 / 1.5. `PF_Flying` → `PF_Jetpack`, plus `PF_JetpackFuel` and `PF_JetpackBoostUntil`. `Travel_Warp`, `Travel_Transition`, `Character_Recover`, `Action_Result` and `Fx_Play` are unchanged and were exercised in Play.
- **CharacterService** skips deep-space recovery and warp pads for `PF_Jetpack`, as it did for `PF_Flying`.
- **F (guided landing) reaches 320 studs down.** The first build kept the Flight System's 60 studs. In Play, F from 87 studs dropped the player into a fall. F now always does a guided descent anywhere inside a planet field: up to 45 studs/s high up, 14 studs/s on the final approach.

### Verified
- `Jetpack.spec` (14). Full suite: 23 specs, 231/231. Require sweep 89/89; client compile 74/74.
- Play: all DoD items (see TASKS JP-8). Screenshots show the hover with the fuel panel and boost flight with the flame trail.
- Console: no new errors.

### Not covered
- How it feels in a person's hands (JP-9).
- Server-side movement validation (JP-10).
- Other players' flames with a second real player (JP-11).
- Contract version question (JP-12).
- `Character_Recover` while equipped (JP-13).

## 2026-12-02 (evening) — Flight System
### Where and safety
- Studio place (Team Create; BortzPortami in the session; Studio was in Edit mode, not Play as the brief said). Saved as **version 216**. **Nothing was published.**
- Drift check first: all 182 scripts matched the repo. All pushes were hash-guarded; at the end all 187 scripts in the place are byte-exact with the repo.
- As required, `GravityController` and `PlanetBuilder` were not touched. Flight uses GravityController's public `detach` / `attach` / `resetFacing` instead.

### What was added (INTERFACES §16, contract v2.7 additive)
- **`FlightConfig`** (shared): `BASE_SPEED` 60, `BOOST_SPEED` 120 (2×), `BOOST_DURATION` 3 s, `BOOST_COOLDOWN` 10 s (counted from the end of the boost), `ACCELERATION` 90, `BRAKE` 140, `LAND_DISTANCE` 6, `MAX_ALTITUDE` 700 (soft ceiling above the nearest planet or THE FORGE), plus camera settings. The movement and validation rules live here as pure functions, so the client, the server and the tests share them.
- **Pets later:** a modifier hook (`speedMul`, `boostMul`, `boostDurationAdd`, `cooldownMul`, clamped) through `FlightController:AddModifierProvider`.
- **`Flight_Toggle`** (new remote) and **server `FlightController`**:
  - It validates take-off (alive, not in a rift, not harvesting, not warping, 1 s cooldown) and boost (flying only, cooldown).
  - It sets the replicated `PF_Flying` attribute and ends flight on respawn, warp or rift.
  - Harvesting and starting expeditions answer `FLYING` while airborne, through a new `RemoteGuard.addGate` (several gates can now coexist).
- **`CharacterService`:** skips its deep-space recovery and warp-pad triggers for flying players. Before, a flyer would have been teleported home after 2.5 s between planets.
- **Client `FlightController`:**
  - **F** (or DPadDown) toggles. Movement is free 3D relative to the view, pitch included. Space / Ctrl go up / down; Shift boosts (touch: SPRINT).
  - The body leans into fast flight. Only the root collides, so planets and structures still block it.
  - **Landing:** automatic when descending onto ground within `LAND_DISTANCE`; F gives a guided descent. Either way the character is placed upright on the surface normal and walking resumes.
  - **Camera:** a smoothed chase camera with occlusion and a boost FOV kick.
- **`FlightHud`:** a status pill ("FLYING · BOOST READY [Shift] · LAND [F]", boost time left, cooldown), a touch FLY / LAND button above SPRINT, and a one-time "press F to fly" hint.

### Verified
- `Flight.spec` (9, new). Full suite: 23 specs, 226/226. Compile 187/187; require sweep 89/89.
- Play (Studio test inputs through the real client controller):
  - take-off: GravityController's movers gone, flight movers on, rose to ~19 studs;
  - 60 studs/s exactly along a pitched view direction, with the camera behind the character (screenshot);
  - boost 120 studs/s for 3 s, then 60; a second boost was refused for 10 s, and the pill counted down;
  - Harvest_Enter while flying answered `FLYING`;
  - hovering 5 s in deep space with no recovery; F there was refused;
  - auto-landing from 40 studs in 1.05 s (upright, altitude 3.0, walking at 23 studs/s afterwards); F landing from 33 studs in 0.93 s;
  - a warp while flying ended flight and walking resumed.
- **Bug found and fixed in Play:** the first ceiling version added its pull every frame, so a player above it was dragged down hundreds of studs. It is now a velocity cap, so it can't build up (regression test added). Re-tested: climbing from 794 drifted back to ~716.
- Console: no new errors. The `81504106 … not found` lines seen in some runs are the Studio player's own avatar hat texture (`Hat1.Handle.TextureID`), not game content.
- **Not covered:** how it feels in a person's hands on keyboard, gamepad and phone (TASKS FL-8), and server-side movement validation for future raids (FL-9).

## 2026-12-02 — Friend Planet Visits
### Where and safety
- Studio place (Team Create; BortzPortami in the session). Saved as **version 214**. **Nothing was published.**
- **Drift check first:** since yesterday, other work had changed 3 scripts in the place ("Meteor Models 3.0": `MeteorVisuals`, `UI/Kit/Theme`, new `tests/MeteorModels.spec`). They were pulled byte-exact into the repo. Every push was guarded by base hashes; at the end all 182 scripts in the place are byte-exact with the repo.

### Owner decision
- Visits are **fully read-only**, so yesterday's co-op harvesting is switched off (`HarvestConfig.COOP.ENABLED = false`). Only a planet's owner operates its harvester. The shared-stream code and its tests stay behind the core option `coop = true`.

### What was added (INTERFACES §15, contract v2.6 additive)
- **`Planet_Visit`** (new remote) — `{targetUserId}` or `{targetSlot}` to visit, `{action = "return"}` to go back. The server checks (pure `VisitRules`): not your own planet, host online with an active planet, friends or same server, you're not in a rift / harvesting / mid-warp, the host is on their own planet (not in a rift, at the station or an event), you're not already there, and 60 s since your last visit (`retryIn` on COOLDOWN). It then warps you with `CharacterService:WarpTo(visitor, slot, ownSlot)` and returns the arrival CFrame it chose.
  - "Friends or same server": a host can only be found if they're on this server, so the friend check (`IsFriendsWith`, cached) only changes the wording ("Your friend …"). Cross-server visits would need a teleport and are not part of this.
- **Read-only:** a new `RemoteGuard.setGate` answers `VISITING` for harvesting, reactions, cosmetics, upgrades, selling, store, quests and expeditions while the player is on another player's planet (active visit or just standing there). Snapshots, reactions, travel and leaving the harvester stay allowed. `Travel_Warp` to another player's planet now answers `USE_PLANET_VISIT`, so visits always go through the rules.
- **Return:** a "VISITING <host>'s planet · read-only" bar with a **Return** button (says "Station" when the visit started there). It returns you to your own planet if you left from it, else to the station. A visit also ends when you travel elsewhere, leave the host planet, or the host leaves (then you're sent back).
- **Host notification:** "[Player] is visiting your planet." (or "Your friend …", plus "(n visitors now)"), throttled per visitor/host pair.
- **Showcase:** clicking or tapping a holo planet at the station's PLANET HOLOGRAM opens that planet's showcase, which offers "Visit this planet" only when the owner is online and it isn't yours. The Social panel and Showcase visit buttons use the same rules and show friendly reasons.

### Verified
- `Visit.spec` (11, new), `CoopHarvest.spec` updated. Full suite: 22 specs, 217/217. Compile 182/182; require sweep 87/87.
- Play, one real player with simulated hosts on slots 3/4/5 through the Studio hook:
  - refusals: own planet, offline user, host away, rate limit, not visiting, old Travel_Warp route;
  - a visit to slot 3 landed 0.5 studs from the server's arrival CFrame, with the visit bar showing;
  - while visiting, Harvest_Enter / Fire, Evolution_React / Cosmetic, SellMaterial, PurchaseUpgrade, Store_Action and Quest_Action all answered `VISITING`, while the snapshot and Social_Action worked;
  - again → ALREADY_THERE; another planet → COOLDOWN "in 36 s";
  - a real mouse click on Return brought the player back to their own planet; a visit started at the station returned to the station;
  - host leaving sent the visitor back home;
  - the host toast "Your friend Test Visitor is visiting your planet." appeared (screenshot).
- Hologram click: a click on the holo ring picked the holo planet under the cursor (the "unclaimed" toast appeared for the planets hit).
  - Fixes made while testing: the holo planets can't be raycast (`CanQuery = false`), so picking uses their screen positions and prefers the front-most one; clicks use `ScreenPointToRay`-compatible coordinates.
  - The ring keeps orbiting, and the only owned planet here is your own, so opening a showcase for *another* player's planet from the hologram was not driven by a click in Studio.
- Console: no new errors from visits. The known boot-time `203785492` asset lines remain. In one of the three Play runs, three `ContentId rbxassetid://81504106 … not found` lines appeared. They did not come back when the same visit / toast / return steps were repeated, and that id is not in the repo or in any instance of the place.
- **Needs two real players (TASKS FV-8):** a real host, their toast, the visitor seeing their planet, the Showcase Visit button for an online owner, and the "Your friend" wording for a real friend pair.

## 2026-12-01 (evening) — Co-op Harvest Session
### Where and safety
- Studio place (Team Create; collaborators BortzPortami and CysioToSzefu were in the session). Saved as **version 205**. **Nothing was published.**
- Drift check first: all 178 scripts in the place matched the repo. Every push was guarded by base hashes and exact anchors; the 7 touched scripts are byte-exact with the repo.

### What changed (INTERFACES §14, contract v2.5 additive, no new remote)
- **One meteor stream per planet slot** (`HarvestSessionCore`): players operating the same harvester share the stream; it is generated once (the first session hosts it) and every spec goes to every operator. A late joiner gets the live stream; if the host leaves, another operator takes it over. The first-capture tutorial stays solo.
- **Capture removal:** the first valid capture claims the meteor for everyone; the others get `Harvest_Event {type="removed"}` and their clients fade it out. Shot verification stays per player (own aim, fireTime, charge, reload, focus) through `HarvestRules`.
- **Rewards:** only the shooter, through `EconomyService:RewardHarvest`.
- **Sync bonus:** `HarvestConfig.COOP_SYNC_WINDOW = 1.5` s, `COOP_SYNC_MULTIPLIER = 1.25`. When two different players capture within the window, the later capture gets ×1.25 directly and the earlier one gets the difference as a materials-only top-up (no second energy cost), with a "SYNC BONUS" notice.
  - Decision: the spec asks for the bonus on *each* capture in the window; the earlier capture's reward is already paid when the later one happens, so it is topped up afterwards instead of being delayed.
- **Entry:** `Harvest_Enter` uses the nearest console in reach whose planet owner is on the server (own or visited), up to 4 operators (`HARVESTER_FULL`). Visitors use the owner's planet context and leave with `owner_left` when the owner leaves.
- **Travel:** `Travel_Warp` to another player's slot requires that owner to be on the server (`NO_OWNER`); arrival uses the existing pad logic.
- **HUD:** a crew strip "CO-OP <names>" in the harvester panel (with "· <owner>'s planet" when visiting), "SYNC x1.25 with …" on the capture flash, and the harvester prompt is enabled on every planet whose owner is online.
- Studio hook commands `ghost_start` / `ghost_fire` / `ghost_end` / `autofire` (Studio only) to test co-op with the single Studio player.

### Verified
- `CoopHarvest.spec` (10 tests, new). Full suite: 20 specs, 201/201. Compile: 156 modules, 0 errors. Require sweep 86/86.
- Play, with one real player plus a simulated second operator (server-side session through the hook):
  - same stream: shared tables, and the same ids reached the client;
  - a capture by the peer removed the meteor from the player's client 0.17 s later;
  - sync both ways: the player's capture right after the peer's got ×1.25 (Plasma/good: 1.6 → 2.0, "with Co-op Test Pilot"); the player's earlier capture was topped up +1 Crystal Fragments, and the client showed the notice;
  - the crew strip was shown (screenshot) and cleared when the peer left;
  - `Travel_Warp` to an unowned slot → `NO_OWNER`.
- Console: no new errors from harvesting. Three `ContentId rbxassetid://203785492 … Asset type does not match` lines appear at boot, before any harvesting. No script or instance in the place references that id (searched in Edit).
- **Not covered in Studio (needs two real players; TASKS CO-9):** a visitor entering another player's console, the `owner_left` ending, and the shooter's on-screen "SYNC x1.25" flash text, which the server result drives but which real input did not trigger here.

## 2026-12-01 — Global leaderboards (OrderedDataStore)
### Where and safety
- Studio place (Team Create, a new Studio instance; it was in Edit mode). Saved as **version 203**. Versions 198–202 were saved by other work in the place today. **Nothing was published.**
- **Drift check first:** 4 client visual scripts had been edited directly in the place today, marked "Project Ascension (2026-12-01)": `MeteorVisuals`, `FormationArt`, `PlanetDecorator`, `CosmeticsFX`. They were pulled byte-exact into the repo, and your computer had the older versions. The other 171 scripts matched.
- Every push was guarded by base hashes and exact anchors. At the end, all 11 touched scripts plus the 4 pulled ones were byte-exact with the repo. Play used the mock data store and the in-memory leaderboard store; no real DataStore was touched.

### What was added (Live Gameplay; INTERFACES §13, contract v2.4 additive)
- **`LeaderboardService`** (server) with the three OrderedDataStores the spec names:
  - `LB_PlanetStage`: highest stage ever reached. `planet.stageAt` keeps every stage reached, so a respec doesn't lower it.
  - `LB_Reactions`: reactions discovered in the Codex, by the same rule as the Codex and the badges.
  - `LB_Credits`: lifetime credits, the existing `stats.creditsEarned`. That already counts every positive credit change, so no new counter was needed.
- **Environments:** the store follows the profiles. Studio uses an in-memory `MockOrderedDataStore`, so nothing is saved. The live test environment uses scope `"test"`, and production the default scope, so test entries never mix with production. The board names stay exactly as specified.
- **Writes** use server values only and happen after committed changes: stage-up, reaction discovery, economy commit and session end (`ProfileReleasing`).
  - A sweep every 5 s writes an entry only when its value grew, at most once per minute per player per board. Credits are written at most every 5 minutes while online, then once more after the player leaves. Nothing is written per harvest shot.
  - `UpdateAsync` never lowers an entry. The request budget is checked first, and a failed write is retried at the next interval.
  - `profile.leaderboard` (additive, no schema bump) remembers what was confirmed, so a rejoin doesn't rewrite unchanged entries.
- **Reads:** each board is read once a minute per server (top 100 in one page) and shared by every request.
  - Players in the same server are merged in with their live values. Ranks are competition ranks (ties share a rank). The own rank is exact inside the top 100.
  - If the store is unavailable, the last good list (or this server's players) is served and the problem is logged once. The player never sees an error.
- **Remotes:** `LB_Request` (rate limit 3 burst / 1 per 2 s) and `LB_Response`, carrying the top 10 with names, values and ranks, the player's own row, and the source. Existing remotes are unchanged.
- **`LeaderboardPanel`:**
  - tabs Planet Stage | Reactions | Credits, with gold, silver and bronze for the top three;
  - your row highlighted with "YOU", plus a "Your rank" card;
  - "Studio test data · not saved" or "Offline · last known" when that applies;
  - it requests data only when opened or when you switch tabs, and never polls.
- **Access:** the dock button "Ranks" (new podium icon), hotkey **G**, and a "View leaderboards" prompt at THE FORGE's Planet Registry board.
  - Panels are built on first open, so `UIController` now runs an optional `init()` per panel at registration. Without it, the prompt would only have appeared after the panel had been opened once; the Play test caught this.
- **Fix found in Play:** when five players tie at a rank just past row 10, the viewer is now shown first in their tie group (`LeaderboardConfig.topFor`). Before, the card said "#8 · in the top 10" with no highlighted row.

### Tests (Studio, the Team Create place)
- Compile: 180 scripts, 0 errors. Require sweep in a running server: **86/86** (83 + LeaderboardConfig, MockOrderedDataStore, LeaderboardService).
- Specs: **181/181** across 19 specs. New `Leaderboard.spec` (5): the exact store names and limits; values (respec, junk); competition ranks, live merge and own rank; write gating and entry keys; the mock store, schema and JSON.
- Play, mock store:
  - two real reactions → one coalesced write per board, and `profile.leaderboard` updated;
  - more progress within the minute waited and was written after it; credits waited 5 minutes; an unchanged flush wrote nothing;
  - session end wrote the grown credits right away;
  - with 12 seeded players, each board returned its top 10 with names and ranks, and the own rank was #8 / #11 / #11;
  - a second request within the minute did no store read;
  - an injected store failure gave the stale list; with no cache and the store down, the in-server players were shown, and it recovered after 15 s;
  - the 4th rapid request got RATE_LIMITED and an invalid key INVALID_PAYLOAD;
  - the tied viewer is shown in their group; the dock button and the hub prompt (E at the Planet Registry) open the panel.
- Console: no new errors. The only warnings were the deliberately injected store failures and the rate-limit rejection, plus the known `ContentId 203785492` line.

### Pending
- One live check in the private test experience with real OrderedDataStores (TASKS LB-6, with Q-7.8).

## 2026-11-30 (evening) — Retention #3 Roblox badges + streak decisions confirmed
### Where and safety
- Studio place (Team Create; Studio was reopened, new instance). Its Play session was stopped so the scripts could be edited. Drift check first: all 172 place scripts were byte-identical to the repo. Work saved as **version 197**. **Nothing was published.**
- Every push was guarded by base hashes and exact anchors; at the end all 11 touched scripts were byte-exact with the repo. Play used the mock data store and a **mock badge backend** (`PF_BadgeHook`), so no real badge was awarded.

### Owner decisions (confirmed in the #3 prompt)
- Kept as built: the reward values (days 2, 4–6, 8–13 included), the track cycling back to day 1 after day 14, the retroactive starter quests (there are no players yet) and the current economy (~473 credits/day, ~2,388/week).
- **Changed: an unclaimed streak reward is now LOST at the end of its UTC day**, instead of being paid the next day.
  - `LoginStreak.ensure` now only advances the streak and returns `changed`; QuestService no longer pays the earlier day.
  - Missing a claim does not break the streak; missing a login does.
  - The Quests panel shows "Today: … · expires in 3h 28m" and explains the rule. The ready toast ends with "before 00:00 UTC".
  - `Streak.spec`: the AUTO case became LOST.

### #3 Roblox badges (Live Gameplay; INTERFACES §12, contract v2.3 additive)
- `PF_Shared/Config/BadgesConfig` lists the 7 badges from the owner's list, each with `badgeId = 0` (placeholder) and a pure `awardCondition(profile)`, or an `event` for Solar Survivor and Week Warrior.
  - Helpers: `due`, `isConfigured`, `discoveredReactions` (the Codex rule: a discovery date, any of the 30 reactions), `isOnPlanet` and reconcile functions.
  - A config module (not `MonetizationConfig`) so the badge list stays readable.
- New server `AchievementService`, with no remotes, booted after QuestService and before TelemetryService. It listens to:
  - `EvolutionService.StageChanged` → stage 1 / 3 / 4;
  - `ReactionCompleted` → 15 discoveries;
  - `ProfileChanged("expeditions")` → completed rift (the same `RecordExpedition` a finished rift calls);
  - `QuestService.StreakClaimed` → Week Warrior, together with the day-7 payout (any payout at streak ≥ 7, so a missed day-7 claim is caught by the day-8 one);
  - `WorldEventService.EventActivated("SolarStorm")` → Solar Survivor.
  - It also re-checks everything on profile load.
- The wiring lives in AchievementService and listens to the existing service signals. EvolutionService, ReactionEngine, RiftService, WorldEventService and LoginStreak are unchanged apart from the streak rule above. That keeps each badge rule in one place.
- **Solar Survivor:** the storm has no damage mechanic, so "survive" = **60 s on a planet during one active storm** (`SOLAR_SURVIVOR_SECONDS`; the storm lasts 180 s). "On a planet" means:
  - the current world is a planet slot, not THE FORGE;
  - the player is not in a rift and is alive;
  - the character is within 2 × planet radius of that planet's centre.
  - The time adds up across the storm (leaving and coming back pauses it).
- **Awarding:**
  - `BadgeService:AwardBadge` runs in `pcall`, only for configured ids. Id 0 is a silent no-op: no call, nothing advertised.
  - `profile.badgesAwarded[tostring(id)] = time` is written only after Roblox confirms (`AwardBadge` true or `UserHasBadgeAsync` true). String keys are used because DataStore JSON can't hold sparse numeric keys; the spec's `badgesAwarded[badgeId] = true` became that.
  - A failed call is retried at the next check and warns once per badge.
  - Event badges are kept in `profile.badgesEarned[key]`, so they are awarded once the owner adds the id.
  - Checks are serialized per player.
- Profile: two additive maps, repaired by `ProfileSchema.reconcile` (no `SCHEMA_VERSION` bump).
- Telemetry: custom event `BadgeEarned`, with CustomField01 = badge id and CustomField02 = badge name.

### Tests (Studio, the Team Create place)
- Compile sweep: 175 scripts, 0 errors. Require sweep in a running server: **83/83** server + shared modules (81 + BadgesConfig + AchievementService).
- Specs: **176/176** across 18 specs. New `Badges.spec` (4): config / names / reachability, conditions incl. 14 vs 15 discoveries and junk profiles, `due` (id 0 no-op, awarded guard, recreated id), planet range + schema / JSON persistence. `Streak.spec` LOST case.
- Play, badges:
  - placeholder ids: a real stage-up through two real reactions → **0 BadgeService calls**;
  - test ids set → the already reached Stage 1 badge awarded on the next check, and a repeat check made no new call;
  - stage 3 and 4 → Terraformer and Advanced World;
  - dev `expedition` (real `RecordExpedition`) → Rift Master;
  - 14 discoveries + a real reaction → nothing; 15 → Cosmic Collector;
  - real day-7 claim from the client → 500 cr + Cosmic Catalyst + Devoted Orbit + Week Warrior;
  - a real Solar Storm (Event_Dev) → timer counted on the planet, paused at THE FORGE (onPlanet false), resumed at home, badge at 60 s while active;
  - mock failure → not recorded, one warning, retried and recorded after recovery;
  - 8 `BadgeEarned` telemetry events;
  - forced save → stored JSON has both maps.
- Play, streak: the unclaimed day 3 → nothing paid at the next day (credits unchanged), the day-4 claim paid only 140, and a second claim got ALREADY_CLAIMED. The panel screenshot shows the expiry countdown.
- Console: no new errors or warnings. Only lines from the test scaffolding itself (one query typo, and the deliberately induced mock-failure warning) plus the known `ContentId 203785492` messages.

### Pending (owner)
- Create the 7 badges on Creator Hub and send the ids (TASKS BA-5). Until then nothing is awarded and nothing is shown.
- After that, check one real award in a live private test server (BA-6); Studio can't award real badges reliably.

## 2026-11-30 — Retention #1 Daily login streak + #2 Quest rewards & visibility
### Where and safety
- Worked in the Team Create place open in Studio (owner instruction 2026-11-27). Checkpoint before any change: **version 190**; work saved as **version 194**, then **195** (telemetry label fix). **Nothing was published.**
- Drift check first: 9 place scripts were newer than the repo and were pulled byte-exact (`SkyActivator`, `SpaceBackdrop`, `EventFx`, `HarvestController`, `HarvestFX`, client `Main`, new `PlanetImpostors`, new `SpaceSkyConfig`, new `SpaceSky.spec`). The 13 scripts this change edits were identical to the repo before editing.
- Every push was guarded by the base hash and exact anchors and checked against the repo file hash afterwards; at the end all 24 touched scripts were byte-exact with the repo. Play sessions used the mock store (`persistent=false`); no DataStore was read or written. Temporary test harness scripts existed only inside Play sessions.

### #1 Daily login streak (Live Gameplay; INTERFACES §11.1)
- New pure `PF_Shared/Quests/LoginStreak` (no clock, no Instances). A login day is a UTC day, the same clock as the daily quests. On the first sight of a new day (join, or the existing 30 s rollover check while online) the streak advances: next day → `n + 1`, any gap → `n = 1`, never backwards (a lagging clock changes nothing).
- Claim once per day via `Quest_Action {action = "streak"}`. No new remote, so the protected remotes are untouched. QuestService grants credits + items in one `EconomyService:Transact` (new reason `Streak`, overflow clamp) and undoes the claim if the grant fails. The client only sends the intent.
- Rewards follow the owner's spec: day 1 100 cr · day 3 200 cr + 1 Frost Seed · day 7 500 cr + 1 Cosmic Catalyst + cosmetic **Devoted Orbit** · day 14 1000 cr + rare cosmetic **Starlit Mantle**. Two new `ItemCatalog` cosmetics; they are equippable, not premium, and rendered by the existing generic CosmeticsFX path. The days in between are modest credits (120–240), plus Ember Core on day 10 and Ion Spark on day 13. The full 14 days pay 3,620 credits (≈ 259/day).
- **After day 14 the reward track cycles** back to day 1 while the streak number keeps counting (best streak is kept). A cosmetic the player already owns pays +300 credits instead.
- An unclaimed day's reward is **paid automatically** when the next login day starts, like the quests ("nothing is lost").
- Persisted as `profile.login = {v, d, n, c, best, total}`. It is additive and repaired by `ProfileSchema.reconcile` → `LoginStreak.reconcile`. **No `SCHEMA_VERSION` bump**: a bump would make older servers refuse these saves as FUTURE_SCHEMA. New and old profiles get the default section.
- UI (Quests panel, dock "Quests", hotkey Y) has a streak card on top:
  - streak length and BEST N DAYS;
  - the 14-day track, with today's tile in gold, past days in cyan and gold borders on the day 3 / 7 / 14 milestones; tooltips show each day's reward;
  - "Today: …" reward text, and a Claim button that shows "Claimed" plus the time to the next reward.
- Toasts and badge: `QuestNotifier` shows one "Daily reward ready: N-day streak (reward day X of 14) — claim it in Quests (Y)" toast per streak day. The dock badge adds +1 while the streak reward is unclaimed.
- The old display-only quest streak (consecutive days with a claimed daily) is still computed and saved but no longer shown; the login streak replaces it in the UI.
- Roblox **badge** progress for day 7 is not wired yet: it belongs to feature #3 / L-8.6 (the owner creates the badges on Creator Hub first). The hook is ready: `QuestService.StreakClaimed(player, trackDay, streak, auto)`.

### #2 Quest rewards & visibility (Live Gameplay; INTERFACES §11)
- What already existed: claim granted credits + XP, auto-grant at rollover, completion toasts and a dock badge. Added:
  - **6 daily + 6 weekly** quests per period (was 3 + 3), still picked by the deterministic `QuestRules.pick(userId, kind, idx, level)`. The pools grew to 9 daily and 10 weekly with new metrics, so picks still vary day to day and a level-1 player (no rift quests) still gets 6.
  - New metrics, server-fed only:
    - `matter` (matter collected per capture) and `rare` (uncommon-or-rarer captures), both from `HarvestService.CaptureCompleted`;
    - `stage` (planet stage-ups, `EvolutionService.StageChanged`);
    - `hub` (trips to THE FORGE, new `CharacterService.Warped` signal fired after a successful `WarpTo`; warps home don't count).
  - Item rewards: quests may carry `materials` / `catalysts`. W_Matter pays a Frost Seed, W_Rare a Cosmic Catalyst, the starter quests as below. Credits and items are granted in one transaction; the claim response and toast now list the items.
  - **Starter quests** (period `"once"`, never reset), each with a starter reward:
    - First capture: 100 cr / 25 XP
    - First reaction: 150 cr / 30 XP + Frost Seed
    - First stage-up: 300 cr / 50 XP + Cosmic Catalyst
    - First rift: 300 cr / 60 XP + Cosmic Catalyst

    They are seeded from what the profile already did, so existing players can claim the ones they have already earned. Claimed starter cards hide in the panel.
  - Panel: Starter goals, Daily and Weekly sections, reward text with items, a quests-completed counter, and a note that unclaimed rewards are paid at the reset.
- `earn` no longer counts streak credits, just as it already skipped quest credits.
- Telemetry: streak credits are logged as economy source type TimedReward (like `Quest`), and starter-quest claims as `QuestClaimed "Starter - <id>"` (they would otherwise have shown as "Weekly").
- Economy impact (if a player does everything): daily quests ≈ 250 → ≈ 473 credits/day, weekly ≈ 1,250 → ≈ 2,388/week, plus the streak at ≈ 259/day and 850 one-time starter credits. Everything is in `QuestConfig` / `LoginStreak.REWARDS` and can be tuned.

### Contract v2.2 (additive; INTERFACES §1, §2.1, §3.3, §4, §5, §11, §11.1)
`Quest_Action` `action = "streak"` and `period = "once"`; optional `materials` / `catalysts` in claim data and quest views; snapshot `login`; persisted `profile.login` and `quests.once`; reason `Streak`; signals `CharacterService.Warped` and `QuestService.StreakClaimed`. No new remote, nothing renamed or removed. `Travel_Warp`, `Travel_Transition`, `Character_Recover`, `Action_Result`, `Fx_Play`, `Evolution_React`, `Evolution_Commit`, `Harvest_Event` and `Economy_PurchaseUpgrade` are unchanged.

### Tests (Studio, the Team Create place)
- Compile sweep: 172 scripts, 0 errors. Require sweep in a running server: **81/81** server + shared modules.
- Specs: **172/172** across 17 specs. New `Streak.spec` (6): config / owner values / catalog ids / Streak reason, advance / same day / gap / never backwards, claim once and unclaim, auto-pay, cycle, view and persistence (new, old and corrupt profiles). `Quests.spec` +2 (starter quests, new metrics and 6 + 6 picks).
- Play (mock store):
  - streak 1 on join, then claim +100 and ALREADY_CLAIMED on a second claim;
  - simulated next day → streak 2 and claim +120;
  - day 3 left unclaimed → auto-paid 200 + Frost Seed the next day;
  - gap → day 4 auto-paid (+140) and reset to 1;
  - day 7 → 500 + Cosmic Catalyst + Devoted Orbit, which equips;
  - day 21 (track day 7 again) → duplicate, 800 credits;
  - day 14 → Starlit Mantle, equipped;
  - forced save → stored JSON → reconcile keeps `login`, `quests.once`, cosmetics and credits.
- Play, quests:
  - a real warp to THE FORGE counts `hub` (the warp home doesn't);
  - an uncommon capture feeds capture / matter / rare; a stage-up completes the starter quest;
  - claims grant credits + XP + Cosmic Catalyst; NOT_COMPLETE, ALREADY_CLAIMED and RATE_LIMITED codes are correct.
- UI checked in screenshots: streak card states (claimable / claimed), the track, starter / daily / weekly cards, claim buttons, item toast, badge counts and the join toast.
- Console: no new errors or warnings (only the pre-existing `ContentId 203785492` messages; other lines came from the test scaffolding itself).

### Decisions for the owner (Pending-human, see TASKS RE-5)
1. Reward values for the days the spec left open (2, 4–6, 8–13).
2. Cycle vs. stay at max after day 14: chose **cycle the track, keep counting the streak**.
3. Auto-pay a forgotten day's reward at the next login day (vs. losing it).
4. Day 7 / 14 cosmetics are new catalog items; the Roblox badge comes with #3.
5. Starter quests are credited retroactively for existing players.
6. Daily / weekly quest income roughly doubles with 6 + 6.
7. The old "quest streak" text is replaced by the login streak in the UI.

## 2026-11-27 — Planet-first spawn + THE FORGE as a spaceship social hub
### Where and safety
- Owner instruction (2026-11-27): work happens in the place open in Studio (Team Create, placeId 79132282456701), no longer in the local file. Checkpoint saved as **version 180** before any change; work saved as **version 183**. **Nothing was published.**
- Before editing, all 163 place scripts were hashed against the repo. The 8 scripts this change touches were identical to the repo. 7 others had changed in the place (marked "P0 2026-11-27", another session): `SpaceBackdrop`, `HarvestHUD`, `Hud`, `SprintButton`, `UIRoot`, `SurfaceSkin`, `EventHud`. They were pulled byte-exact into the repo, which now mirrors the place (167 scripts). The 2026-11-24 local-file versions are kept in `Claude outputs/superseded-2026-11-24/`.
- Every push was guarded: exact anchors or a base hash, and the final source hash compared with the repo file. Play sessions used the mock store (`persistent=false`); no DataStore was read or written.

### Spawn (Developer A, CharacterService / PlanetBuilder)
- Join, death and `Character_Recover` "respawn" load the character at **home**: the player's own planet (`PlanetSlotService:GetSlot`, required lazily because it boots after CharacterService); THE FORGE hub only without a slot. The first spawn waits ≤ 5 s for the slot (ProfileService assigns it on join, normally within 1–2 frames).
- `Slot_n.SpawnPoint` is now a `SpawnLocation` at the same CFrame (`WorldLayout.getPlanetSpawn(slot)`, deterministic per slot). It is set as `Player.RespawnLocation` before every load and must be **Enabled**: tested in Studio, a disabled SpawnLocation is ignored as RespawnLocation (the character appeared at the hub first, then moved). Enabled, the new character appears exactly at the planet spawn (0.0 studs).
- "recover" (and automatic deep-space / safety-floor recovery) returns to `spawnTarget` = the world the player is in (last warp destination, else home). `SpawnOverride` (rift checkpoints) still wins. New read-only `CharacterService:GetHomeTarget(player)`.
- Onboarding: no step decision until the character exists (prevents a "reach your planet" flash for players about to land on it).

### THE FORGE → spaceship social hub (StationBuilder, HubService, HubRules, HubAmbience)
- No Neon anywhere (455 → 0 parts): steel / gunmetal / diamond-plate deck and bridges, painted floor markings (slot-coloured guide lines, yellow safety rings), metal reactor rings, ForceField drive core and exhaust, red glass beacon. Deck, dock, pad and portal geometry and collision are unchanged, and every name other code looks up is kept (`Reactor.Core`, `Docks.Dock_n.GateBeam.Sign`, `WarpPad`, `RiftSurface`, `CosmeticShop`).
- Hangar frame: 8 light masts between the docks (r 79.5) with warm floodlights (SpotLights, no shadows) and a 24-sided overhead truss. Station 750 parts (budget 800 kept; the first cut was 806 and the truss was trimmed), 7 PointLights + 8 SpotLights.
- Social points: **RIFT CREW** board over the portal (who is in the hub now + the forming crew, launch countdown) and a "RIFT CREW · MEET HERE" muster ring; **PLANET REGISTRY** board + owner tags on the hologram planets; **COSMIC STORE** sign (was "Store opening soon"; the existing Open Cosmic Store prompt is unchanged); directory pylons name the hub's points.
- `HubService` (new, server, presentation only, no remotes) writes the boards: registry on SlotAssigned / SlotReleased (+ 10 s safety refresh), crew board every 1 s. Texts and the hub volume come from the pure `PF_Shared/Hub/HubRules` (+ `Hub.spec`, 4 cases). `RiftService:GetLobbyView()` (new, read-only) feeds the crew list.
- Lighting: global Lighting is unchanged (planets keep their night look; solar-storm events and rifts own Lighting writes). The client `HubAmbience` fades a dedicated `Lighting.PF_HubGrade` ColorCorrection in only while the camera is inside the hub: neutral-warm tint, −22 % saturation, slightly dimmer, more contrast. Reduced motion = instant switch.
- Contract v2.1 (additive, INTERFACES §3.3 / §6 / §8 + change log): `GetHomeTarget`, SpawnLocation spawn points, `GetLobbyView`, HubService. No remote, payload or schema change.

### Tests (Studio, the Team Create place)
- Compile sweep 167 scripts / 0 errors. Require sweep of every server + shared module in a running server: **79/79** (77 + HubService + HubRules).
- Specs **156/156** (150 + Hub.spec 4 + World.spec 2 new: hub has no Neon / boards / muster ring / masts clear of the docks; SpawnLocation at the exact spawn CFrame and clear of solid detail; plus the "slot centres above Y = 0" assert that closes A-0.1). World.spec light budget now counts every Light class (cap 16, never shadow-casting) instead of PointLights ≤ 10.
- Play T1–T10, all passed:
  - T1 join → own planet Slot_1, 0.50 studs from the spawn (settled), upright.
  - T2 Travel_Warp "station" → hub spawn; hub grade on.
  - T3 "recover" on the hub → hub spawn; T3b "recover" on the own planet → planet spawn.
  - T4 death on the hub → respawn on the own planet after 3.4 s, first seen at the planet spawn.
  - T5 planet pole pad → dock 1 arrival; T6 hub pad 1 → planet spawn; T7 Travel_Warp "station" then "home" → planet spawn.
  - T8 SpawnOverride → override CFrame (RiftService hook restored).
  - T9 no slot → hub spawn (RespawnLocation = `PF_StationSpawn`, registry row "open"); slot back → planet.
  - T10 Expedition_Start at the muster ring → crew board "Crew forming 1/8 · launching in 7s"; leave → "Portal ready".
  - Onboarding on join: step 2 "Capture your first meteor" + ForgeBot "Welcome home!" (no dock-pad line).
- Console: no new errors or warnings (only the pre-existing `ContentId 203785492` message).
- Not done: "after" screenshots — Studio's 3D viewport stopped rendering mid-session (also in Edit mode; the 2D UI still rendered); "before" shots were taken. No two-player test; mobile not re-checked.

## 2026-11-24 (night) — P0 surgical hotfix: space background, harvester reticle HUD, mobile landscape
### Safety
- Edited and tested only in the **local place file** (`place/planet-forge.rbxl`, saved with Ctrl+S). The published place was not opened for writing; **nothing was published**.
- Rollback checkpoint taken before any edit: `place/checkpoints/planet-forge_pre-P0-hotfix_2026-11-24.rbxl` (sha256 `3b94e1e9…196f`).
- Collaborators: the three device scripts were byte-identical to the M0 extraction before commit (no concurrent edits).
- Not touched: DataStore, profiles, economy, harvest cooldowns, meteor rarity, planet DNA, gravity, movement, server authority. Only three client scripts changed.

### Changes
- `src/client/Environment/SpaceBackdrop.luau`: `buildNebulae()` removed in every sky mode (the camera-locked Neon / transparent glow spheres that read as "circles"). Stars (StarCount 5000), shooting stars, gas giant, distant world, asteroid belt, dust and gameplay visuals stay. `build()` now destroys any old `Backdrop` and `Nebulae` objects first, so nothing comes back after a respawn, rejoin or environment switch. The baked skybox is not forced at night (ClockTime 20.5 still skips it). The belt layout shifts slightly because the RNG stream no longer includes the nebula draws.
- `src/client/Harvest/HarvestHUD.luau`: the status text and reload bar are positioned every frame by `_placeStatus`: inside the device safe area (`ScreenInsets = CoreUISafeInsets` probe, 8-px margin), never over FIRE / NEXT / EXIT / the info panel. The default spot is right of the reticle. It moves left near the right edge and above near the bottom, lifts above or drops below touch buttons, and keeps its spot unless a better-ranked one wins by 12 px (no flicker). Side flips fade in over 0.12 s. The reticle position (aim point), hit detection, server validation and capture logic are unchanged (`Δaim = 0.0` at every test position).
- `src/client/UI/Hud.luau`: in "short" layouts (canvas height < 520) the objective card goes compact (single-line title and detail; when space is tight the optional rows drop in the order header, detail, progress; title and action/discoveries footer always stay) and "Next discoveries" collapses into a `Discoveries · N` chip that opens a popover. The action dock sits between the measured thumbstick and jump-button zones (1–3 rows, scaled), so movement controls stay free. Wide layouts are unchanged.

### Tests (Studio Play, local file)
- Sky at QualityLevel 21 (the nebulae only render at high quality): circles present before, gone after, same camera directions; 0 nebula/galaxy instances; backdrop parts 267 → 197. Respawn: 1 Backdrop, 0 nebula.
- Reticle at 1920×1080: centre, all four edges, the four corners and beside the info panel: status/bar inside the safe area and clear of buttons. Reload (`RELOADING 1.1s` + bar) at the bottom-right corner: inside and clear. 740×360 phone: right-mid, bottom-right (on FIRE), top-right, bottom-left all inside and clear.
- First capture: `CAPTURE` after two timing misses; "Captures this session: 1". Meteor variants seen live: Ice, Magma, Iron.
- Mobile: 844×390 and 740×360 (UI scale 0.72 and 0.9), fresh / collapsed / expanded: no overlaps except the pre-existing Jump × Sprint (TASKS H-6). At 740×360 the compact card overlaps the thumbstick's resting zone by 21 px; it is passive (`Active = false`), and a drag started there moved the character 11.9 studs. 1280×720: wide layout, no overlaps.
- Output: no new errors or warnings (only the pre-existing `ContentId 203785492` messages).
- Unit suite: 149/150 on the local copy. The failure is D1's first assertion `game.GameId == 10778085398`, which only holds in the published place (a local file has GameId 0); the remaining D1 assertions pass (7/7 with the two identity lines skipped). Run per spec, because the whole suite in one call outlasts the MCP timeout (Monetization alone takes 9.7 s).
- Not done: a real phone; the reload bar at a phone resolution; 9 of the 12 meteor variants live (all 12 are covered by `MeteorV2.spec`); frame-time measurement (only part counts).

## 2026-11-24 (night) — Contract v2.0 accepted (D-1…D-9 decided)
- Project owner accepted `docs/INTERFACES_v2_PROPOSAL.md`: D-1 = (a) re-baseline; D-2…D-9 = the drafted defaults.
- INTERFACES.md: header now `CONTRACT_VERSION = 2`, `SCHEMA_VERSION = 2`, `SNAPSHOT_VERSION = 1`; new §0 Versions; §1–4 replaced by the v2.0 text ("proposed" wording turned into decisions); §5 has a 2.0 row (breaking). §6–11 unchanged.
- TASKS.md: M0.0f done; B-0.1…B-0.4 rescoped to the [NEW] items; B-0.5 and A-0.2 marked done (already in code); A-0.1 narrowed to one missing assert; A-0.3 dropped (D-8). The proposal and reconciliation docs are marked decided.

## 2026-11-24 (evening) — M0 reconciliation + contract v2.0 proposal
### Reconciliation (read-only, `docs/M0_RECONCILIATION.md`)
- INTERFACES §1–4 (v1.0, "not yet implemented") no longer matches the game. The shipped protocol follows §6–11 (v1.1–v1.11): 33 domain remotes (21 C→S, 12 S→C: `Harvest_*`, `Evolution_*`, `Economy_*`, `Profile_Snapshot`…) instead of the v1.0 table, about 100 result codes instead of 13, ProfileSchema v2 (DNA, Credits, materials) instead of schema v1, lazily created remotes instead of a `Net` module.
- M0 status: done in code — B-0.5, A-0.1, A-0.2. Partly — B-0.2 (`Signal`; validators live in `RemoteGuard`), B-0.3 (`RemoteGuard`, no `Net`), B-0.4 (`TestRunner`, no contract self-check). Missing — `Contracts/*`, `Trove`, `Seed`, `Net`. Superseded — A-0.3.
- Suite: 150 `it` cases across 14 specs (static count; not run, the code is not synced into Studio yet, M0.0c).

### Contract v2.0 proposal (`docs/INTERFACES_v2_PROPOSAL.md`, Proposed — not accepted)
- Drafted for D-1 option (a): §1–4 re-baselined to what runs. `CONTRACT_VERSION = 2`, `SCHEMA_VERSION = 2`, `SNAPSHOT_VERSION = 1`.
- Contents: `ProfileSnapshot`/`ActionResult`/`Handler` types; all 33 remotes with payloads, targets, producers/consumers and rates; ResultCodes in two tiers (core `OK, FAILED, RATE_LIMITED, INVALID_PAYLOAD, NOT_READY, INTERNAL_ERROR` + per-service domain codes, with the codes clients already map to text frozen); current RemoteGuard semantics; cross-boundary APIs; schema v2.
- Proposed defaults for D-2…D-8 are marked in the text (keep `INTERNAL_ERROR`, keep per-handler readiness checks, eager `Net`, `Seed` for new code only, drop `VisualRegistry`/`IconRegistry`, move `Travel_Warp`/`Character_Recover` onto RemoteGuard).
- Verified mechanically: remote names match `src/` both ways (33 ↔ 33); every rate in the table equals `NetConfig.RATE_LIMITS` (or its default 5 / 2). Corrections made while checking: environment names are `studio | test | production`; `Event_Dev` is bound only in Studio; no spec yet checks that every formation id has a FormationArt builder (added to the new `Contract.spec` scope).
- INTERFACES.md itself is unchanged until both developers accept the proposal (contract-change rule).

## 2026-11-24 — M0 repo bootstrap: Rojo project + code extracted from the place
- Source: `place/planet-forge.rbxl` (local copy, saved 2026-11-24 18:54). Read offline from the file; Studio and the published place were not touched.
- `default.project.json` maps only the six code containers. `$ignoreUnknownInstances` is set on every service node, so Lighting, `PF_Assets`, `PF_Deprecated`, `PF_SFX`, TextChatService config etc. stay place-owned and are never deleted by a sync.

| Place | Repo |
|---|---|
| `ReplicatedStorage.PF_Shared` | `src/shared/` (30 modules) |
| `ServerScriptService.PF_Server` | `src/server/` (`Main.server.luau` + 47 modules) |
| `StarterPlayer.StarterPlayerScripts.PF_Client` | `src/client/` (`Main.client.luau` + 67 modules) |
| `ServerStorage.PF_Tests` | `tests/` (TestRunner + 14 `*.spec`) |
| `ServerStorage.PF_DevTools` | `src/serverstorage/PF_DevTools/` |
| `ServerStorage.PF_PersistenceProbe` | `src/serverstorage/PF_PersistenceProbe.luau` |

- Verification: the file tree was rebuilt with Rojo's naming rules (`.server.luau` → Script, `.client.luau` → LocalScript, `.luau` → ModuleScript, dir → Folder) and compared with the place: all 163 sources identical byte-for-byte, same folder layout, no extra or missing instances. Both `Main` scripts are RunContext Legacy, which `emitLegacyScripts: true` preserves. No code container holds attributes, tags or non-script instances, so nothing is lost.
- The actual layout differs from PROJECT_SPEC §4 (feature folders such as `Harvest/`, `Rift/`, `Planet/` instead of `Contracts/` + `Logic/`). The extraction mirrors the place as-is; renaming to the spec layout is a separate, reviewed change.
- Not yet in the repo: `PF_Assets` (binary models/meshes/sounds → `assets/*.rbxm`, ADR-002).

## 2026-11-23 — Planet scale rework: bigger planets, real-scale props, DNA-driven density
### Safety
- Checkpoint saved before any change: place version 142. Work saved as versions 148–149 (Team Create). **Nothing was published.**
- All live checks ran in Studio Play against the in-memory mock store (`store=mock(shared)`, `persistent=false`). No DataStore was read or written.

### ADR-014 revised (Accepted): `PLANET_RADIUS = 160` (was 96; 180 was earmarked)
- 180 does not fit the current system without moving other things. 8 slots on `ORBIT_RADIUS = 1100` put neighbouring centres 842 studs apart. Gravity reaches `INFLUENCE_FACTOR × R` = 2.5R. At R = 180 two fields would reach 900 > 842 and overlap. That would need the orbit at ≥ 1180 or a weaker reach.
- At R = 160: reach 400, so 2 × 400 = 800 < 842. The on-planet range is 2.6R = 416 < 421 (half the spacing). Surface area grows ×2.78.
- Radius-dependent items were re-checked (see Tested): spawn, warp pad, harvester placement (`HarvestConfig.PLACEMENT` is angle-based, unchanged), the near-LOD distance (now `R + 424` = 584; was 520) and the exclusion zones (now stud-preserving: spawn, pad and harvester lane keep their stud size).
- `PlanetBuilder`: craters stay at 18. Boulders go 22 → 34 (one part each), so the barren surface isn't emptier. Maria spread scales with R.

### Real-scale props (`FormationDensity.TIER_SCALE`, `GENERIC_PROP_SCALE`)
- Each formation is built at authored size on a *virtual* sphere of radius R/s that touches the real surface at its site, then `Model:ScaleTo(s)` about the site pivot. Scaled art hugs the real sphere: a spec checks tree bases sit within −1.5..+1 stud of the surface.
- Tier scales: 1–2 → 0.60, 3–4 → 0.66, 5 → 0.74, 6 → 0.82. Generic decorator props → 0.62. Hierarchy holds: every formation is ≤ R/4 tall, and the World Tree is > 3× a forest tree.

### Density follows DNA (`PF_Shared.Planet.FormationDensity`, the only copy of the formula)
- `count = purchases × (lo + (hi − lo) × g)`, with `g = sqrt(clamp((DNA − from) / (100 − from), 0, 1))`. Monotonic, bounded and capped, never exponential.
- "cluster" formations fill one site before starting the next, and clusters never shrink. "spread" formations put one site per element.
- Element positions use a golden-angle spiral with a per-element rng. Growth only ever **adds** elements; existing ones never move.
- Variety unlocks with DNA: trees TreeDefault → TreePine → TreeVariant; crystals Red/Green/Ice.
- Unique / landmark formations still use `maxCount`. The repeatable ones (FirstForest, GrassPatches, IceSpikes, CrystalCluster, the seas, lakes, cracks, pools, veins and fissures) use DNA-driven counts. Final SPEC: ShallowOcean max 4 sites and PlasmaFissures max 2. These two were one lower than the first draft (see Budget), because they are branch-less and repeat on every planet.
- Measured live, one vegetation purchase: Life 27 → 3 trees, Life 60 → 6 (3 kinds), Life 100 → 8. Two purchases at Life 100 → 16 trees on 3 sites (6 + 6 + 4).
- **Contract unchanged.** `PFFormations` still carries purchase counts. Clients derive element counts from the published `PFDna_*` with the shared module, via `spec.dna`. Same attributes → same visuals.

### Per-instance cost cuts (done before any count was lowered)
- Satellite copies of spread formations (2nd sea, 3rd crack…) have no particles, no lights and one shared anchor. They also use less geometry: sea 3 lobes, steam 2 terraces, lava 8 wide rim blocks, lake 3 cracks / 2 boulders, grass 3 moss / 4 tufts.
- Lean (scaled) art: veins and cracks use half the segments at twice the length, and one basalt bed instead of two lips. Celestial Flora has 6 stalks and 3 flowers of 3 petals with one FX anchor. Ice Impact has 8 shards and 3 crystals. Joints are stripped from cloned templates (everything is anchored). Decorator `Prop` wrapper models are dissolved after scaling.

### Budget: measured in Studio Play, client at the station, all 8 planets developed (stage 6)
| | Workspace parts | Workspace instances | Emitters | Semi-transparent | Stats.InstanceCount |
|---|---|---|---|---|---|
| Baseline R 96, undeveloped → developed | 1775 → 6553 (**+4778**) | 2590 → 7918 (**+5328**) | +72 | 3214 | 66922 |
| First draft R 160 (8 developed planets, before cost cuts) | +6597 | +7343 | +100 | 3500 | 69780 |
| After per-instance cuts only (all DNA 100) | +4849 | +5499 | +64 | 3172 | 67936 |
| **Final, worst case** (all 4 DNA = 100) | 2540 → 7222 (**+4682**) | 3427 → 8746 (**+5319**) | **+64** | **3116** | 67752 |
| Final, branch-typical DNA | 2540 → 7010 (+4470) | 3427 → 8520 (+5093) | +64 | 2996 | — |
- The planet-visual layer (what this rework changes) is **inside the old budget** in the worst case, on parts, instances, emitters and semi-transparent parts.
- **Open:** the *undeveloped* world grew by +765 parts at the station (1775 → 2540). 1008 of the 2540 are server-built barren detail (`PlanetDetail`, Atomic streaming) for 4 of the 8 slots, which the engine streamed in at the station on every run. The models themselves only grew by 12 boulders each. The only other server-side change is boulders, so the rest is streaming bringing in more detail models. The streamed count in the baseline run wasn't recorded, so this split is an inference. As a result **total** Workspace counts are still ~10% above the old total (7222 vs 6553 parts; 8746 vs 7918 instances). Fix options for the owner: non-atomic streaming for `PlanetDetail` (the client tint hook would then need `DescendantAdded`), or fewer craters on the barren layer.

### Tested
- Specs: 14 spec files, **150 passed, 0 failed** (149 before + PlanetScale `COST`). PlanetScale has 7 cases: radius invariants, scale hierarchy, density (monotonic, bounded, clusters never shrink), variety, sites (deterministic, no overlaps, zones clear), render (deterministic, add-only growth, art on the surface), and a new case that checks every DNA-grown formation builds at every site and that satellites are lean.
- Compile sweep: 157 scripts, 0 errors. Console clean during every rebuild.
- Live at R = 160: travel home lands 3.0 studs up and upright. A walk from spawn to the harvester stayed grounded (height 3.00 throughout). The harvester sits on the surface. **Two live captures** (tutorial Ice + Iron meteor) went through the real remotes. LOD: own planet near (particles on); a planet 838 studs away mid; the station sees all planets at mid.
- Screenshots: the surface view captured. A station view could not be captured, because the tooling can't steer the game camera in Play.

### Found (not caused by this change; not fixed)
- **Slot 1 only:** the harvester is at azimuth 180°, straight across the pole from the spawn (azimuth 0). The direct walk passes 0.3 studs from the north-pole return pad and warps the player back to the station (reproduced). Same geometry at R = 96. Every other slot's direct path clears the pad by ≥ 12 studs. Suggested fix: skip harvester azimuths within ±30° of spawn+180 in `HarvestLayout.getAzimuthDeg`. This is a gameplay/layout decision, so it's left to the owner.
- From the surface, the third-person camera sits above the atmosphere shell (R × 1.035–1.055 ≈ 6–9 studs up). The shell's rim reads as a blue band around the horizon. This was already the case at R = 96 (3–5 studs). An option is to fade the shell while in near LOD.

## 2026-11-22 (evening) — Private-test readiness pass (release blockers)
### Safety
- Place 79132282456701, universe 10778085398, owner user 8319150623, **visibility PRIVATE** (Open Cloud read). Team Create is on.
- The checkpoint was saved **before** any change: place version 126. All earlier audit fixes (D3–D7, telemetry) and today's quest work were already in version 125.
- Nothing was published. No real DataStore was read or written. The Open Cloud data-store list call was refused (scope not granted), and nothing was done to work around it.

### D1: production data prepared, NOT active (owner decision)
- A parallel session had set `PRODUCTION_UNIVERSE_IDS = { 10778085398 }` this morning without the owner's confirmation. It is reverted to `{}`, and the verified id is kept in `DataConfig.PRODUCTION_UNIVERSE_ID_PENDING`.
- **Why the environment is non-production:** `DataEnvironment.decide(isStudio, universe)` returns "production" only on a live server whose universe is in `PRODUCTION_UNIVERSE_IDS`. Studio is always "studio" (in-memory mock), and any other live universe is "test" (`PF_TEST_Profiles_v1`, `test_u_` keys).
- **To activate:** set `PRODUCTION_UNIVERSE_IDS = { PRODUCTION_UNIVERSE_ID_PENDING }`, run D1.spec, save, publish. This happens only after confirmation plus the private DataStore pass.
- **Developer commands:** on live servers they now also require the universe to be in `TEST_UNIVERSE_IDS`. Pure rule `DevCommandService.decideEnabled`. The real game's live servers never get them, whether production is active or not.
- D1.spec was updated: config pending, environment decisions tested against the activation config, and a new dev-command allowlist case. It has 7 cases.

### D2: server size
- Open Cloud place read: `serverSize: 8` (updateTime 2026-11-22 18:48 UTC).
- Studio's `Players.MaxPlayers = 60` is an unsaved local default. The engine docs say it can only be set from the place settings on the Creator Dashboard (Creations → experience → Places → place → Access → Server Size).

### Fixed
- **Skybox:** all six images are moderation-**Approved** (Open Cloud Assets read). The real bug was SkyActivator's string-based `PreloadAsync`, which reported Failure for every asset, known-good meshes and sounds included. It now preloads through a probe Sky instance, and the log shows "[PF] baked skybox active". The look still needs a visual check, because the 3D view doesn't render while Studio is unfocused.
- **Store (I6):** with nothing on sale, the Passes page says so plainly. Appearance previews and the free design preset still work, so the Store stays visible.
- **Cosmic Events panel (I3):** gamepad focus starts on its action button.

### Added
- `ServerStorage.PF_PersistenceProbe`: an end-to-end real-persistence check for the private test experience. It covers save, leave/rejoin, planet reconstruction, a two-server session conflict, shutdown release, transient-failure recovery, and a persistent failure leaving data untouched. Mock mode: 12/12. Test mode refuses unless it is running in Studio on a universe listed in `TEST_UNIVERSE_IDS` that is not the pending production universe. It uses throwaway `probe_` keys and fake user ids, and removes them afterwards.

### Tested
- **Specs:** 13 specs, 143 passed, 0 failed. Compile check: 153 scripts, 0 errors.
- **Live solo Play:** baked sky applied (StarCount 0, faces set); store notice shown; Dev_Command present in Studio; console clean; all 7 checked panels fit at 740×360 and 1280×720.
- **Not run (not supported by the automation):** real multi-client sessions, a real DataStore, devices, real gamepad input. A manual plan (M1–M12) is in the QA doc.

## 2026-11-22 — Fixes from the automated Studio session + daily/weekly quests
### Findings that differed from the report
- `rbxassetid://81504106` is the texture of **Hat1 on the developer's own avatar** (an old Roblox accessory), not the game. Nothing to fix in the place.
- `rbxassetid://125921838360800` is **not in the place** (Edit, Server or Client scan); it comes from a Studio plugin's toolbar icon. Players never load it. Plugins were not modified.
- Rifts already support co-op (1–8). The disabled flag is `HarvestConfig.COOP` (co-op *harvesting*). There are no "Anomaly" targets, and comet `redirect` exists only as a comment.
- A unit suite already exists. Today it runs 142 cases across 13 specs. Only `RiftRules` has no spec.
- D1 was resolved by another session (`PRODUCTION_UNIVERSE_IDS = { 10778085398 }`, D1.spec), so Studio must never be pointed at this universe's data stores.

### Fixed
- **SkyActivator:** the six uploaded sky images still fail to load. The native night sky is now the documented default, and the baked images get **one** attempt per session (it used to retry 40 × 90 s), failing silently. To retry the images, check moderation in Creator Hub → Development Items → Images, or upload new ones and update the `PFPending_*` attributes on `Lighting.PF_Sky`.
- **Performance (PlanetDecorator):** far-LOD rings went from 2 × 48 to 2 × 32 semi-transparent segments (24 at reduced/minimal effects). Measured with 7 developed planets: +1,280 → +1,058 client parts (−17 %), and far folders went from 177–234 to 145–202 instances each. The rest of the analysis held up: StreamingEnabled is on (a client holds 1 planet's detail, about 267 instances), and all 1,356 client FX parts have CanCollide, CanTouch and CanQuery off. Remaining risk for the device pass: far-LOD parts are almost all semi-transparent (~150 per developed planet).
- **Real DataStore test:** the code path exists (DataConfig.TEST_UNIVERSE_IDS + STUDIO_BACKEND = "test" + Studio API access on a separate private experience). It is blocked on the owner creating that experience (TASKS Q-7.8a).

### Added — daily/weekly quests (INTERFACES §11)
- QuestConfig/QuestRules (pure), QuestService, the `Quest_Action` remote, `profile.quests` (additive; reconciled by ProfileSchema), `Profile_Snapshot.quests`, QuestPanel (dock "Quests", Y), QuestNotifier toasts, a dock badge, and the TelemetryService `QuestClaimed` event (quest credits use the economy source type `TimedReward`).
- `WorldEventService.RewardGranted` signal. The first version counted every *running* event; the live test caught it (a scheduler-started Solar Storm was credited by a shower capture), and it was fixed.
- **Periods roll forward only.** The live clock test caught a rollback, which would let a server hop at midnight re-issue already-claimed quests. Fixed and covered by Quests.spec.

### Tested
- **Specs:** 13 specs, 142 passed, 0 failed (Quests 7 new). Compile check: 152 scripts, 0 errors.
- **Live, Studio solo Play:**
  - Level 1 gets no rift quests.
  - Selling 10 matter (real remote) completes D_Sell and counts credits toward D_Earn.
  - 3 real, server-validated perfect harvester captures complete D_Perfect.
  - 2 showers with a Solar Storm running give W_Event 1 then 2 (once per event).
  - The client claim gives +60 credits and streak 1. A second claim returns ALREADY_CLAIMED; index 7 returns UNKNOWN_QUEST; a bad action returns INVALID_PAYLOAD.
  - Clock +8 h: finished quests are paid once (+400 weekly, +70 daily), and a second check pays nothing. Clock back: no rollback.
  - Telemetry logged QuestClaimed Manual/Auto and economy Quest sources.
  - The panel renders, and the dock badge shows 2.
  - The 9-button dock stays inside the screen at 1080p, 768p, 720p, tablet and phones.
  - The console stays clean.

## 2026-11-21 (night) — QA, security and release audit (report: Claude Doc "PLANET FORGE — QA Audit & Release Checklist")
### Verdict
**Not production-ready.** Open blockers, both owner decisions:
- **D1 (Critical):** `DataConfig.PRODUCTION_UNIVERSE_IDS` is empty, so a live server saves to the TEST store and keeps developer commands on for the owner.
- **D2 (High):** Max Players is 60 for 8 planet slots, so players 9+ are kicked with SERVER_FULL.

Nothing published; no paid products created; no live data touched.

### Fixed during the audit (all tagged `QA-2026-11-21`)
- **D3 (High), EventInteract:** errors every frame and a lost reticle after a respawn during a Meteor Shower. Cause: PlayerGui BillboardGuis had ResetOnSpawn on. Fix: ResetOnSpawn = false, plus nil guards.
- **D4 (Medium), Social.PlanetInfo:** the Planets panel crashed on unspecialized planets, because branch `None` has no colour. Fix: neutral fallback.
- **D5 (Low), HarvestController:** the "Your harvester" marker was lost after a respawn. Same cause and fix as D3.
- **D6 (Low), CharacterService:** a `Travel_Warp` "home" request resolved to slot 1 for everyone. Fix: it now resolves the player's own slot (NO_PLANET otherwise). Closes J-4.5's "home" item.
- **D7 (Low), layout:**
  - Hud.layout keeps the 8-button dock inside 720p/768p screens (compact buttons when needed).
  - EventHud.placeChips keeps event chips clear of the left HUD column (it stacks them on phones).
  - UIRoot.toast keeps toasts clear of the dock.
  - Earlier: chips moved below the Core Hunt banner; the intro card moved clear of the convergence card.

### Added
- **TelemetryService** (INTERFACES §10): onboarding funnel, milestones, discovery counts, Store funnel and Credits economy events through AnalyticsService. It is server-only and sends minimal data; the store session id is a random GUID.
- **`MonetizationService.StoreFunnel` signal:** an analytics hook only. Purchase logic is unchanged.

### Tested (Studio solo Play + Edit-mode specs; details in the report)
- **Specs after the final fixes:** 109 passed, 0 failed (Gravity 9, World 5, Backend 17, ProfileStore 10, Harvest 9, Evolution 18, EvolutionService 9, Events 16, Monetization 12, Audit 4). Compile check: 141 scripts, 0 errors.
- **Live:**
  - Movement; respawn and warps; evolution idempotency and ownership; harvest validation probes; a real capture.
  - A solo rift with a single reward grant.
  - All three events, plus a mid-event join view.
  - Cleanup and leak cycles: instance counts unchanged, lighting restored.
  - DataStore failure injection.
  - Fake-marketplace purchases and duplicate receipts.
  - A 9-viewport layout matrix.
  - The analytics mirror log.
- **Not tested:** real multi-client sessions, real devices, a live DataStore, AnalyticsService dashboards. These are listed as manual tests in the report and in TASKS Phase 7.

## 2026-11-21 (evening) — Cosmic world events + lightweight social
### Built
- **Three server-authoritative events** (INTERFACES §9):
  - Meteor Shower: bounded meteors in occupied orbital zones; first valid capture wins.
  - Solar Storm: energy reactions refund 50 % of their matter, capped; catalysts are never refunded.
  - Cosmic Convergence: co-op reactor stabilization at THE FORGE (conduits + flux cells), with fair, capped, proportional shares.
- **Scheduling and safety:** a scheduler with cooldowns, a concurrency cap (2) and a compatibility matrix. Phases go incoming → active → ending → cleanup. There are no forced teleports and planets are never modified. Rewards are granted once through EconomyService.
- **Lightweight social, no trading:**
  - Visits are player-initiated.
  - Presence and visitor notifications.
  - Reactions (Stellar / Wow / Inspiring) with abuse protection.
  - A Planet Showcase orbit camera (CameraController `setShowcase` / `clearShowcase` / `isShowcase`).
  - A read-only Planets panel (P).
- **Client:**
  - EventClient mirror and the EventInteract capture reticle.
  - EventHud: chips, intro card, convergence card, summary, and the Studio F3 dev strip.
  - The Cosmic Events panel (J).
  - The EventFx registry with replaceable default effects for Developer A (guide: INTERFACES §9.1).
- **Developer test mode:** the Studio-only `Event_Dev` remote, the `PF_EventHook` / `PF_SocialHook` BindableFunctions, and test-mode scheduler scaling.
- **Edits to existing modules:** Hud dock "Planets" button, UIController registrations, the DnaPanel SOLAR SURGE tag, RiftHud `PFInRiftLocal`, CameraController showcase.
- **Later work:** a parallel session extended WorldEventService and the Events.spec (16 cases). The QA audit above covers the result.

## 2026-11-21 (21:10) — COSMIC RIFTS: "The Fractured Nebula" co-op expedition (playable MVP)
### Built
- **Mission:** station portal → 8 s lobby (solo or up to 8, others join by stepping in, "Launch now") → procedurally generated arena.
  The objectives run strictly in order: collect fragments, stabilize 3 nodes, seal the core in the stabilization chamber, then escape through the portal. A reward summary follows.
- **Data-driven variation** (seeded RiftLayout):
  - node sites and order (6 sites, pick 3)
  - stepping-stone paths with jitter, plus crumble / sweeper hazard placement
  - fragment spots and how many there are (scaled by explorers)
  - secondary objectives: 2 solo / 3 co-op from 6, including the co-op-only Synchronized Pulse and Resonance Relay
  - the hidden prism islet, resonance pads, decoration, and reward rolls (catalyst, component, matter cache)
- **Scaling:** node cost 3 + floor((n−1)/2), fragments 12 + 3·(n−1) (max 30), node and core channel up to 2.5× faster with more explorers inside, co-op reward bonus.
- **Hazards:** crumbling stones (amber warning glow, fall after 0.7 s, return after 4 s); sweeping energy beams (knockback, client-applied impulse); the void (back to the team checkpoint);
  and in the final phase, two chamber sweepers to jump.
- **Art (prototype):** shattered asteroid stones with shard undersides, crystal-pylon node islands, the stabilization chamber
  (core, orbiting arcs, three pylons lit by node beams), swirling portals, an asteroid shell, neon energy spires, nebula mist, and a local violet colour grade.
- **Client:** a mission HUD (objective, channel ring, node pips, fragment pool, timer, bonus objectives, team contributions, Leave), the lobby card,
  world markers, toasts/sounds, the summary (Run again / My planet / Close), and an expedition briefing panel (the dock button now appears).
- **My modules extended:** CharacterService (PlaceAt, WarpToCFrame with stream-in, SpawnOverride), GravityFields (arena boxes), TravelFX labels,
  StationBuilder sign ("COSMIC RIFT · The Fractured Nebula · 1–8 explorers"). Main ORDER gains RiftService. B's modules are untouched.

### Tested
- **Pure (mock explorers):**
  - 40 seeds gave 35 node arrangements and 24 secondary combos. The worst stone gap is 7.0 studs and the worst rise 3.9.
  - Never two hazards in a row, and every layout has enough fragments.
  - Solo / duo (co-op relay done, +8 %) / 8 explorers complete.
  - Node without fragments makes no progress; duplicate and non-member pickups are rejected.
  - A fall fails Flawless. A disconnect during escape still completes, and late explorers auto-escape.
  - Timeout fails with partial pay. Abandoned runs pay nothing, and an AFK member (10 s active) gets nothing.
  - Rewards are deterministic, with 16 combinations across 30 runs.
- **Live solo (Studio Play, mock store):**
  - Launched in slot 1 (401 parts); 3 nodes in order (4 s channels), 12/12 fragments, core, escape after 71 s with instant test moves.
  - Rewards: +248 credits, +120 XP, +3 Plasma Matter, energy clipped to 0 at a full cap. The level-up also paid B's +100. Expeditions went 0→1. The summary screen renders.
- **Repeated rewards:** 6 claims gave 5×OK (summary only) + RATE_LIMITED, credits unchanged; a forged runId returns NOT_FOUND.
- **Run again:** a new run with a new layout.
- **Exploits:** a client-side 150-stud teleport was detected and snapped back. Starting from the planet returns OUT_OF_RANGE, and "home" mid-run returns IN_RUN.
- **Death** in the rift respawns at the checkpoint. **Leave** returns to the station with no reward (a second leave returns NOT_IN_RUN). **Home** lands on the owned planet.
- **Timeout:** failed, 1 node → +20 credits, back at the station, arena torn down.
- **Stress:** 8 concurrent 8-player arenas total 2,724 parts (4.1 ms worst build). The animation step is 0.75 ms per 1/20 s, and rules for 8 runs × 8 explorers cost 0.03 ms per tick.
- **Fixed during tests:** intruder false positive during the exit warp, the Core Hunt hint showing in the rift, and a stale summary over a new run.

### Not yet verified
- Real multi-client sessions (2 and 8 humans) and a real disconnect. These paths share the code exercised by the mocks and by leave.
- The arena visuals and the real jump feel: Studio's 3D view was not rendering during these tests.

## 2026-11-21 (19:40) — PLANET FORGE interface: HUD, DNA Lab, inventory, codex, harvester, settings, evolution screen, onboarding, world UI
### Architecture (all Developer A, `PF_Client.UI`)
- `Kit/Theme` (design tokens: colour, alpha, fonts Michroma + Titillium Web, type scale, spacing, radius, motion, layers, canvas).
- `Kit/Prefs` (session preferences mirrored to `PF<Key>` player attributes), `Kit/Motion` (the only tween entry point; honours reduced motion; cancels per channel, so spam never stacks).
- `Kit/Icons` (30+ procedural vector icons from Frames; no uploaded images), `Kit/Components`:
  glass panel with holographic brackets, button styles with hover/press/focus/disabled states, hex dock button, value bar with preview ghost, tabs, toggle, slider operable by gamepad, tooltip, chip, scroll, row pool.
- `UIRoot`: one ScreenGui, a responsive design canvas (1280×740 scaled; min scale 0.72, or 0.9 on touch-only devices; modes wide / narrow / short), layers, a panel manager (lazy build, one open, scrim), hotkeys, gamepad back, toasts, confirm dialog.
- `UIData` (one coalesced refresh per frame from ProfileClient/EvolutionClient), `Hud`, `Panels/*`, `EvolutionScreen`, `Onboarding`, `WorldUI`, `SettingsApplier`, `UIController` (isolated boot).
- Small changes to my own modules: CameraController (`SensitivityScale`, `InvertY`), PlanetVisualController (evolution captures API, reduced motion), TravelFX (no FOV push under reduced motion).
  Main boots the UI in place of PlanetLabUI, with a fallback. The gravity debug panel is Studio-only, hidden, toggled with F2.

### Honest scope
- **Expeditions:** no backend exists, so the panel is dormant and there is no dock button. Expedition history shows in Codex → Progress.
- **Settings:** there is no settings store yet (session-only, stated in the panel). There is no music in the game, so there is no music slider.
- **"Claim a planet":** slots are auto-assigned on join, so onboarding step 1 is "Reach your planet" (warp + world marker).

### Tested in Studio Play (mock data store)
- Boot: no errors. PlanetLabUI is not created. The debug panel is hidden.
- HUD shows live values (PLANET 01, Barren World, 250 credits, energy 100/100, LV 1, 6 matter pills, DNA badge 4). The layout avoids the Cosmic Core Hunt banner and Roblox's player list.
- **Real data path:** R01 changed credits 250→280, stage progress 0/2→1/2, onboarding step 1→4, and showed a discovery card ("Ice Impact Site").
  R03 brought stage 0→1 and the evolution screen: before/after viewports render (grey barren → primordial with formations), plus Thermal Crack, +100 credits · +60 XP, Continue. Onboarding then hands over to the stage objective.
- **Panels:** DNA Lab, Inventory, Codex, Harvester and Settings all screenshot with real data.
- **Clipping scan** (every visible TextLabel, HUD + 5 panels): 1 caption clipped, then fixed.
- **Spam:** 60 toggles in 0.65 s, descendants 2616 → 2616, clean closed state afterwards.
- **Respawn:** same single PF_UI, descendants 760 → 760.
- **Gamepad:** every panel button is Selectable with the shared focus ring, the first selection works, and selection clears on close.
- **Responsive:** forced 390×844 portrait gives the narrow layout (compact DNA strip, stacked detail). 844×390 touch gives the short layout (horizontal dock, stacked panels). Desktop 1280×793 gives wide.
- **Bugs found and fixed:**
  - corner brackets inside list layouts inflated the evolution card and the confirm dialog
  - disabled solid buttons looked active
  - the UI drew below the Core Hunt banner
  - the energy micro-bar overlapped its caption
  - ViewportFrames inside a CanvasGroup (switched to a Frame)
- **Not tested by a human yet:** the mouse hover card on planets, custom prompts on a real touch device, real controller hardware, and an actual phone.

## 2026-11-21 (18:10) — Sounds and meshes wired in, key light, future-branch stubs
### Assets (inserted by the user into Workspace, now in `ReplicatedStorage.PF_Assets`)
- **Safety check:** none of the 11 inserted objects contains a script.
- Moved and renamed, not deleted. The original name is kept as `PFSourceName`. Templates get bottom-centre pivots and non-colliding, non-queryable parts; mapping in INTERFACES §7.5.
- `Model` turned out to be a **conifer** (trunk + foliage, 40 studs tall). It is now `TreePine`, used on Frozen planets and in cold polar bands, instead of being removed.
- Default tree: `LowPolyTree` (2 parts, cheaper). Variant: `Low Poly Tree` (3 parts, 1 in 3 trees, plus the World/Ancient Tree landmark).
  The **primitive placeholder trees, volcano cones and box crystals were removed** from `PlanetDecorator`.
- The base crystal (`Crystal`, with Poison emitters) is the Crystal-theme crystal: tinted to the accent and given a soft neon glow, because its dark magenta glass was
  black at night. Its emitters count against the budget (rate ≤ 10). Red → Volcanic, Green → Primordial/Living, Ice → ice spikes and Crystal accents.
- **Bugs found while testing and fixed:**
  - Template pivots had stayed at the bbox centre, so meshes were sunk half their height. Fixed via PrimaryPart.PivotOffset.
  - `Ice Crystal` ships pre-scaled (×2.26) and `ScaleTo` is absolute. It now scales by `tpl:GetScale() * factor`.
  - Verified: tree pivot up · surface normal = 1.000, and the side-view screenshot shows trees standing radially.

### Audio
- New `PF_Client.Audio.Sfx` with a `PF_SFX` SoundGroup.
  - Transformation plays at the start of the stage-up cinematic, Power_Up when the stage lands (or on Skip).
  - Whoosh plays on warp departure and on arrival.
  - Owner hears 2D; visitors hear it positionally from the planet.
- **Play test:** all 3 sounds load. Real path (B's PF_DevHook, mock store): 4 stage-ups gave 4 × Transformation + 4 × Power_Up, all loaded and playing. A warp to the station gave 2 × Whoosh.

### Dark themes — decision (user delegated it): moon key light
- `Lighting.Brightness` 3 → 10. ClockTime 20.5 (native stars) is unchanged.
  - The A/B screenshots show the lit hemispheres of Living/Frozen planets and the tree meshes clearly readable, with no visible change to the sky or station.
- Volcanic: the stage-4 surface material is no longer CrackedLava, which rendered pitch black. It now uses Rock with the dark-brown palette, and the lava glow carries the theme.
- Limitation: the moon direction is fixed, so every planet has a shadowed hemisphere. Option for later: make the moon higher (GeographicLatitude) so the lit side is the top for all 8. That would change the sky, so it needs your OK.
- Alternative kept in reserve: once the baked skybox passes moderation, the stars are in the texture, so the scene could move to a daylight sun key.

### Future branches
- `PlanetVisualProfile.ART_STUBS` for astral/void/desert/mechanical: placeholder palettes on existing builder sets, with `artStub = true` and `themeLabel` (INTERFACES §7.7).

### Measured (Edit preview, full effects; Crystal planet heaviest)
- Build ms per planet: Primordial 0.7 / Terraforming 1.1 / Frozen 5.2 / Volcanic 7.0 / Crystal 15.1 / Living 5.7 / Living st.3 2.6.
  Builds run only when a planet's state changes. Crystal is the outlier because of ~270 cloned mesh parts.
- Part counts (near/far): Frozen 186/47, Volcanic 286/196, Crystal 376/182, Living 173/172. Emitters ≤ 10 per planet.
- Real-path stage-4 Living planet in Play: near 325 / far 212 parts, 10 emitters. Models: 20 TreePine (that planet was cooled to Temperature 8), 10 TreeDefault,
  5 TreeVariant, 17 CrystalIce, 11 CrystalBase.
- FPS: still not measured by a human (TASKS A-3.6).

## 2026-11-21 (16:10) — Planet visual evolution: adapted to B's v2 model and tested
### Changed (my files only. B's modules were read and called through their public/dev APIs, never edited)
- `PlanetVisualProfile`: reads DNA v2 (Water → water/atmosphere, Life → vegetation and atmosphere, CosmicEnergy → glow, Temperature 0..100 → caps/heat).
  Theme comes from `PlanetConfig.BRANCHES[branch].theme`; `None` and future themes get the primordial look. Stage ≤ 4. Uses EvolutionConfig.VISUAL.
  Surfaces are lighter for night readability, and a `rock` tint is added.
- `PlanetVisualContract`: formations as `{id=count}`. Accepts a list, a map, or B's `{n=…}`. Adds `PFLastEffect` (optional).
- `PlanetDecorator`: the **29 FormationRegistry archetypes**, each mapped to a builder. Placement uses zones, footprint, maxCount and dormantOutsideBranch,
  with seed = owner + id + index. The player's own formations are placed first, and generic dressing thins to 60 % when 3 or more exist.
  The atmosphere is now a ForceField rim; the old SmoothPlastic shell made a dark veil at night. Rings are 2 thin neon lines.
  Clouds are lower, self-lit white. Particle budget per planet: 10 full / 6 reduced / 0 minimal.
- `PlanetVisualController`: tints the barren-era detail (boulders, crater rims, spires) to the theme, including detail that streams in later. Originals are weak-keyed.
  The owner's stage-up overlay is compact (Skip only), because B's `PF_TransformationBanner` shows the text.
- `PlanetVisualMock.SHOWCASE`: v2 ids.
- Lighting: tried brighter ambient → no visible effect, so it was **reverted to the approved values**.

### Measured (Studio, Edit preview with PlanetBuilder geometry + Play)
| Planet (showcase) | full near/far parts | reduced | minimal | emitters full | build ms full |
|---|---|---|---|---|---|
| 2 Primordial | 76 / 0 | 52 / 0 | 43 / 0 | 6 | 0.6 |
| 3 Terraforming | 73 / 39 | 59 / 27 | 54 / 23 | 5 | 1.1 |
| 4 Frozen (st.3) | 122 / 47 | 81 / 39 | 50 / 35 | 0 | 1.4 |
| 5 Volcanic (st.4) | 313 / 162 | 193 / 158 | 128 / 158 | 10 (was 22) | 4.4 |
| 6 Crystal (st.4) | 374 / 136 | 240 / 128 | 140 / 124 | 1 | 4.3 |
| 7 Living (st.4) | 235 / 142 | 174 / 130 | 126 / 122 | 1 | 3.6 |
| 8 Living (st.3) | 133 / 37 | 96 / 25 | 68 / 21 | 0 | 1.4 |
- These counts are from the first full pass, before the last fixes (rings 2×48 thin lines, emitter budget). After those fixes only the emitter count was re-measured.
- Total decoration parts, all 8 planets: full 1889 / reduced 1402 / minimal 1092. Only the near folder of the planet you stand on is parented
  (LOD verified in Play: near detail appears at < 520 studs, far only elsewhere).
- Unit tests: Contract round-trip, clamps, all input forms, theme mapping and Profile determinism: **0 failures**. A rebuilt planet is identical (position checksum).
- **Real path (no mock):** B's `PF_DevHook` → reactions R01..R18 → stage 1 → R02 → stage 2 → `branch Living` → stage 3 → R21/R22 (WorldTree capstone) → stage 4.
  Published attributes followed every step, and the client rebuilt each time. At stage 4: 23 registry instances, 0 skipped, near 377 / far 230 parts, 1 emitter.
- **Not measured:** FPS. Studio was unfocused, so it throttled to 15 fps (66.7 ms frames) for every planet. Skip has not been clicked by a human (A-3.6).

### Visual findings (screenshots)
- Frozen reads well. Living / Volcanic / Crystal read **dark from orbit** under the night lighting, and their detail shows mainly at the limb (A-3.7).
- The first pass looked bad and was fixed: a loud cyan ring band, lavender "ball" clouds, and a dark atmosphere veil.

## 2026-11-21 (12:30) — Planet visual evolution system: implemented, NOT yet tested (Studio connection lost)
### Built in Studio (my files only; nothing of Developer B's was modified)
- `PF_Shared.Planet.PlanetVisualContract`: the public visual state as slot attributes (INTERFACES §7, proposal v1.3).
- `PF_Shared.Planet.PlanetVisualProfile`: pure state → visual spec. Stages 0–5 (supports B's new 0–4). Themes barren, primordial, living, frozen,
  volcanic, crystal. Seed comes from ownerUserId, so a planet looks the same in every server.
- `PF_Server.Services.PlanetVisualPublisher` (+1 entry in Main ORDER): production adapter over B's PlanetDataService (read-only use).
- `ServerStorage.PF_DevTools.PlanetVisualMock`: Studio-only mock, writes unclaimed slots only, with an 8-planet showcase. Not used by production.
- `PF_Client.Planet.PlanetDecorator`: everything placed on the true sphere (normal frames, sagitta sinking), deterministic, with an overlap test and exclusions for
  the pole pad, spawn, Gravity Harvester (HarvestLayout) and the spawn→harvester corridor. Layers: atmosphere shell, polar caps, water,
  clouds, vents, glowing fissures, spires, biome patches, formations (trees, glowing mushrooms, flowers, ice clusters, glaciers, volcanoes with lava rivers,
  crystal clusters with neon cores), 4 landmarks (World Tree + waterfall Beam, Glacier Spire, Mega Volcano, Prism Heart + energy ring), aurora Beams,
  rings, moonlet, ForceField aura, sparkle/smoke particles. Primitives and built-in materials only (Grass, Glacier, Ice, Snow, Basalt, CrackedLava,
  Glass, Neon, ForceField) and built-in particle textures. **No external assets.** All parts are non-colliding and non-queryable, so movement is unaffected.
- `PF_Client.Planet.PlanetVisualController`: re-renders on `PFVisualRevision`. Far/near LOD (near < 520 studs). Local recolour of Core/maria.
  Transformation on a stage increase: light pulse, surface colour tween, formations emerging, atmosphere fade-in, banner with a **Skip** button.
  Effects levels full / reduced / minimal (touch-only devices default to reduced). The debug panel has a new "Effects:" button. Labels and dock signs show owner and stage.
- Every PF script compiled (loadstring check) **except B's `ReactionRegistry`** (Q5).

### What happened during the work
- Developer B changed the data model **while this was being built**: DNA is now Temperature/Water/Life/CosmicEnergy (0..100), branches are
  None/Living/Frozen/Volcanic/Crystal (+ future), max stage is 4, formations are counts with a `FormationRegistry` (29 archetypes), and EvolutionConfig.VISUAL
  was added. My modules still run (unknown values fall back to defaults; old branch ids are also mapped), but they **don't yet use** the new DNA names or
  FormationRegistry. See TASKS A-3.x.
- The Studio connection dropped before any playtest. **Nothing in this section has been run or screenshotted yet.**

## 2026-11-21 (01:40) — Black sky fixed, self-activating skybox
- **Cause of the black sky (from the user's screenshot):** Lighting contained TWO Skies: `PF_Sky` and a `Sky` with Zalthen's PurpleNebula
  decals (the Creator Store model had been inserted again). Roblox picked the Zalthen one, whose images don't load, so the sky was black. That Sky was moved to
  `ServerStorage.PF_Deprecated` as `Sky_ExtraSky_MovedAside`, not deleted. No script recreates Skies (checked).
- **The PF_Sky images had never been uploaded.** The Asset Manager showed only Zalthen assets. The 6 PNGs were saved to
  `C:\Users\satro\Downloads\PlanetForge_Skybox\` and imported by the user. A real-client probe shows the new IDs exist (failure without
  "not found", consistent with moderation pending), while the earlier IDs were typos ("asset not found").
- **New `Environment/SkyActivator` (client):** reads `PF_Sky` attributes `PFPending_*`, applies the 6 faces locally only when **all** load,
  then sets StarCount to 0. Otherwise it keeps the native night sky and retries every 90 s (max 40 attempts). The sky can't go black or grey from a broken image.
  Verified: currently "not loadable yet", native sky active, no errors.

## 2026-11-21 (later) — Phase 2 fixes
- **Camera jump after warp fixed.** Added `CameraController.snapBehind()` and `GravityController.resetFacing()`, called from
  `TravelFX.onArrive` while the overlay is opaque, and 0.4 s after every respawn. Measured over 4 warps: camera behind the character (dot 1.000),
  pitch 20°, total rotation during the fade-in ≤ 0.3°.
- **Sky disappearing / nebula balls: root cause.** Roblox's automatic graphics quality changes the client render distance at runtime, so any sky
  made of far geometry can drop out. **ADR-022: the backdrop is a baked skybox** (6 × 1024² PNGs generated procedurally by
  `tools/gen_skybox.py`: a seamless function of direction with a nebula band, dust lanes, 9000 stars, 3 galaxies, moon glow and a lit ringed gas giant).
  The images are uploaded from the owner's account, so the rights are clean and they always load in the owner's experience. With
  `PF_Sky:SetAttribute("PFBakedBackdrop", true)` the client skips the nebula, gas giant and silhouette geometry. Asteroids, dust and shooting stars remain.
- **Status:** the owner imported the 6 images (IDs stored as `PF_Sky` attributes `PFPending_Ft..Dn`). A real-client probe reported
  *"Request asset was not found"* for all 6, which means moderation is pending or an ID was copied wrong. **Current fallback:** native night sky
  (StarCount 5000) with `PFBakedBackdrop = true`, so the ball nebulae no longer appear. To activate: copy each `PFPending_*` attribute into
  `Skybox*`, set StarCount to 0, and verify with a client probe.

## 2026-11-21 — Phase 2: visual foundation of the 8-planet world (Developer A scope)
### Built in Studio (place NOT published; code lives only in the place, so save it with File > Save)
- **8 barren planets** (`WorldLayout.ACTIVE_SLOTS = 1..8`, ring radius 1100, R = 96). PlanetBuilder now splits each planet into:
  - `PF_World.Planets.Slot_n` (Persistent, about 46 parts): core Ball, maria basins (clusters of ≤14-stud discs so no edge lifts),
    north-pole return pad + sparkles, invisible `SpawnPoint` (`PFSpawnFor`), BillboardGui label (`Title`/`Owner`), and the ownership
    attributes `PFOwnerUserId=0`, `PFOwnerName=""`, `PFClaimState="unclaimed"`, `PFTheme="barren"`, `PFStage=0`.
  - `PF_World.PlanetDetail.Slot_n_Detail` (Atomic, streamed, ~260 parts): craters with irregular rims, 6 rock formations, 22 boulders.
  - Materials are Rock, Slate and Basalt only. No biome content (enforced by a unit test).
- **THE FORGE** (`World/StationBuilder`, 680 parts, Persistent, primitives only, no toolbox assets):
  - plaza Ø170 with cyan/violet inlay rings and 8 slot-coloured floor guide lines
  - fusion reactor (core, ForceField shell, 3 containment rings, cage pylons with beams, cap, spire)
  - stepped hull with neon bands and fins
  - 8 docks (bridge, glass rails, gate with "PLANET 0n / UNCLAIMED" sign, coloured warp pad at r=106)
  - Planet Lab (glass dome + globe), Meteor Research terminal (containment frame + sample), Planet Network hologram (8 slot-coloured mini planets)
  - Rift Expeditions portal (offline), Cosmetics kiosk ("opening soon"), 3 double-sided directory pylons
  - 7 PointLights, all with shadows off
- **Teleport network**: dock pad → planet spawn; planet pole pad → that planet's dock arrival (`WorldLayout.getStationArrival`).
  Server sends `Travel_Transition` out → 0.35 s → one PivotTo → `Fx_Play` arrive → `Travel_Transition` in. The client (`Environment/TravelFX`)
  does a cyan/violet flash, an FOV push and "WARPING · PLANET 0n" text, then fades back in, with a 2.5 s failsafe. Arrival rings are pooled (4).
- **Client animation** (`Environment/StationFX`): models with `PFSpin` rotate via one `BulkMoveTo` per frame, only within 450 studs of the station.
- **Background** (`Environment/SpaceBackdrop`) and **lighting**, see ADR-019. Lighting values approved by the user in a live session:
  ClockTime 20.5, Latitude 35, Brightness 3, Exposure 0.25, Ambient (46,42,76), OutdoorAmbient (74,66,116), EnvDiffuse 0.15,
  EnvSpecular 0.35, ColorCorrection contrast 0.14 / saturation 0.18 / brightness 0.02, Bloom 0.5 / 24 / 1.7.
  `PF_Sky`: StarCount 5000, CelestialBodiesShown true, MoonAngularSize 4.
- `Workspace.StreamingTargetRadius` 1024 → **640**, so only the nearest planet's detail streams in.
- Moved aside (not deleted): original Sky, Atmosphere, DepthOfField and SunRays are in `ServerStorage.PF_Deprecated` (`*_OriginalDefault`).
- Two Creator Store skyboxes by "Zalthen" were inserted into a quarantine folder for inspection. They were Sky instances only, with no scripts.
  Their textures failed to load, so they were **removed**. **No external assets are used.**

### Decisions
- **ADR-019 Accepted: the background has no external images and stays inside the client render distance.** In order:
  1. Creator Store skybox textures failed to load in this session (11 of 12 in a real client LocalScript; Roblox's own default ids also failed).
  2. A 24-tile SurfaceGui sky cube at 2040 studs looked right in Edit but **was not drawn by the play client**.
  3. Decals at 2300 studs: not drawn either.
  4. Measured cause: **the play client stops drawing geometry somewhere between 1500 and ~2000 studs.** Nebulae at 1500 became visible; the gas giant at ~1970 was on the edge.
  The final design: the base layer is the native night sky (always rendered). The enhancement layer is a **camera-locked shell at 1400 studs**
  (nebula glow balls, galaxies, moon glow, the gas giant system and a silhouette world scaled to 70%). An asteroid belt follows at 0.35 parallax.
  **Consequence for gameplay:** with 8 planets at radius 1100, a player on one planet is up to ~2300 studs from the farthest planet. That planet
  may not render on some devices or quality levels. This must be measured on real phones (task A-2.6).
- **ADR-020 Accepted: LOD by streaming.** Planet core, pads, labels and station are Persistent. Planet detail is Atomic and streams with
  radius 640 (measured: only the visited planet's detail is present).
- **ADR-021 Accepted (A↔B contract v1.2):** new S→C `Travel_Transition {phase, destination, duration}`. `Fx_Play` (UnreliableRemoteEvent)
  payload is now `{fxId: "warp_depart"|"warp_arrive", position: Vector3}`.

### Verification performed (MCP, single client; the user confirmed the visuals by eye where screenshots failed)
| Test | Result |
|---|---|
| Unit tests (TestRunner now loads nested modules fresh): 9 gravity + 5 world specs | **14/14 pass** |
| Planet count / ownership slots (server) | 8 × `Slot_n`, all owner=0, theme=barren, SpawnPoint present |
| Round trip to **all 8 planets** (warp → planet → walk onto the pole pad → station) | 8/8. Arrival altitude 3.00, upright 1.000, fade out>in, detail streamed; returned to dock n within 0.6–1.9 studs |
| Walk from the reactor along each floor line to **every dock pad** | 8/8 warped after 5.8–6.1 s, 0 s stuck (routes are clear) |
| Standing at 24 points (8 planets × 3, including bottom hemispheres) | max \|alt−3\| = 0.00, upright 1.000, all grounded |
| Plaza railing / walking into a district | stopped at r=83.6 (edge 85) / stopped at the Planet Lab sign, never launched |
| Leak check after ~30 warps | effect pool stays at 4, no growth in PlayerGui or ClientFX |
| Server | physics 60 Hz; world = 680 + 368 + 2080 parts; build time 23 ms (edit-mode measurement) |
| Streaming | at the station only 1 detail model streamed; on planet n its detail was present on arrival |
| Console | no PF errors after fixing a Luau parse error found in testing (`;` at the start of a block) |
| Screenshots (Edit) | station overview and plaza at eye level, planet orbit and surface views, gas giant and backdrop. Found and fixed: gas-giant "lid", sky seams, sun-halo clipping, plates sticking out of the planet silhouette, bright plaza floor, stray spawn plate, one-sided directory pylons |
| Lighting in play | tuned live with the user over 4 rounds: washed out → too dark → still dark → **approved** |

**Not done / not verified:**
- Two simultaneous players.
- Real phones. A Device Simulator run failed: the orientation call errored, and play-mode screenshots were blank.
- Gamepad.
- The final camera-locked sky: the user reported it is visible but **"nebulae look like balls"**.
- The warp arrival: the user reported **"camera jumps / looks wrong after arrival"**.
- **The Studio connection dropped before these two issues could be fixed. A playtest may still be running in Studio, so stop it.**
- Studio's `screen_capture` with camera parameters doesn't move the camera, and the viewport stops rendering when the window loses focus.

## 2026-11-20 — Phase 1: spherical planet + gravity controller prototype (Developer A scope)
### Changes made in Studio (place not published)
- Moved `Workspace.Baseplate` and `Workspace.SpawnLocation` into `ServerStorage.PF_Deprecated`. Nothing was deleted.
- `StarterPlayer.EnableMouseLockOption = false`. Shift-lock fights the custom camera.
- New code (all `--!strict`):
  - `ReplicatedStorage.PF_Shared.Config.WorldLayout` (A)
  - `ReplicatedStorage.PF_Shared.Gravity.GravityFields` (A, pure)
  - `ServerScriptService.PF_Server.Main` (J)
  - `PF_Server.Services.WorldService` (A)
  - `PF_Server.Services.CharacterService` (A)
  - `PF_Server.World.PlanetBuilder` (A)
  - `StarterPlayerScripts.PF_Client.Main` (J)
  - `PF_Client.Controllers.GravityController`, `CameraController` and `CharacterAnimator` (A)
  - `PF_Client.UI.GravityDebugPanel` (A)
  - `ServerStorage.PF_Tests.TestRunner` and `Gravity.spec`
- The runtime world is built at boot as `Workspace.PF_World/{Station, Planets/Slot_1}`. Nothing world-related is stored in the place file.

### Decisions
- **ADR-004 Accepted (was Pending spike): custom force-based controller, not ControllerManager.**
  - `Humanoid.EvaluateStateMachine = false`.
  - One world-space `VectorForce` cancels Workspace.Gravity, adds field gravity, a clamped hover spring and the move acceleration.
  - One `AlignOrientation` (OneAttachment) keeps the up direction on the surface normal.
  - Jump is a single `ApplyImpulse`. Ground detection is a raycast along -up.
  - Limbs are non-colliding; only the root collides.
  - Why not ControllerManager: AirController has documented UpDirection bugs, and every force here is our own math, so it can be tested.
- **ADR-014 Accepted: prototype planet radius 96** (the task asked for 85–100). Spec §7's radius of 180 gets revisited after perf tests. The planet is a Ball part, so collision is mathematically exact.
- **ADR-015 Accepted: input comes from the 2026 PlayerModule's Input Action System.** The new `StarterPlayer.PlayerModule` has
  no `GetControls()`, and it does not write `Humanoid.Jump` while the state machine is off. We read
  `StarterPlayer.PlayerModule.InputContexts.CharacterContext.MoveAction` / `JumpAction` with `GetState()`, plus a
  `JumpAction.Pressed` jump buffer of 0.15 s. The legacy `PlayerScripts.PlayerModule:GetControls()` path is kept as a fallback.
  **Risk:** this is Roblox-owned internal structure, and the instance names could change in an engine update. Only the
  `resolveInput()` function in GravityController depends on it.
- **ADR-016 Accepted: the server owns spawning.** `Players.CharacterAutoLoads = false` is set at runtime by CharacterService.
  Respawn happens exactly once per character after `Players.RespawnTime`. The Roblox menu "Reset" is routed through `ResetButtonCallback` to a
  server-authoritative `Character_Recover{mode="respawn"}`.
- **ADR-017 Accepted: recovery is layered.** The server returns a character to its spawn target after 2.5 s in space (no field), on NaN positions,
  or below the safety floor. The client requests recovery if it is clipped more than 1.5 studs into a planet or airborne for more than 8 s.
  Warp pads are distance-polled on the server at 4 Hz rather than Touched-based, because hover characters barely touch the ground.
- **ADR-018 Accepted (temporary): prototype networking.** CharacterService creates `PF_Remotes` with inline validation and a 1 s cooldown.
  It gets replaced by Net/RemoteGuard in M0. The contract is added in INTERFACES.md v1.1.

### Verification performed (all through MCP in this session; single local client)
| # | Test | Result |
|---|---|---|
| 1 | Unit tests (TestRunner, 9 cases): layout, frames at the poles, field sampling top/side/bottom/space/NaN, spawn on surface, PlanetBuilder determinism and budget (≤260 parts), queryability | **9/9 pass** |
| 2 | Edit-time screenshot of the planet | Full sphere with crater detail, confirmed visually |
| 3 | Idle on the top, side and bottom hemisphere (2 s each) | Altitude 3.00 ±0.00, upright 1.000, 0 drift |
| 4 | Walk on the side, bottom and diagonal (5 s), 12 s loop | Altitude 3.00–3.01, 100% grounded, 16 studs/s |
| 5 | Walk over the **south pole** (latitude -89.7°) and a full **367° loop** | Altitude 3.00, upright 1.000, grounded 301/301 and 586/586, camera max turn 2.09°/frame (no flip) |
| 6 | Jumps on the top, side, bottom and while running | Peak 8.89 studs, landing in about 0.7 s, upright after landing |
| 7 | Station jump (uniform gravity) | Peak 7.33 studs, lands cleanly |
| 8 | **Real keyboard input** via MCP: W, D, Space (150 ms) | Moved 51.6 studs; jump peak 9 studs. A 0 ms synthetic tap was missed, so the jump buffer was added and re-verified |
| 9 | Boulders (the 3 tallest) | Character is blocked, no launch (max altitude 3.05). The first version launched the character, fixed with the spring clamp |
| 10 | Flung at 400 studs/s / walking off the deck edge | Returned to the spawn target by the server in under 4.6 s / 6 s |
| 11 | Clipped 10 studs inside the planet | Recovered within 1.5 s |
| 12 | Dropped upside-down 25 studs above the side | Upright after 0.45 s, landed at 0.76 s |
| 13 | Sit, PlatformStand, 40 rad/s spin | No effect on the controller; upright 1.000 |
| 14 | Death (Health = 0) → respawn; remote respawn | New character after 3.5 s / 0.43 s, controller re-attached, spawns at the last warp target |
| 15 | Travel_Warp OK / inactive slot / spam / garbage | OK / INVALID_PAYLOAD / RATE_LIMITED / silently dropped |
| 16 | Station warp pad walked onto | Arrives on the planet |
| 17 | Orbit view (O key) and back | Distance 326.4 studs (3.4R), looking at the centre (dot 1.0000), auto-spin; follow mode restored |
| 18 | Server view of the character on the lower hemisphere | Upright 1.000, altitude 3.00, network owner = player |
| 19 | Animations idle/walk/jump/fall | Correct; a stray Animate idle track was found and fixed |
| 20 | Console in every playtest | Only `[PF] server booted` / `[PF] client booted`. The first run caught an infinite yield on the old PlayerModule path, which is fixed |

**Not tested:**
- Two simultaneous clients. MCP can only start a single-client Play session. The server-side replication check (#18) is the proxy for now.
- Touch input on a real device or the emulator. The thumbstick and jump button feed the same MoveAction/JumpAction as the keyboard, but this hasn't been observed.
- Gamepad.
- Visual camera feel. `screen_capture` only works in Edit mode, so the camera was verified numerically only.
- Station-to-planet transition by walking. They are 1100 studs apart, so the transition only happens through warps or by drifting into space.

## 2026-11-20 — Phase 0: architecture
### Verification performed
- Connected to Roblox Studio through MCP. Instance "PLANET FORGE: COSMIC EVOLUTION", placeId 79132282456701,
  GameId 10778085398, user-owned. Note: the Studio session id changed mid-session and the instance title
  changed from "PLANET FORGE" to the full name. The placeId matched, so it is the same place.
- Read-only inspection with `search_game_tree` and `execute_luau`. Workspace holds Baseplate, SpawnLocation and an empty Terrain.
  Lighting has Sky, SunRays, Atmosphere, Bloom and DepthOfField. There are **0 user scripts**. StreamingEnabled is on with radius 1024,
  Gravity is 196.2, FallenPartsDestroyHeight is -500, MaxPlayers is 60, and HttpEnabled is false.
- **No changes were made to the place.** Nothing was published, created or deleted.
- The documents were not tested as code, because no code exists yet. Contracts are cross-checked by hand for name consistency.

### Decisions
- **ADR-001 Accepted: server-authoritative, intent-based networking.** Clients send intents with a requestId
  and the server replies with `Action_Result`. There are no RemoteFunctions in v1.
- **ADR-002 Proposed (needs human install): Git + Rojo 7 is the source of truth for code.** The repo is canonical.
  Studio-authored assets are exported to `assets/*.rbxm`. The fallback is Team Create plus manual export.
- **ADR-003 Accepted: state is data, visuals are derived.** B emits serializable state and A renders it
  deterministically from `(seed, affinity, features, cosmetics)`. Planet decorations are client-local
  with LOD. Only the slot core is replicated.
- **ADR-004 Pending spike (M1): spherical gravity.** Roblox gravity is a single global vector, so walking on
  spheres needs a custom controller. The primary candidate is the `ControllerManager` character controller
  (documented `UpDirection`), with a fallback of `VectorForce` + `AlignOrientation` on the HumanoidRootPart.
  Neither has been tested in this place yet. **This is the #1 technical risk.**
  Verified on 2026-11-20 against create.roblox.com: `ControllerManager.UpDirection: Vector3` exists. Per
  DevForum, UpDirection only orients the RootPart, so radial gravity must still be applied manually, for example
  with a VectorForce. There are also open bug reports that `AirController` ignores UpDirection during jumps and falls.
  The spike must test jumping specifically. A known workaround is to reset `ActiveController` after
  changing UpDirection.
- **ADR-005 Accepted: world anchored at Y = +3000.** The station is at (0, 3000, 0), the 8 slots are on a ring with
  radius 1100, and planet radius is 180. This stays clear of FallenPartsDestroyHeight -500 without changing it.
- **ADR-006 Accepted: keep StreamingEnabled.** Slot core models and the station use ModelStreamingMode
  Persistent. Everything else streams.
- **ADR-007 Accepted: meteors are server data, not server parts.** Each player has a cap of 12. The server validates
  harvest range against its own kinematics and the server-side character position.
- **ADR-008 Pending human: persistence library.** ProfileStore (third-party, MIT) is recommended for
  session locking. The fallback is a hand-rolled UpdateAsync lock behind the same `StoreAdapter`.
- **ADR-009 Accepted: data safety.** MockStore is the Studio default. Real stores are suffixed `_DEV` / `_PROD`.
  A failed load means no save for that session, and data from a future schema is read-only.
- **ADR-010 Accepted: ids are permanent.** Def ids are stored in player data, so they are never renamed.
- **ADR-011 Accepted: no third-party UI framework in v1.** Use vanilla Instances plus UIScale/constraints.
  This can be revisited in M5.
- **ADR-012 Accepted: monetization is stub-only.** No products or passes get created by Claude. M11 works against
  test products that the human creates.
- **ADR-013 Accepted: MVP travel uses warp gates.** Free flight is deferred to M8.

### Open decisions (need the human)
- **U-1** Install Rojo/Rokit and create a Git repo? Who hosts it?
- **U-2** Approve ProfileStore (third-party code) or use the in-house lock?
- **U-3** Create a separate **staging/dev experience** so dev DataStores are fully isolated from production
  (strongly recommended before M6). This is an account action.
- **U-4** Enable "Studio Access to API Services" for the dev experience in M6. Leave it off until then.
- **U-5** Set MaxPlayers to 8 (Game Settings).
- **U-6** Is the planet name shown to others in M10? That requires TextService filtering and age/policy checks.
- **U-7** Which device tiers are the minimum targets (low-end Android included)? This sets the LOD budgets.
- **U-8** Monetization philosophy: cosmetic-only (recommended) or progression boosts?
