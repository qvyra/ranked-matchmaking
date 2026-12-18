--!strict
--//Servies
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local MemoryCache = require(ReplicatedStorage.Controllers.MemoryCache)
local InterfaceController = require(ReplicatedStorage.Controllers.InterfaceController)

--//Controllers
local memoryCache = MemoryCache.new()
memoryCache:init()

local interfaceController = InterfaceController.new()
interfaceController:init()
