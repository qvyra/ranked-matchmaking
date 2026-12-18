--!strict
--- Retry helper

--//Functions
local function retry<T>(label: string, attempts: number, fn: () -> T): T?
	for i = 1, attempts do
		local success, result = pcall(fn)
		if success then
			return result
		end
		warn(`{label} attempt {i} failed:`, result)
		task.wait(0.5 * i)
	end
	return nil
end

return retry
