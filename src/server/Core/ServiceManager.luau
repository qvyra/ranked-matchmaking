--!strict
--- Service manager to initialize all services on game start

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local Proxify = require(ReplicatedStorage.Shared.Proxify)

--//Variables
local Services = script.Parent.Parent.Services
local ServiceManager = {}
ServiceManager.__index = ServiceManager
ServiceManager.Instance = nil :: any

--//Types
export type class_Type = {
	services: { [string]: any },
}

export type manager_Type = typeof(setmetatable({} :: class_Type, ServiceManager))

--- Function to create a new service manager class that holds and keeps track of all services
function ServiceManager.new(): manager_Type
	local self = setmetatable({} :: class_Type, ServiceManager) :: manager_Type

	self.services = {}

	ServiceManager.Instance = self
	return self
end

--- Function to initialize all services
function ServiceManager.init(self: manager_Type)
	self:loadAllServices()

	for _, service in pairs(self.services) do
		task.spawn(function()
			service:init()
		end)
	end
end

--- Function to get requested service
--- @param name The name of the service
function ServiceManager.getService(self: manager_Type, name: string): any
	return self.services[name]
end

--- Function to add service into the metatable
--- @param name The name of the service
--- @param service The service module to add
function ServiceManager.addService(self: manager_Type, name: string, service: any)
	self.services[name] = service
end

--- Function to load all services
function ServiceManager.loadAllServices(self: manager_Type)
	for _, v in pairs(Services:GetChildren()) do
		if v:IsA("ModuleScript") then
			local serviceModule = (require :: any)(v)

			if type(serviceModule.new) == "function" then
				local serviceInstance = serviceModule.new(self)
				self:addService(v.Name, Proxify(v, serviceInstance))
			else
				self:addService(v.Name, Proxify(v, serviceModule))
			end
		end
	end
end

--- Function that returns the whole metatable
function ServiceManager.getInstance(): manager_Type
	return ServiceManager.Instance
end

return ServiceManager
