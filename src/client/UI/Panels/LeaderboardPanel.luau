--!strict
-- LeaderboardPanel — owner: Live Gameplay (on Developer A's UI kit). Global leaderboards (INTERFACES §13):
--   * tabs Planet Stage | Reactions | Credits; the top 10 with rank, name and value (1st / 2nd / 3rd in gold,
--     silver and bronze); the local player's row highlighted (YOU) and their own rank in a card below the list
--   * data only from the server: LB_Request {key} -> LB_Response. Requested when the panel opens and when a tab is
--     picked (a board fetched in the last CLIENT_CACHE_SECONDS is reused); never polled, so the store's limits hold
--   * init (at UI start, not on first open) adds the "View leaderboards" prompt at THE FORGE's Planet Registry
-- Dock button "Ranks", hotkey G.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local Kit = script.Parent.Parent.Kit
local Theme = require(Kit.Theme)
local C = require(Kit.Components)
local UIRoot = require(script.Parent.Parent.UIRoot)
local UIData = require(script.Parent.Parent.UIData)
local L = require(ReplicatedStorage.PF_Shared.Config.LeaderboardConfig)

local Col, Sp, S, F = Theme.Color, Theme.Space, Theme.Size, Theme.Font
local Leaderboard = {}
local player = Players.LocalPlayer
local MEDAL = { Color3.fromRGB(255, 205, 90), Color3.fromRGB(205, 216, 232), Color3.fromRGB(222, 146, 92) }
local ROW_H = 36

function Leaderboard.available(): boolean
	local r = ReplicatedStorage:FindFirstChild("PF_Remotes")
	return r ~= nil and r:FindFirstChild("LB_Request") ~= nil
end

local function ago(unix: number?): string
	if not unix or unix <= 0 then
		return ""
	end
	local s = math.max(0, os.time() - unix)
	if s < 60 then
		return "updated just now"
	elseif s < 3600 then
		return string.format("updated %d min ago", s // 60)
	end
	return string.format("updated %d h ago", s // 3600)
end

-- "View leaderboards" at the Planet Registry board in THE FORGE (client-only prompt, like the store's).
-- Called by UIController at registration: panels are built lazily, the prompt has to exist before that.
function Leaderboard.init()
	local world = Workspace:WaitForChild("PF_World", 60)
	local station = world and world:WaitForChild("Station", 60)
	local districts = station and station:WaitForChild("Districts", 30)
	local holo = districts and districts:WaitForChild("PlanetHologram", 30)
	if not holo then
		return
	end
	local anchor = holo:FindFirstChild("RegistryBoard", true) or holo:FindFirstChild("Projector", true) or holo:FindFirstChildWhichIsA("BasePart", true)
	if not (anchor and anchor:IsA("BasePart")) or anchor:FindFirstChild("PF_LeaderboardPromptAtt") then
		return
	end
	local att = Instance.new("Attachment")
	att.Name = "PF_LeaderboardPromptAtt"
	att.Position = Vector3.new(0, -2, -1.5) -- in front of the board's lower edge
	att.Parent = anchor
	local pp = Instance.new("ProximityPrompt")
	pp.Name = "PF_LeaderboardPrompt"
	pp.ActionText = "View leaderboards"
	pp.ObjectText = "Planet Registry"
	pp.KeyboardKeyCode = Enum.KeyCode.E
	pp.GamepadKeyCode = Enum.KeyCode.ButtonX
	pp.HoldDuration = 0
	pp.MaxActivationDistance = 14
	pp.RequiresLineOfSight = false
	pp.Parent = att
	pp.Triggered:Connect(function()
		UIRoot.open("leaderboard")
	end)
end

function Leaderboard.build(shell: any)
	local body: Frame = shell.Body
	local state = {
		key = L.BOARDS[1].key,
		data = {} :: { [string]: any }, -- last LB_Response per board
		fetchedAt = {} :: { [string]: number },
		loading = {} :: { [string]: boolean },
		failed = {} :: { [string]: string? },
		lastId = {} :: { [string]: number },
	}
	local ui: any = { rows = {} }
	local render: () -> ()

	local items = {}
	for _, b in L.BOARDS do
		table.insert(items, { id = b.key, label = b.title, icon = b.icon })
	end
	local request: (force: boolean) -> ()
	ui.tabs = C.tabs({ items = items, parent = body, onSelect = function(id)
		state.key = id
		render()
		request(false)
	end })
	ui.desc = C.text({ text = "", size = S.Small, font = F.Semi, color = Col.TextDim, parent = body, dims = UDim2.new(1, -220, 0, 20) })
	ui.desc.Position = UDim2.fromOffset(0, 46)
	ui.status = C.text({ text = "", size = S.Micro, font = F.Display, color = Col.TextMute, align = Enum.TextXAlignment.Right, parent = body, dims = UDim2.new(0, 220, 0, 20) })
	ui.status.AnchorPoint = Vector2.new(1, 0)
	ui.status.Position = UDim2.new(1, 0, 0, 46)

	local area = C.make("Frame", { Name = "Area", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 74), Size = UDim2.new(1, 0, 1, -74 - 76), Parent = body })
	local list = C.scroll({ parent = area, gap = 4 })
	for i = 1, L.TOP_N do
		local row = C.glass({ name = "Row_" .. i, variant = "card", dims = UDim2.new(1, -6, 0, ROW_H), parent = list, order = i })
		local stroke = C.stroke(Col.Cyan, 1, 1)
		stroke.Parent = row
		local rank = C.text({ text = "", size = S.Body, font = F.Display, align = Enum.TextXAlignment.Center, parent = row, dims = UDim2.new(0, 48, 1, 0) })
		local name = C.text({ text = "", size = S.Body, font = F.Bold, parent = row, dims = UDim2.new(1, -330, 1, 0) })
		name.Position = UDim2.fromOffset(56, 0)
		local you = C.chip("You", Col.Cyan, row)
		you.AnchorPoint = Vector2.new(1, 0.5)
		you.Position = UDim2.new(1, -214, 0.5, 0)
		local value = C.text({ text = "", size = S.Body, font = F.Semi, color = Col.Gold, align = Enum.TextXAlignment.Right, parent = row, dims = UDim2.new(0, 200, 1, 0) })
		value.AnchorPoint = Vector2.new(1, 0)
		value.Position = UDim2.new(1, -12, 0, 0)
		ui.rows[i] = { row = row, stroke = stroke, rank = rank, name = name, you = you, value = value }
	end
	-- Galactic UI 3.1: a clear empty / loading / offline state instead of one small line over a blank list
	ui.empty = C.emptyState({ parent = list, order = L.TOP_N + 1, icon = "podium", title = "No rankings yet", body = "" })

	local me = C.glass({ name = "MeCard", variant = "card", dims = UDim2.new(1, 0, 0, 64), parent = body })
	me.AnchorPoint = Vector2.new(0, 1)
	me.Position = UDim2.fromScale(0, 1)
	local meStroke = C.stroke(Col.Cyan, 0.4, 1)
	meStroke.Parent = me
	local meCap = C.caption("Your rank", me, 0, Col.Cyan)
	meCap.Position = UDim2.fromOffset(16, 8)
	meCap.Size = UDim2.new(1, -32, 0, 14)
	ui.meRank = C.text({ text = "", size = S.Body, font = F.Display, parent = me, dims = UDim2.new(0, 160, 0, 26) })
	ui.meRank.Position = UDim2.fromOffset(16, 28)
	ui.meText = C.text({ text = "", size = S.Small, font = F.Semi, color = Col.TextDim, parent = me, dims = UDim2.new(1, -200, 0, 26) })
	ui.meText.Position = UDim2.fromOffset(180, 28)
	ui.meText.TextWrapped = true

	function render()
		local key = state.key
		local board = L.BY_KEY[key]
		local d = state.data[key]
		ui.desc.Text = board.description .. " · top " .. L.TOP_N .. " across all servers"
		local status: string
		if state.loading[key] and not d then
			status = "LOADING…"
		elseif d and d.source == "mock" then
			status = "STUDIO TEST DATA · NOT SAVED"
		elseif d and (d.source == "stale" or d.source == "unavailable") then
			status = "OFFLINE · LAST KNOWN"
		else
			status = string.upper(d and ago(d.updatedAt) or "")
		end
		ui.status.Text = status
		local entries = d and d.entries or {}
		for i, r in ui.rows do
			local e = entries[i]
			r.row.Visible = e ~= nil
			if e then
				local isMe = e.userId == player.UserId
				local medal = MEDAL[e.rank or 0]
				r.rank.Text = "#" .. tostring(e.rank or i)
				r.rank.TextColor3 = medal or Col.TextDim
				r.name.Text = tostring(e.name or ("Player " .. e.userId))
				r.name.TextColor3 = if isMe then Col.Cyan else Col.Text
				r.value.Text = L.formatValue(key, e.value)
				r.you.Visible = isMe
				r.stroke.Transparency = if isMe then 0.1 elseif medal then 0.55 else 1
				r.stroke.Color = if isMe then Col.Cyan else (medal or Col.Cyan)
			end
		end
		ui.empty.Instance.Visible = #entries == 0
		if #entries == 0 then
			ui.empty.setAction(nil, nil)
			if state.failed[key] then
				ui.empty.setText("Leaderboard unavailable", "It could not be loaded right now (" .. tostring(state.failed[key]) .. "). Try again in a minute.")
			elseif state.loading[key] or not d then
				ui.empty.setText("Loading", "Fetching the top " .. L.TOP_N .. " across all servers…")
			elseif d.source == "unavailable" then
				ui.empty.setText("Leaderboard unavailable", "Leaderboards are offline right now. Try again in a minute.")
			else
				ui.empty.setText("No rankings yet", "Nobody is on this board yet. It ranks: " .. string.lower(board.description) .. ". Be the first to claim the top spot.")
				local k = string.lower(key)
				if k:find("stage") or k:find("reaction") then
					ui.empty.setAction("Open DNA Lab", function()
						UIRoot.open("dna")
					end)
				end
			end
		end
		local m = d and d.me
		if not m then
			ui.meRank.Text = "—"
			ui.meText.Text = if state.loading[key] then "Loading…" else ""
		elseif (m.value or 0) <= 0 then
			ui.meRank.Text = "Unranked"
			ui.meText.Text = "Not ranked yet. This board ranks: " .. string.lower(board.description) .. "."
		elseif m.rank then
			ui.meRank.Text = "#" .. tostring(m.rank)
			ui.meText.Text = L.formatValue(key, m.value) .. (if m.rank <= L.TOP_N then " · in the top " .. L.TOP_N else "")
		else
			ui.meRank.Text = "100+"
			ui.meText.Text = L.formatValue(key, m.value) .. " · outside the top " .. L.FETCH_N .. " for now"
		end
		ui.meRank.TextColor3 = if m and m.rank and MEDAL[m.rank] then MEDAL[m.rank] else Col.Text
	end

	-- one request per board at a time; a recent answer is reused unless forced (panel opened)
	function request(force: boolean)
		local key = state.key
		if state.loading[key] then
			return
		end
		local at = state.fetchedAt[key]
		if not force and at and os.clock() - at < L.CLIENT_CACHE_SECONDS then
			return
		end
		state.loading[key] = true
		state.failed[key] = nil
		render()
		local payload: { [string]: any } = { key = key }
		task.spawn(function()
			local ok, code = UIData.Profile.request("LB_Request", payload)
			state.loading[key] = false
			if not ok then
				state.failed[key] = if code == "RATE_LIMITED" then "too many requests" else tostring(code)
				if code == "RATE_LIMITED" and state.data[key] then
					state.failed[key] = nil -- keep showing the last answer
				end
			end
			if state.key == key then
				render()
			end
		end)
		state.lastId[key] = payload.requestId -- set synchronously by the request helper before it yields
	end

	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("PF_Remotes", 30)
		local resp = remotes and remotes:WaitForChild("LB_Response", 30) :: RemoteEvent?
		if not resp then
			return
		end
		resp.OnClientEvent:Connect(function(msg: any)
			if type(msg) ~= "table" or not L.isBoard(msg.key) then
				return
			end
			if msg.requestId ~= nil and state.lastId[msg.key] ~= nil and msg.requestId ~= state.lastId[msg.key] then
				return -- an older answer for this board
			end
			state.data[msg.key] = msg
			state.fetchedAt[msg.key] = os.clock()
			state.loading[msg.key] = false
			state.failed[msg.key] = nil
			if msg.key == state.key then
				render()
			end
		end)
	end)
	ui.tabs:select(state.key)
	render()

	local impl: any = {}
	impl.refresh = render -- snapshot changes: re-render only, never a network request
	function impl.onOpen()
		request(true)
	end
	function impl.firstSelection(): GuiObject?
		local b = ui.tabs.buttons[state.key]
		return b and b.Instance
	end
	return impl
end

return Leaderboard
