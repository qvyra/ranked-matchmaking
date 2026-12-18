--!strict
--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Modules
local PacketInfo = require(ReplicatedStorage.Shared.PacketInfo)
local NotificationHandler = require(script.Parent.NotificationHandler)
local NotificationConfig = require(script.Parent.Parent.Config.NotificationConfig)
local Types = require(script.Parent.Parent.Types)

--//Packets
local EnterQueuePacket = PacketInfo.RankedSystem.EnterQueue
local LeaveQueuePacket = PacketInfo.RankedSystem.LeaveQueue

--//Variables
local handler = {}
handler.janitor = nil :: any
handler.instances = (nil :: any) :: Types.instances_Type
handler.queueing = false
handler.ticket = 0

--//Functions
local function stopSearching()
	handler.janitor:Cleanup()
	handler.queueing = false
	handler.instances.frames.in_queue.Visible = false
end

local function startSearching(queueName: string)
	local popout = handler.instances.frames.in_queue
	local title = popout:FindFirstChild("Title") :: TextLabel?
	local timer = popout:FindFirstChild("Timer") :: TextLabel?
	local typeLabel = popout:FindFirstChild("Type") :: TextLabel?

	if typeLabel then
		typeLabel.Text = queueName
	end
	popout.Visible = true

	local joinTime = os.clock()
	handler.janitor:Add(task.spawn(function()
		while timer do
			local seconds = math.floor(os.clock() - joinTime)
			timer.Text = string.format("%d:%02d", seconds // 60, seconds % 60)
			task.wait(1)
		end
	end))
	handler.janitor:Add(task.spawn(function()
		local numDot = 1
		while title do
			title.Text = "Searching for players" .. string.rep(".", numDot)
			numDot = numDot % 3 + 1
			task.wait(0.5)
		end
	end))
end

function handler.init(janitor: any, instances: Types.instances_Type)
	handler.janitor = janitor
	handler.instances = instances
end

function handler.joinQueue(queueType: number, queueName: string)
	if handler.queueing then
		return
	end
	handler.queueing = true
	handler.ticket += 1

	local ticket = handler.ticket
	startSearching(queueName)

	local response: any = EnterQueuePacket:Fire(queueType)
	if ticket ~= handler.ticket then
		return
	end
	stopSearching()

	if typeof(response) == "table" and response[1] == true then
		NotificationHandler.push(NotificationConfig.messages.match_found)
	else
		NotificationHandler.push(NotificationConfig.messages.no_match)
	end
end

function handler.leaveQueue()
	if not handler.queueing then
		return
	end
	handler.ticket += 1
	stopSearching()
	LeaveQueuePacket:Fire()
end

return handler
