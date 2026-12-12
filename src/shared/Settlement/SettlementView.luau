--!strict
-- SettlementView — owner: Gameplay (Settlement Progression, 2026-12-09). Pure view model for the HUD colony card
-- (PF_Client.UI.Panels.SettlementPanel): texts, requirement rows, button state and the toast for every
-- Settlement_Request reply. No Instances, no clock. The server stays the authority (SettlementService re-checks
-- everything); this only mirrors SettlementRules so the button disables before a request that would fail.

local Shared = script.Parent.Parent
local Config = require(Shared.Config.SettlementStageConfig)
local ItemCatalog = require(Shared.Config.ItemCatalog)
local PlanetConfig = require(Shared.Config.PlanetConfig)
local Rules = require(script.Parent.SettlementRules)

local SettlementView = {}

SettlementView.MESSAGES = {
	DNA_LOW = "Your planet's DNA isn't ready for the next stage yet.",
	INSUFFICIENT_FUNDS = "Not enough Credits or materials.",
	MAX_STAGE = "Your colony is already at the highest stage.",
	UNKNOWN_STAGE = "Your colony can't grow right now.",
	VISITING = "You can't grow your colony while visiting another planet.",
	NOT_READY = "Your planet is still loading.",
	RATE_LIMITED = "Slow down a little.",
	INVALID_PAYLOAD = "Your colony can't grow right now.",
} :: { [string]: string }

function SettlementView.message(code: string?, _data: any?): string
	return SettlementView.MESSAGES[code or ""] or "Your colony can't grow right now."
end

function SettlementView.successText(toId: string): string
	local def = Config.get(toId)
	if not def then
		return "Your colony grew!"
	end
	return string.format("Your colony grew into a %s! (pop. %s)", def.displayName, SettlementView.formatInt(def.population))
end

---------------------------------------------------------------- formatting

-- 1234567 -> "1,234,567"
function SettlementView.formatInt(n: number): string
	local s = tostring(math.floor(math.abs(n) + 0.5))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if out:sub(1, 1) == "," then
		out = out:sub(2)
	end
	return (if n < 0 then "-" else "") .. out
end

-- 0.05 -> "0.05", 1.5 -> "1.5", 25 -> "25"
function SettlementView.rate(n: number): string
	if math.abs(n - math.floor(n)) < 1e-9 then
		return tostring(math.floor(n))
	end
	return (string.format("%.2f", n):gsub("0+$", ""):gsub("%.$", ""))
end

function SettlementView.resourceName(id: string): string
	if id == Rules.CURRENCY then
		return "Credits"
	end
	local d = ItemCatalog.MATERIALS[id]
	return (d and d.displayName) or id
end

function SettlementView.shortName(id: string): string
	local name = SettlementView.resourceName(id)
	return string.match(name, "^%S+") or name
end

function SettlementView.dnaName(param: string): string
	local d = PlanetConfig.DNA_PARAMS[param]
	return (d and d.displayName) or param
end

-- "+1.5 Credits/s  ·  +0.1 Bio Essence/s" (Credits first, then materials in catalog order); short = first word only.
function SettlementView.productionText(production: { [string]: number }, short: boolean?): string
	local parts = {}
	if production[Rules.CURRENCY] then
		table.insert(parts, string.format("+%s Credits/s", SettlementView.rate(production[Rules.CURRENCY])))
	end
	for _, id in Rules.sortedMaterials(production) do
		local name = if short then SettlementView.shortName(id) else SettlementView.resourceName(id)
		table.insert(parts, string.format("+%s %s/s", SettlementView.rate(production[id]), name))
	end
	return if #parts == 0 then "No output" else table.concat(parts, "  ·  ")
end

---------------------------------------------------------------- the card

