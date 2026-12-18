--!strict
--- User interface controller to load and handle all the ui's

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local Signal = require(ReplicatedStorage.Packages.Signal) :: any
local PacketInfo = require(ReplicatedStorage.Shared.PacketInfo)

--//Packets
local UpdatePacket = PacketInfo.Memory.UpdatePacket

--//Variables
local MemoryCache = {}
MemoryCache.__index = MemoryCache
MemoryCache.Instance = nil :: any

--//Types
export type memory_Type = { { key: string, value: any } }
export type class_Type = {
	signals: { [string]: any },
	memoryReplicas: { [string]: memory_Type },
}
export type controller_Type = typeof(setmetatable({} :: class_Type, MemoryCache))

--//Functions

--- Function to create a new memory cache controller class that replicate memory automatically from the server for easier client-use
function MemoryCache.new(): controller_Type
	local self = setmetatable({} :: class_Type, MemoryCache)

	self.signals = {}
	self.memoryReplicas = {}

	MemoryCache.Instance = self
	return self
end

--- Function to initialize memory caching
function MemoryCache.init(self: controller_Type)
	UpdatePacket.OnClientEvent:Connect(function(replicaName: string, memory: memory_Type)
		self.memoryReplicas[replicaName] = memory

		if self.signals[replicaName] then
			self.signals[replicaName]:Fire(memory)
		end
	end)
end

--- Function that returns a signal that fires on each memory update of said replica name
--- @param replicaName string The name of the memory store map replica
function MemoryCache.onMemoryUpdate(self: controller_Type, replicaName: string): any
	if not self.signals[replicaName] then
		self.signals[replicaName] = Signal.new()
	end
	return self.signals[replicaName]
end

--- Function that destroys a pre-made memory update signal of said replica name
--- @param replicaName string The name of the memory store map replica
function MemoryCache.clearSignal(self: controller_Type, replicaName: string)
	if self.signals[replicaName] then
		self.signals[replicaName]:Destroy()
		self.signals[replicaName] = nil
	end
end

--- Function that returns a specific replica given its name
--- @param replicaName string The name of the memory store map replica
function MemoryCache.getReplica(self: controller_Type, replicaName: string): memory_Type?
	return self.memoryReplicas[replicaName]
end

--- Function that returns the whole metatable
function MemoryCache.getInstance(): controller_Type
	return MemoryCache.Instance
end

return MemoryCache
