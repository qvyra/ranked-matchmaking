--!strict
--- Ranking system handler

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

--//Modules
local Janitor = require(ReplicatedStorage.Packages.Janitor) :: any
local QueueHandler = require(script.Handlers.QueueHandler)
local MonitoringHandler = require(script.Handlers.MonitoringHandler)
local NotificationHandler = require(script.Handlers.NotificationHandler)
local QueueConfig = require(script.Config.QueueConfig)
local Types = require(script.Types)

--//Variables
local player = Players.LocalPlayer
local handler = {}
handler.__index = handler
handler.Instance = nil :: any

--//Types
export type class_Type = {
	janitor: any,
	instances: Types.instances_Type,
}
export type handler_Type = typeof(setmetatable({} :: class_Type, handler))

--//Functions
local function find(parent: Instance, path: string): Instance
	local current = parent
	for _, name in pairs(string.split(path, ".")) do
		current = current:WaitForChild(name)
	end
	return current
end

--- Function for singleton use
function handler.new(): handler_Type
	local self = setmetatable({} :: class_Type, handler)
	local gui = find(player, "PlayerGui.HUD") :: ScreenGui

	self.janitor = Janitor.new()
	self.instances = {
		gui = gui,
		frames = {
			in_queue = find(gui, "Top.Holder.MatchMakingPopout") :: Frame,
			match_found = find(gui, "Center.MatchFoundFrame") :: Frame,
			monitoring = {
				menu = find(gui, "Center.MonitoringMenu") :: Frame,
				search_box = find(gui, "Center.MonitoringMenu.SearchBox.TextBox") :: TextBox,
				scrolling_frame = find(gui, "Center.MonitoringMenu.List.List") :: ScrollingFrame,
			},
		},
		buttons = {
			queue = {
				join = find(gui, "Bottom.Holder.Play") :: GuiButton,
				cancel = find(gui, "Top.Holder.MatchMakingPopout.Cancel") :: GuiButton,
			},
			monitoring = {
				open = find(gui, "Bottom.Holder.MonitoringButton") :: GuiButton,
				close = find(gui, "Center.MonitoringMenu.Close") :: GuiButton,
			},
		},
	}

	handler.Instance = self
	return self
end

function handler.init(self: handler_Type)
	local instances = self.instances
	local queueName = QueueConfig.default_type

	instances.frames.in_queue.Visible = false
	instances.frames.match_found.Visible = false
	instances.frames.monitoring.menu.Visible = false

	QueueHandler.init(self.janitor:Add(Janitor.new()), instances)
	MonitoringHandler.init(self.janitor:Add(Janitor.new()), instances)
	NotificationHandler.init(self.janitor:Add(Janitor.new()), instances)

	self.janitor:Add(instances.buttons.queue.join.Activated:Connect(function()
		QueueHandler.joinQueue(QueueConfig.getMatchType(queueName), queueName)
	end))
	self.janitor:Add(instances.buttons.queue.cancel.Activated:Connect(function()
		QueueHandler.leaveQueue()
	end))
	self.janitor:Add(instances.buttons.monitoring.open.Activated:Connect(function()
		if instances.frames.monitoring.menu.Visible then
			MonitoringHandler.unrender()
		else
			MonitoringHandler.render()
		end
	end))
	self.janitor:Add(instances.buttons.monitoring.close.Activated:Connect(function()
		MonitoringHandler.unrender()
	end))
	self.janitor:Add(instances.frames.monitoring.search_box:GetPropertyChangedSignal("Text"):Connect(function()
		MonitoringHandler.filter(instances.frames.monitoring.search_box.Text)
	end))
end

function handler.destroy(self: handler_Type)
	self.janitor:Destroy()
end

--- Function that returns the whole metatable
function handler.getInstance(): handler_Type
	return handler.Instance
end

return handler
