--!strict
--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local Packet = require(ReplicatedStorage.Packages.Packet)
local RankedNetwork = require(script.RankedNetwork)

local info = {
	Memory = {
		UpdatePacket = Packet("MemoryUpdatePacket", Packet.String, Packet.Any),
	},
	RankedSystem = RankedNetwork.RankedSystem,
}

return info
