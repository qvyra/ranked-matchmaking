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

function config.getMatchType(matchName: string): number
	return config._matchTypes[matchName] or 1
end

return config
