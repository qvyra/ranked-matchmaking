--!strict
--- Ranked matchmaking system

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Players = game:GetService("Players")
local TeleportService = game:GetService("TeleportService")
local RunService = game:GetService("RunService")

--//Modules
local Signal = require(ReplicatedStorage.Packages.Signal) :: any
local MemoryManager = require(ServerScriptService.Services.MemoryManager)
local DataComponent = require(ServerScriptService.Components.DataComponent)
local Glicko2 = require(ServerScriptService.Common.Glicko2)
local retry = require(ServerScriptService.Common.Retry)
local MemoryConfig = require(ReplicatedStorage.Shared.MemoryConfig)
local Queue = require(script.Parent.Queue)

--//Variables
local canTeleport = MemoryConfig.Matchmaking.teleport_enabled and not RunService:IsStudio()
local handler = {}
handler.__index = handler
handler.Instance = nil :: any

--//Types
export type match_Type = {
	Players: { Queue.matchPlayer_Type },
	Completion: {
		PlayerCount: number,
		Teleported: number,
	},
	ReservedCode: string?,
	EntryTime: number,
	Result: number,
}
export type class_Type = {
	manager: any,
	map: MemoryManager.map_Type,
	signals: { [number]: any },
	notified: { [string]: boolean },
}
export type handler_Type = typeof(setmetatable({} :: class_Type, handler))

--//Functions
local function safeUpdate(
	map: MemoryManager.map_Type,
	key: number | string,
	transform: (any) -> any,
	expiration: number
): any
	return retry("UpdateAsync", MemoryConfig.Matchmaking.max_retries, function(): any
		return map:UpdateAsync(key, transform, expiration)
	end)
end

local function safeRemove(map: MemoryManager.map_Type, key: number | string): boolean
	return retry("RemoveAsync", MemoryConfig.Matchmaking.max_retries, function(): boolean
		map:RemoveAsync(key)
		return true
	end) or false
end

local function reserveServer(): string?
	return retry("ReserveServerAsync", MemoryConfig.Matchmaking.max_retries, function(): string
		return TeleportService:ReserveServerAsync(MemoryConfig.Matchmaking.teleport_place_id)
	end)
end

local function splitTeams(
	players: { Queue.matchPlayer_Type }
): ({ Queue.matchPlayer_Type }, { Queue.matchPlayer_Type })
	local teamA, teamB = {}, {}
	for _, player in pairs(players) do
		if player.Team == 1 then
			table.insert(teamA, player)
		else
			table.insert(teamB, player)
		end
	end
	return teamA, teamB
end

local function getRatings(team: { Queue.matchPlayer_Type }): { Glicko2.rating_Type }
	local ratings = {}
	for i, player in pairs(team) do
		ratings[i] = {
			Rating = player.Info.Rating,
			RD = player.Info.RD,
			Volatility = player.Info.Volatility,
		}
	end
	return ratings
end

local function saveRatings(team: { Queue.matchPlayer_Type }, ratings: { Glicko2.rating_Type })
	for i, player in pairs(team) do
		local playerInstance = Players:GetPlayerByUserId(player.ID)
		local playerData = playerInstance and DataComponent.getInstance(playerInstance)
		if playerData then
			playerData:set("Rating", ratings[i].Rating)
			playerData:set("RD", ratings[i].RD)
			playerData:set("Volatility", ratings[i].Volatility)
		end
	end
end

local function applyResult(match: match_Type)
	local teamA, teamB = splitTeams(match.Players)
	local newA, newB = Glicko2.updateTeams(getRatings(teamA), getRatings(teamB), match.Result)
	saveRatings(teamA, newA)
	saveRatings(teamB, newB)
end

local function teleportPlayer(player: Player, reservedCode: string): boolean
	local options = Instance.new("TeleportOptions")
	options.ReservedServerAccessCode = reservedCode

	local success, result = pcall(function()
		return TeleportService:TeleportAsync(
			MemoryConfig.Matchmaking.teleport_place_id,
			{ player },
			options
		)
	end)
	if not success then
		warn(`Teleport failed for {player.UserId}:`, result)
	end
	return success
