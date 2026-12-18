--!strict
--- Ranked Queue system

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Players = game:GetService("Players")
local LocalizationService = game:GetService("LocalizationService")
local MemoryStoreService = game:GetService("MemoryStoreService")

--//Modules
local Promise = require(ReplicatedStorage.Packages.Promise) :: any
local DataComponent = require(ServerScriptService.Components.DataComponent)
local Glicko2 = require(ServerScriptService.Common.Glicko2)
local retry = require(ServerScriptService.Common.Retry)
local MemoryManager = require(ServerScriptService.Services.MemoryManager)
local PacketInfo = require(ReplicatedStorage.Shared.PacketInfo)
local MemoryConfig = require(ReplicatedStorage.Shared.MemoryConfig)
local CountryRegions = require(ReplicatedStorage.Shared.CountryRegions)

--//Packets
local EnterQueue = PacketInfo.RankedSystem.EnterQueue
local LeaveQueue = PacketInfo.RankedSystem.LeaveQueue

--//Variables
local lockMap = MemoryStoreService:GetSortedMap("QueueLock")
local handler = {}
handler.__index = handler
handler.Instance = nil :: any

--//Types
export type entry_Type = {
	Type: number,
	Region: string,
	Rating: number,
	RD: number,
	Volatility: number,
	JoinTime: number,
}
export type memoryEntry_Type = {
	key: string,
	value: entry_Type,
}
export type matchPlayer_Type = {
	ID: number,
	Info: entry_Type,
	Team: number,
}
type bucket_Type = {
	regions: { [string]: { memoryEntry_Type } },
	everyone: { memoryEntry_Type },
}
export type class_Type = {
	manager: any,
	map: MemoryManager.map_Type,
	matching: boolean,
}
export type handler_Type = typeof(setmetatable({} :: class_Type, handler))

--//Functions
local function safeUpdate(
	map: MemoryManager.map_Type,
	key: number | string,
	transform: (any) -> any,
	expiration: number
): any
	return retry("UpdateAsync", MemoryConfig.Queue.max_retries, function(): any
		return map:UpdateAsync(key, transform, expiration)
	end)
end

local function safeRemove(map: MemoryManager.map_Type, key: number | string): boolean
	return retry("RemoveAsync", MemoryConfig.Queue.max_retries, function(): boolean
		map:RemoveAsync(key)
		return true
	end) or false
end

local function claimMatchmaking(): boolean
	local success, result = pcall(function(): string?
		return lockMap:UpdateAsync("leader", function(current: string?): string?
			if current == nil or current == game.JobId then
				return game.JobId
			end
			return nil
		end, MemoryConfig.Queue.lock_time)
	end)
	return success and result == game.JobId
end

local function determineRegion(player: Player): string
	local success, result = pcall(function(): string
		return LocalizationService:GetCountryRegionForPlayerAsync(player)
	end)
	if not success then
		warn(`Failed to determine region of the player {player.UserId} - Reason: {result}`)
		return MemoryConfig.Queue.default_region
	end

	for region, countries in pairs(CountryRegions) do
		if table.find(countries, result) then
			return region
		end
	end
	return MemoryConfig.Queue.default_region
end

local function getMatchWindow(playerData: entry_Type): number
	local window = MemoryConfig.Queue.window
	local waited = math.floor((os.time() - playerData.JoinTime) / window.wait_step)
	local size = window.base
		+ playerData.RD * window.rd_factor
		+ playerData.Volatility * window.volatility_factor
		+ waited * window.wait_growth
	return math.min(size, window.max)
end

local function getTeam(index: number): number
	return if index % 4 == 1 or index % 4 == 0 then 1 else 2
end

local function splitTeams(
	players: { memoryEntry_Type }
): ({ Glicko2.rating_Type }, { Glicko2.rating_Type })
	local teamA: { Glicko2.rating_Type }, teamB: { Glicko2.rating_Type } = {}, {}
	for i, player in ipairs(players) do
		local rating = {
			Rating = player.value.Rating,
			RD = player.value.RD,
			Volatility = player.value.Volatility,
		}
		if getTeam(i) == 1 then
			table.insert(teamA, rating)
		else
			table.insert(teamB, rating)
		end
	end
	return teamA, teamB
end

local function isGoodMatch(players: { memoryEntry_Type }): boolean
	if #players < 2 then
		return false
	end

	for i = 1, #players do
		for j = i + 1, #players do
			local a, b = players[i].value, players[j].value
			local window = math.min(getMatchWindow(a), getMatchWindow(b))
			if math.abs(a.Rating - b.Rating) > window then
				return false
			end
		end
	end

	local teamA, teamB = splitTeams(players)
	local chance = Glicko2.winChance(teamA, teamB)
	local limit = MemoryConfig.Queue.max_win_chance
	return chance <= limit and chance >= 1 - limit
end

local function hasWaited(players: { memoryEntry_Type }, seconds: number): boolean
	for _, player in pairs(players) do
		if os.time() - player.value.JoinTime > seconds then
			return true
		end
	end
	return false
end

