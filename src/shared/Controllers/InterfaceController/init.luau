--!strict
--- Systems Interface controller for systems/client synchronisation

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local Proxify = require(ReplicatedStorage.Shared.Proxify)

--//Variables
local InterfaceController = {}
InterfaceController.__index = InterfaceController
InterfaceController.Instance = nil :: any

--//Types
export type class_Type = {
	handlers: { [string]: any },
}
export type controller_Type = typeof(setmetatable({} :: class_Type, InterfaceController))

--- Function to create an interface controller class that holds and keeps track of all systematic handlers
function InterfaceController.new(): controller_Type
	local self = setmetatable({} :: class_Type, InterfaceController)

	self.handlers = {}

	InterfaceController.Instance = self
	return self
end

--- Function to initialize all interface handlers
function InterfaceController.init(self: controller_Type)
	self:loadAllHandlers()

	for _, handler in pairs(self.handlers) do
		if type(handler.init) == "function" then
			task.spawn(function()
				handler:init()
			end)
		end
	end
end

--- Function to get requested interface handler
--- @param name The name of the interface handler
function InterfaceController.getHandler(self: controller_Type, name: string): any
	return self.handlers[name]
end

--- Function to add an interface handler into the metatable
--- @param name The name of the interface handler
--- @param handler The interface handler module to add
function InterfaceController.addHandler(self: controller_Type, name: string, handler: any)
	self.handlers[name] = handler
end

--- Function to load all handlers
function InterfaceController.loadAllHandlers(self: controller_Type)
	for _, v in pairs(script.Interfaces:GetChildren()) do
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
function InterfaceController.getInstance(): controller_Type
	return InterfaceController.Instance
end

return InterfaceController
