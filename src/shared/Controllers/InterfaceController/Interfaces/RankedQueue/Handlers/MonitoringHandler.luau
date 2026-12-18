--!strict
--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local MemoryCache = require(ReplicatedStorage.Controllers.MemoryCache)
local MonitoringConfig = require(script.Parent.Parent.Config.MonitoringConfig)
local Types = require(script.Parent.Parent.Types)

--//Variables
local template = ReplicatedStorage:WaitForChild("Storage"):WaitForChild("UserInterface"):WaitForChild("QueueEntry") :: Frame
local handler = {}
handler.janitor = nil :: any
handler.instances = (nil :: any) :: Types.instances_Type
handler.rows = {} :: { [string]: Frame }
handler.entries = {} :: { [string]: Types.entry_Type }
handler.filterText = ""

--//Functions
local function fetchProperty(instance: Instance): string?
	if instance:IsA("TextLabel") or instance:IsA("TextButton") then
		return "Text"
	elseif instance:IsA("ImageLabel") or instance:IsA("ImageButton") then
		return "Image"
	elseif instance:IsA("ValueBase") then
		return "Value"
	end
	return nil
end

local function applyRendermap(entry: Types.entry_Type, row: Frame, static: boolean)
	for name, rendermap in pairs(MonitoringConfig.getRendermap().queue) do
		if rendermap.static ~= static then
			continue
		end

		local instance = row:FindFirstChild(name, true)
		local property = instance and fetchProperty(instance)
		if instance and property then
			(instance :: any)[property] = rendermap.method(entry)
		end
	end
end

local function isVisible(row: Frame): boolean
	if handler.filterText == "" then
		return true
	end
	for _, name in pairs({ "Username", "UserID" }) do
		local label = row:FindFirstChild(name) :: TextLabel?
		if label and string.find(string.lower(label.Text), handler.filterText, 1, true) then
			return true
		end
	end
	return false
end

local function refresh(memory: { Types.entry_Type })
	local list = handler.instances.frames.monitoring.scrolling_frame
	local seen = {}

	for _, entry in pairs(memory) do
		seen[entry.key] = true
		handler.entries[entry.key] = entry

		local row = handler.rows[entry.key]
		if not row then
			local newRow = template:Clone()
			newRow.Name = entry.key
			newRow.LayoutOrder = entry.value.JoinTime
			newRow.Parent = list
			handler.rows[entry.key] = newRow
			row = newRow
			task.spawn(applyRendermap, entry, newRow, true)
		end
		row.Visible = isVisible(row)
	end

	for key, row in pairs(handler.rows) do
		if not seen[key] then
			row:Destroy()
			handler.rows[key] = nil
			handler.entries[key] = nil
		end
	end
end

local function clearRows()
	for _, row in pairs(handler.rows) do
		row:Destroy()
	end
	table.clear(handler.rows)
	table.clear(handler.entries)
end

function handler.init(janitor: any, instances: Types.instances_Type)
	handler.janitor = janitor
	handler.instances = instances
	instances.frames.monitoring.scrolling_frame.AutomaticCanvasSize = Enum.AutomaticSize.Y
end

function handler.render()
	local memoryCache = MemoryCache.getInstance()

	handler.janitor:Cleanup()
	handler.instances.frames.monitoring.menu.Visible = true

	handler.janitor:Add(memoryCache:onMemoryUpdate("Queue"):Connect(refresh))
	refresh(memoryCache:getReplica("Queue") or {})

	handler.janitor:Add(task.spawn(function()
		while true do
			for key, row in pairs(handler.rows) do
				applyRendermap(handler.entries[key], row, false)
			end
			task.wait(1)
		end
	end))
	handler.janitor:Add(clearRows, true)
end

function handler.unrender()
	handler.instances.frames.monitoring.menu.Visible = false
	handler.janitor:Cleanup()
end

function handler.filter(text: string)
	handler.filterText = string.lower(text)
	for _, row in pairs(handler.rows) do
		row.Visible = isVisible(row)
	end
end

return handler
