--!strict
-- TravelButtonsPanel — owner: Live Gameplay (Travel Home & Hub buttons, 2026-12-08). Two HUD buttons that warp the
-- player back to their own planet or to THE FORGE station. Lives in Panels (per the brief) but is NOT a registered
-- modal panel: UIController calls init() like the other HUD widgets (same as ProtectionPanel).
--   MY PLANET  (sub-label "Planet Slot N")  -> Travel_HomeHub { action = "home" }
--   THE FORGE                               -> Travel_HomeHub { action = "hub" }
-- The server decides everything (TravelService): it resolves the destination itself, warps through CharacterService
-- (the usual fade + Whoosh from TravelFX) and refuses DEAD / IN_RIFT / HARVESTING / BUSY / COOLDOWN / NO_PLANET.
-- Here: both buttons are disabled for TravelConfig.COOLDOWN seconds after a warp (labels show the seconds left), a
-- short Power_Up confirms a successful warp, and a refusal shows a toast.
-- Placement: bottom-right, left of the hex dock and its Systems fan (never near the top-centre ProtectionChip);
-- on touch screens it sits above the jump / sprint buttons. On phones ("short" canvas) it becomes one compact row
-- above the jump / sprint buttons, clear of ForgeBot's top-right corner. Hidden with the HUD and while a modal panel
-- is open.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local UI = script.Parent.Parent
local UIRoot = require(UI.UIRoot)
local UIData = require(UI.UIData)
local Theme = require(UI.Kit.Theme)
local C = require(UI.Kit.Components)
local Shared = ReplicatedStorage:WaitForChild("PF_Shared")
local TravelConfig = require(Shared.Config.TravelConfig)
local ProfileClient = require(Shared.Client.ProfileClient)

local Col, Sp, S, F = Theme.Color, Theme.Space, Theme.Size, Theme.Font
local TravelButtonsPanel = {}

local PANEL_W = 196
local BUTTON_W = PANEL_W - 2 * Sp.s
local COMPACT_BUTTON_W = 144
local COMPACT_W = 2 * COMPACT_BUTTON_W + Sp.xs + 2 * Sp.s
local DOCK_COLUMN = Sp.m + 64 + Sp.s -- the vertical hex dock (Hud.layout)
local FAN_COLUMN = 88 + Sp.s -- the Systems fan opens left of the dock

TravelButtonsPanel.TOOLTIP_HOME = "Return to your Creator Station above your planet"
TravelButtonsPanel.TOOLTIP_HUB = "Return to THE FORGE station"

local MESSAGES: { [string]: string } = {
	DEAD = "You can't travel right now: wait until you respawn.",
	IN_RIFT = "Finish or leave the rift before travelling.",
	HARVESTING = "Leave the harvester before travelling.",
	BUSY = "Already warping...",
	NO_PLANET = "You don't have a planet yet.",
	NOT_READY = "Your character isn't ready yet.",
	NOT_FOUND = "That destination isn't available right now.",
	ALREADY_ACTIVE = "Already warping...",
	RATE_LIMITED = "Slow down a little.",
}

local player = Players.LocalPlayer
local panel: Frame? = nil
local homeBtn: any = nil
local hubBtn: any = nil
local slotLabel: TextLabel? = nil
local caption: TextLabel? = nil
local list: UIListLayout? = nil
local cooldownUntil = 0
local pending = false
local lastShown = ""

-- pure: the text shown for a refusal code (tests)
function TravelButtonsPanel.message(code: string, data: any?): string
	if code == "COOLDOWN" then
		local s = if type(data) == "table" and type(data.retryIn) == "number" then data.retryIn else TravelConfig.COOLDOWN
		return string.format("Travel is ready again in %ds.", math.max(1, math.ceil(s)))
	end
	return MESSAGES[code] or "Can't travel right now."
end

-- pure: { home, hub, enabled, slot } labels for a remaining cooldown and a slot (tests)
function TravelButtonsPanel.describe(remaining: number, slot: number?): any
	local secs = math.ceil(math.max(0, remaining) - 1e-6)
	local suffix = if secs > 0 then string.format("  %ds", secs) else ""
	return {
		home = "My Planet" .. suffix,
		hub = "THE FORGE" .. suffix,
		enabled = secs <= 0,
		slot = if slot then string.format("Planet Slot %d", slot) else "No planet yet",
	}
end

local function remaining(): number
	return cooldownUntil - os.clock()
end

local function refresh()
	local p = panel
	if not p or not homeBtn or not hubBtn then
		return
	end
	p.Visible = UIRoot.hudVisible() and UIRoot.current() == nil and player:GetAttribute("PF_ProfileReady") ~= false
	local slot = UIData.slot()
	local d = TravelButtonsPanel.describe(remaining(), slot)
	local key = d.home .. "|" .. d.slot .. "|" .. tostring(pending)
	if key == lastShown then
		return
	end
	lastShown = key
	homeBtn:setText(d.home)
	hubBtn:setText(d.hub)
	homeBtn:setEnabled(d.enabled and not pending and slot ~= nil)
	hubBtn:setEnabled(d.enabled and not pending)
	if slotLabel then
		slotLabel.Text = d.slot
	end
end