local function findGroups(
	pool: { memoryEntry_Type },
	size: number,
	matched: { [string]: boolean },
	check: ({ memoryEntry_Type }) -> boolean
): { { memoryEntry_Type } }
	local groups = {}
	table.sort(pool, function(a: memoryEntry_Type, b: memoryEntry_Type): boolean
		return a.value.Rating < b.value.Rating
	end)

	local i = 1
	while i + size - 1 <= #pool do
		local group = table.move(pool, i, i + size - 1, 1, {})
		local free = true
		for _, entry in pairs(group) do
			if matched[entry.key] then
				free = false
				break
			end
		end

		if free and check(group) then
			table.insert(groups, group)
			for _, entry in pairs(group) do
				matched[entry.key] = true
			end
			i += size
		else
			i += 1
		end
	end
	return groups
end

--- Function for singleton use
function handler.new(manager: any): handler_Type
	local self = setmetatable({} :: class_Type, handler)

	self.manager = manager
	self.matching = false

	handler.Instance = self
	return self
end

--- Function to initialize Queueing system
function handler.init(self: handler_Type)
	local timeouts = MemoryConfig.Queue.timeouts

	self.map.OnMemoryUpdate:Connect(function(memory: { memoryEntry_Type })
		if self.matching or #memory == 0 or not claimMatchmaking() then
			return
		end
		self.matching = true

		local types: { [number]: bucket_Type } = {}
		for _, entry in pairs(memory) do
			local size = entry.value.Type * 2
			local bucket = types[size]
			if not bucket then
				bucket = { regions = {}, everyone = {} }
				types[size] = bucket
			end

			local region = bucket.regions[entry.value.Region] or {}
			bucket.regions[entry.value.Region] = region
			table.insert(region, entry)
			table.insert(bucket.everyone, entry)
		end

		local groups: { { memoryEntry_Type } } = {}
		for size, bucket in pairs(types) do
			local matched: { [string]: boolean } = {}

			for _, regionQueue in pairs(bucket.regions) do
				for _, group in pairs(findGroups(regionQueue, size, matched, isGoodMatch)) do
					table.insert(groups, group)
				end
			end

			local crossRegion = findGroups(
				bucket.everyone,
				size,
				matched,
				function(group: { memoryEntry_Type }): boolean
					return hasWaited(group, timeouts.non_region) and isGoodMatch(group)
				end
			)
			for _, group in pairs(crossRegion) do
				table.insert(groups, group)
			end

			local ratingOnly = findGroups(
				bucket.everyone,
				size,
				matched,
				function(group: { memoryEntry_Type }): boolean
					return hasWaited(group, timeouts.rating_only)
				end
			)
			for _, group in pairs(ratingOnly) do
				table.insert(groups, group)
			end
		end

		for _, group in pairs(groups) do
			local info: { matchPlayer_Type } = {}
			for i, entry in ipairs(group) do
				table.insert(info, {
					ID = tonumber(entry.key) :: number,
					Info = entry.value,
					Team = getTeam(i),
				})
			end

			for _, player in pairs(info) do
				safeRemove(self.map, player.ID)
			end

			task.spawn(function()
				local matchmaker = self.manager.handlers["Matchmaker"]
				if matchmaker:matchPlayers(info) then
					return
				end

				for _, player in pairs(info) do
					local remaining = timeouts.default - (os.time() - player.Info.JoinTime)
					local requeued = remaining > 0
						and safeUpdate(
							self.map,
							player.ID,
							function(current: entry_Type?): entry_Type?
								return current or player.Info
							end,
							remaining
						)
					if not requeued then
						local signal = matchmaker:fetchSignal(player.ID)
						if signal then
							signal:Fire()
						end
					end
				end
			end)
		end

		self.matching = false
	end)

	EnterQueue.OnServerInvoke = function(player: Player, queueType: number): { any }
		local matchmaker = self.manager.handlers["Matchmaker"]
		local playerData = DataComponent.getInstance(player)

		if not playerData or not table.find(MemoryConfig.Queue.match_types, queueType) then
			return { false, "Invalid queue request" }
		end
		if matchmaker:fetchSignal(player.UserId) then
			return { false, "Already in queue" }
		end

		local data = playerData:getProfile().Data
		local memoryTemplate: entry_Type = {
			Type = queueType,
			Region = determineRegion(player),
			Rating = data.Rating,
			RD = data.RD,
			Volatility = data.Volatility,
			JoinTime = os.time(),
		}

		local onMatchFound = matchmaker:registerPlayer(player.UserId)
		local success, result = Promise.new(function(resolve: (any) -> (), reject: (any) -> ())
			local addedToQueue = safeUpdate(
				self.map,
				player.UserId,
				function(current: entry_Type?): entry_Type?
					return current or memoryTemplate
				end,
				timeouts.default
			)

			if not addedToQueue then
				reject("Failed to join the queue")
				return
			end

			local timeout = task.delay(timeouts.default, function()
				safeRemove(self.map, player.UserId)
				reject("Queue timed out")
			end)
			onMatchFound:Connect(function(playersInfo: { matchPlayer_Type }?)
				task.cancel(timeout)
				if playersInfo then
					resolve(playersInfo)
				else
					reject("Left the queue")
				end
			end)
		end):await()

		matchmaker:unregisterPlayer(player.UserId)
		return { success, result }
	end

	local function cleanupPlayer(player: Player)
		local signal = self.manager.handlers["Matchmaker"]:fetchSignal(player.UserId)
		if signal then
			safeRemove(self.map, player.UserId)
			signal:Fire()
		end
	end

	LeaveQueue.OnServerEvent:Connect(cleanupPlayer)
	Players.PlayerRemoving:Connect(cleanupPlayer)
end

--- Function that returns the whole metatable
function handler.getInstance(): handler_Type
	return handler.Instance
end

return handler
