--!strict
--- Memory manager to initialize all memoryHandlers on game start

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MemoryStoreService = game:GetService("MemoryStoreService")
local MessageService = game:GetService("MessagingService")

--//Modules
local Signal = require(ReplicatedStorage.Packages.Signal) :: any
local Proxify = require(ReplicatedStorage.Shared.Proxify)
local PacketInfo = require(ReplicatedStorage.Shared.PacketInfo)

--//Packets
local UpdatePacket = PacketInfo.Memory.UpdatePacket

--//Variables
local MemoryManager = {}
MemoryManager.__index = MemoryManager
MemoryManager.Instance = nil :: any

--//Types
export type memory_Type = { { key: string, value: any } }
export type map_Type = {
	Name: string,
	OnMemoryUpdate: any,
	WaitTime: number,
	NextPoll: number,
	Busy: boolean,
	SetAsync: (
		self: map_Type,
		key: string | number,
		value: any,
		expiration: number,
		sortKey: (string | number)?
	) -> boolean,
	UpdateAsync: (
		self: map_Type,
		key: string | number,
		transformFunction: (any, any) -> any,
		expiration: number
	) -> any,
	RemoveAsync: (self: map_Type, key: string | number) -> (),
	GetRangeAsync: (self: map_Type, direction: Enum.SortDirection, count: number) -> memory_Type,
}
export type class_Type = {
	handlers: { [string]: any },
	maps: { [string]: map_Type },
}
export type manager_Type = typeof(setmetatable({} :: class_Type, MemoryManager))

--//Functions
local function proxifyMap(name: string): map_Type
	local map = MemoryStoreService:GetSortedMap(name)
	local lastPublish = 0

	local function publishHelper()
		if os.clock() - lastPublish > 0.2 then
			lastPublish = os.clock()
			local success, result = pcall(function()
				MessageService:PublishAsync(name, "")
			end)
			if not success then
				warn("Publish failed:", result)
			end
		end
	end

	local proxy = {}
	proxy.Name = name
	proxy.OnMemoryUpdate = Signal.new()
	proxy.WaitTime = 1
	proxy.NextPoll = 0
	proxy.Busy = false

	function proxy.SetAsync(
		_: map_Type,
		key: string | number,
		value: any,
		expiration: number,
		sortKey: (string | number)?
	): boolean
		local result = map:SetAsync(tostring(key), value, expiration, sortKey)
		publishHelper()
		return result
	end

	function proxy.UpdateAsync(
		_: map_Type,
		key: string | number,
		transformFunction: (any, any) -> any,
		expiration: number
	): any
		local result = map:UpdateAsync(tostring(key), transformFunction, expiration)
		publishHelper()
		return result
	end

	function proxy.RemoveAsync(_: map_Type, key: string | number)
		map:RemoveAsync(tostring(key))
		publishHelper()
	end

	function proxy.GetRangeAsync(_: map_Type, direction: Enum.SortDirection, count: number): memory_Type
		return map:GetRangeAsync(direction, count)
	end

	return proxy
end

local function processQueue(map: map_Type): number
	if map.Busy then
		return 0
	end
	map.Busy = true

	local success, memory = pcall(function(): memory_Type
		return map:GetRangeAsync(Enum.SortDirection.Ascending, 200)
	end)
	map.Busy = false

	if not success then
		warn(`Error fetching memory: {memory}`)
		return 0
	end
	map.OnMemoryUpdate:Fire(memory)
	UpdatePacket:Fire(map.Name, memory)
	return #memory
end

--- Function to create a new memory manager class that holds and keeps track of all memory handlers
function MemoryManager.new(): manager_Type
	local self = setmetatable({} :: class_Type, MemoryManager) :: manager_Type

	self.handlers = {}
	self.maps = {}

	MemoryManager.Instance = self
	return self
end

--- Function to initialize all memory handlers
function MemoryManager.init(self: manager_Type)
	self:loadAllHandlers()

	for _, handler in pairs(self.handlers) do
		if type(handler.init) == "function" then
			task.spawn(function()
				handler:init()
			end)
		end
	end

	task.spawn(function()
		while true do
			local now = os.clock()

			for _, map in pairs(self.maps) do
				if now >= map.NextPoll then
					local itemsCount = processQueue(map)

					if itemsCount > 0 then
						map.WaitTime = 0.5
					else
						map.WaitTime = math.min(map.WaitTime + 0.25, 5)
					end

					map.NextPoll = now + map.WaitTime
				end
			end

			task.wait(0.1)
		end
	end)
end

--- Function to get requested memory handler
--- @param name The name of the memory handler
function MemoryManager.getHandler(self: manager_Type, name: string): any
	return self.handlers[name]
end

--- Function to get requested sorted map
--- @param name The name of the sorted map
function MemoryManager.getMap(self: manager_Type, name: string): map_Type
	return self.maps[name]
end

--- Function to add Memory handler into the metatable
--- @param name The name of the memory handler
--- @param handler The Memory handler module to add
function MemoryManager.addHandler(self: manager_Type, name: string, handler: any)
	handler.map = self:addMap(name)

	self.handlers[name] = handler
end

--- Function to add an individual map to the system
--- @param name The name of the created map
function MemoryManager.addMap(self: manager_Type, name: string): map_Type
	local map = proxifyMap(name)

	self.maps[name] = map

	local success, result = pcall(function()
		return MessageService:SubscribeAsync(map.Name, function()
			processQueue(map)
		end)
	end)
	if not success then
		warn(`Failed to subscribe to {map.Name}:`, result)
	end

	return map
end

--- Function to load all memory handlers
function MemoryManager.loadAllHandlers(self: manager_Type)
	for _, v in pairs(script.Handler:GetChildren()) do
		if v:IsA("ModuleScript") then
			local handlerModule = (require :: any)(v)

			if type(handlerModule.new) == "function" then
				local handlerInstance = handlerModule.new(self)
				self:addHandler(v.Name, Proxify(v, handlerInstance))
			else
				self:addHandler(v.Name, Proxify(v, handlerModule))
			end
		end
	end
end

--- Function that returns the whole metatable
function MemoryManager.getInstance(): manager_Type
	return MemoryManager.Instance
end

return MemoryManager
