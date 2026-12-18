--!strict
--- Data manager to initialize all dataHandlers on game start

--//Serives
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")

--//Modules
local DataComponent = require(ServerScriptService.Components.DataComponent)
local ProfileModule = require(ServerScriptService.Libraries.ProfileStore) :: any
local dataTemplate = require(ServerScriptService.Common.DataTemplate)
local DataSchema = require(ReplicatedStorage.Shared.DataSchema)
local Proxify = require(ReplicatedStorage.Shared.Proxify)

--//Variables
local ProfileStore = ProfileModule.New("GUI_Data1", dataTemplate)
local kickMessage = "Data error. Please rejoin"
local DataManager = {}
DataManager.__index = DataManager
DataManager.Instance = nil :: any

--//Types
export type class_Type = {
	handlers: { [string]: any },
}
export type manager_Type = typeof(setmetatable({} :: class_Type, DataManager))

--//Functions
local function updateLeaderstats(leaderstats: Folder, schema: { [string]: { [string]: any } }, data: { [string]: any })
	for key, rules in pairs(schema) do
		if not rules.leaderstat then
			continue
		end

		local value = leaderstats:FindFirstChild(key) :: NumberValue?
		if not value then
			local newValue = Instance.new("NumberValue")
			newValue.Name = key
			newValue.Parent = leaderstats
			value = newValue
		end
		if value then
			value.Value = math.round(data[key] or 0)
		end
	end
end

local function proxifyProfile(player: Player, profile: any): any
	local dataProxy = setmetatable({}, {
		__index = profile.Data,
		__newindex = function(_: any, key: string, value: any)
			profile.Data[key] = value

			local leaderstats = player:FindFirstChild("leaderstats")
			if leaderstats then
				updateLeaderstats(leaderstats :: Folder, DataSchema.Rules, profile.Data)
			end
		end,
	})

	return setmetatable({}, {
		__index = function(_: any, key: string): any
			if key == "Data" then
				return dataProxy
			end
			return profile[key]
		end,
		__newindex = function(_: any, key: string, value: any)
			profile[key] = value
		end,
	})
end

local function playerAdded(self: manager_Type, player: Player)
	local profile = ProfileStore:StartSessionAsync(`Player_{player.UserId}`, {
		Cancel = function(): boolean
			return player.Parent ~= Players
		end,
	})
	if not profile then
		player:Kick(kickMessage)
		return
	end

	profile:AddUserId(player.UserId)
	profile:Reconcile()

	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"
	leaderstats.Parent = player
	updateLeaderstats(leaderstats, DataSchema.Rules, profile.Data)

	local playerData = DataComponent.create(player, proxifyProfile(player, profile))
	profile.OnSessionEnd:Connect(function()
		playerData:destroy()
		player:Kick(kickMessage)
	end)

	if not player:IsDescendantOf(Players) then
		profile:EndSession()
		return
	end

	for _, dataHandler in pairs(self.handlers) do
		if type(dataHandler.onProfileLoaded) == "function" then
			task.spawn(function()
				dataHandler:onProfileLoaded(player, playerData)
			end)
		end
	end
end

--- Function to create a new data manager class that holds and keeps track of all data handlers
function DataManager.new(): manager_Type
	local self = setmetatable({} :: class_Type, DataManager) :: manager_Type

	self.handlers = {}

	DataManager.Instance = self
	return self
end

--- Function to initialize all data handlers
function DataManager.init(self: manager_Type)
	self:loadAllHandlers()

	for _, dataHandler in pairs(self.handlers) do
		if type(dataHandler.init) == "function" then
			task.spawn(function()
				dataHandler:init()
			end)
		end
	end

	for _, player in Players:GetPlayers() do
		task.spawn(playerAdded, self, player)
	end
	Players.PlayerAdded:Connect(function(player: Player)
		playerAdded(self, player)
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		local playerData = DataComponent.getInstance(player)
		if playerData then
			playerData:getProfile():EndSession()
		end
	end)
end

--- Function to get requested data handler
--- @param name The name of the data handler
function DataManager.getHandler(self: manager_Type, name: string): any
	return self.handlers[name]
end

--- Function to add data handler into the metatable
--- @param name The name of the data handler
--- @param dataHandler The data handler module to add
function DataManager.addHandler(self: manager_Type, name: string, handler: any)
	self.handlers[name] = handler
end

--- Function to load all data handlers
function DataManager.loadAllHandlers(self: manager_Type)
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
function DataManager.getInstance(): manager_Type
	return DataManager.Instance
end

return DataManager
