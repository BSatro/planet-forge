--!strict
-- QuestConfig — owner: Live Gameplay. Daily and weekly quests (INTERFACES §11). All tuning lives here.
-- Design rules:
--   * a reason to come back every day, never a punishment for missing one: a quest finished but not claimed when
--     its period ends is granted automatically; nothing is lost except the chance to do more
--   * every daily quest is completable SOLO in one normal session (no events, no other players needed)
--   * the same player gets the same quests for the same period on every server (seeded by user id + period), so
--     rejoining or server-hopping cannot re-roll them
--   * rewards are credits + XP, plus a few materials / catalysts on starter and weekly quests (no premium
--     currency, no gameplay power); sized well under one rift run per daily quest so quests add to the loop
-- Periods are UTC: a day starts at 00:00 UTC, a week on Monday 00:00 UTC.
-- 2026-11-30 (retention #2): 6 daily + 6 weekly quests per period (pools of 8+ distinct activities so picks still
-- vary), new metrics matter / rare / hub / stage, and one-time STARTER quests (period "once": first capture,
-- first reaction, first stage-up, first rift) that never reset.

local QuestConfig = {}

QuestConfig.VERSION = 1
QuestConfig.COUNT = { day = 6, week = 6 }
QuestConfig.DAY_SECONDS = 86400
QuestConfig.WEEK_SECONDS = 7 * 86400
QuestConfig.WEEK_START_DAY_OFFSET = 4 -- 1970-01-01 was a Thursday; day 4 (1970-01-05) was a Monday
QuestConfig.EVENT_MEMORY = 8 -- event instances remembered per player (a cosmic event counts once)
QuestConfig.ROLLOVER_CHECK_SECONDS = 30

-- metric ids are fed by QuestService:
--   capture  harvester captures (HarvestService.CaptureCompleted)
--   perfect  perfect-timing harvester captures
--   reaction completed DNA Lab reactions (EvolutionService.ReactionCompleted)
--   sell     matter units sold (EconomyService, reason "Sell")
--   earn     credits earned from gameplay (every positive Credits change except Quest / Dev rewards)
--   rift     completed Cosmic Rift runs (profile expeditions.totalCompleted)
--   event    cosmic events the player took part in (any "Event" reward during that event instance)
--   matter   matter units collected by harvester captures (HarvestService.CaptureCompleted info.amount)
--   rare     captures of an uncommon-or-rarer meteor (info.rarity)
--   hub      trips to THE FORGE social hub (CharacterService.Warped, destination "station")
--   stage    planet stage-ups (EvolutionService.StageChanged, stage increased)
QuestConfig.METRICS = { capture = true, perfect = true, reaction = true, sell = true, earn = true, rift = true, event = true, matter = true, rare = true, hub = true, stage = true }

export type QuestDef = {
	id: string,
	period: string, -- "day" | "week" | "once"
	metric: string,
	target: number,
	credits: number,
	xp: number,
	title: string,
	detail: string,
	minLevel: number?,
	materials: { [string]: number }?, -- extra reward (ItemCatalog.MATERIALS ids)
	catalysts: { [string]: number }?, -- extra reward (ItemCatalog.CATALYSTS ids)
}

local Q: { [string]: QuestDef } = {}
local function def(d: QuestDef)
	Q[d.id] = d
end

-- daily (6 of these per day)
def({ id = "D_Capture", period = "day", metric = "capture", target = 6, credits = 80, xp = 30, title = "Meteor hunter", detail = "Capture 6 meteors with your harvester" })
def({ id = "D_Perfect", period = "day", metric = "perfect", target = 3, credits = 90, xp = 35, title = "Perfect timing", detail = "Land 3 perfect captures with your harvester" })
def({ id = "D_React", period = "day", metric = "reaction", target = 2, credits = 80, xp = 30, title = "Lab work", detail = "Complete 2 reactions in the DNA Lab" })
def({ id = "D_Sell", period = "day", metric = "sell", target = 10, credits = 60, xp = 20, title = "Matter trader", detail = "Sell 10 matter" })
def({ id = "D_Earn", period = "day", metric = "earn", target = 250, credits = 70, xp = 25, title = "Steady income", detail = "Earn 250 credits" })
def({ id = "D_Rift", period = "day", metric = "rift", target = 1, credits = 120, xp = 45, title = "Rift runner", detail = "Complete a Cosmic Rift", minLevel = 3 })
def({ id = "D_Matter", period = "day", metric = "matter", target = 40, credits = 70, xp = 25, title = "Matter collector", detail = "Collect 40 matter with your harvester" })
def({ id = "D_Rare", period = "day", metric = "rare", target = 1, credits = 90, xp = 35, title = "Rare signal", detail = "Capture an uncommon or rarer meteor" })
def({ id = "D_Hub", period = "day", metric = "hub", target = 1, credits = 50, xp = 20, title = "Crew check-in", detail = "Travel to THE FORGE hub" })

