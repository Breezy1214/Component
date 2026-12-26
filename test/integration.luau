--[[
	Checks Component with BaseComponent and RemoteComponent. Needs a running Roblox server
	and client: call `startServer` on the server, then `runClient` with the same tag on a
	client, then `finishServer`.
]]

local Integration = {}

local function expect(actual: any, expected: any, label: string)
	if actual ~= expected then
		error(`{label}: expected {expected}, got {actual}`, 2)
	end
end

function Integration.startServer(Component: any, BaseComponent: any, RemoteComponent: any, tag: string): any
	local class = Component.new({ Tag = tag, Extensions = { BaseComponent, RemoteComponent } })
	class.Client = {
		Greeting = RemoteComponent.createProperty("hello"),
		Pinged = RemoteComponent.createEvent(),
	}

	local state = { class = class, cleaned = 0, destroyed = 0, attribute = nil :: any, instance = nil :: any }

	function class.Client:Ping(player: Player, value: number): number
		self.Pinged:Fire(player, value * 10)
		return value + 1
	end

	function class:Construct()
		self:AddTask(function()
			state.cleaned += 1
		end)
		self:ConnectSignal("Destroyed", function()
			state.destroyed += 1
		end)
		self:ObserveAttribute("Speed", function(speed)
			state.attribute = speed
		end)
	end

	local instance = Instance.new("Folder")
	instance.Name = tag
	instance:SetAttribute("Speed", 5)
	instance:AddTag(tag)
	instance.Parent = workspace
	state.instance = instance

	return state
end

function Integration.runClient(Component: any, BaseComponent: any, RemoteComponent: any, tag: string)
	local class = Component.new({ Tag = tag, Extensions = { BaseComponent, RemoteComponent } })
	local cleaned = 0
	local pinged: number? = nil
	function class:Start()
		self:AddTask(function()
			cleaned += 1
		end)
		self:AddTask(self.Server.Pinged:Connect(function(value)
			pinged = value
		end))
	end

	local instance = workspace:WaitForChild(tag, 10)
	local component = class:WaitForInstance(instance, 10):expect()
	expect(component.Server:Ping(4):expect(), 5, "remote method result")
	task.wait(0.3)
	expect(pinged, 40, "remote event value")
	expect(component.Server.Greeting:Get(), "hello", "remote property")

	class:Destroy()
	task.wait()
	expect(cleaned, 1, "client tasks cleaned")
	expect(component:IsDestroyed(), true, "client component destroyed")
end

function Integration.finishServer(state: any)
	local component = state.class:FromInstance(state.instance)
	expect(state.attribute, 5, "attribute before")
	state.instance:SetAttribute("Speed", 9)
	task.wait()
	expect(state.attribute, 9, "attribute after a change")

	state.instance:Destroy()
	task.wait()
	task.wait()
	expect(state.cleaned, 1, "server tasks cleaned")
	expect(state.destroyed, 1, "Destroyed fired")
	expect(component:IsDestroyed(), true, "server component destroyed")
	expect(#state.class:GetAll(), 0, "server components left")
	state.class:Destroy()
end

return Integration
