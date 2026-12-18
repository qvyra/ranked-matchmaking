--!strict
--//Modules
local RankedDataSchema = require(script.RankedDataSchema)

local schema = {
	Rules = RankedDataSchema :: { [string]: { [string]: any } },
}

return schema