-- weekly (6 of these per week)
def({ id = "W_Capture", period = "week", metric = "capture", target = 40, credits = 400, xp = 150, title = "Core hunter", detail = "Capture 40 meteors with your harvester" })
def({ id = "W_Perfect", period = "week", metric = "perfect", target = 15, credits = 450, xp = 160, title = "Sharpshooter", detail = "Land 15 perfect captures" })
def({ id = "W_React", period = "week", metric = "reaction", target = 10, credits = 400, xp = 150, title = "Planet architect", detail = "Complete 10 reactions in the DNA Lab" })
def({ id = "W_Earn", period = "week", metric = "earn", target = 2000, credits = 350, xp = 140, title = "Cosmic economy", detail = "Earn 2,000 credits" })
def({ id = "W_Rift", period = "week", metric = "rift", target = 3, credits = 500, xp = 180, title = "Rift veteran", detail = "Complete 3 Cosmic Rifts", minLevel = 3 })
def({ id = "W_Event", period = "week", metric = "event", target = 2, credits = 400, xp = 150, title = "Cosmic witness", detail = "Take part in 2 cosmic events (meteor showers, solar storms, convergences)" })
def({ id = "W_Sell", period = "week", metric = "sell", target = 80, credits = 350, xp = 130, title = "Market regular", detail = "Sell 80 matter" })
def({ id = "W_Matter", period = "week", metric = "matter", target = 300, credits = 380, xp = 140, title = "Deep harvest", detail = "Collect 300 matter with your harvester", catalysts = { FrostSeed = 1 } })
def({ id = "W_Rare", period = "week", metric = "rare", target = 8, credits = 450, xp = 160, title = "Rare hunter", detail = "Capture 8 uncommon or rarer meteors", materials = { CosmicCatalyst = 1 } })
def({ id = "W_Hub", period = "week", metric = "hub", target = 4, credits = 300, xp = 120, title = "Regular at the Forge", detail = "Travel to THE FORGE hub 4 times" })

-- starter quests (once per player, never reset; existing players get credit for what they already did)
def({ id = "O_Capture", period = "once", metric = "capture", target = 1, credits = 100, xp = 25, title = "First capture", detail = "Capture your first meteor with the Gravity Harvester" })
def({ id = "O_Reaction", period = "once", metric = "reaction", target = 1, credits = 150, xp = 30, title = "First reaction", detail = "Complete your first reaction in the DNA Lab", catalysts = { FrostSeed = 1 } })
def({ id = "O_Stage", period = "once", metric = "stage", target = 1, credits = 300, xp = 50, title = "First stage-up", detail = "Evolve your planet to its next stage", materials = { CosmicCatalyst = 1 } })
def({ id = "O_Rift", period = "once", metric = "rift", target = 1, credits = 300, xp = 60, title = "First rift", detail = "Complete your first Cosmic Rift", materials = { CosmicCatalyst = 1 } })

QuestConfig.QUESTS = Q
-- fixed order = deterministic selection input (never iterate the map for selection)
QuestConfig.ORDER = {
	day = { "D_Capture", "D_Perfect", "D_React", "D_Sell", "D_Earn", "D_Rift", "D_Matter", "D_Rare", "D_Hub" },
	week = { "W_Capture", "W_Perfect", "W_React", "W_Earn", "W_Rift", "W_Event", "W_Sell", "W_Matter", "W_Rare", "W_Hub" },
	once = { "O_Capture", "O_Reaction", "O_Stage", "O_Rift" }, -- all of them, in this order (no picking)
}
-- at most one quest per metric in a period's selection (no "capture 6" next to "capture 3 perfect" twice over)
QuestConfig.ONE_PER_METRIC = true

function QuestConfig.get(id: string): QuestDef?
	return Q[id]
end

return QuestConfig
