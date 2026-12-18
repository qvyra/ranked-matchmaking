--[[
	Matchmaking review

	All the matchmaking scripts in one place so they're easier to read through. Nothing requires this
	and the notes only live here, not in the actual scripts. It shows red in the editor since it's a
	bunch of modules stuck together.

	Credits
	- Packet: Suphi Kaner. The module has no author line, matched it to the DevForum release
	  https://devforum.roblox.com/t/packet-networking-library/3573907 (source on GitHub: mrchigurh/Suphi-Packet)
	- Signal: stravant, MIT license
	- Promise: evaera (roblox-lua-promise), the module has no header
	- Janitor: Validark (original), pobammer, OverHash, Elttob and codesenseAye
	- ProfileStore: loleris (MAD STUDIO)

	How a queue goes
	Play fires EnterQueue and the request stays open. The player goes into the Queue map, the server
	holding the lock groups players, and each group is written to the Matchmaker map. Every server reads
	that map, tells its own players and sends them over to the Match place.

	Not in here: Server, ServiceManager, DataManager, DataComponent, DataTemplate, DataSchema, Proxify,
	CountryRegions, InterfaceController and the Client script. They're the framework around it.

	1327 countable lines here, 1735 in the whole system.
]]

-- ======================== START: ReplicatedStorage.Shared.MemoryConfig.RankedConfig (ModuleScript) ========================
--!strict
return {
	Queue = {
		-- default: how long before the player is told no match was found.
		-- non_region: after this, a player can be matched outside their region.
		-- rating_only: after this, the window and win chance checks are skipped and players are grouped by
		-- nearest rating, so nobody sits out the full default while there are people in the queue.
		timeouts = {
			default = 120,
			rating_only = 90,
			non_region = 60,
		},
		-- Max rating gap between two players. rd_factor and volatility_factor widen it for players whose
		-- rating isn't settled yet, a tight window on an unreliable rating only means a longer wait.
		-- Every wait_step seconds it grows by wait_growth, up to max. A fresh queue only takes close matches
		-- and a long wait accepts a wider gap, fairness traded for queue time.
		window = {
			base = 100,
			rd_factor = 1.5,
			volatility_factor = 200,
			wait_step = 30,
			wait_growth = 50,
			max = 800,
		},
		-- Team sizes (1 is 1v1). The client sends this, so the server checks it against this list.
		match_types = { 1, 2, 3 },
		-- Reject a match if either side's Glicko-2 win chance is above this. Catches teams that pass pair by
		-- pair but are lopsided overall.
		max_win_chance = 0.7,
		-- Fallback when the country lookup fails or the country isn't in CountryRegions.
		default_region = "EU",
		-- Seconds the matchmaking lock is held, see claimMatchmaking in Queue.
		lock_time = 5,
		max_retries = 3,
	},
	Matchmaking = {
		-- Sends matched players to the Match place (teleport_place_id). Always skipped in Studio, reserved
		-- servers don't work there.
		teleport_enabled = true,
		teleport_place_id = 97711992389250,
		-- Gives the client time to show MATCH FOUND before the teleport.
		teleport_delay = 10,
		-- Expiry of a match entry in the Matchmaker map.
		timeout = 60,
		max_retries = 3,
	},
	-- Starting values are the ones from Glickman's paper.
	Rating = {
		default_rating = 1500,
		default_rd = 350,
		default_volatility = 0.06,
		-- Limits how fast volatility can change. The paper suggests 0.3 to 1.2.
		tau = 0.5,
		-- One rating period is a week. RD grows back for each period away, see decayRD.
		period_length = 604800,
	},
}
-- ======================== END: ReplicatedStorage.Shared.MemoryConfig.RankedConfig ========================

-- ======================== START: ReplicatedStorage.Shared.MemoryConfig (ModuleScript) ========================
--!strict
--//Modules
-- Required directly instead of looping over script:GetChildren() like before, so strict mode keeps the table
-- types.
local RankedConfig = require(script.RankedConfig)

local options = {
	Queue = RankedConfig.Queue,
	Matchmaking = RankedConfig.Matchmaking,
	Rating = RankedConfig.Rating,
}

return options
-- ======================== END: ReplicatedStorage.Shared.MemoryConfig ========================

-- ======================== START: ReplicatedStorage.Shared.PacketInfo (ModuleScript) ========================
--!strict
--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local Packet = require(ReplicatedStorage.Packages.Packet)
local RankedNetwork = require(script.RankedNetwork)

local info = {
	Memory = {
		-- Map name and contents to every client, for the monitoring menu. It was named "UpdatePacket", same
		-- as the old data packet, and Packet names have to be unique. The data packets were removed since
		-- matchmaking never used them.
		UpdatePacket = Packet("MemoryUpdatePacket", Packet.String, Packet.Any),
	},
	RankedSystem = RankedNetwork.RankedSystem,
}

return info
-- ======================== END: ReplicatedStorage.Shared.PacketInfo ========================

