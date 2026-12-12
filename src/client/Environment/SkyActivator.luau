--!strict
-- SkyActivator — owner: Developer A. Applies the sky preset from ReplicatedStorage.PF_Shared.Config.SpaceSkyConfig.
-- Space Rebuild 2.0 (2026-11-30): one explicit configuration, chosen by ASSET AVAILABILITY, never by ClockTime.
--   * The place file stores the FALLBACK preset (native night sky, StarCount 5000) - that is what every client sees
--     while it loads, and keeps if the custom faces are not configured or any face fails to load.
--   * When all six faces load, this client switches to PRIMARY (custom skybox + day-calibrated lighting that reads as
--     night; the engine darkens custom skyboxes at night, so the sun must be up - see SpaceSkyConfig header).
--   * Nothing else depends on the mode: SpaceBackdrop builds the same geometry in both (the gas giant is painted in the
--     skybox; there is no ClockTime-gated geometry any more).
--   * World-event effects record "original" Lighting values to restore later; after switching, their records are
--     rebased to the PRIMARY values so an event that was already running restores the right look.
-- Bounded retries: if a face fails (e.g. a brand-new upload not yet served - seen 2026-11-30 as HttpError NetFail for a few
-- minutes after uploading), it tries again after RETRY_DELAYS seconds, then stops for good. No open-ended loop
-- (2026-11-22 QA: the old 40 x 90 s loop kept retrying for days). The FALLBACK look stays until a retry succeeds.

local ContentProvider = game:GetService("ContentProvider")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SpaceSkyConfig = require(ReplicatedStorage.PF_Shared.Config.SpaceSkyConfig)

local SkyActivator = {}

local mode = "loading" -- "loading" | "primary" | "fallback"
local RETRY_DELAYS = { 30, 120 }
local reason = ""

-- Preload through a probe Sky INSTANCE (2026-11-22 QA: PreloadAsync on bare id strings reported Failure for every
-- asset; a Sky instance tells the engine the ids are sky textures and returns one status per face).
local function allLoad(ids: { [string]: string }): (boolean, string)
	local probe = Instance.new("Sky")
	for _, f in SpaceSkyConfig.FACE_KEYS do
		(probe :: any)["Skybox" .. f] = ids[f]
	end
	local good, seen = 0, 0
	local failed: { string } = {}
	local ok, err = pcall(function()
		ContentProvider:PreloadAsync({ probe }, function(id, s)
			seen += 1
			if s == Enum.AssetFetchStatus.Success then
				good += 1
			else
				table.insert(failed, tostring(id) .. "=" .. tostring(s))
			end
		end)
	end)
	probe:Destroy()
	if not ok then
		return false, "preload error " .. tostring(err)
	end
	if seen < #SpaceSkyConfig.FACE_KEYS or good ~= seen then
		return false, string.format("%d/%d faces loaded %s", good, #SpaceSkyConfig.FACE_KEYS, table.concat(failed, " "))
	end
	return true, ""
end

local function rebaseEvents(lighting: { [string]: any })
	local ok, EventFx = pcall(function()
		return require(script.Parent.Parent:WaitForChild("Events", 5):WaitForChild("EventFx", 5))
	end)
	if ok and EventFx and type(EventFx.rebaseLighting) == "function" then
		pcall(EventFx.rebaseLighting, lighting)
	end
end

local function applyPreset(sky: Sky, preset: any, ids: { [string]: string }?)
	if ids then
		for _, f in SpaceSkyConfig.FACE_KEYS do
			(sky :: any)["Skybox" .. f] = ids[f]
		end
	end
	for k, v in preset.sky do
		(sky :: any)[k] = v
	end
	for k, v in preset.lighting do
		(Lighting :: any)[k] = v
	end
end

function SkyActivator.mode(): string
	return mode
end

function SkyActivator.reason(): string
	return reason
end

-- kept for callers written against the old API: true only while the custom skybox is shown
function SkyActivator.isActive(): boolean
	return mode == "primary"
end

function SkyActivator.init()
	task.spawn(function()
		local sky = Lighting:WaitForChild("PF_Sky", 20) :: Sky?
		if not sky then
			mode, reason = "fallback", "Lighting.PF_Sky missing"
			return
		end
		local ids = SpaceSkyConfig.resolveFaces(sky, RunService:IsStudio())
		if not ids then
			mode, reason = "fallback", "no skybox faces configured (SpaceSkyConfig.FACES empty)"
			Lighting:SetAttribute("PFSkyMode", mode)
			print("[PF] sky: native night sky (" .. reason .. ")")
			return
		end
		local ok, why = allLoad(ids)
		local attempt = 0
		while not ok and attempt < #RETRY_DELAYS do
			attempt += 1
			mode, reason = "fallback", why
			Lighting:SetAttribute("PFSkyMode", mode)
			task.wait(RETRY_DELAYS[attempt])
			if not sky.Parent then
				return
			end
			ok, why = allLoad(ids)
		end
		if not ok or not sky.Parent then
			mode, reason = "fallback", why
			Lighting:SetAttribute("PFSkyMode", mode)
			warn("[PF] sky: custom skybox unavailable after " .. (attempt + 1) .. " attempts, keeping the native night sky: " .. why)
			return
		end
		applyPreset(sky, SpaceSkyConfig.PRIMARY, ids)
		rebaseEvents(SpaceSkyConfig.PRIMARY.lighting)
		mode, reason = "primary", ""
		Lighting:SetAttribute("PFSkyMode", mode) -- local (client) attribute, for tests/debug
		print("[PF] sky: PLANET FORGE skybox active")
	end)
end

return SkyActivator
