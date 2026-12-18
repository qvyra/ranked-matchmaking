--!strict
--//Services
local ServerScriptService = game:GetService("ServerScriptService")

--//Core
local Core = ServerScriptService.Core

--//Services
local ServiceManagerModule = require(Core.ServiceManager)
local ServiceManager = ServiceManagerModule.new()
ServiceManager:init()
