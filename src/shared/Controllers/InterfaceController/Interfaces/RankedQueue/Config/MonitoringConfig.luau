--!strict
--//Services
local Players = game:GetService("Players")

--//Modules
local Types = require(script.Parent.Parent.Types)

--//Variables
local config = {}

config._rendermaps = {
	queue = {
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
