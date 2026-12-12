--!strict
-- Dev Command Chat Integration specs (2026-12-12): DevChatCommands.parse (chat line -> Dev_Command payload),
-- format (reply -> chat line), help text, and the wiring (server-created chat commands, client controller, Main init).
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SSS = game:GetService("ServerScriptService")
	local StarterPlayer = game:GetService("StarterPlayer")
	local D = ctx.require(RS.PF_Shared.Dev.DevChatCommands)

	local function parse(text: string): (boolean, any)
		return D.parse(text)
	end

	it("parse: the brief's commands map to Dev_Command payloads", function()
		local ok, p = parse("/colonystage 2")
		expect(ok).toBe(true)
		expect(p.command).toBe("colonystage")
		expect(p.args.stage).toBe("Village") -- stage NUMBER 2 (0 = LoneSurvivor)
		expect(select(2, parse("/colonystage 0")).args.stage).toBe("LoneSurvivor")
		expect(select(2, parse("/colonystage 6")).args.stage).toBe("Province")
		expect(select(2, parse("/colonystage village")).args.stage).toBe("Village")
		expect(select(2, parse("/colonystage Lone Survivor")).args.stage).toBe("LoneSurvivor")
		expect(select(2, parse("/COLONYSTAGE METROPOLIS")).args.stage).toBe("Metropolis")
		expect(select(2, parse("/colony")).command).toBe("colony")
		local _, w = parse("/warzone 1 on")
		expect(w.command).toBe("warzone")
		expect(w.args.slot).toBe(1)
		expect(w.args.on).toBe(true)
		local _, w2 = parse("/warzone 3 off")
		expect(w2.args.on).toBe(false)
		local _, w3 = parse("/warzone on") -- own slot
		expect(w3.args.slot).toBe(nil)
		expect(w3.args.on).toBe(true)
		expect(select(2, parse("/protection clear")).args.clear).toBe(true)
		expect(select(2, parse("/protection 90")).args.seconds).toBe(90)
		local _, d = parse("/dna life 30")
		expect(d.command).toBe("dna")
		expect(d.args.paramId).toBe("Life")
		expect(d.args.value).toBe(30)
		expect(select(2, parse("/dna cosmicenergy 5")).args.paramId).toBe("CosmicEnergy")
		expect(select(2, parse("/dna ce 5")).args.paramId).toBe("CosmicEnergy")
		expect(select(2, parse("/help")).command).toBe("help")
		expect(select(2, parse("/colonyadvance")).command).toBe("colonyadvance")
		expect(select(2, parse("/population 1200")).args.value).toBe(1200)
		expect(select(2, parse("/colonygrow")).command).toBe("colonygrow")
		expect(select(2, parse("/lava")).command).toBe("lava")
		local _, dmg = parse("/colonydamage 25 env")
		expect(dmg.args.amount).toBe(25)
		expect(dmg.args.env).toBe(true)
		expect(select(2, parse("/colonydamage 25")).args.env).toBe(nil)
	end)

	it("parse: bad input answers locally without a request", function()
		for _, line in { "/colonystage", "/colonystage 7", "/colonystage 1.5", "/colonystage empire", "/warzone 1", "/warzone maybe", "/protection", "/protection soon", "/dna", "/dna mood 5", "/dna life high", "/colonydamage", "/nope" } do
			local ok, msg = parse(line)
			expect(ok).toBe(false)
			expect(type(msg)).toBe("string")
		end
		expect(string.find(select(2, parse("/colonystage 9")), "0 LoneSurvivor", 1, true) ~= nil).toBe(true)
		expect(select(2, parse("/warzone"))).toBe("Usage: /warzone [slot] <on | off>")
	end)

	it("format: replies become one readable line", function()
		local function f(line: string, ok: boolean, code: string?, data: any): string
			return D.format(select(2, parse(line)), ok, code, data)
		end
		expect(f("/colonystage 2", true, "OK", nil)).toBe("Colony set to Village (stage 2) · population 51, held (/colonygrow releases)")
		expect(f("/colonystage 2", false, "NOT_AUTHORIZED", nil)).toBe("ERROR: NOT_AUTHORIZED — developer commands are not allowed for you here")
		expect(f("/warzone 1 on", true, "OK", { slot = 1, warZone = true })).toBe("War zone ON on slot 1")
		expect(f("/protection clear", true, "OK", { protected = false, newbie = false })).toBe("Protection cleared: your colony is vulnerable")
		expect(f("/protection 90", true, "OK", { protected = true, protectedLeft = 90 })).toBe("Protected for 90s")
		expect(f("/dna life 30", true, "OK", nil)).toBe("DNA Life set to 30")
		expect(f("/colonyadvance", true, "OK", { to = "Hamlet" })).toBe("Advanced to Hamlet (stage 1)")
		expect(f("/colonyadvance", false, "AUTOMATIC", { population = 40, nextAt = 51, capacity = 60 }):find("stages follow the population", 1, true) ~= nil).toBe(true)
		expect(f("/population 500", true, "OK", nil)).toBe("Population set to 500 (held — /colonygrow to release)")
		expect(f("/colonyadvance", false, "DNA_LOW", { unmet = { { id = "Water", have = 0, need = 5 } } }):find("Water 0/5", 1, true) ~= nil).toBe(true)
		local line = f("/colony", true, "OK", { stage = "Town", hp = 90, maxHp = 100, slot = 1, buildings = 16, warZone = false, protected = true, production = { Credits = 4 }, storedCredits = 2.25 })
		expect(line:find("Colony: Town (stage 3)", 1, true) ~= nil).toBe(true)
		expect(line:find("HP 90/100", 1, true) ~= nil).toBe(true)
		expect(line:find("war zone off", 1, true) ~= nil).toBe(true)
		local help = f("/help", true, "OK", { "colony", "dna" })
		expect(help:find("/colonystage <0-6 | name>", 1, true) ~= nil).toBe(true)
		expect(help:find("Server commands (Dev_Command): colony, dna", 1, true) ~= nil).toBe(true)
	end)

	it("wiring: every chat command exists on the server; client controller + Main init; Dev_Command unchanged", function()
		local dev = (SSS.PF_Server.Services.DevCommandService :: ModuleScript).Source
		for _, c in D.CHAT do
			expect(string.find(dev, "COMMANDS." .. c.name .. " = function", 1, true) ~= nil).toBe(true)
			expect(c.alias).toBe("/" .. c.name)
		end
		expect(string.find(dev, 'RemoteGuard.bind("Dev_Command"', 1, true) ~= nil).toBe(true)
		-- the TextChatCommands are created by the server (typed lines never reach the public chat), only when enabled
		expect(string.find(dev, '"PF_DevChatCommands"', 1, true) ~= nil).toBe(true)
		expect(string.find(dev, "task.spawn(createChatCommands)", 1, true) ~= nil).toBe(true)
		local client = StarterPlayer.StarterPlayerScripts:FindFirstChild("PF_Client") :: Instance
		local ctrl = (client:FindFirstChild("Controllers") :: Instance):FindFirstChild("DevChatController") :: ModuleScript
		expect(ctrl ~= nil).toBe(true)
		expect(loadstring(ctrl.Source) ~= nil).toBe(true)
		expect(string.find(ctrl.Source, "Dev_Command", 1, true) ~= nil).toBe(true)
		expect(string.find(ctrl.Source, 'Instance.new("TextChatCommand")', 1, true)).toBe(nil) -- never client-side commands
		local main = (client:FindFirstChild("Main") :: LocalScript).Source
		expect(string.find(main, '"DevChatController"', 1, true) ~= nil).toBe(true)
	end)
end
