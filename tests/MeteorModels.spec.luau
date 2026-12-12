--!strict
-- Meteor Models 3.0 (Project Ascension, 2026-12-01): authored meteor templates + smooth atmosphere shell.
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SP = game:GetService("StarterPlayer")
	local folder = RS.PF_Assets:FindFirstChild("Meteors")
	local Setup = ctx.require(game:GetService("ServerStorage").PF_DevTools.MeteorModelSetup)
	local MVsrc = (SP.StarterPlayerScripts.PF_Client.Harvest.MeteorVisuals :: ModuleScript).Source

	it("TEMPLATES: every look MeteorVisuals can build has a dress template", function()
		expect(folder ~= nil).toBe(true)
		local looks = string.match(MVsrc, "MeteorVisuals%.LOOKS = (%b{})")
		expect(looks ~= nil).toBe(true)
		local n = 0
		for name in string.gmatch(looks :: string, '"(%w+)"') do
			n += 1
			local tpl = (folder :: Folder):FindFirstChild(name)
			if not tpl then
				error("missing template " .. name)
			end
			expect(tpl:IsA("Model")).toBe(true)
			expect(tpl:GetAttribute("PFDress")).toBe(true)
			expect((tpl :: Model).PrimaryPart ~= nil).toBe(true)
		end
		expect(n).toBe(13)
	end)

	it("TEMPLATES: decoration only, no scripts, centred on the pivot, Split has 3 shards", function()
		for _, tpl in (folder :: Folder):GetChildren() do
			local model = tpl :: Model
			local parts = 0
			for _, d in model:GetDescendants() do
				expect(d:IsA("LuaSourceContainer")).toBe(false)
				if d:IsA("BasePart") then
					parts += 1
					expect(d.CanCollide or d.CanQuery or d.CanTouch or d.CastShadow).toBe(false)
				end
			end
			expect(parts >= 2 and parts <= 4).toBe(true)
			local cf, ext = model:GetBoundingBox()
			local off = (cf.Position - model:GetPivot().Position).Magnitude
			if off > 0.25 * math.max(ext.X, ext.Y, ext.Z) then
				error(model.Name .. " visual is off-centre by " .. off)
			end
		end
		for i = 0, 2 do
			expect((folder :: Folder).Split:FindFirstChild("Shard" .. i) ~= nil).toBe(true)
		end
	end)

	it("SETUP TABLE: material roles match the templates (one source of truth)", function()
		for look, roles in Setup.LOOKS do
			local tpl = (folder :: Folder):FindFirstChild(look)
			expect(tpl ~= nil).toBe(true)
			for role, spec in roles do
				local p = (tpl :: Model):FindFirstChild(role)
				if not p then
					error(look .. " missing role " .. role)
				end
				expect((p :: BasePart).Material).toBe(spec[1])
			end
		end
	end)

	it("DRESS MODE: keeps the procedural fallback and drops disc rings unless named in PFKeep", function()
		expect(string.find(MVsrc, 'template:GetAttribute("PFDress") == true', 1, true) ~= nil).toBe(true)
		expect(string.find(MVsrc, "(BUILDERS[lookKey] or buildIce)(model, s, rng, kit)", 1, true) ~= nil).toBe(true)
		expect((folder :: Folder).Stellar:GetAttribute("PFKeep")).toBe("Ray0,Ray1,Ray2")
	end)

	it("ATMOSPHERE: smooth shell template is the light 2.2k-triangle mesh at Precise fidelity", function()
		local a = RS.PF_Assets.Meshes:FindFirstChild("AtmosphereSphere") :: MeshPart
		expect(a ~= nil).toBe(true)
		expect(a.RenderFidelity).toBe(Enum.RenderFidelity.Precise)
		expect(a.MeshId ~= RS.PF_Assets.Meshes.PlanetSkinSphere.MeshId).toBe(true)
		expect(a.CanCollide or a.CanQuery or a.CanTouch).toBe(false)
	end)
end
