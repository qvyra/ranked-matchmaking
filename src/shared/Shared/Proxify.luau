--!strict
return function(moduleScript: ModuleScript, required: { [any]: any }): any
	local proxy = {}
	local metaTable = {
		__index = function(_: any, key: any): any
			local requiredValue = required[key]
			if requiredValue ~= nil then
				if type(requiredValue) == "function" then
					return function(self: any, ...: any): ...any
						if self == proxy then
							return requiredValue(required, ...)
						end
						return requiredValue(self, ...)
					end
				end
				return requiredValue
			end
			local success, instanceValue = pcall(function(): any
				return (moduleScript :: any)[key]
			end)
			if success then
				return instanceValue
			end

			return nil
		end,

		__newindex = function(_: any, key: any, value: any)
			required[key] = value
		end,
		__tostring = function(): string
			return moduleScript.Name
		end,
		__metatable = "locked",
	}
	setmetatable(proxy, metaTable)
	return proxy
end