-- ======================== START: ReplicatedStorage.Shared.PacketInfo.RankedNetwork (ModuleScript) ========================
--!strict
--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local Packet = require(ReplicatedStorage.Packages.Packet)
local MemoryConfig = require(ReplicatedStorage.Shared.MemoryConfig)

local info = {
	RankedSystem = {
		-- Answers with { success, result }. Was NumberU4, but in Packet that's a pair of 4 bit numbers, not a
		-- single number.
		EnterQueue = Packet("EnterQueue", Packet.NumberU8):Response(Packet.Any),
		LeaveQueue = Packet("LeaveQueue"),
	},
}

-- The server can hold this request for the whole queue time, so the client timeout (Packet defaults to 10s)
-- has to be longer. The extra 10s covers MemoryStore retries.
info.RankedSystem.EnterQueue.ResponseTimeout = MemoryConfig.Queue.timeouts.default + 10

return info
-- ======================== END: ReplicatedStorage.Shared.PacketInfo.RankedNetwork ========================

-- ======================== START: ServerScriptService.Common.Glicko2 (ModuleScript) ========================
--!strict
--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local MemoryConfig = require(ReplicatedStorage.Shared.MemoryConfig)

--//Variables
local Glicko2 = {}
-- Glicko-2 works on its own scale: (rating - 1500) / 173.7178, where 173.7178 is 400 / ln(10).
local SCALE = 173.7178
local CONVERGENCE = 0.000001

--//Types
-- Same field names as the saved data, so profiles and queue entries can be passed in as they are.
export type rating_Type = {
	Rating: number,
	RD: number,
	Volatility: number,
}
-- score: 1 win, 0.5 draw, 0 loss.
export type result_Type = {
	opponent: rating_Type,
	score: number,
}

--//Functions
local function toGlicko2(rating: number, rd: number): (number, number)
	return (rating - MemoryConfig.Rating.default_rating) / SCALE, rd / SCALE
end

local function fromGlicko2(mu: number, phi: number): (number, number)
	return mu * SCALE + MemoryConfig.Rating.default_rating, phi * SCALE
end

-- Down-weights results against opponents with a high RD.
local function g(phi: number): number
	return 1 / math.sqrt(1 + 3 * phi ^ 2 / math.pi ^ 2)
end

-- Chance that mu beats opponentMu.
local function expected(mu: number, opponentMu: number, opponentPhi: number): number
	return 1 / (1 + math.exp(-g(opponentPhi) * (mu - opponentMu)))
end

-- Step 5 of the paper, solved with the Illinois method. It always converges, a plain Newton search can
-- diverge here.
local function newVolatility(sigma: number, phi: number, variance: number, delta: number): number
	local tau = MemoryConfig.Rating.tau
	local logSigma = math.log(sigma ^ 2)

	local function f(x: number): number
		local ex = math.exp(x)
		local top = ex * (delta ^ 2 - phi ^ 2 - variance - ex)
		local bottom = 2 * (phi ^ 2 + variance + ex) ^ 2
		return top / bottom - (x - logSigma) / tau ^ 2
	end

	local lower = logSigma
	local upper: number
	if delta ^ 2 > phi ^ 2 + variance then
		upper = math.log(delta ^ 2 - phi ^ 2 - variance)
	else
		local k = 1
		while f(logSigma - k * tau) < 0 do
			k += 1
		end
		upper = logSigma - k * tau
	end

	local fLower, fUpper = f(lower), f(upper)
	-- Halving fLower when the same end is kept is the Illinois part, it stops the search stalling on one
	-- side.
	while math.abs(upper - lower) > CONVERGENCE do
		local middle = lower + (lower - upper) * fLower / (fUpper - fLower)
		local fMiddle = f(middle)
		if fMiddle * fUpper <= 0 then
			lower, fLower = upper, fUpper
		else
			fLower /= 2
		end
		upper, fUpper = middle, fMiddle
	end

	return math.exp(lower / 2)
end

-- One rating period for one player. Not called yet since there are no match results.
function Glicko2.update(player: rating_Type, results: { result_Type }): rating_Type
	local mu, phi = toGlicko2(player.Rating, player.RD)
	local sigma = player.Volatility

	-- No games: only RD grows (step 6 on its own).
	if #results == 0 then
		local _, rd = fromGlicko2(mu, math.sqrt(phi ^ 2 + sigma ^ 2))
		return { Rating = player.Rating, RD = math.min(rd, MemoryConfig.Rating.default_rd), Volatility = sigma }
	end

	-- Steps 3 and 4. variance is how much the games told us, delta is how far the results were from expected.
	local varianceInverse = 0
	local scoreSum = 0
	for _, result in pairs(results) do
		local opponentMu, opponentPhi = toGlicko2(result.opponent.Rating, result.opponent.RD)
		local chance = expected(mu, opponentMu, opponentPhi)
		varianceInverse += g(opponentPhi) ^ 2 * chance * (1 - chance)
		scoreSum += g(opponentPhi) * (result.score - chance)
	end
	local variance = 1 / varianceInverse
	local delta = variance * scoreSum

	local newSigma = newVolatility(sigma, phi, variance, delta)
	-- Steps 6 to 8.
	local phiStar = math.sqrt(phi ^ 2 + newSigma ^ 2)
	local newPhi = 1 / math.sqrt(1 / phiStar ^ 2 + 1 / variance)
	local newMu = mu + newPhi ^ 2 * scoreSum

	local rating, rd = fromGlicko2(newMu, newPhi)
	return { Rating = rating, RD = math.min(rd, MemoryConfig.Rating.default_rd), Volatility = newSigma }