-- ctx = { loaded, onOwnPlanet, stage, hp, maxHp, dna, credits, materials, pending? }
-- Returns { stageId, name, title, description, population, popText, hp, maxHp, hpFrac, hpText, productionText,
--   productionShort, maxed, next = { id, name, title, popText, productionText, requirements = { { id, label, have,
--   need, ok } }, cost = { { id, label, short, need, have, ok } }, progress, progressText }?, canAdvance, reason,
--   buttonText, tooltip }. Reasons (first that applies): LOADING, WRONG_PLANET, BUSY, MAX_STAGE, UNKNOWN_STAGE,
--   DNA_LOW, INSUFFICIENT_FUNDS.
function SettlementView.describe(ctx: any): any
	local stageId = ctx.stage or Config.FIRST
	local def = Config.get(stageId)
	local name = if def then def.displayName else tostring(stageId)
	local maxHp = math.max(1, tonumber(ctx.maxHp) or Config.MAX_HP)
	local hp = math.clamp(tonumber(ctx.hp) or maxHp, 0, maxHp)
	local view = { dna = ctx.dna or {}, credits = tonumber(ctx.credits) or 0, materials = ctx.materials or {}, stage = stageId }
	local production = Rules.productionForStage(stageId)
	local out: any = {
		stageId = stageId,
		name = name,
		title = string.upper(name),
		description = if def then def.description else "",
		population = Rules.populationForStage(stageId),
		popText = "pop. " .. SettlementView.formatInt(Rules.populationForStage(stageId)),
		hp = hp,
		maxHp = maxHp,
		hpFrac = hp / maxHp,
		hpText = string.format("%d / %d", math.floor(hp), math.floor(maxHp)),
		productionText = SettlementView.productionText(production),
		productionShort = SettlementView.productionText(production, true),
		maxed = def ~= nil and Config.getNextStage(stageId) == nil,
		next = nil,
	}
	local nxt = def and Config.getNextStage(stageId)
	if nxt then
		local reqs = {}
		for _, param in PlanetConfig.DNA_ORDER do
			local need = nxt.minDna[param]
			if type(need) == "number" and need > 0 then
				local have = tonumber(view.dna[param]) or 0
				table.insert(reqs, { id = param, label = SettlementView.dnaName(param), have = have, need = need, ok = have >= need })
			end
		end
		local costT = Rules.advanceCost(view, stageId)
		local cost = {}
		if costT.credits > 0 then
			table.insert(cost, { id = Rules.CURRENCY, label = "Credits", short = "Credits", need = costT.credits, have = view.credits, ok = view.credits >= costT.credits })
		end
		for _, id in Rules.sortedMaterials(costT.materials) do
			local have = tonumber(view.materials[id]) or 0
			table.insert(cost, { id = id, label = SettlementView.resourceName(id), short = SettlementView.shortName(id), need = costT.materials[id], have = have, ok = have >= costT.materials[id] })
		end
		local p = Rules.progress(view, stageId)
		out.next = {
			id = nxt.id,
			name = nxt.displayName,
			title = "NEXT: " .. string.upper(nxt.displayName),
			popText = "pop. " .. SettlementView.formatInt(nxt.population),
			productionText = SettlementView.productionText(Rules.productionForStage(nxt.id)),
			requirements = reqs,
			cost = cost,
			free = #cost == 0,
			progress = p,
			progressText = string.format("%d%%", math.floor(p * 100 + 1e-6)),
		}
	end
	local okAdv, code, unmet = Rules.canAdvance(view, stageId)
	local reason: string? = nil
	if ctx.loaded ~= true then
		reason = "LOADING"
	elseif ctx.onOwnPlanet ~= true then
		reason = "WRONG_PLANET"
	elseif ctx.pending then
		reason = "BUSY"
	elseif not okAdv then
		reason = code
	end
	out.canAdvance = reason == nil
	out.reason = reason
	out.buttonText = if nxt then "Advance to " .. nxt.displayName else "Highest stage"
	out.tooltip = SettlementView.tooltip(reason, unmet, nxt)
	if ctx.population ~= nil then
		SettlementView.applyPopulation(out, ctx)
	end
	return out
end

-- God-Creator view (2026-12-12): the stage follows the POPULATION (PopulationConfig). ctx.population / capacity /
-- growth (people per second) / hold replace the advance button: progress = population inside its band, next stage
-- "at N people", and a growth line ("Growing +2.4 people/s · DNA allows 715"). No cost; canAdvance is always false.
function SettlementView.applyPopulation(out: any, ctx: any)
	local Population = require(script.Parent.Parent.Config.PopulationConfig) :: any
	local pop = math.max(1, math.floor(tonumber(ctx.population) or 1))
	local cap = math.max(1, math.floor(tonumber(ctx.capacity) or pop))
	local g = tonumber(ctx.growth) or 0
	out.automatic = true
	out.population = pop
	out.popText = "pop. " .. SettlementView.formatInt(pop)
	out.capacity = cap
	if ctx.hold then
		out.growthText = string.format("Held at %s people (dev)", SettlementView.formatInt(pop))
	elseif g > 0.005 then
		out.growthText = string.format("Growing +%s people/s · DNA allows %s", SettlementView.rate(g), SettlementView.formatInt(cap))
	elseif g < -0.005 then
		out.growthText = string.format("Shrinking %s people/s · DNA allows only %s", SettlementView.rate(g), SettlementView.formatInt(cap))
	else
		out.growthText = string.format("Stable · DNA allows %s people", SettlementView.formatInt(cap))
	end
	local _, target, prog = Population.progressToNext(pop)
	if out.next and target then
		out.next.popText = "at " .. SettlementView.formatInt(target) .. " people"
		out.next.progress = prog
		out.next.progressText = string.format("%d%%", math.floor(prog * 100 + 1e-6))
		out.next.cost = {}
		out.next.free = true
		out.next.capped = cap < target
	end
	out.canAdvance = false
	out.reason = "AUTOMATIC"
	out.buttonText = "Grows by itself"
	out.tooltip = if out.next and out.next.capped then "Raise the planet's DNA to let more people live here" else "Your colony grows by itself"
end

-- Why the button is disabled (or what it does).
function SettlementView.tooltip(reason: string?, unmet: { any }?, nxt: any?): string
	if reason == "LOADING" then
		return "Loading..."
	elseif reason == "WRONG_PLANET" then
		return "Go to your own planet"
	elseif reason == "BUSY" then
		return "Growing..."
	elseif reason == "MAX_STAGE" then
		return "Your colony is at the highest stage"
	elseif reason == "UNKNOWN_STAGE" then
		return "Your colony can't grow right now"
	elseif reason == "DNA_LOW" or reason == "INSUFFICIENT_FUNDS" then
		local parts = {}
		for _, u in unmet or {} do
			if u.kind == "dna" then
				table.insert(parts, string.format("%s %d (now %d)", SettlementView.dnaName(u.id), u.need, math.floor(u.have)))
			else
				table.insert(parts, string.format("%s more %s", SettlementView.formatInt(u.need - u.have), SettlementView.resourceName(u.id)))
			end
		end
		return "Needs " .. table.concat(parts, ", ")
	end
	return if nxt then string.format("Grow into a %s (pop. %s)", nxt.displayName, SettlementView.formatInt(nxt.population)) else ""
end

return SettlementView
