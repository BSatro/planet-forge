--!strict
-- DevChatCommands — owner: Gameplay (Dev Command Chat Integration, 2026-12-12). Pure: turns a chat line such as
-- "/colonystage 2" into a Dev_Command payload { command, args }, and a Dev_Command reply into one chat line.
-- No Instances, no remotes: Controllers/DevChatController owns the chat hookup (TextChatCommands, Studio / authorized
-- developers only) and DevCommandService still decides everything on the server (authorization, validation).
--   parse(text) -> ok, payload | errorText        payload = { command = string, args = table }
--   format(payload, ok, code, data) -> string     the reply shown in chat
--   helpText(serverCommands?) -> string           what /help shows
--   CHAT[] = { name, alias, usage, about }        the chat commands (their "/" aliases)
-- Stages: a number is the stage NUMBER 0..6 (0 = LoneSurvivor, 2 = Village, 6 = Province — SettlementStageConfig.STAGES
-- keys); a name matches a stage id ignoring case and spaces ("village", "lone survivor").

local Shared = script.Parent.Parent
local StageConfig = require(Shared.Config.SettlementStageConfig)
local PlanetConfig = require(Shared.Config.PlanetConfig)
local SettlementView = require(Shared.Settlement.SettlementView)
local Population = require(Shared.Config.PopulationConfig)

local DevChatCommands = {}

DevChatCommands.CHAT = {
	{ name = "colonystage", usage = "/colonystage <0-6 | name>", about = "set the colony stage (no cost, no DNA check)" },
	{ name = "colony", usage = "/colony", about = "show the colony's state" },
	{ name = "colonyadvance", usage = "/colonyadvance", about = "advance one stage like the card button (DNA + cost)" },
	{ name = "colonydamage", usage = "/colonydamage <amount> [env]", about = "damage your colony (needs no protection or a war zone)" },
	{ name = "population", usage = "/population <1-50000>", about = "set the colony's population (stage follows; held)" },
	{ name = "colonygrow", usage = "/colonygrow", about = "let the population grow from DNA again" },
	{ name = "lava", usage = "/lava", about = "show the volcanism tier from Temperature" },
	{ name = "warzone", usage = "/warzone [slot] <on | off>", about = "war zone on a slot (default: yours)" },
	{ name = "protection", usage = "/protection <clear | seconds>", about = "end newbie + timed protection, or grant seconds" },
	{ name = "dna", usage = "/dna <param> <0-100>", about = "set a planet DNA value (Temperature, Water, Life, CosmicEnergy)" },
	{ name = "help", usage = "/help", about = "this list" },
}
for _, c in DevChatCommands.CHAT do
	c.alias = "/" .. c.name
end

local function compact(s: string): string
	return (string.lower(s):gsub("[%s_%-]", ""))
end

-- "2" / "village" / "Lone Survivor" -> stage id, or nil
function DevChatCommands.resolveStage(words: { string }): string?
	local joined = table.concat(words, " ")
	local n = tonumber(joined)
	if n then
		local def = n == math.floor(n) and StageConfig.STAGES[n]
		return if def then def.id else nil
	end
	local key = compact(joined)
	if key == "" then
		return nil
	end
	for _, id in StageConfig.ORDER do
		if compact(id) == key then
			return id
		end
	end
	return nil
end

function DevChatCommands.resolveDnaParam(word: string?): string?
	if not word then
		return nil
	end
	local key = compact(word)
	for id in PlanetConfig.DNA_PARAMS do
		if compact(id) == key then
			return id
		end
	end
	if key == "ce" or key == "energy" then
		return "CosmicEnergy"
	elseif key == "temp" then
		return "Temperature"
	end
	return nil
end

local ON = { on = true, ["true"] = true, ["1"] = true, yes = true }
local OFF = { off = true, ["false"] = true, ["0"] = true, no = true }

local function usage(name: string): string
	for _, c in DevChatCommands.CHAT do
		if c.name == name then
			return "Usage: " .. c.usage
		end
	end
	return "Unknown command"
end