end

-- Step 6 over several periods, for players coming back after time away. Capped at 350 so it never gets worse
-- than a new player.
function Glicko2.decay(player: rating_Type, periods: number): number
	local _, phi = toGlicko2(player.Rating, player.RD)
	local _, rd = fromGlicko2(0, math.sqrt(phi ^ 2 + periods * player.Volatility ^ 2))
	return math.min(rd, MemoryConfig.Rating.default_rd)
end

-- Collapses a team into one opponent so team games can use the 1v1 formulas. RD is the root mean square since
-- uncertainty adds up in squares, a plain average would understate it.
function Glicko2.composite(players: { rating_Type }): rating_Type
	local rating, rdSquared, volatility = 0, 0, 0
	for _, player in pairs(players) do
		rating += player.Rating
		rdSquared += player.RD ^ 2
		volatility += player.Volatility
	end
	return {
		Rating = rating / #players,
		RD = math.sqrt(rdSquared / #players),
		Volatility = volatility / #players,
	}
end

-- Both RDs are combined, so two uncertain teams come out closer to 50%.
function Glicko2.winChance(teamA: { rating_Type }, teamB: { rating_Type }): number
	local a, b = Glicko2.composite(teamA), Glicko2.composite(teamB)
	local muA, phiA = toGlicko2(a.Rating, a.RD)
	local muB, phiB = toGlicko2(b.Rating, b.RD)
	return expected(muA, muB, math.sqrt(phiA ^ 2 + phiB ^ 2))
end

-- Each player is rated as one game against the other team's composite. Unused for now, same as update.
function Glicko2.updateTeams(teamA: { rating_Type }, teamB: { rating_Type }, scoreA: number): ({ rating_Type }, { rating_Type })
	local compositeA, compositeB = Glicko2.composite(teamA), Glicko2.composite(teamB)
	local newA: { rating_Type }, newB: { rating_Type } = {}, {}
	for i, player in pairs(teamA) do
		newA[i] = Glicko2.update(player, { { opponent = compositeB, score = scoreA } })
	end
	for i, player in pairs(teamB) do
		newB[i] = Glicko2.update(player, { { opponent = compositeA, score = 1 - scoreA } })
	end
	return newA, newB
end

return Glicko2
-- ======================== END: ServerScriptService.Common.Glicko2 ========================

-- ======================== START: ServerScriptService.Services.DataManager.Handler.RankedDataService (ModuleScript) ========================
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
-- Periods can be fractional, so a few days away still raises RD a little. Rating is 0 because decay doesn't
-- use it.
local function decayRD(rd: number, volatility: number, lastActive: number): number
	local periods = math.max(0, os.time() - lastActive) / MemoryConfig.Rating.period_length
	return Glicko2.decay({ Rating = 0, RD = rd, Volatility = volatility }, periods)
end

-- Old profiles stored MMR, which started at 400 in the old template. It's shifted onto the 1500 scale and the
-- key is removed, so this runs once per player.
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
-- DataManager calls this once the profile is loaded. The old PlayerAdded connection in init could run before
-- the profile existed.
function handler.onProfileLoaded(self: handler_Type, player: Player, playerData: DataComponent.manager_Type)
	local data = playerData:getProfile().Data

	migrateRating(playerData, data)
	playerData:update("RD", function(oldRD: number): number
		return decayRD(oldRD, data.Volatility, data.LastActive)
	end)
	-- Next decay counts from here.
	playerData:set("LastActive", os.time())
end

--- Function that returns the whole metatable
function handler.getInstance(): handler_Type
	return handler.Instance
end

return handler
-- ======================== END: ServerScriptService.Services.DataManager.Handler.RankedDataService ========================

-- ======================== START: ServerScriptService.Services.MemoryManager (ModuleScript) ========================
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
-- What handlers get as self.map: the sorted map methods plus the polling state.
export type map_Type = {
	Name: string,
	OnMemoryUpdate: any,
	WaitTime: number,
	NextPoll: number,
	Busy: boolean,
	SetAsync: (self: map_Type, key: string | number, value: any, expiration: number, sortKey: (string | number)?) -> boolean,
	UpdateAsync: (self: map_Type, key: string | number, transformFunction: (any, any) -> any, expiration: number) -> any,
	RemoveAsync: (self: map_Type, key: string | number) -> (),
	GetRangeAsync: (self: map_Type, direction: Enum.SortDirection, count: number) -> memory_Type,
}
export type class_Type = {
	handlers: { [string]: any },
	maps: { [string]: map_Type },
}
export type manager_Type = typeof(setmetatable({} :: class_Type, MemoryManager))

--//Functions
-- All writes go through here so handlers never have to publish themselves.
local function proxifyMap(name: string): map_Type
	local map = MemoryStoreService:GetSortedMap(name)
	local lastPublish = 0

	-- Pings the other servers so they read now instead of on their next poll. Throttled to 0.2s because of
	-- the MessagingService publish limit, a burst of writes (like removing a whole group) only needs one
	-- ping.
	-- Runs after the write. It used to run before it, so another server could read the map before the change
	-- landed.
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
	-- Polling state. Busy stops overlapping reads.
	proxy.WaitTime = 1
	proxy.NextPoll = 0
	proxy.Busy = false

	-- MemoryStore keys have to be strings and UserIds come in as numbers.
	function proxy.SetAsync(_: map_Type, key: string | number, value: any, expiration: number, sortKey: (string | number)?): boolean
		local result = map:SetAsync(tostring(key), value, expiration, sortKey)
		publishHelper()
		return result
	end

	function proxy.UpdateAsync(_: map_Type, key: string | number, transformFunction: (any, any) -> any, expiration: number): any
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

-- Called by the poll loop and by MessagingService pings. Without Busy, a ping that lands mid-poll would start
-- a second read and the same data would be matched twice.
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
			-- Adaptive polling: every 0.5s while a map has entries, backing off by 0.25s per empty read up to
			-- 5s, so idle servers don't spend MemoryStore requests on an empty queue. Pings from other
			-- servers still wake it straight away.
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
	-- Each handler gets a map named after its module, so "Queue" and "Matchmaker".
	handler.map = self:addMap(name)

	self.handlers[name] = handler
end

--- Function to add an individual map to the system
--- @param name The name of the created map
function MemoryManager.addMap(self: manager_Type, name: string): map_Type
	local map = proxifyMap(name)

	self.maps[name] = map

	local success, result = pcall(function()
		-- pcalled, if subscribing fails the map still works off polling.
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
	-- Was script.Handlers, but the folder is Handler, so no handler ever loaded.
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
-- ======================== END: ServerScriptService.Services.MemoryManager ========================

-- ======================== START: ServerScriptService.Services.MemoryManager.Handler.Queue (ModuleScript) ========================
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
-- Ratings are copied in at join so matching never needs profiles, which other servers couldn't read anyway.
export type entry_Type = {
	Type: number,
	Region: string,
	Rating: number,
	RD: number,
	Volatility: number,
	JoinTime: number,
}
-- key is the UserId as a string.
export type memoryEntry_Type = {
	key: string,
	value: entry_Type,
}
export type matchPlayer_Type = {
	ID: number,
	Info: entry_Type,
}
-- regions feeds the first pass, everyone feeds the fallback passes.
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
-- MemoryStore calls fail now and then (throttling, short outages), so these retry with a growing wait instead
-- of dropping the player on one bad request.
local function safeUpdate(map: MemoryManager.map_Type, key: number | string, transform: (any) -> any, expiration: number): any
	for i = 1, MemoryConfig.Queue.max_retries do
		local success, result = pcall(function(): any
			return map:UpdateAsync(key, transform, expiration)
		end)
		if success then
			return result
		end
		warn(`UpdateAsync attempt {i} failed:`, result)
		task.wait(0.5 * i)
	end
	return nil
end

local function safeRemove(map: MemoryManager.map_Type, key: number | string): boolean
	for i = 1, MemoryConfig.Queue.max_retries do
		local success, result = pcall(function()
			map:RemoveAsync(key)
		end)
		if success then
			return true
		end
		warn(`RemoveAsync attempt {i} failed:`, result)
		task.wait(0.5 * i)
	end
	return false
end

-- Every server reads the same Queue map. Without a lock each one would group the same players at the same
-- time and put one player in several matches.
-- The server whose JobId is in "leader" keeps the lock while it keeps renewing within lock_time. Any other
-- server returns nil, which cancels the update, and skips matching. If the leader shuts down the key expires
-- and another server takes over.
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

-- Region only decides who gets tried first, so a failed lookup falls back to default_region instead of
-- blocking the join.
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

-- Starts at base and widens with RD and volatility, since those ratings aren't reliable yet and holding them
-- to a tight window only makes them wait.
-- It also widens with time in the queue. A perfect match that never shows up is worse than a decent one now,
-- so the longer someone waits the wider the gap we accept, capped at max.
local function getMatchWindow(playerData: entry_Type): number
	local window = MemoryConfig.Queue.window
	local waited = math.floor((os.time() - playerData.JoinTime) / window.wait_step)
	local size = window.base
		+ playerData.RD * window.rd_factor
		+ playerData.Volatility * window.volatility_factor
		+ waited * window.wait_growth
	return math.min(size, window.max)
end

-- Snake order (A B B A A B) on a rating-sorted group gives closer team averages than top half against bottom
-- half.
local function splitTeams(players: { memoryEntry_Type }): ({ Glicko2.rating_Type }, { Glicko2.rating_Type })
	local teamA: { Glicko2.rating_Type }, teamB: { Glicko2.rating_Type } = {}, {}
	for i, player in ipairs(players) do
		local rating = {
			Rating = player.value.Rating,
			RD = player.value.RD,
			Volatility = player.value.Volatility,
		}
		if i % 4 == 1 or i % 4 == 0 then
			table.insert(teamA, rating)
		else
			table.insert(teamB, rating)
		end
	end
	return teamA, teamB
end

-- Every pair has to fit the smaller of their two windows, so someone who just joined isn't pulled into a wide
-- gap because the other player waited a long time. Then the teams as a whole go through the win chance check.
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

-- One long waiter is enough to open a fallback pass for their group.
local function hasWaited(players: { memoryEntry_Type }, seconds: number): boolean
	for _, player in pairs(players) do
		if os.time() - player.value.JoinTime > seconds then
			return true
		end
	end
	return false
end

-- The pool is sorted by rating, so each candidate group is a run of neighbours, the closest ratings
-- available. A passing group is taken and skipped past, otherwise the window moves by one. matched is shared
-- between passes so earlier picks are skipped.
local function findGroups(pool: { memoryEntry_Type }, size: number, matched: { [string]: boolean }, check: ({ memoryEntry_Type }) -> boolean): { { memoryEntry_Type } }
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

		-- Bucketed by match size (team size times 2), then by region.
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

			-- Pass 1: same region, full rating checks.
			for _, regionQueue in pairs(bucket.regions) do
				for _, group in pairs(findGroups(regionQueue, size, matched, isGoodMatch)) do
					table.insert(groups, group)
				end
			end

			-- Pass 2: past non_region, any region, still with the rating checks.
			local crossRegion = findGroups(bucket.everyone, size, matched, function(group: { memoryEntry_Type }): boolean
				return hasWaited(group, timeouts.non_region) and isGoodMatch(group)
			end)
			for _, group in pairs(crossRegion) do
				table.insert(groups, group)
			end

			-- Pass 3: past rating_only, nearest rating with no window or win chance check. Better than timing
			-- out with nobody.
			local ratingOnly = findGroups(bucket.everyone, size, matched, function(group: { memoryEntry_Type }): boolean
				return hasWaited(group, timeouts.rating_only)
			end)
			for _, group in pairs(ratingOnly) do
				table.insert(groups, group)
			end
		end

		for _, group in pairs(groups) do
			local info: { matchPlayer_Type } = {}
			for _, entry in pairs(group) do
				table.insert(info, {
					ID = tonumber(entry.key) :: number,
					Info = entry.value,
				})
			end

			for _, player in pairs(info) do
				-- Out of the queue first so the next read can't group them again while the match is being
				-- made.
				safeRemove(self.map, player.ID)
			end

			task.spawn(function()
				local matchmaker = self.manager.handlers["Matchmaker"]
				-- Fails if the server reservation or the match write fails.
				if matchmaker:matchPlayers(info) then
					return
				end

				for _, player in pairs(info) do
					-- On failure, requeue with the time they had left instead of a fresh timer. current or
					-- player.Info keeps an entry that's already there. Out of time or write failed: fire the
					-- signal empty so the client gets no match.
					local remaining = timeouts.default - (os.time() - player.Info.JoinTime)
					local requeued = remaining > 0 and safeUpdate(self.map, player.ID, function(current: entry_Type?): entry_Type?
						return current or player.Info
					end, remaining)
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

	-- Answers once with { success, result }, when the player is matched, leaves or times out. The client
	-- waits on one answer instead of listening to several events.
	EnterQueue.OnServerInvoke = function(player: Player, queueType: number): { any }
		local matchmaker = self.manager.handlers["Matchmaker"]
		local playerData = DataComponent.getInstance(player)

		-- queueType comes from the client. No data means the profile hasn't loaded yet.
		if not playerData or not table.find(MemoryConfig.Queue.match_types, queueType) then
			return { false, "Invalid queue request" }
		end
		-- A signal means there's already an open request.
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

		-- Registered before the entry is written, so a match found straight away has somewhere to go.
		local onMatchFound = matchmaker:registerPlayer(player.UserId)
		local success, result = Promise.new(function(resolve: (any) -> (), reject: (any) -> ())
			-- current or template, so a retry doesn't overwrite an entry that already made it in.
			local addedToQueue = safeUpdate(self.map, player.UserId, function(current: entry_Type?): entry_Type?
				return current or memoryTemplate
			end, timeouts.default)

			if not addedToQueue then
				reject("Failed to join the queue")
				return
			end

			-- The entry expires after the same time but expiry can lag, so it's removed here as well.
			local timeout = task.delay(timeouts.default, function()
				safeRemove(self.map, player.UserId)
				reject("Queue timed out")
			end)
			-- Fired empty when the player left or their match failed.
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

	-- Shared by the cancel button and PlayerRemoving. Firing the signal empty ends the open request above.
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
-- ======================== END: ServerScriptService.Services.MemoryManager.Handler.Queue ========================

-- ======================== START: ServerScriptService.Services.MemoryManager.Handler.Matchmaker (ModuleScript) ========================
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
local MemoryConfig = require(ReplicatedStorage.Shared.MemoryConfig)
local Queue = require(script.Parent.Queue)

--//Variables
-- ReserveServerAsync errors in Studio, so teleporting is always off there.
local canTeleport = MemoryConfig.Matchmaking.teleport_enabled and not RunService:IsStudio()
local handler = {}
handler.__index = handler
handler.Instance = nil :: any

--//Types
-- Completion counts hand-offs so the entry can be removed once everyone has gone.
export type match_Type = {
	Players: { Queue.matchPlayer_Type },
	Completion: {
		PlayerCount: number,
		Teleported: number,
	},
	ReservedCode: string?,
	EntryTime: number,
}
export type class_Type = {
	manager: any,
	map: MemoryManager.map_Type,
	signals: { [number]: any },
	-- Matches already announced on this server, see init.
	notified: { [string]: boolean },
}
export type handler_Type = typeof(setmetatable({} :: class_Type, handler))

--//Functions
local function safeUpdate(map: MemoryManager.map_Type, key: number | string, transform: (any) -> any, expiration: number): any
	for i = 1, MemoryConfig.Matchmaking.max_retries do
		local success, result = pcall(function(): any
			return map:UpdateAsync(key, transform, expiration)
		end)
		if success then
			return result
		end
		warn(`UpdateAsync attempt {i} failed:`, result)
		task.wait(0.5 * i)
	end
	return nil
end

local function safeRemove(map: MemoryManager.map_Type, key: number | string): boolean
	for i = 1, MemoryConfig.Matchmaking.max_retries do
		local success, result = pcall(function()
			map:RemoveAsync(key)
		end)
		if success then
			return true
		end
		warn(`RemoveAsync attempt {i} failed:`, result)
		task.wait(0.5 * i)
	end
	return false
end

-- Web call, retried the same way as the MemoryStore ones.
local function reserveServer(): string?
	for i = 1, MemoryConfig.Matchmaking.max_retries do
		local success, result = pcall(function(): string
			return TeleportService:ReserveServerAsync(MemoryConfig.Matchmaking.teleport_place_id)
		end)
		if success then
			return result
		end
		warn(`ReserveServerAsync attempt {i} failed:`, result)
		task.wait(0.5 * i)
	end
	return nil
end

-- Each server teleports its own players, a match can span several servers.
local function teleportPlayer(player: Player, reservedCode: string): boolean
	local options = Instance.new("TeleportOptions")
	options.ReservedServerAccessCode = reservedCode

	local success, result = pcall(function()
		return TeleportService:TeleportAsync(MemoryConfig.Matchmaking.teleport_place_id, { player }, options)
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
	-- Runs on every server. Only the lock holder forms matches, but the players can be anywhere.
	self.map.OnMemoryUpdate:Connect(function(memory: { { key: string, value: match_Type } })
		local live = {}
		for _, entry in pairs(memory) do
			local key, match = entry.key, entry.value
			local remaining = math.max(1, MemoryConfig.Matchmaking.timeout - (os.time() - match.EntryTime))

			if match.Completion.Teleported >= match.Completion.PlayerCount then
				safeRemove(self.map, key)
				continue
			end

			live[key] = true
			-- Each read returns the same matches. Without this every read fired the signals again and queued
			-- another teleport, and a match that hadn't cleared yet grabbed the same player's next queue
			-- request (found in a playtest). Now each match is handled once per server.
			if self.notified[key] then
				continue
			end
			self.notified[key] = true

			for _, player in pairs(match.Players) do
				local playerInstance = Players:GetPlayerByUserId(player.ID)
				local signal = self.signals[player.ID]
				if not playerInstance or not signal then
					continue
				end

				-- Ends the player's open EnterQueue request.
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

		-- Forget matches that left the map so this doesn't keep growing.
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
	-- Reserve before writing the match. If it fails nothing is written and Queue puts the players back, the
	-- other way round they'd be told they have a match with nowhere to go. The code in the entry also sends
	-- every server's players to the same place.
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

	local memoryTemplate: match_Type = {
		Players = players,
		Completion = {
			PlayerCount = #players,
			Teleported = 0,
		},
		ReservedCode = reservedCode,
		EntryTime = os.time(),
	}
	-- Sorted so join order doesn't matter, and timed so the same players matched again later don't land on
	-- their old entry.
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
		-- Destroy, not destroy. The lowercase one doesn't exist on this Signal and errored.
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
-- ======================== END: ServerScriptService.Services.MemoryManager.Handler.Matchmaker ========================

-- ======================== START: ReplicatedStorage.Controllers.MemoryCache (ModuleScript) ========================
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
	-- Keeps the latest copy per map. The signal fires with the data now, it used to fire with nothing and
	-- listeners had to look it up.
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
-- ======================== END: ReplicatedStorage.Controllers.MemoryCache ========================

-- ======================== START: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue (ModuleScript) ========================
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
-- WaitForChild along a dotted path, the HUD may not have replicated yet.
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
	-- All UI lookups live here, so a HUD layout change only touches these paths.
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

	-- The monitoring menu is left visible in StarterGui for editing, so everything is hidden here.
	instances.frames.in_queue.Visible = false
	instances.frames.match_found.Visible = false
	instances.frames.monitoring.menu.Visible = false

	-- Each handler gets its own janitor, added to the main one so destroy cleans up everything.
	QueueHandler.init(self.janitor:Add(Janitor.new()), instances)
	MonitoringHandler.init(self.janitor:Add(Janitor.new()), instances)
	NotificationHandler.init(self.janitor:Add(Janitor.new()), instances)

	-- Activated covers mouse, touch and gamepad.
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
-- ======================== END: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue ========================

-- ======================== START: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Types (ModuleScript) ========================
--!strict
export type entry_Type = {
	key: string,
	value: {
		Type: number,
		Region: string,
		Rating: number,
		RD: number,
		Volatility: number,
		JoinTime: number,
	},
}

-- static columns are filled once when the row is made, the rest update every second.
export type rendermap_Type = {
	static: boolean,
	method: (entry: entry_Type) -> any,
}

export type instances_Type = {
	gui: ScreenGui,
	frames: {
		in_queue: Frame,
		match_found: Frame,
		monitoring: {
			menu: Frame,
			search_box: TextBox,
			scrolling_frame: ScrollingFrame,
		},
	},
	buttons: {
		queue: {
			join: GuiButton,
			cancel: GuiButton,
		},
		monitoring: {
			open: GuiButton,
			close: GuiButton,
		},
	},
}

return {}
-- ======================== END: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Types ========================

-- ======================== START: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Config.QueueConfig (ModuleScript) ========================
--!strict
--//Variables
local config = {}

config.default_type = "1v1"
config._matchTypes = {
	["1v1"] = 1,
	["2v2"] = 2,
	["3v3"] = 3,
} :: { [string]: number }

--//Functions

function config.getMatchTypes(): { [string]: number }
	return config._matchTypes
end

-- Defaults to 1v1. Used to return the whole table.
function config.getMatchType(matchName: string): number
	return config._matchTypes[matchName] or 1
end

return config
-- ======================== END: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Config.QueueConfig ========================

-- ======================== START: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Config.NotificationConfig (ModuleScript) ========================
--!strict
--//Variables
local config = {}

config.notificationTimeout = 10 -- seconds
config.messages = {
	match_found = "MATCH FOUND",
	no_match = "NO MATCH FOUND",
}

return config
-- ======================== END: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Config.NotificationConfig ========================

-- ======================== START: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Config.MonitoringConfig (ModuleScript) ========================
--!strict
--//Services
local Players = game:GetService("Players")

--//Modules
local Types = require(script.Parent.Parent.Types)

--//Variables
local config = {}

-- Keys match the label names in the QueueEntry template.
config._rendermaps = {
	queue = {
		-- Name and thumbnail lookups are web calls, so they're pcalled and fall back to the id.
		Username = {
			static = true,
			method = function(entry: Types.entry_Type): any
				local success, name = pcall(function(): string
					return Players:GetNameFromUserIdAsync(tonumber(entry.key) :: number)
				end)
				return if success then name else entry.key
			end,
		},
		UserID = {
			static = true,
			method = function(entry: Types.entry_Type): any
				return entry.key
			end,
		},
		ImageLabel = {
			static = true,
			method = function(entry: Types.entry_Type): any
				local success, thumbnail = pcall(function(): string
					return Players:GetUserThumbnailAsync(tonumber(entry.key) :: number, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
				end)
				return if success then thumbnail else ""
			end,
		},
		Rating = {
			static = true,
			method = function(entry: Types.entry_Type): any
				return tostring(math.round(entry.value.Rating))
			end,
		},
		RD = {
			static = true,
			method = function(entry: Types.entry_Type): any
				return tostring(math.round(entry.value.RD))
			end,
		},
		Volatility = {
			static = true,
			method = function(entry: Types.entry_Type): any
				return string.format("%.3f", entry.value.Volatility)
			end,
		},
		Region = {
			static = true,
			method = function(entry: Types.entry_Type): any
				return entry.value.Region
			end,
		},
		JoinTime = {
			static = false,
			method = function(entry: Types.entry_Type): any
				return tostring(os.time() - entry.value.JoinTime)
			end,
		},
	},
} :: { [string]: { [string]: Types.rendermap_Type } }

--//Functions

function config.getRendermap(): { [string]: { [string]: Types.rendermap_Type } }
	return config._rendermaps
end

return config
-- ======================== END: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Config.MonitoringConfig ========================

-- ======================== START: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Handlers.QueueHandler (ModuleScript) ========================
--!strict
--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local PacketInfo = require(ReplicatedStorage.Shared.PacketInfo)
local NotificationHandler = require(script.Parent.NotificationHandler)
local NotificationConfig = require(script.Parent.Parent.Config.NotificationConfig)
local Types = require(script.Parent.Parent.Types)

--//Packets
local EnterQueuePacket = PacketInfo.RankedSystem.EnterQueue
local LeaveQueuePacket = PacketInfo.RankedSystem.LeaveQueue

--//Variables
local handler = {}
handler.janitor = nil :: any
handler.instances = (nil :: any) :: Types.instances_Type
handler.queueing = false
-- Bumped on every join and leave. A response carrying an old ticket belongs to a request the player already
-- cancelled, so it's ignored.
handler.ticket = 0

--//Functions
local function stopSearching()
	handler.janitor:Cleanup()
	handler.queueing = false
	handler.instances.frames.in_queue.Visible = false
end

-- Both loops go in the janitor so stopSearching ends them.
local function startSearching(queueName: string)
	local popout = handler.instances.frames.in_queue
	local title = popout:FindFirstChild("Title") :: TextLabel?
	local timer = popout:FindFirstChild("Timer") :: TextLabel?
	local typeLabel = popout:FindFirstChild("Type") :: TextLabel?

	if typeLabel then
		typeLabel.Text = queueName
	end
	popout.Visible = true

	local joinTime = os.clock()
	handler.janitor:Add(task.spawn(function()
		while timer do
			local seconds = math.floor(os.clock() - joinTime)
			timer.Text = string.format("%d:%02d", seconds // 60, seconds % 60)
			task.wait(1)
		end
	end))
	handler.janitor:Add(task.spawn(function()
		local numDot = 1
		while title do
			title.Text = "Searching for players" .. string.rep(".", numDot)
			numDot = numDot % 3 + 1
			task.wait(0.5)
		end
	end))
end

function handler.init(janitor: any, instances: Types.instances_Type)
	handler.janitor = janitor
	handler.instances = instances
end

function handler.joinQueue(queueType: number, queueName: string)
	if handler.queueing then
		return
	end
	handler.queueing = true
	handler.ticket += 1

	local ticket = handler.ticket
	startSearching(queueName)

	-- Yields until matched, left or timed out.
	local response: any = EnterQueuePacket:Fire(queueType)
	-- Cancelled while waiting, leaveQueue already handled the UI.
	if ticket ~= handler.ticket then
		return
	end
	stopSearching()

	if typeof(response) == "table" and response[1] == true then
		NotificationHandler.push(NotificationConfig.messages.match_found)
	else
		NotificationHandler.push(NotificationConfig.messages.no_match)
	end
end

-- Hides the popout right away instead of waiting on the server.
function handler.leaveQueue()
	if not handler.queueing then
		return
	end
	handler.ticket += 1
	stopSearching()
	LeaveQueuePacket:Fire()
end

return handler
-- ======================== END: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Handlers.QueueHandler ========================

-- ======================== START: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Handlers.NotificationHandler (ModuleScript) ========================
--!strict
--//Modules
local NotificationConfig = require(script.Parent.Parent.Config.NotificationConfig)
local Types = require(script.Parent.Parent.Types)

--//Variables
local handler = {}
handler.janitor = nil :: any
handler.instances = (nil :: any) :: Types.instances_Type

--//Functions

function handler.init(janitor: any, instances: Types.instances_Type)
	handler.janitor = janitor
	handler.instances = instances
end

function handler.push(message: string)
	local frame = handler.instances.frames.match_found
	local label = frame:FindFirstChild("Label") :: TextLabel?
	if label then
		label.Text = message
	end
	frame.Visible = true

	-- Added under the "hide" index, so a new message cancels the previous hide timer instead of being hidden
	-- early by it.
	handler.janitor:Add(task.delay(NotificationConfig.notificationTimeout, function()
		frame.Visible = false
	end), nil, "hide")
end

return handler
-- ======================== END: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Handlers.NotificationHandler ========================

-- ======================== START: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Handlers.MonitoringHandler (ModuleScript) ========================
--!strict
--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local MemoryCache = require(ReplicatedStorage.Controllers.MemoryCache)
local MonitoringConfig = require(script.Parent.Parent.Config.MonitoringConfig)
local Types = require(script.Parent.Parent.Types)

--//Variables
-- Was Sample inside the old HUD script.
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

-- Plain find, so symbols typed in the search box aren't read as patterns.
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

-- Existing rows are reused and only joins and leaves change the list. Rebuilding every row on each update
-- would flicker and redo the name and thumbnail lookups.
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
			-- Spawned, the name and thumbnail calls yield.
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

-- Everything goes in the janitor, so closing the menu stops the updates and clears the rows.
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
	-- true: the function itself is the cleanup.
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
-- ======================== END: ReplicatedStorage.Controllers.InterfaceController.Interfaces.RankedQueue.Handlers.MonitoringHandler ========================
