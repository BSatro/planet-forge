--!strict
-- Settlement Progression specs (2026-12-09): SettlementStageConfig (7 stages, next / previous by id), SettlementRules
-- (advancing, costs, production + deposits, HP, raids, persistence, legacy refund), SettlementLayout (surface sites),
-- SettlementView (the HUD card), SettlementService with stubbed services (Advance, SetStage, getters, raids with a
-- second player), and the wiring that replaced the placeable structures.
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SSS = game:GetService("ServerScriptService")
	local StarterPlayer = game:GetService("StarterPlayer")
	local Shared = RS.PF_Shared
	local Cfg = ctx.require(Shared.Config.SettlementStageConfig)
	local R = ctx.require(Shared.Settlement.SettlementRules)
	local L = ctx.require(Shared.Settlement.SettlementLayout)
	local V = ctx.require(Shared.Settlement.SettlementView)
	local ItemCatalog = require(Shared.Config.ItemCatalog)
	local PlanetConfig = require(Shared.Config.PlanetConfig)
	local WorldLayout = require(Shared.Config.WorldLayout)

	local NOW = 1_800_000_000
	local FULL_DNA = { Temperature = 50, Water = 100, Life = 100, CosmicEnergy = 100 }
	local RICH = { IceMatter = 999, MagmaMatter = 999, PlasmaMatter = 999, CrystalFragments = 999, BioEssence = 999, CosmicCatalyst = 999 }
	local function view(over: any?): any
		local v = { dna = FULL_DNA, credits = 10_000_000, materials = RICH, stage = "Village" }
		for k, x in over or {} do
			v[k] = x
		end
		return v
	end

	it("config: 7 stages LoneSurvivor -> Province, ids / order / numbers agree, next and previous by id", function()
		expect(#Cfg.ORDER).toBe(7)
		for n = 0, 6 do
			local def = Cfg.STAGES[n]
			expect(def.id).toBe(Cfg.ORDER[n + 1])
			expect(Cfg.getStageIndex(def.id)).toBe(n + 1)
			expect(Cfg.stageNumber(def.id)).toBe(n)
			expect(Cfg.get(def.id)).toBe(def)
		end
		expect(Cfg.ORDER[1]).toBe("LoneSurvivor")
		expect(Cfg.ORDER[7]).toBe("Province")
		for i = 1, 6 do
			expect(Cfg.getNextStage(Cfg.ORDER[i]).id).toBe(Cfg.ORDER[i + 1]) -- never skips a stage
			expect(Cfg.getPreviousStage(Cfg.ORDER[i + 1]).id).toBe(Cfg.ORDER[i])
		end
		expect(Cfg.getNextStage("Province")).toBe(nil)
		expect(Cfg.getPreviousStage("LoneSurvivor")).toBe(nil)
		expect(Cfg.getNextStage("Nope")).toBe(nil)
		expect(Cfg.getStageIndex("Nope")).toBe(nil)
	end)

	it("config: valid resources, DNA 0..100, growing population, n x n surfaces, a layout per look", function()
		local lastPop, tags = 0, {}
		for n = 0, 6 do
			local def = Cfg.STAGES[n]
			for id, rate in def.generatePerSecond do
				expect(id == "Credits" or ItemCatalog.MATERIALS[id] ~= nil).toBe(true)
				expect(rate > 0).toBe(true)
			end
			for id, k in def.costToAdvance.materials do
				expect(ItemCatalog.MATERIALS[id] ~= nil).toBe(true)
				expect(k > 0).toBe(true)
			end
			for param, v in def.minDna do
				expect(PlanetConfig.DNA_PARAMS[param] ~= nil).toBe(true)
				expect(v >= 0 and v <= 100).toBe(true)
			end
			expect(def.population > lastPop).toBe(true)
			lastPop = def.population
			expect(def.maxStructuresOnSurface).toBe((n + 1) * (n + 1))
			expect(tags[def.visualTag]).toBe(nil)
			tags[def.visualTag] = true
			expect(Cfg.LAYOUT[def.visualTag] ~= nil).toBe(true)
		end
		for _, id in { "CreditGenerator", "MaterialExtractor", "ShieldProjector" } do
			expect(Cfg.LEGACY_STRUCTURE_REFUND[id] ~= nil).toBe(true)
		end
	end)

	it("advance: next stage's DNA + this stage's cost; DNA_LOW / INSUFFICIENT_FUNDS list what is missing", function()
		-- Lone Survivor -> Hamlet is free but needs Hamlet's DNA (Life 10, Water 5)
		local ok, code, unmet = R.canAdvance(view({ stage = "LoneSurvivor", dna = {}, credits = 0, materials = {} }), nil, NOW)
		expect(ok).toBe(false)
		expect(code).toBe("DNA_LOW")
		expect(#unmet).toBe(2)
		local ids = {}
		for _, u in unmet do
			ids[u.id] = u.need
			expect(u.kind).toBe("dna")
		end
		expect(ids.Life).toBe(10)
		expect(ids.Water).toBe(5)
		expect((R.canAdvance(view({ stage = "LoneSurvivor", dna = { Life = 10, Water = 5 }, credits = 0, materials = {} }), nil, NOW))).toBe(true)
		local free = R.advanceCost(nil, "LoneSurvivor")
		expect(free.credits).toBe(0)
		expect(next(free.materials)).toBe(nil)
		expect(next(R.costTx(free))).toBe(nil)
		-- Village -> Town: Town's DNA (Life 60, Water 45, CE 10) and Village's cost (2000 + 10 Bio + 5 Crystal)
		local c = R.advanceCost(nil, "Village")
		expect(c.credits).toBe(2000)
		expect(c.materials.BioEssence).toBe(10)
		expect(c.materials.CrystalFragments).toBe(5)
		local tx = R.costTx(c)
		expect(tx.currencies.Credits).toBe(-2000)
		expect(tx.materials.BioEssence).toBe(-10)
		local okP, codeP, unmetP = R.canAdvance(view({ credits = 1999, materials = { BioEssence = 10, CrystalFragments = 4 } }), "Village", NOW)
		expect(okP).toBe(false)
		expect(codeP).toBe("INSUFFICIENT_FUNDS")
		expect(#unmetP).toBe(2)
		expect(unmetP[1].kind).toBe("currency")
		expect(unmetP[2].id).toBe("CrystalFragments")
		-- DNA first, then funds, but every gap is listed
		local _, codeB, unmetB = R.canAdvance(view({ dna = { Life = 59, Water = 45, CosmicEnergy = 10 }, credits = 0 }), "Village", NOW)
		expect(codeB).toBe("DNA_LOW")
		expect(#unmetB).toBe(2)
		expect((select(2, R.canAdvance(view(), "Village", NOW)))).toBe("OK")
		expect((select(2, R.canAdvance(view(), "Province", NOW)))).toBe("MAX_STAGE")
		expect((select(2, R.canAdvance(view(), "Nope", NOW)))).toBe("UNKNOWN_STAGE")
		expect(R.progress(view(), "Province")).toBe(1)
		expect(R.progress(view({ dna = {}, credits = 0, materials = {} }), "Village")).toBe(0)
		expect(R.progress(view(), "Village")).toBe(1)
		expect(R.progress(view({ dna = { Life = 30, Water = 45, CosmicEnergy = 10 } }), "Village")).toBeNear((0.5 + 1 + 1 + 1 + 1 + 1) / 6)
	end)

	it("production: per stage, store capped, whole units deposited, HP regenerates", function()
		local p = R.productionForStage("Village")
		expect(p.Credits).toBe(1.5)
		expect(p.BioEssence).toBe(0.1)
		expect(R.populationForStage("Town")).toBe(300)
		expect(R.visualTagForStage("Metropolis")).toBe("metropolis")
		expect(R.maxStructuresForStage("Province")).toBe(49)
		expect(next(R.productionForStage("Nope"))).toBe(nil)
		local col = R.reconcile({ stage = "Village" })
		R.accrue(col, p, 10)
		expect(col.storedCredits).toBeNear(15)
		expect(col.storedMaterials.BioEssence).toBeNear(1)
		local tx = R.depositTx(col)
		expect(tx.currencies.Credits).toBe(15)
		expect(tx.materials.BioEssence).toBe(1)
		R.takeDeposit(col, tx)
		expect(col.storedCredits).toBeNear(0)
		expect(col.storedMaterials.BioEssence).toBeNear(0, 1e-6)
		R.accrue(col, p, 1e6)
		expect(col.storedCredits).toBeNear(1.5 * Cfg.STORE_CAP_SECONDS)
		expect(R.depositTx(R.reconcile({}))).toBe(nil)
		local hp, carry = R.regen(50, 100, 0, 30)
		expect(hp).toBe(50 + math.floor(30 * Cfg.HP_REGEN_PER_SECOND))
		expect(carry).toBeNear(30 * Cfg.HP_REGEN_PER_SECOND - math.floor(30 * Cfg.HP_REGEN_PER_SECOND))
		expect((R.regen(99, 100, 0, 1e6))).toBe(100)
	end)

	it("raids: damage order, drop one stage (Lone Survivor stays), raider gets stored + share of the lost stage", function()
		local function code(c: any): string
			return (select(2, R.damageCheck(c)))
		end
		expect(code({ attackerId = 1, ownerId = 1, hp = 10, protected = false })).toBe("OWN_COLONY")
		expect(code({ attackerId = 2, ownerId = 1, hp = 10, absolute = true, warZone = true })).toBe("NEWBIE_PROTECTED")
		expect(code({ attackerId = 2, ownerId = 1, hp = 10, attackerBlocked = "ATTACKER_NEWBIE", protected = false })).toBe("ATTACKER_NEWBIE")
		expect(code({ attackerId = 2, ownerId = 1, hp = 10, protected = true })).toBe("PROTECTED")
		expect(code({ attackerId = 2, ownerId = 1, hp = 10, protected = true, warZone = true })).toBe("OK")
		expect(code({ ownerId = 1, hp = 10, protected = false })).toBe("OK")
		expect(code({ attackerId = 2, ownerId = 1, hp = 0, protected = false })).toBe("DESTROYED")
		expect(code({ attackerId = 2, ownerId = 1, hp = 10 })).toBe("PROTECTED") -- no protection answer = protected
		local hp, dead = R.applyDamage(30, 12.7)
		expect(hp).toBe(17)
		expect(dead).toBe(false)
		expect(select(2, R.applyDamage(30, 30))).toBe(true)
		expect(R.dropTarget("Town")).toBe("Village")
		expect(R.dropTarget("LoneSurvivor")).toBe("LoneSurvivor")
		expect(R.entryCredits("Town")).toBe(2000) -- Village -> Town cost
		expect(R.entryCredits("LoneSurvivor")).toBe(0)
		local col = R.reconcile({ stage = "Town", storedCredits = 12.6, storedMaterials = { CrystalFragments = 3.5 } })
		local rew = R.raidReward("Town", col)
		expect(rew.currencies.Credits).toBe(12 + math.floor(2000 * Cfg.RAID_COST_SHARE))
		expect(rew.materials.CrystalFragments).toBe(3)
		expect(R.raidReward("LoneSurvivor", R.reconcile({}))).toBe(nil) -- nothing stored, no stage lost
	end)

	it("persistence: reconcile repairs, keeps an unknown stage id, refunds the retired structures once", function()
		local d = R.reconcile(nil)
		expect(d.stage).toBe("LoneSurvivor")
		expect(d.hp).toBe(Cfg.MAX_HP)
		expect(d.maxHp).toBe(Cfg.MAX_HP)
		expect(d.storedCredits).toBe(0)
		local c = R.reconcile({ stage = "City", hp = 140, maxHp = 100, storedCredits = -4, storedMaterials = { PlasmaMatter = 2.5, Bogus = 9, IceMatter = 0 / 0 } })
		expect(c.stage).toBe("City")
		expect(c.hp).toBe(100)
		expect(c.storedCredits).toBe(0)
		expect(c.storedMaterials.PlasmaMatter).toBe(2.5)
		expect(c.storedMaterials.Bogus).toBe(nil)
		expect(c.storedMaterials.IceMatter).toBe(nil)
		expect(R.reconcile({ stage = "Empire7" }).stage).toBe("Empire7") -- a rolled-back future stage is kept
		expect(R.reconcile({ stage = 42 }).stage).toBe("LoneSurvivor")
		expect(R.reconcile({ hp = 0 }).hp).toBe(Cfg.MAX_HP)
		local tx, n = R.legacyRefund({ nextId = 4, items = {
			S1 = { t = "CreditGenerator", hp = 300 },
			S2 = { t = "CreditGenerator", hp = 0 }, -- destroyed: nothing to refund
			S3 = { t = "ShieldProjector", hp = 600 },
			S4 = { t = "Retired", hp = 10 },
		} })
		expect(n).toBe(2)
		expect(tx.currencies.Credits).toBe(400 + 1500)
		expect(tx.materials.IceMatter).toBe(10)
		expect(tx.materials.CrystalFragments).toBe(20)
		expect((R.legacyRefund({ items = {} }))).toBe(nil)
		expect((R.legacyRefund(nil))).toBe(nil)
	end)

	it("surface: every stage's buildings fit on a slot, clear of the pad / spawn / harvester, deterministic", function()
		for _, slot in { 1, 4, 7 } do
			local blocked = L.blockedZones(slot)
			local center = WorldLayout.getSlotCenter(slot)
			for n = 0, 6 do
				local def = Cfg.STAGES[n]
				local sites = L.sites(slot, def.maxStructuresOnSurface, def.visualTag)
				expect(#sites).toBe(def.maxStructuresOnSurface)
				expect(sites[1].landmark).toBe(true)
				local ang = L.footprintAng(Cfg.LAYOUT[def.visualTag].footprint)
				for i, s in sites do
					expect(L.clearance(s.dir, ang, blocked) >= 0).toBe(true)
					expect(math.abs((s.cf.Position - center).Magnitude - WorldLayout.PLANET_RADIUS) < 1e-3).toBe(true)
					expect(s.cf.UpVector:Dot(s.dir) > 0.999).toBe(true)
					for j = i + 1, #sites do
						expect((s.cf.Position - sites[j].cf.Position).Magnitude > Cfg.LAYOUT[def.visualTag].spacing * 0.9).toBe(true)
					end
				end
			end
		end
		local a = L.sites(2, 16, "town")
		local b = L.sites(2, 16, "town")
		expect(a[7].cf.Position:FuzzyEq(b[7].cf.Position, 1e-6)).toBe(true)
		-- rocks: an isFree that refuses a cell pushes the building to the next ring
		local skipFirst = true
		local s = L.sites(1, 4, "hamlet", function(_dir: Vector3): boolean
			if skipFirst then
				skipFirst = false
				return false
			end
			return true
		end)
		expect(#s).toBe(4)
	end)

	it("card: stage, population, production, next stage requirements / cost, button reasons, toasts", function()
		local base = { loaded = true, onOwnPlanet = true, stage = "Village", hp = 87, maxHp = 100, dna = FULL_DNA, credits = 5000, materials = RICH }
		local function d(over: any?): any
			local c = table.clone(base)
			for k, x in over or {} do
				c[k] = x
			end
			return V.describe(c)
		end
		local v = d()
		expect(v.title).toBe("VILLAGE")
		expect(v.popText).toBe("pop. 60")
		expect(v.hpText).toBe("87 / 100")
		expect(v.productionText).toBe("+1.5 Credits/s  ·  +0.1 Bio Essence/s")
		expect(v.next.title).toBe("NEXT: TOWN")
		expect(v.next.popText).toBe("pop. 300")
		expect(#v.next.requirements).toBe(3)
		expect(v.next.cost[1].need).toBe(2000)
		expect(v.canAdvance).toBe(true)
		expect(v.buttonText).toBe("Advance to Town")
		expect(d({ loaded = false }).reason).toBe("LOADING")
		expect(d({ onOwnPlanet = false }).reason).toBe("WRONG_PLANET")
		expect(d({ pending = true }).reason).toBe("BUSY")
		expect(d({ stage = "Province" }).reason).toBe("MAX_STAGE")
		expect(d({ stage = "Province" }).next).toBe(nil)
		local low = d({ stage = "LoneSurvivor", dna = {} })
		expect(low.reason).toBe("DNA_LOW")
		expect(low.next.free).toBe(true)
		expect(low.tooltip).toBe("Needs Water 5 (now 0), Life 10 (now 0)")
		local poor = d({ credits = 1500 })
		expect(poor.reason).toBe("INSUFFICIENT_FUNDS")
		expect(poor.tooltip).toBe("Needs 500 more Credits")
		expect(V.formatInt(500000)).toBe("500,000")
		expect(V.formatInt(1234567)).toBe("1,234,567")
		expect(V.formatInt(60)).toBe("60")
		expect(V.successText("Town")).toBe("Your colony grew into a Town! (pop. 300)")
		for _, cd in { "DNA_LOW", "INSUFFICIENT_FUNDS", "MAX_STAGE", "VISITING", "NOT_READY", "RATE_LIMITED" } do
			expect(V.MESSAGES[cd] ~= nil).toBe(true)
		end
		expect(V.message("SOMETHING")).toBe("Your colony can't grow right now.")
	end)

	-- SettlementService loaded from its Source with stubbed services (no profile store, no remotes) and a stand-in
	-- Workspace / Players (colony models go into an unparented folder; w.byId resolves owners by UserId)
	local function loadService(w: any): any
		local mod = SSS.PF_Server.Services.SettlementService :: ModuleScript
		local fn = assert(loadstring(mod.Source, "=" .. mod:GetFullName()))
		local realGame = game
		local fakeWorkspace = Instance.new("Folder")
		local fakePlayers = {
			GetPlayerByUserId = function(_self, id: number)
				return w.byId and w.byId[id]
			end,
			PlayerRemoving = { Connect = function() end },
		}
		local fakeGame = setmetatable({}, {
			__index = function(_, k: string): any
				if k == "GetService" then
					return function(_self, name: string): any
						if name == "Workspace" then
							return fakeWorkspace
						elseif name == "Players" then
							return fakePlayers
						end
						return realGame:GetService(name)
					end
				end
				return (realGame :: any)[k]
			end,
		})
		local stubs = {
			ProfileService = {
				GetData = function(_self, p)
					return w.profiles[p]
				end,
				MarkChanged = function(_self, p, section)
					table.insert(w.marked, section)
				end,
				ProfileLoaded = {
					Connect = function(_self, handler)
						w.onLoaded = handler
					end,
				},
			},
			PlanetSlotService = {
				GetSlot = function()
					return 1
				end,
				SlotReleased = { Connect = function() end },
			},
			EconomyService = {
				Transact = function(_self, p, tx, reason)
					table.insert(w.txs, { tx = tx, reason = reason })
					if w.payFails then
						return false, "INSUFFICIENT_FUNDS", nil
					end
					return true, "OK", tx
				end,
			},
			PlanetVisualPublisher = {
				PublishSettlement = function(_self, slot, stage)
					table.insert(w.published, { slot = slot, stage = stage })
				end,
			},
			ColonyBuilder = {
				build = function()
					return Instance.new("Model") -- no parts: the surface itself is checked in Play
				end,
				updateLabel = function() end,
			},
			RemoteGuard = {
				bind = function() end,
				isPositiveInt = function(v: any, max: number): boolean
					return type(v) == "number" and v >= 1 and v <= max and v == math.floor(v)
				end,
			},
		}
		setfenv(fn, setmetatable({
			script = mod,
			game = fakeGame,
			require = function(m: ModuleScript)
				local s = stubs[m.Name]
				if s ~= nil then
					return s
				end
				return ctx.require(m)
			end,
		}, { __index = getfenv() }) :: any)
		return fn()
	end
	local function fakePlayer(id: number): any
		local p = { UserId = id, Name = "Fake" .. id, DisplayName = "Fake", attrs = {} }
		function p:SetAttribute(k: string, v: any)
			self.attrs[k] = v
		end
		return p
	end
	local function profile(stage: string, credits: number, mats: any, dna: any): any
		return { colony = R.reconcile({ stage = stage }), currencies = { Credits = credits }, materials = mats, planet = { dna = dna } }
	end

	it("service: Advance checks DNA and cost, pays once, moves one stage, publishes, fires StageChanged", function()
		local w = { profiles = {}, marked = {}, txs = {}, published = {} }
		local S = loadService(w)
		local p = fakePlayer(11)
		w.profiles[p] = profile("LoneSurvivor", 0, {}, {})
		local ok, code, data = S:Advance(p)
		expect(ok).toBe(false)
		expect(code).toBe("DNA_LOW")
		expect(#data.unmet).toBe(2)
		expect(#w.txs).toBe(0)
		w.profiles[p].planet.dna = { Life = 12, Water = 6 }
		local fired = {}
		S.StageChanged:Connect(function(pl, a, b, reason)
			table.insert(fired, { a, b, reason })
		end)
		local ok2, code2, data2 = S:Advance(p) -- free step: no transaction
		expect(ok2).toBe(true)
		expect(code2).toBe("OK")
		expect(data2.to).toBe("Hamlet")
		expect(#w.txs).toBe(0)
		expect(S:GetStage(p)).toBe("Hamlet")
		expect(S:GetStageIndex(p)).toBe(2)
		expect(p.attrs.PF_ColonyStage).toBe("Hamlet")
		expect(p.attrs.PF_ColonyHp).toBe(Cfg.MAX_HP)
		expect(fired[1][1]).toBe("LoneSurvivor")
		expect(fired[1][2]).toBe("Hamlet")
		expect(fired[1][3]).toBe("advance")
		-- Hamlet -> Village: Village's DNA, Hamlet's cost (500 Credits + 20 Ice), paid in one ColonyAdvance transaction
		w.profiles[p].planet.dna = FULL_DNA
		expect((select(2, S:Advance(p)))).toBe("INSUFFICIENT_FUNDS")
		w.profiles[p].currencies.Credits = 600
		w.profiles[p].materials = { IceMatter = 20 }
		w.payFails = true
		expect((select(2, S:Advance(p)))).toBe("INSUFFICIENT_FUNDS") -- the economy's answer wins; no stage change
		expect(S:GetStage(p)).toBe("Hamlet")
		w.payFails = false
		local ok3 = S:Advance(p)
		expect(ok3).toBe(true)
		local last = w.txs[#w.txs]
		expect(last.reason).toBe("ColonyAdvance")
		expect(last.tx.currencies.Credits).toBe(-500)
		expect(last.tx.materials.IceMatter).toBe(-20)
		expect(S:GetStage(p)).toBe("Village")
		expect(S:GetPopulation(p)).toBe(60)
		expect(S:GetProduction(p).Credits).toBe(1.5)
		expect(table.find(w.marked, "colony") ~= nil).toBe(true)
	end)

	it("service: SetStage, CanAdvance, IsProtected via the provider, damage needs a loaded colony and a valid amount", function()
		local w = { profiles = {}, marked = {}, txs = {}, published = {} }
		local S = loadService(w)
		local p = fakePlayer(12)
		w.profiles[p] = profile("Village", 0, {}, FULL_DNA)
		expect((S:SetStage(p, "City"))).toBe(true)
		expect(S:GetStage(p)).toBe("City")
		expect(select(2, S:SetStage(p, "Nope"))).toBe("UNKNOWN_STAGE")
		expect(select(2, S:CanAdvance(p))).toBe("INSUFFICIENT_FUNDS")
		expect(S:IsProtected(p)).toBe(true) -- no provider: protected
		S:SetProtectionProvider(function()
			return false, false
		end)
		expect(S:IsProtected(p)).toBe(false)
		expect(select(2, S:DamageColony(nil, p, 10))).toBe("NOT_FOUND") -- not spawned on a slot here
		expect(select(2, S:Advance(fakePlayer(99)))).toBe("NOT_READY")
	end)

	it("service: raids — protection, attacker gate, war zone; HP 0 drops a stage and pays the raider", function()
		local w = { profiles = {}, marked = {}, txs = {}, published = {}, byId = {} }
		local S = loadService(w)
		local owner, raider = fakePlayer(21), fakePlayer(22)
		w.byId[21], w.byId[22] = owner, raider
		w.profiles[owner] = profile("Town", 0, {}, FULL_DNA)
		w.profiles[owner].colony.storedCredits = 50.7
		w.profiles[owner].colony.storedMaterials = { CrystalFragments = 2.5 }
		w.profiles[raider] = profile("LoneSurvivor", 0, {}, {})
		S:Init()
		w.onLoaded(owner, 1) -- the profile loads: the colony spawns on slot 1
		expect(S:GetColony(owner).buildings).toBe(16)
		expect(w.published[#w.published].stage).toBe("Town")
		local function hit(attacker: any, amount: any): (boolean, string, any)
			return S:DamageColony(attacker, 21, amount, "spec")
		end
		expect(select(2, hit(raider, 10))).toBe("PROTECTED") -- no protection provider: every owner is protected
		local st = { protected = false, absolute = false, raiderNewbie = true }
		S:SetProtectionProvider(function(): (boolean, boolean?)
			return st.protected, st.absolute
		end)
		S:SetAttackGate(function(a: any): (boolean, string?)
			if a == raider and st.raiderNewbie then
				return false, "ATTACKER_NEWBIE"
			end
			return true, nil
		end)
		expect(select(2, hit(raider, 10))).toBe("ATTACKER_NEWBIE")
		st.raiderNewbie = false
		expect(select(2, hit(owner, 10))).toBe("OWN_COLONY")
		expect(select(2, hit(raider, 0))).toBe("INVALID_AMOUNT")
		expect(select(2, hit(raider, Cfg.MAX_DAMAGE_PER_HIT + 1))).toBe("INVALID_AMOUNT")
		local ok, _, info = hit(raider, 30)
		expect(ok).toBe(true)
		expect(info.hp).toBe(Cfg.MAX_HP - 30)
		expect(owner.attrs.PF_ColonyHp).toBe(Cfg.MAX_HP - 30)
		st.protected, st.absolute = true, true -- newbie owner: protected even in a war zone
		S:SetWarZone(1, true)
		expect(S:IsWarZone(1)).toBe(true)
		expect(select(2, hit(raider, 10))).toBe("NEWBIE_PROTECTED")
		st.absolute = false -- timed protection: a war zone overrides it
		local destroyed = {}
		S.ColonyDestroyed:Connect(function(id, inf, att)
			table.insert(destroyed, { id = id, info = inf, attacker = att })
		end)
		local ok2, _, info2 = hit(raider, Cfg.MAX_DAMAGE_PER_HIT)
		expect(ok2).toBe(true)
		expect(info2.destroyed).toBe(true)
		expect(info2.newStage).toBe("Village")
		local col = S:GetColony(owner)
		expect(col.stage).toBe("Village")
		expect(col.hp).toBe(Cfg.MAX_HP)
		expect(col.storedCredits).toBe(0)
		expect(next(col.storedMaterials)).toBe(nil)
		expect(col.buildings).toBe(9)
		local last = w.txs[#w.txs]
		expect(last.reason).toBe("ColonyRaid")
		expect(last.tx.currencies.Credits).toBe(50 + math.floor(2000 * Cfg.RAID_COST_SHARE))
		expect(last.tx.materials.CrystalFragments).toBe(2)
		expect(#destroyed).toBe(1)
		expect(destroyed[1].id).toBe(21)
		expect(destroyed[1].attacker).toBe(raider)
		expect(info2.reward.currencies.Credits).toBe(last.tx.currencies.Credits)
		S:SetWarZone(1, false)
		st.protected = false
		expect((S:DamageColony(nil, 21, 5, "environment"))).toBe(true) -- environment damage (no raider)
		expect(S:GetColony(owner).hp).toBe(Cfg.MAX_HP - 5)
		expect(select(2, S:DamageColony(raider, 999, 5))).toBe("NOT_FOUND")
	end)

	it("wiring: replaced the structures (remote, visit gate, service order, protection, reasons, schema, HUD)", function()
		local NetConfig = ctx.require(SSS.PF_Server.Config.NetConfig)
		expect(NetConfig.RATE_LIMITS.Settlement_Request ~= nil).toBe(true)
		expect(NetConfig.VISIT_BLOCKED.Settlement_Request).toBe(true)
		expect(NetConfig.RATE_LIMITS.Structure_Build).toBe(nil)
		local main = (SSS.PF_Server:FindFirstChild("Main") :: Script).Source
		expect(string.find(main, '"SettlementService"', 1, true) ~= nil).toBe(true)
		expect(string.find(main, '"StructureService"', 1, true)).toBe(nil)
		local prot = (SSS.PF_Server.Services.ProtectionService :: ModuleScript).Source
		expect(string.find(prot, "SettlementService:SetProtectionProvider", 1, true) ~= nil).toBe(true)
		expect(string.find(prot, "SettlementService.ColonyDestroyed", 1, true) ~= nil).toBe(true)
		expect(string.find(prot, "StructureService", 1, true)).toBe(nil)
		local Econ = ctx.require(Shared.Config.EconomyConfig)
		for _, r in { "ColonyAdvance", "ColonyIncome", "ColonyRaid", "ColonyRefund" } do
			expect(Econ.REASONS[r]).toBe(true)
		end
		expect(Econ.REASONS.StructureIncome).toBe(nil)
		local Schema = ctx.require(SSS.PF_Server.Data.ProfileSchema)
		local fresh = Schema.default(NOW, 1)
		expect(fresh.colony.stage).toBe("LoneSurvivor")
		expect(fresh.structures).toBe(nil)
		expect(Schema.CURRENT_VERSION).toBe(2)
		expect(SSS.PF_Server.Services:FindFirstChild("StructureService")).toBe(nil)
		expect(Shared.Config:FindFirstChild("StructureConfig")).toBe(nil)
		expect(Shared:FindFirstChild("Structures")).toBe(nil)
		local ui = (StarterPlayer.StarterPlayerScripts:FindFirstChild("PF_Client") :: Instance):FindFirstChild("UI") :: Instance
		local panels = ui:FindFirstChild("Panels") :: Instance
		expect(panels:FindFirstChild("BuildMenuPanel")).toBe(nil)
		local panel = panels:FindFirstChild("SettlementPanel") :: ModuleScript
		expect(panel ~= nil).toBe(true)
		expect(loadstring(panel.Source) ~= nil).toBe(true)
		local uic = (ui:FindFirstChild("UIController") :: ModuleScript).Source
		expect(string.find(uic, '"SettlementPanel"', 1, true) ~= nil).toBe(true)
		expect(string.find(uic, "BuildMenuPanel", 1, true)).toBe(nil)
	end)
end