local function stageList(): string
	local parts = {}
	for n = 0, #StageConfig.ORDER - 1 do
		table.insert(parts, n .. " " .. StageConfig.STAGES[n].id)
	end
	return table.concat(parts, ", ")
end

-- text = the whole chat line ("/colonystage 2"). Returns true, payload or false, a message for the chat.
function DevChatCommands.parse(text: string): (boolean, any)
	local words = {}
	for w in string.gmatch(text or "", "%S+") do
		table.insert(words, w)
	end
	local name = string.lower(string.gsub(words[1] or "", "^/", ""))
	table.remove(words, 1)
	if name == "colonystage" then
		local id = DevChatCommands.resolveStage(words)
		if not id then
			return false, (if #words == 0 then usage(name) else "Unknown stage \"" .. table.concat(words, " ") .. "\"") .. " — stages: " .. stageList()
		end
		return true, { command = "colonystage", args = { stage = id } }
	elseif name == "colony" or name == "colonyadvance" or name == "help" or name == "colonygrow" or name == "lava" then
		return true, { command = name, args = {} }
	elseif name == "population" then
		local v = tonumber(words[1])
		if not v then
			return false, usage(name)
		end
		return true, { command = "population", args = { value = v } }
	elseif name == "colonydamage" then
		local amount = tonumber(words[1])
		if not amount then
			return false, usage(name)
		end
		return true, { command = "colonydamage", args = { amount = amount, env = string.lower(words[2] or "") == "env" or nil } }
	elseif name == "warzone" then
		local slot = tonumber(words[1])
		local flag = string.lower(words[if slot then 2 else 1] or "")
		if not ON[flag] and not OFF[flag] then
			return false, usage(name)
		end
		return true, { command = "warzone", args = { slot = slot, on = ON[flag] == true } }
	elseif name == "protection" then
		local w = string.lower(words[1] or "")
		if w == "clear" or w == "off" then
			return true, { command = "protection", args = { clear = true } }
		end
		local seconds = tonumber(w)
		if not seconds then
			return false, usage(name)
		end
		return true, { command = "protection", args = { seconds = seconds } }
	elseif name == "dna" then
		local param = DevChatCommands.resolveDnaParam(words[1])
		local value = tonumber(words[2])
		if not param or not value then
			return false, usage(name)
		end
		return true, { command = "dna", args = { paramId = param, value = value } }
	end
	return false, "Unknown command /" .. name .. " — type /help"
end

local HINTS = {
	NOT_AUTHORIZED = "developer commands are not allowed for you here",
	UNKNOWN_COMMAND = "the server has no such command",
	UNKNOWN_STAGE = "no such stage",
	NOT_READY = "your profile is still loading",
	NO_SLOT = "no planet slot (give one: /warzone <1-8> on)",
	INVALID_AMOUNT = "the number is out of range",
	RATE_LIMITED = "slow down a little",
	TIMEOUT = "the server did not answer",
}

local function yesNo(b: any): string
	return if b then "yes" else "no"
end

local function stageLabel(id: any): string
	local def = StageConfig.get(id)
	if not def then
		return tostring(id)
	end
	return string.format("%s (stage %d)", def.displayName, StageConfig.stageNumber(id) or -1)
end

-- The reply line for a sent payload.
function DevChatCommands.format(payload: any, ok: boolean, code: string?, data: any): string
	local name = payload and payload.command or "?"
	local args = payload and payload.args or {}
	if not ok then
		local hint = HINTS[tostring(code)]
		if name == "colonyadvance" and code == "AUTOMATIC" then
			local d = if type(data) == "table" then data else {}
			hint = string.format("stages follow the population now (%s people, next stage at %s; DNA allows %s)", tostring(d.population or "?"), tostring(d.nextAt or "-"), tostring(d.capacity or "?"))
		elseif name == "colonyadvance" and (code == "DNA_LOW" or code == "INSUFFICIENT_FUNDS" or code == "MAX_STAGE") then
			hint = SettlementView.message(code)
			if type(data) == "table" and type(data.unmet) == "table" then
				local gaps = {}
				for _, u in data.unmet do
					table.insert(gaps, string.format("%s %s/%s", tostring(u.id), tostring(math.floor(tonumber(u.have) or 0)), tostring(u.need)))
				end
				hint ..= " (" .. table.concat(gaps, ", ") .. ")"
			end
		elseif name == "colonydamage" and code ~= nil and HINTS[code] == nil then
			hint = string.lower(string.gsub(tostring(code), "_", " "))
		end
		return "ERROR: " .. tostring(code) .. (if hint then " — " .. hint else "")
	end
	if name == "colonystage" then
		local low = Population.bandLow(tostring(args.stage))
		return string.format("Colony set to %s · population %s, held (/colonygrow releases)", stageLabel(args.stage), SettlementView.formatInt(math.max(1, low)))
	elseif name == "colonyadvance" then
		return "Advanced to " .. stageLabel(type(data) == "table" and data.to)
	elseif name == "population" then
		return string.format("Population set to %s (held — /colonygrow to release)", SettlementView.formatInt(tonumber(args.value) or 0))
	elseif name == "lava" then
		local d = if type(data) == "table" then data else {}
		local f = d.features or {}
		return string.format("Lava: %s at Temperature %s · cracks %s, pools %s, cones %s, massive %s", tostring(d.tier or "?"), tostring(d.temperature or "?"), tostring(f.cracks or 0), tostring(f.pools or 0), tostring(f.cones or 0), tostring(f.massive or 0))
	elseif name == "colony" then
		if type(data) ~= "table" then
			return "No colony yet (profile loading?)"
		end
		local stored = string.format("%.1f Credits", tonumber(data.storedCredits) or 0)
		return string.format(
			"Colony: %s · people %s / %s%s · HP %d/%d · slot %s · buildings %s · war zone %s · protected %s · produces %s · stored %s",
			stageLabel(data.stage),
			SettlementView.formatInt(tonumber(data.population) or 0),
			SettlementView.formatInt(tonumber(data.capacity) or 0),
			if data.hold then " (held)" else "",
			math.floor(tonumber(data.hp) or 0),
			math.floor(tonumber(data.maxHp) or 0),
			tostring(data.slot or "-"),
			tostring(data.buildings or "-"),
			if data.warZone then "ON" else "off",
			yesNo(data.protected),
			SettlementView.productionText(data.production or {}, true),
			stored
		)
	elseif name == "colonydamage" then
		if type(data) == "table" and data.destroyed then
			return string.format("Colony fell to %s (HP refilled)", stageLabel(data.newStage))
		end
		return string.format("Colony HP %d/%d", math.floor(tonumber(type(data) == "table" and data.hp) or 0), math.floor(tonumber(type(data) == "table" and data.maxHp) or 0))
	elseif name == "warzone" then
		local d = if type(data) == "table" then data else {}
		return string.format("War zone %s on slot %s", if d.warZone then "ON" else "OFF", tostring(d.slot or args.slot or "?"))
	elseif name == "protection" then
		local v = if type(data) == "table" then data else {}
		if v.newbie then
			return string.format("Newbie shield: %ds left", math.floor(tonumber(v.newbieLeft) or 0))
		elseif v.protected then
			return string.format("Protected for %ds", math.floor(tonumber(v.protectedLeft) or 0))
		end
		return "Protection cleared: your colony is vulnerable"
	elseif name == "dna" then
		return string.format("DNA %s set to %s", tostring(args.paramId), tostring(args.value))
	elseif name == "help" then
		return DevChatCommands.helpText(if type(data) == "table" then data else nil)
	end
	return tostring(code or "OK")
end

function DevChatCommands.helpText(serverCommands: { string }?): string
	local lines = { "Dev chat commands (Studio / developers only):" }
	for _, c in DevChatCommands.CHAT do
		table.insert(lines, string.format("  %s — %s", c.usage, c.about))
	end
	if serverCommands and #serverCommands > 0 then
		table.insert(lines, "Server commands (Dev_Command): " .. table.concat(serverCommands, ", "))
	end
	return table.concat(lines, "\n")
end

return DevChatCommands
