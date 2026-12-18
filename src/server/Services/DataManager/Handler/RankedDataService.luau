--!strict
--- Ranking system handler

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

--//Modules
local DataComponent = require(ServerScriptService.Components.DataComponent)
local Glicko2 = require(ServerScriptService.Common.Glicko2)
local MemoryConfig = require(ReplicatedStorage.Shared.MemoryConfig)

--//Variables
local handler = {}
handler.__index = handler
handler.Instance = nil :: any

--//Types
export type class_Type = {
	manager: any,
}
export type handler_Type = typeof(setmetatable({} :: class_Type, handler))

--//Functions
local function decayRD(rd: number, volatility: number, lastActive: number): number
	local periods = math.max(0, os.time() - lastActive) / MemoryConfig.Rating.period_length
	return Glicko2.decay({ Rating = 0, RD = rd, Volatility = volatility }, periods)
end

local function migrateRating(playerData: DataComponent.manager_Type, data: { [string]: any })
	if data.MMR == nil then
		return
	end
	playerData:set("Rating", data.MMR - 400 + MemoryConfig.Rating.default_rating)
	playerData:set("MMR", nil)
end

--- Function for singleton use
function handler.new(manager: any): handler_Type
	local self = setmetatable({} :: class_Type, handler)

	self.manager = manager

	handler.Instance = self
	return self
end

--- Function to initialize ranking operations
function handler.onProfileLoaded(self: handler_Type, player: Player, playerData: DataComponent.manager_Type)
	local data = playerData:getProfile().Data

	migrateRating(playerData, data)
	playerData:update("RD", function(oldRD: number): number
		return decayRD(oldRD, data.Volatility, data.LastActive)
	end)
	playerData:set("LastActive", os.time())
end

--- Function that returns the whole metatable
function handler.getInstance(): handler_Type
	return handler.Instance
end

return handler
