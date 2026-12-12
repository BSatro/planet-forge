--!strict
-- SpaceSkyConfig — Space Rebuild 2.0 (2026-11-30). THE one explicit sky + lighting configuration.
-- Read by PF_Client.Environment.SkyActivator (applies it) and ServerStorage.PF_Tests.SpaceSky.spec (checks it).
--
-- Two presets, chosen per client by asset availability (never by ClockTime):
--   PRIMARY  - the PLANET FORGE skybox: six seamless cube faces (nebulae, galactic band, star field, the ringed
--              gas giant and the key-light star are painted in) + day-calibrated lighting that reads as night.
--              Roblox darkens custom skyboxes with the time of day (verified 2026-11-30 in Play: black at
--              ClockTime 20.5, dark/orange at 17.9, as authored at 14), so the sky needs the sun up. The sun disc
--              is hidden (CelestialBodiesShown false); the painted key-light star sits exactly at
--              Lighting:GetSunDirection() for ClockTime 14 / GeographicLatitude 35, so the light is motivated.
--   FALLBACK - what the place file stores in Lighting (the pre-2.0 look): native night sky, StarCount 5000.
--              Used while the faces load, and permanently if any face fails (moderation, missing upload):
--              a broken custom sky never shows black or the default blue day sky.
-- Changing ClockTime does NOT add/remove any geometry (the old SpaceBackdrop/SkyActivator coupling is gone).
--
-- FACES: rbxassetid:// ids of the six uploaded images, art: pf_space_{ft,bk,lf,rt,up,dn}.png (1024 x 1024, made
-- procedurally from 3D view directions, see SPACE_REBUILD_2_REPORT.md). Empty = not uploaded -> FALLBACK.
-- Studio-only preview: Lighting.PF_Sky attribute PFPreviewFaces = "rbxasset://textures/pf_skytest/pf_v4_%s.png"
-- (%s = ft/bk/lf/rt/up/dn) lets a developer view local files; it is ignored outside Studio.

local SpaceSkyConfig = {}

SpaceSkyConfig.FACE_KEYS = { "Ft", "Bk", "Lf", "Rt", "Up", "Dn" }

SpaceSkyConfig.FACES = { -- uploaded 2026-11-30 (pf_space_<face>.png, v4)
	Ft = "rbxassetid://83975404518951",
	Bk = "rbxassetid://124909856733068",
	Lf = "rbxassetid://81463250953237",
	Rt = "rbxassetid://112751825852587",
	Up = "rbxassetid://97522881540014",
	Dn = "rbxassetid://83971835380353",
}

-- direction of the key-light star painted into the faces (must equal Lighting:GetSunDirection() under PRIMARY)
SpaceSkyConfig.KEY_LIGHT_DIRECTION = Vector3.new(-0.4899605, 0.8486360, 0.1993882)

SpaceSkyConfig.PRIMARY = {
	lighting = {
		ClockTime = 14,
		GeographicLatitude = 35,
		Brightness = 1.6,
		Ambient = Color3.fromRGB(40, 40, 64),
		OutdoorAmbient = Color3.fromRGB(70, 66, 100),
		ColorShift_Top = Color3.fromRGB(235, 228, 255),
		ColorShift_Bottom = Color3.fromRGB(90, 70, 160),
		EnvironmentDiffuseScale = 0.3,
		EnvironmentSpecularScale = 0.4,
		ExposureCompensation = 0,
	},
	sky = {
		StarCount = 0, -- stars are painted into the faces
		CelestialBodiesShown = false,
	},
}

-- Must match the values saved in the place's Lighting (checked by SpaceSky.spec).
SpaceSkyConfig.FALLBACK = {
	lighting = {
		ClockTime = 20.5,
		GeographicLatitude = 35,
		Brightness = 10,
		Ambient = Color3.fromRGB(78, 76, 108),
		OutdoorAmbient = Color3.fromRGB(118, 114, 152),
		ColorShift_Top = Color3.fromRGB(235, 225, 255),
		ColorShift_Bottom = Color3.fromRGB(90, 70, 160),
		EnvironmentDiffuseScale = 0.45,
		EnvironmentSpecularScale = 0.55,
		ExposureCompensation = 0.15,
	},
	sky = {
		StarCount = 5000,
		CelestialBodiesShown = true,
	},
}

local function validId(v: any): boolean
	return type(v) == "string" and (string.match(v, "^rbxassetid://%d+$") ~= nil or string.match(v, "^rbxasset://") ~= nil)
end
SpaceSkyConfig.validId = validId

-- The six face ids to use on this client, or nil (-> FALLBACK). `sky` = Lighting.PF_Sky, `isStudio` = RunService:IsStudio().
function SpaceSkyConfig.resolveFaces(sky: Instance?, isStudio: boolean): { [string]: string }?
	local ids: { [string]: string } = {}
	local complete = true
	for _, k in SpaceSkyConfig.FACE_KEYS do
		local v = (SpaceSkyConfig.FACES :: any)[k]
		if not validId(v) then
			complete = false
			break
		end
		ids[k] = v
	end
	if complete then
		return ids
	end
	if isStudio and sky then
		local pattern = sky:GetAttribute("PFPreviewFaces")
		if type(pattern) == "string" and string.find(pattern, "%%s") then
			for _, k in SpaceSkyConfig.FACE_KEYS do
				ids[k] = string.format(pattern, string.lower(k))
				if not validId(ids[k]) then
					return nil
				end
			end
			return ids
		end
	end
	return nil
end

return table.freeze(SpaceSkyConfig)