local function layout()
	local p = panel
	if not p then
		return
	end
	local size = UIRoot.size()
	local right = size.X - DOCK_COLUMN - FAN_COLUMN
	local bottom = size.Y - Sp.m
	local tc = UIRoot.touchCluster()
	local compact = UIRoot.mode() == "short"
	if compact then
		-- phones: the dock runs along the bottom and ForgeBot owns the top-right corner; one compact row at the
		-- right edge, above the jump / sprint buttons
		right = size.X - Sp.m
		bottom = if tc then tc.y - Sp.s else size.Y - Sp.m - 140
	elseif tc and right > tc.x then
		bottom = math.min(bottom, tc.y - Sp.s)
	end
	local l, cap, sl = list, caption, slotLabel
	if l and cap and sl and homeBtn and hubBtn then
		l.FillDirection = if compact then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical
		pcall(function()
			(l :: any).Wraps = compact
		end)
		cap.Visible = not compact
		sl.LayoutOrder = if compact then 5 else 3
		sl.Size = UDim2.new(1, 0, 0, if compact then 12 else 14)
		local bw = if compact then COMPACT_BUTTON_W else BUTTON_W
		homeBtn.Instance.Size = UDim2.fromOffset(bw, 34)
		hubBtn.Instance.Size = UDim2.fromOffset(bw, 34)
		p.Size = UDim2.fromOffset(if compact then COMPACT_W else PANEL_W, 0)
	end
	p.AnchorPoint = Vector2.new(1, 1)
	p.Position = UDim2.fromOffset(math.floor(right), math.floor(bottom))
end

local function travel(action: string)
	if pending or remaining() > 0 then
		return
	end
	pending = true
	refresh()
	task.spawn(function()
		local okCall, ok, code, data = pcall(ProfileClient.request, TravelConfig.REMOTE_NAME, { action = action })
		pending = false
		if okCall and ok then
			local cd = if type(data) == "table" and type(data.cooldown) == "number" then data.cooldown else TravelConfig.COOLDOWN
			cooldownUntil = os.clock() + cd
			UIRoot.sfx("Power_Up", 0.25, 1.35) -- confirmation; TravelFX plays the warp Whoosh
		else
			local c = if okCall then tostring(code) else "ERROR"
			if c == "COOLDOWN" and type(data) == "table" and type(data.retryIn) == "number" then
				cooldownUntil = os.clock() + data.retryIn
			end
			UIRoot.toast(TravelButtonsPanel.message(c, data), "warn", "travel")
		end
		lastShown = ""
		refresh()
	end)
end

local function tip(base: string): () -> string
	return function()
		local r = remaining()
		if r > 0 then
			return string.format("%s (ready in %ds)", base, math.max(1, math.ceil(r)))
		end
		return base
	end
end

function TravelButtonsPanel.init(_deps: any?)
	if panel then
		return
	end
	local p = C.glass({ name = "TravelButtons", variant = "panel", anchor = Vector2.new(1, 1), pos = UDim2.new(1, -(DOCK_COLUMN + FAN_COLUMN), 1, -Sp.m), dims = UDim2.fromOffset(PANEL_W, 0), parent = UIRoot.layer("Hud") })
	p.AutomaticSize = Enum.AutomaticSize.Y
	p.Visible = false
	local inner = C.make("Frame", { Name = "Inner", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Parent = p }, {
		C.pad(Sp.s, Sp.s, Sp.s, Sp.s),
		C.list(Enum.FillDirection.Vertical, Sp.xs, Enum.HorizontalAlignment.Center),
	})
	list = inner:FindFirstChildOfClass("UIListLayout")
	local cap = C.caption("Travel", inner, 1, Col.TextMute)
	cap.Name = "Caption"
	caption = cap
	homeBtn = C.button({
		name = "MyPlanet",
		text = "My Planet",
		icon = "planet",
		style = "primary",
		dims = UDim2.fromOffset(BUTTON_W, 34),
		parent = inner,
		order = 2,
		tooltip = tip(TravelButtonsPanel.TOOLTIP_HOME),
		onClick = function()
			travel("home")
		end,
	})
	slotLabel = C.text({ name = "Slot", text = "", size = S.Micro, font = F.Body, color = Col.TextDim, align = Enum.TextXAlignment.Center, parent = inner, order = 3, dims = UDim2.new(1, 0, 0, 14) })
	hubBtn = C.button({
		name = "TheForge",
		text = "THE FORGE",
		icon = "travel",
		style = "primary",
		dims = UDim2.fromOffset(BUTTON_W, 34),
		parent = inner,
		order = 4,
		tooltip = tip(TravelButtonsPanel.TOOLTIP_HUB),
		onClick = function()
			travel("hub")
		end,
	})
	panel = p

	layout()
	UIRoot.Resized:Connect(layout)
	UIRoot.HudVisibilityChanged:Connect(refresh)
	UIRoot.PanelChanged:Connect(refresh)
	player:GetAttributeChangedSignal("PF_Slot"):Connect(refresh)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 0.2 then
			acc = 0
			refresh()
		end
	end)
	-- the touch controls appear a moment after spawn; re-place once they exist
	task.delay(2, layout)
	refresh()
end

return TravelButtonsPanel
