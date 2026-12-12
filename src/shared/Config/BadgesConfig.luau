--!strict
-- BadgesConfig — owner: Live Gameplay. Roblox Badges / achievements (retention feature #3, 2026-11-30; INTERFACES §12).
-- The owner creates each badge on Creator Hub (Badges -> Create Badge) and pastes its id into `badgeId` below.
-- badgeId = 0 means NOT CONFIGURED: the server never calls BadgeService for it and nothing advertises it.
--
-- Conditions are PURE checks on the server-side profile (never on client data). Badges with `event` instead of a
-- condition are earned by a server event (AchievementService records profile.badgesEarned[key] = time), so they
-- are still awarded once the owner fills in the id later. Awarded ids are remembered in
-- profile.badgesAwarded[tostring(badgeId)] = time (string keys: DataStore JSON cannot hold sparse number keys).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ReactionRegistry = require(ReplicatedStorage.PF_Shared.Evolution.ReactionRegistry)

local BadgesConfig = {}

BadgesConfig.VERSION = 1
BadgesConfig.COLLECTOR_REACTIONS = 15 -- reactions discovered in the Codex ("Discovered N / 30")
BadgesConfig.STREAK_DAYS = 7 -- Week Warrior: a streak payout at this streak length or more (normally day 7)
BadgesConfig.SOLAR_SURVIVOR_SECONDS = 60 -- time on a planet during ONE active Solar Storm (the storm lasts 180 s)
BadgesConfig.ON_PLANET_RANGE = 2 -- "on a planet" = within planet radius * this of its centre (surface + jumps)

export type Badge = {
	key: string,
	name: string, -- as on Creator Hub (also the telemetry label)
	milestone: string,
	badgeId: number, -- 0 = not configured
	awardCondition: ((profile: any) -> boolean)?,
	event: string?, -- "SolarStorm" | "Streak": earned by AchievementService on that server event
}

local function stage(p: any): number
	local planet = type(p) == "table" and p.planet
	local s = type(planet) == "table" and planet.stage
	return if type(s) == "number" then s else 0
end

-- Same rule as the Codex: a reaction counts once it has a discovery date (major and tuning reactions alike).
function BadgesConfig.discoveredReactions(p: any): number
	local codex = type(p) == "table" and p.reactions
	if type(codex) ~= "table" then
		return 0
	end
	local n = 0
	for _, id in ReactionRegistry.ORDER do
		local r = codex[id]
		if type(r) == "table" and r.d ~= nil then
			n += 1
		end
	end
	return n
end

BadgesConfig.BADGES = {
	{
		key = "FirstWorldForged",
		name = "First World Forged",
		milestone = "Reach Stage 1 (Primordial World)",
		badgeId = 0,
		awardCondition = function(p: any): boolean
			return stage(p) >= 1
		end,
	},
	{
		key = "Terraformer",
		name = "Terraformer",
		milestone = "Reach Stage 3 (Specialized World: commit a branch)",
		badgeId = 0,
		awardCondition = function(p: any): boolean
			return stage(p) >= 3
		end,
	},
	{
		key = "AdvancedWorld",
		name = "Advanced World",
		milestone = "Reach Stage 4 (Advanced World)",
		badgeId = 0,
		awardCondition = function(p: any): boolean
			return stage(p) >= 4
		end,
	},
	{
		key = "RiftMaster",
		name = "Rift Master",
		milestone = "Complete a Cosmic Rift run",
		badgeId = 0,
		awardCondition = function(p: any): boolean
			local e = type(p) == "table" and p.expeditions
			local n = type(e) == "table" and e.totalCompleted
			return type(n) == "number" and n >= 1
		end,
	},
	{
		key = "SolarSurvivor",
		name = "Solar Survivor",
		milestone = "Stay on a planet through an active Solar Storm",
		badgeId = 0,
		event = "SolarStorm",
	},
	{
		key = "CosmicCollector",
		name = "Cosmic Collector",
		milestone = "Discover 15 reactions in the Codex",
		badgeId = 0,
		awardCondition = function(p: any): boolean
			return BadgesConfig.discoveredReactions(p) >= BadgesConfig.COLLECTOR_REACTIONS
		end,
	},
	{
		key = "WeekWarrior",
		name = "Week Warrior",
		milestone = "Reach a 7-day login streak (awarded with the day-7 streak payout)",
		badgeId = 0,
		event = "Streak",
	},
} :: { Badge }

BadgesConfig.BY_KEY = {} :: { [string]: Badge }
for _, b in BadgesConfig.BADGES do
	BadgesConfig.BY_KEY[b.key] = b
end

-- A real Creator Hub badge id: a positive whole number. 0 / nil / junk = not configured.
function BadgesConfig.isConfigured(id: any): boolean
	return type(id) == "number" and id == id and id >= 1 and id < 2 ^ 53 and math.floor(id) == id
end

-- The id to use for a badge. `override` (Studio tests only) maps key -> id.
function BadgesConfig.idOf(b: Badge, override: { [string]: number }?): number
	local o = override and override[b.key]
	return if o ~= nil then o else b.badgeId
end

-- "On a planet" for the Solar Survivor timer (pure part; AchievementService measures the distance).
function BadgesConfig.isOnPlanet(distanceFromCentre: number, planetRadius: number): boolean
	return distanceFromCentre <= planetRadius * BadgesConfig.ON_PLANET_RANGE
end

-- Was the milestone reached? Condition badges read the profile; event badges need their earned record.
function BadgesConfig.isEarned(b: Badge, profile: any, earned: { [string]: number }?): boolean
	if earned and earned[b.key] ~= nil then
		return true
	end
	if b.awardCondition then
		local ok, res = pcall(b.awardCondition, profile)
		return ok and res == true
	end
	return false
end

-- Badges to award now: configured, reached, and not yet awarded under this id. Pure; config order.
function BadgesConfig.due(profile: any, awarded: { [string]: number }?, earned: { [string]: number }?, override: { [string]: number }?): { Badge }
	local out = {}
	for _, b in BadgesConfig.BADGES do
		local id = BadgesConfig.idOf(b, override)
		if BadgesConfig.isConfigured(id) and not (awarded and awarded[tostring(id)] ~= nil) and BadgesConfig.isEarned(b, profile, earned) then
			table.insert(out, b)
		end
	end
	return out
end

local function isTime(v: any): boolean
	return type(v) == "number" and v == v and v >= 0 and v < 1e11
end

-- profile.badgesAwarded: { ["<badge id>"] = unixTime }. Keeps unknown-but-valid ids (an id changed on Creator Hub).
function BadgesConfig.reconcileAwarded(raw: any): { [string]: number }
	local out = {}
	if type(raw) == "table" then
		for k, v in raw do
			local key = if type(k) == "number" then tostring(k) else k
			if type(key) == "string" and string.match(key, "^%d+$") and #key <= 20 and (isTime(v) or v == true) then
				out[key] = if v == true then 0 else math.floor(v)
			end
		end
	end
	return out
end

-- profile.badgesEarned: { [badgeKey] = unixTime } for event badges. Keeps unknown-but-valid keys.
function BadgesConfig.reconcileEarned(raw: any): { [string]: number }
	local out = {}
	if type(raw) == "table" then
		for k, v in raw do
			if type(k) == "string" and #k <= 40 and string.match(k, "^%w+$") and isTime(v) then
				out[k] = math.floor(v)
			end
		end
	end
	return out
end

return BadgesConfig
