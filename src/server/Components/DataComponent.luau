--!strict
--- Data manager to initialize all dataHandlers on game start

--//Variables
local DataComponent = {}
DataComponent.__index = DataComponent
DataComponent.Instances = {} :: { [Player]: any }

--//Types
export type component_Type = {
	profile: any,
	player: Player,
}
export type manager_Type = typeof(setmetatable({} :: component_Type, DataComponent))

--//Functions
local function getPath(t: { [string]: any }, keys: string | { string }): ({ [string]: any }?, string)
	local path = if type(keys) == "table" then table.clone(keys) else string.split(keys, ".")
	local excess = table.remove(path) :: string

	local current = t
	for _, k in ipairs(path) do
		if type(current[k]) ~= "table" then
			return nil, excess
		end
		current = current[k]
	end

	return current, excess
end

--- Function to create a new Data component class for single profile reference
--- @param player Player The instance of the player
--- @param profile any The profile object of the player
function DataComponent.create(player: Player, profile: any): manager_Type
	local self = setmetatable({} :: component_Type, DataComponent) :: manager_Type

	self.profile = profile
	self.player = player

	DataComponent.Instances[player] = self
	return self
end

--- Function to destroy pre-existing data componenet
function DataComponent.destroy(self: manager_Type)
	DataComponent.Instances[self.player] = nil
end

--- Function to get the profile from the component
function DataComponent.getProfile(self: manager_Type): any
	assert(self.profile, `No profile found for: {self.player.UserId}`)
	return self.profile
end

--- function to set specific data given the key and value
--- @param key string|{string} The index path of the value
--- @param value any The value to set to the given key path
function DataComponent.set(self: manager_Type, key: string | { string }, value: any)
	local parent, excess = getPath(self.profile.Data, key)
	if parent and parent[excess] ~= nil then
		parent[excess] = value
	end
end

--- function to set or to append new data
--- @param key string|{string} The index path of the value
--- @param callback The function to update the old data
function DataComponent.update(self: manager_Type, key: string | { string }, callback: (any) -> any)
	local parent, excess = getPath(self.profile.Data, key)
	if parent and parent[excess] ~= nil then
		parent[excess] = callback(parent[excess])
	end
end

--- function that returns the whole metatable
function DataComponent.getInstance(player: Player): manager_Type?
	return DataComponent.Instances[player]
end

return DataComponent
