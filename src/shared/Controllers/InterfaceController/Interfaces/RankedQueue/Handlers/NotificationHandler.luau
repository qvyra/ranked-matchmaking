--!strict
--//Modules
local NotificationConfig = require(script.Parent.Parent.Config.NotificationConfig)
local Types = require(script.Parent.Parent.Types)

--//Variables
local handler = {}
handler.janitor = nil :: any
handler.instances = (nil :: any) :: Types.instances_Type

--//Functions

function handler.init(janitor: any, instances: Types.instances_Type)
	handler.janitor = janitor
	handler.instances = instances
end

function handler.push(message: string)
	local frame = handler.instances.frames.match_found
	local label = frame:FindFirstChild("Label") :: TextLabel?
	if label then
		label.Text = message
	end
	frame.Visible = true

	handler.janitor:Add(task.delay(NotificationConfig.notificationTimeout, function()
		frame.Visible = false
	end), nil, "hide")
end

return handler
