--!strict
-- Space Rebuild 2.0 (2026-11-30): sky configuration, backdrop content and the distant-planet impostor geometry.
-- Pure + Edit-mode reads. One case temporarily sets Lighting.ClockTime to read the sun direction and restores it.
return function(ctx: any)
	local it, expect = ctx.it, ctx.expect
	local RS = game:GetService("ReplicatedStorage")
	local SP = game:GetService("StarterPlayer")
	local Lighting = game:GetService("Lighting")
	local Config = ctx.require(RS.PF_Shared.Config.SpaceSkyConfig)
	local WorldLayout = ctx.require(RS.PF_Shared.Config.WorldLayout)
	local Client = SP.StarterPlayerScripts.PF_Client

	local function near(a: any, b: any): boolean
		if typeof(a) == "Color3" then
			return math.abs(a.R - b.R) < 0.01 and math.abs(a.G - b.G) < 0.01 and math.abs(a.B - b.B) < 0.01
		elseif type(a) == "number" then
			return math.abs(a - b) < 1e-3
		end
		return a == b
	end

	it("CONFIG: both presets set the same explicit Lighting + Sky keys", function()
		for k in Config.PRIMARY.lighting do
			expect(Config.FALLBACK.lighting[k] ~= nil).toBe(true)
		end
		for k in Config.FALLBACK.lighting do
			expect(Config.PRIMARY.lighting[k] ~= nil).toBe(true)
		end
		for _, preset in { Config.PRIMARY, Config.FALLBACK } do
			expect(preset.sky.StarCount ~= nil and preset.sky.CelestialBodiesShown ~= nil).toBe(true)
		end
		expect(Config.PRIMARY.sky.StarCount).toBe(0) -- stars are painted in the faces
		expect(Config.PRIMARY.sky.CelestialBodiesShown).toBe(false) -- the sun disc never shows over the art
	end)

	it("CONFIG: the place file's Lighting IS the FALLBACK preset (what every client sees before/without the faces)", function()
		for k, v in Config.FALLBACK.lighting do
			if not near((Lighting :: any)[k], v) then
				error("Lighting." .. k .. " = " .. tostring((Lighting :: any)[k]) .. ", FALLBACK says " .. tostring(v))
			end
		end
		local sky = Lighting:FindFirstChild("PF_Sky") :: Sky
		expect(sky ~= nil).toBe(true)
		expect(sky.StarCount).toBe(Config.FALLBACK.sky.StarCount)
		for _, f in Config.FACE_KEYS do
			expect((sky :: any)["Skybox" .. f]).toBe("") -- faces are applied per client only after they load
		end
		expect(sky:GetAttribute("PFBakedBackdrop")).toBe(nil) -- the old ClockTime-coupled switch is gone
	end)

	it("CONFIG: FACES are all set or all empty, and only real asset ids", function()
		local set = 0
		for _, f in Config.FACE_KEYS do
			local v = Config.FACES[f]
			expect(type(v)).toBe("string")
			if v ~= "" then
				set += 1
				expect(string.match(v, "^rbxassetid://%d+$") ~= nil).toBe(true)
			end
		end
		expect(set == 0 or set == 6).toBe(true)
	end)

	it("CONFIG: resolveFaces - Studio preview pattern only in Studio; nothing -> fallback", function()
		local probe = Instance.new("Sky")
		local complete = Config.resolveFaces(probe, false) ~= nil
		local anyFace = Config.FACES.Ft ~= ""
		expect(complete).toBe(anyFace)
		probe:SetAttribute("PFPreviewFaces", "rbxasset://textures/pf_skytest/x_%s.png")
		local ids = Config.resolveFaces(probe, true)
		expect(ids ~= nil).toBe(true)
		if not anyFace then
			expect((ids :: any).Up).toBe("rbxasset://textures/pf_skytest/x_up.png")
			expect(Config.resolveFaces(probe, false)).toBe(nil) -- never in a live server
		end
		probe:SetAttribute("PFPreviewFaces", "not a pattern")
		expect(Config.resolveFaces(probe, true) ~= nil).toBe(anyFace)
		probe:Destroy()
	end)

	it("KEY LIGHT: the painted key-light star sits at the PRIMARY sun direction", function()
		local oldT, oldLat = Lighting.ClockTime, Lighting.GeographicLatitude
		local ok, dir = pcall(function()
			Lighting.ClockTime = Config.PRIMARY.lighting.ClockTime
			Lighting.GeographicLatitude = Config.PRIMARY.lighting.GeographicLatitude
			return Lighting:GetSunDirection()
		end)
		Lighting.ClockTime, Lighting.GeographicLatitude = oldT, oldLat
		expect(ok).toBe(true)
		expect((dir - Config.KEY_LIGHT_DIRECTION).Magnitude < 0.01).toBe(true)
		expect(dir.Y > 0.5).toBe(true) -- sun well above the horizon: the engine shows custom skyboxes as authored
	end)

	it("BACKDROP: no primitive Neon scenery, no gas-giant geometry, no ClockTime coupling", function()
		local function code(ms: Instance): string -- source without comments (comments may mention history)
			return (string.gsub((ms :: ModuleScript).Source, "%-%-[^\n]*", ""))
		end
		local src = code(Client.Environment.SpaceBackdrop)
		expect(string.find(src, "Material.Neon", 1, true)).toBe(nil)
		expect(string.find(src, "buildGasGiant", 1, true)).toBe(nil)
		expect(string.find(src, "buildNebulae", 1, true)).toBe(nil)
		expect(string.find(src, "ClockTime", 1, true)).toBe(nil)
		expect(string.find(src, "bakedUsable", 1, true)).toBe(nil)
		local sa = code(Client.Environment.SkyActivator)
		expect(string.find(sa, "Lighting.ClockTime", 1, true)).toBe(nil) -- mode is chosen by asset load, not time
	end)

	it("ASTEROIDS: 4 reusable rock meshes, decoration-only flags, provenance recorded", function()
		local folder = RS.PF_Assets.Meshes:FindFirstChild("Asteroids")
		expect(folder ~= nil).toBe(true)
		local n = 0
		for _, mp in (folder :: Folder):GetChildren() do
			expect(mp:IsA("MeshPart")).toBe(true)
			local p = mp :: MeshPart
			n += 1
			expect(p.CanCollide or p.CanQuery or p.CanTouch or p.CastShadow).toBe(false)
			expect(type(p:GetAttribute("PFSourceAsset"))).toBe("number")
			expect(#p:GetChildren()).toBe(0) -- no scripts or extras came with the store assets
		end
		expect(n).toBe(4)
	end)

	it("IMPOSTORS: every disc pixel stays behind the real sphere (no double planet) for all LOD distances", function()
		local src = (Client.Planet.PlanetImpostors :: ModuleScript).Source
		local BACK = tonumber(string.match(src, "local BACK = ([%d%.]+)"))
		local DISC = tonumber(string.match(src, "local DISC = ([%d%.]+)"))
		local NEAR = tonumber(string.match(src, "local NEAR_SURFACE = ([%d%.]+)"))
		expect(BACK ~= nil and DISC ~= nil and NEAR ~= nil).toBe(true)
		local R = WorldLayout.PLANET_RADIUS
		local worst = math.huge
		local d = R + (NEAR :: number)
		while d <= 4000 do
			for thDeg = 0, 60, 6 do
				local th = math.rad(thDeg)
				local C = Vector3.new(d * math.sin(th), 0, d * math.cos(th)) -- camera at origin looking +Z
				local back = (BACK :: number) * R
				local A = C + C.Unit * back
				local rd = (DISC :: number) * R * (d + back) / d
				for k = 0, 35 do
					local a = k / 36 * math.pi * 2
					local P = A + Vector3.new(rd * math.cos(a), rd * math.sin(a), 0) -- screen-aligned disc rim
					local L = P.Magnitude
					local dv = P / L
					local b = dv:Dot(C)
					local disc = b * b - (d * d - R * R)
					local margin = if disc < 0 then -math.huge else L - (b - math.sqrt(disc))
					worst = math.min(worst, margin)
				end
			end
			d += 40
		end
		if worst <= 1 then
			error("disc pokes out of the planet by " .. tostring(-worst) .. " studs")
		end
	end)
end
