--!strict
--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local Packet = require(ReplicatedStorage.Packages.Packet)
local MemoryConfig = require(ReplicatedStorage.Shared.MemoryConfig)

local info = {
	RankedSystem = {
		EnterQueue = Packet("EnterQueue", Packet.NumberU8):Response(Packet.Any),
		LeaveQueue = Packet("LeaveQueue"),
	},
}

info.RankedSystem.EnterQueue.ResponseTimeout = MemoryConfig.Queue.timeouts.default + 10

return info
