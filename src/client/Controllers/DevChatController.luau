--!strict
-- DevChatController — owner: Gameplay (Dev Command Chat Integration, 2026-12-12). Chat developer commands for
-- testing in Play: "/colonystage 2", "/colony", "/warzone 1 on", "/protection clear", "/dna Life 30", "/help"
-- (list in PF_Shared.Dev.DevChatCommands). Each line becomes one Dev_Command request (the existing remote, unchanged);
-- the server's DevCommandService authorizes and validates everything; the reply ("Colony set to Village ...",
-- "ERROR: NOT_AUTHORIZED ...") is shown as a system message in the chat, visible to this player only.
-- The TextChatCommands themselves are created by DevCommandService on the server (folder
-- TextChatService.PF_DevChatCommands) only where developer commands are enabled — never in production — so the typed
-- lines are swallowed by the server and never reach the public chat. Without that folder this controller does nothing.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("PF_Shared")
local DevChat = require(Shared:WaitForChild("Dev"):WaitForChild("DevChatCommands"))
local ProfileClient = require(Shared:WaitForChild("Client"):WaitForChild("ProfileClient"))

local DevChatController = {}

local active = false

local function escape(s: string): string
	return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function say(text: string, isError: boolean?)
	local channels = TextChatService:FindFirstChild("TextChannels")
	local system = channels and channels:FindFirstChild("RBXSystem") :: TextChannel?
	local body = escape(text):gsub("\n", "<br/>")
	local line = string.format('<font color="%s">[DEV] %s</font>', if isError then "#ff7a7a" else "#7fe0ff", body)
	if system then
		system:DisplaySystemMessage(line)
	else
		print("[PF][DevChat] " .. text)
	end
end

local function run(text: string)
	local ok, payload = DevChat.parse(text)
	if not ok then
		say(payload, true)
		return
	end
	local okCall, rOk, code, data = pcall(ProfileClient.request, "Dev_Command", { command = payload.command, args = payload.args })
	if not okCall then
		say("ERROR: " .. tostring(rOk), true)
		return
	end
	say(DevChat.format(payload, rOk == true, code, data), rOk ~= true)
end

function DevChatController.isActive(): boolean
	return active
end

function DevChatController.init()
	if active then
		return
	end
	local folder = TextChatService:WaitForChild("PF_DevChatCommands", 20)
	if not folder then
		return -- developer commands are off on this server
	end
	for _, cmd in folder:GetChildren() do
		if cmd:IsA("TextChatCommand") then
			cmd.Triggered:Connect(function(_source: TextSource, unfiltered: string)
				task.spawn(run, unfiltered)
			end)
		end
	end
	active = true
	print("[PF][DevChat] developer chat commands ready (type /help)")
end

return DevChatController