end

--- Function for singleton use
function handler.new(manager: any): handler_Type
	local self = setmetatable({} :: class_Type, handler)

	self.manager = manager
	self.signals = {}
	self.notified = {}

	handler.Instance = self
	return self
end

--- Function to initialize match making system
function handler.init(self: handler_Type)
	self.map.OnMemoryUpdate:Connect(function(memory: { { key: string, value: match_Type } })
		local live = {}
		for _, entry in pairs(memory) do
			local key, match = entry.key, entry.value
			local remaining =
				math.max(1, MemoryConfig.Matchmaking.timeout - (os.time() - match.EntryTime))

			if match.Completion.Teleported >= match.Completion.PlayerCount then
				safeRemove(self.map, key)
				continue
			end

			live[key] = true
			if self.notified[key] then
				continue
			end
			self.notified[key] = true
			applyResult(match)

			for _, player in pairs(match.Players) do
				local playerInstance = Players:GetPlayerByUserId(player.ID)
				local signal = self.signals[player.ID]
				if not playerInstance or not signal then
					continue
				end

				signal:Fire(match.Players)

				task.delay(MemoryConfig.Matchmaking.teleport_delay, function()
					if canTeleport and match.ReservedCode then
						if not teleportPlayer(playerInstance, match.ReservedCode) then
							return
						end
					end
					safeUpdate(self.map, key, function(current: match_Type?): match_Type?
						if not current then
							return nil
						end
						current.Completion.Teleported += 1
						return current
					end, remaining)
				end)
			end
		end

		for key in pairs(self.notified) do
			if not live[key] then
				self.notified[key] = nil
			end
		end
	end)
end

--- Function to broadcast matched selected players into the match making memory store
--- @param players {{ ID: number, Info: { any } }} Information about matched players
function handler.matchPlayers(self: handler_Type, players: { Queue.matchPlayer_Type }): match_Type?
	local reservedCode = nil
	if canTeleport then
		reservedCode = reserveServer()
		if not reservedCode then
			return nil
		end
	end

	local ids = {}
	for _, player in pairs(players) do
		table.insert(ids, player.ID)
	end
	table.sort(ids)

	local teamA, teamB = splitTeams(players)
	local chance = Glicko2.winChance(getRatings(teamA), getRatings(teamB))

	local memoryTemplate: match_Type = {
		Players = players,
		Completion = {
			PlayerCount = #players,
			Teleported = 0,
		},
		ReservedCode = reservedCode,
		EntryTime = os.time(),
		Result = if math.random() < chance then 1 else 0,
	}
	local key = `{table.concat(ids, "_")}_{memoryTemplate.EntryTime}`
	return safeUpdate(self.map, key, function(current: match_Type?): match_Type?
		return current or memoryTemplate
	end, MemoryConfig.Matchmaking.timeout)
end

--- Function to register queueing player for callbacks
--- @param player Player | number Said player or userid
function handler.registerPlayer(self: handler_Type, player: Player | number): any
	local userId = if typeof(player) == "Instance" then player.UserId else player
	self.signals[userId] = Signal.new()
	return self.signals[userId]
end

--- Function to unregister queueing player from match pool
--- @param player Player | number Said player or userid
function handler.unregisterPlayer(self: handler_Type, player: Player | number)
	local userId = if typeof(player) == "Instance" then player.UserId else player
	if self.signals[userId] then
		self.signals[userId]:Destroy()
		self.signals[userId] = nil
	end
end

--- Function to get registering signal given player instance or userid
--- @param player Player | number Said player or userid
function handler.fetchSignal(self: handler_Type, player: Player | number): any
	local userId = if typeof(player) == "Instance" then player.UserId else player
	return self.signals[userId]
end

--- Function that returns the whole metatable
function handler.getInstance(): handler_Type
	return handler.Instance
end

return handler
