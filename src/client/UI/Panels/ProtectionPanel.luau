--!strict
-- ProtectionPanel — owner: Live Gameplay (Base Protection System, 2026-12-07). HUD chip for base protection; it lives
-- in Panels (per the brief) but is NOT a registered modal panel: UIController calls init() like the other HUD widgets.
-- Presentation only — the server decides everything (ProtectionService); this reads the replicated player attributes
-- PF_ProtectedUntil / PF_NewbieUntil and counts down against Workspace:GetServerTimeNow():
--   * shield icon + title, green while protected, red while vulnerable:
--       NEWBIE SHIELD 9:41  "You can't attack or be attacked"
--       PROTECTED 0:58      "Raids on your base are blocked"
--       VULNERABLE          "Your base can be raided"
--   * "+90s" Robux button only when MonetizationConfig.PRODUCTS.Protection90s has a productId AND the server agrees
--     (Protection_Request getState -> robuxAvailable); never shown otherwise
--   * a toast when the newbie shield ends
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local UI = script.Parent.Parent
local UIRoot = require(UI.UIRoot)
local Theme = require(UI.Kit.Theme)
local C = require(UI.Kit.Components)
local Icons = require(UI.Kit.Icons)
local Shared = ReplicatedStorage:WaitForChild("PF_Shared")
local ProtectionConfig = require(Shared.Config.ProtectionConfig)
local ProtectionRules = require(Shared.Protection.ProtectionRules)
local MonetizationConfig = require(Shared.Config.MonetizationConfig)
local ProfileClient = require(Shared.Client.ProfileClient)

local Col, Sp, S, F = Theme.Color, Theme.Space, Theme.Size, Theme.Font
local ProtectionPanel = {}

local player = Players.LocalPlayer
local chip: Frame? = nil
local icon: Frame? = nil
local title: TextLabel? = nil
local sub: TextLabel? = nil
local buyBtn: GuiObject? = nil
local serverRobux = false
local lastColor: Color3? = nil
local wasNewbie = false
local buying = false

-- pure state for the chip (tests): { title, sub, protected, newbie, color }
function ProtectionPanel.describe(protectedUntil: number, newbieUntil: number, now: number): any
	local newbie = newbieUntil > now
	local protected = newbie or protectedUntil > now
	if newbie then
		return { title = "NEWBIE SHIELD " .. ProtectionRules.formatLeft(newbieUntil - now), sub = "You can't attack or be attacked", protected = true, newbie = true, color = Col.Success }
	elseif protected then
		return { title = "PROTECTED " .. ProtectionRules.formatLeft(protectedUntil - now), sub = "Raids on your base are blocked", protected = true, newbie = false, color = Col.Success }
	end
	return { title = "VULNERABLE", sub = "Your base can be raided", protected = false, newbie = false, color = Col.Danger }
end

local function robuxConfigured(): boolean
	local prod = MonetizationConfig.product(ProtectionConfig.ROBUX_PRODUCT_KEY)
	return prod ~= nil and type(prod.productId) == "number"
end

local function update()
	local c, t, s = chip, title, sub
	if not c or not t or not s then
		return
	end
	local pu = player:GetAttribute("PF_ProtectedUntil")
	local nu = player:GetAttribute("PF_NewbieUntil")
	if type(pu) ~= "number" then
		c.Visible = false -- not loaded yet
		return
	end
	c.Visible = UIRoot.hudVisible()
	local now = Workspace:GetServerTimeNow()
	local d = ProtectionPanel.describe(pu, if type(nu) == "number" then nu else 0, now)
	t.Text = d.title
	s.Text = d.sub
	if d.color ~= lastColor then
		lastColor = d.color
		t.TextColor3 = d.color
		if icon then
			Icons.recolor(icon, d.color)
		end
		local stroke = c:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke.Color = d.color
		end
	end
	if wasNewbie and not d.newbie then
		UIRoot.toast("Your newbie shield has ended: you can now raid, and be raided.", "info", "lock")
	end
	wasNewbie = d.newbie
	if buyBtn then
		buyBtn.Visible = serverRobux and robuxConfigured() and not d.newbie
	end
end

function ProtectionPanel.init(_deps: any?)
	if chip then
		return
	end
	local c = C.glass({ name = "ProtectionChip", variant = "panel", anchor = Vector2.new(0.5, 0), pos = UDim2.new(0.5, 0, 0, 14), dims = UDim2.fromOffset(270, 46), parent = UIRoot.layer("Hud") })
	c.Visible = false
	local row = C.make("Frame", { Name = "Row", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = c }, {
		C.pad(Sp.xs, Sp.s, Sp.xs, Sp.s),
		C.list(Enum.FillDirection.Horizontal, Sp.s, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center),
	})
	local ic = C.icon("shield", 24, Col.Success, row, 1)
	ic.Name = "Shield"
	local texts = C.make("Frame", { Name = "Texts", BackgroundTransparency = 1, Size = UDim2.new(1, -96, 1, 0), LayoutOrder = 2, Parent = row }, {
		C.list(Enum.FillDirection.Vertical, 0, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center),
	})
	local t = C.text({ name = "Title", text = "", size = S.Small, font = F.Display, color = Col.Success, parent = texts, order = 1, dims = UDim2.new(1, 0, 0, 17) })
	local s = C.text({ name = "Sub", text = "", size = S.Micro, font = F.Body, color = Col.TextDim, parent = texts, order = 2, dims = UDim2.new(1, 0, 0, 15) })
	local b = C.button({
		name = "BuyProtection",
		text = "+90s",
		icon = "lock",
		style = "primary",
		dims = UDim2.fromOffset(58, 30),
		parent = row,
		order = 3,
		tooltip = "Buy 90 seconds of base protection (Robux)",
		onClick = function()
			if buying then
				return
			end
			buying = true
			task.spawn(function()
				-- the server prompts the Roblox purchase; nothing is granted until the receipt is verified
				pcall(ProfileClient.request, ProtectionConfig.REMOTE_REQUEST, { action = "buyRobux" })
				buying = false
			end)
		end,
	})
	local bObj: GuiObject = b.Instance
	bObj.Visible = false
	chip, icon, title, sub, buyBtn = c, ic, t, s, bObj

	task.spawn(function()
		local ok, okR, _code, data = pcall(ProfileClient.request, ProtectionConfig.REMOTE_REQUEST, { action = "getState" })
		if ok and okR and type(data) == "table" then
			serverRobux = data.robuxAvailable == true
		end
		update()
	end)
	player:GetAttributeChangedSignal("PF_ProtectedUntil"):Connect(update)
	player:GetAttributeChangedSignal("PF_NewbieUntil"):Connect(update)
	UIRoot.HudVisibilityChanged:Connect(update)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 0.25 then
			acc = 0
			update()
		end
	end)
	update()
end

return ProtectionPanel
