--[[
	Runs against any build of Component, in Lune or in Studio.

	`regression` cases describe behaviour that must match raild3x/component 0.2.0.
	`fix` cases describe what this fork changed, and are expected to fail on 0.2.0.
]]

local RunService = game:GetService("RunService")

type Kind = "regression" | "fix"
type Case = { name: string, kind: Kind, run: (Component: any) -> () }
type Result = { name: string, kind: Kind, passed: boolean, message: string? }

local cases: { Case } = {}
local cleanups: { () -> () } = {}
local tagPrefix = `ComponentSuite{tostring({}):match("%x+$")}_`
local tagId = 0

local function regression(name: string, run: (Component: any) -> ())
	table.insert(cases, { name = name, kind = "regression", run = run })
end

local function fix(name: string, run: (Component: any) -> ())
	table.insert(cases, { name = name, kind = "fix", run = run })
end

local function expect(actual: any, expected: any, label: string)
	if actual ~= expected then
		error(`{label}: expected {expected}, got {actual}`, 2)
	end
end

local function settle()
	for _ = 1, 3 do
		task.wait()
	end
end

local function newFolder(parent: any): any
	local folder = Instance.new("Folder")
	folder.Parent = parent
	table.insert(cleanups, function()
		folder:Destroy()
	end)

	return folder
end

local function newTag(): string
	tagId += 1
	return `{tagPrefix}{tagId}`
end

local function newClass(Component: any, config: any?): any
	local options = config or {}
	options.Tag = options.Tag or newTag()

	local class = Component.new(options)
	table.insert(cleanups, function()
		class:Destroy()
	end)

	return class
end

local function newTagged(class: any, parent: any): any
	local instance = newFolder(parent)
	instance:AddTag(class.Tag)

	return instance
end

local function getPrivate(class: any, name: string): any
	for key, value in class do
		if tostring(key) == `Symbol({name})` then
			return value
		end
	end

	error(`No private field {name}`, 2)
end

local function count(map: any): number
	local total = 0
	for _ in map do
		total += 1
	end

	return total
end

local function countListeners(signal: any): number
	local total = 0
	local node = signal._head
	while node do
		total += 1
		node = node._next
	end

	return total
end

local function newRecorder(log: { string }, name: string, extra: any?): any
	local extension = extra or {}
	for _, hook in { "Constructing", "Constructed", "Starting", "Started", "Stopping", "Stopped" } do
		extension[hook] = function()
			table.insert(log, `{name}.{hook}`)
		end
	end

	return extension
end

regression("runs every lifecycle step in order", function(Component)
	local log = {}
	local class = newClass(Component, { Extensions = { newRecorder(log, "ext") } })
	function class:Construct()
		table.insert(log, "Construct")
	end
	function class:Start()
		table.insert(log, "Start")
	end
	function class:Stop()
		table.insert(log, "Stop")
	end
	class.Started:Connect(function()
		table.insert(log, "signal.Started")
	end)
	class.Stopped:Connect(function()
		table.insert(log, "signal.Stopped")
	end)

	local instance = newTagged(class, workspace)
	expect(#log, 0, "steps run while the tag is being added")

	settle()
	instance:RemoveTag(class.Tag)
	settle()

	expect(
		table.concat(log, " "),
		"ext.Constructing Construct ext.Constructed ext.Starting Start ext.Started signal.Started "
			.. "ext.Stopping Stop ext.Stopped signal.Stopped",
		"order"
	)
end)

regression("constructs every tagged instance before starting any", function(Component)
	local log = {}
	local class = newClass(Component)
	function class:Construct()
		table.insert(log, "Construct")
	end
	function class:Start()
		table.insert(log, "Start")
	end

	for _ = 1, 3 do
		newTagged(class, workspace)
	end
	settle()

	expect(table.concat(log, " "), "Construct Construct Construct Start Start Start", "order")
end)

regression("orders extensions the way 0.2.0 does", function(Component)
	local function getOrder(build: (log: { string }) -> { any }): string
		local log = {}
		local class = newClass(Component, { Extensions = build(log) })
		newTagged(class, workspace)
		settle()

		local constructing = {}
		for _, entry in log do
			local name = entry:match("^(.+)%.Constructing$")
			if name then
				table.insert(constructing, name)
			end
		end

		return table.concat(constructing, " ")
	end

	expect(
		getOrder(function(log)
			return { newRecorder(log, "A"), newRecorder(log, "B"), newRecorder(log, "C") }
		end),
		"C B A",
		"flat list"
	)
	expect(
		getOrder(function(log)
			local shared = newRecorder(log, "Shared")
			local left = newRecorder(log, "Left", { Extensions = { shared } })
			local right = newRecorder(log, "Right", { Extensions = { shared } })
			return { left, right }
		end),
		"Shared Right Left",
		"shared dependency"
	)
	expect(
		getOrder(function(log)
			local leaf = newRecorder(log, "Leaf")
			local middle = newRecorder(log, "Middle", { Extensions = { leaf } })
			return { newRecorder(log, "Root", { Extensions = { middle } }), newRecorder(log, "Other") }
		end),
		"Other Leaf Middle Root",
		"nested dependencies"
	)
	expect(
		getOrder(function(log)
			local function yes()
				return true
			end
			local function no()
				return false
			end
			local shared = newRecorder(log, "Shared")
			return {
				newRecorder(log, "A"),
				newRecorder(log, "Yes", { ShouldExtend = yes, Extensions = { shared } }),
				newRecorder(log, "No", { ShouldExtend = no, Extensions = { newRecorder(log, "Never") } }),
				newRecorder(log, "B", { Extensions = { shared } }),
			}
		end),
		"Shared B A Yes",
		"conditional extensions"
	)
end)

regression("adds extension methods to the class, and conditional ones to the instance", function(Component)
	local always = { Methods = {
		Always = function()
			return "always"
		end,
	} }
	local conditional = {
		ShouldExtend = function(component)
			return component.Instance.Name == "Yes"
		end,
		Methods = {
			Conditional = function()
				return "conditional"
			end,
		},
	}
	local class = newClass(Component, { Extensions = { always, conditional } })
	expect(class.Always ~= nil, true, "class has the unconditional method")
	expect(class.Conditional, nil, "class method from a conditional extension")

	local yes = newFolder(workspace)
	yes.Name = "Yes"
	yes:AddTag(class.Tag)
	local no = newTagged(class, workspace)
	settle()

	expect(class:FromInstance(yes):Always(), "always", "method on an instance")
	expect(class:FromInstance(yes):Conditional(), "conditional", "conditional method")
	expect(class:FromInstance(no).Conditional, nil, "conditional method when not extended")
end)

regression("does not construct when ShouldConstruct returns false", function(Component)
	local constructed = 0
	local class = newClass(Component, {
		Extensions = {
			{
				ShouldConstruct = function(component)
					return component.Instance.Name ~= "Skip"
				end,
			},
		},
	})
	function class:Construct()
		constructed += 1
	end

	local skipped = newFolder(workspace)
	skipped.Name = "Skip"
	skipped:AddTag(class.Tag)
	local kept = newTagged(class, workspace)
	settle()

	expect(constructed, 1, "constructed")
	expect(class:FromInstance(skipped), nil, "component for the skipped instance")
	expect(class:FromInstance(kept) ~= nil, true, "component for the kept instance")
end)

regression("finds components through GetAll, FromInstance and GetComponent", function(Component)
	local class, sibling = newClass(Component), newClass(Component)
	local first, second, third = newTagged(class, workspace), newTagged(class, workspace), newTagged(class, workspace)
	first:AddTag(sibling.Tag)
	settle()

	expect(#class:GetAll(), 3, "GetAll")
	expect(class:FromInstance(first).Instance, first, "FromInstance")
	expect(class:FromInstance(first):GetComponent(sibling), sibling:FromInstance(first), "GetComponent")
	expect(class:FromInstance(second):GetComponent(sibling), nil, "GetComponent without a sibling")

	first:RemoveTag(class.Tag)
	settle()
	expect(#class:GetAll(), 2, "GetAll after one is removed")
	expect(class:GetAll()[1].Instance, third, "the last component fills the gap")
	expect(class:FromInstance(first), nil, "FromInstance after it is removed")
end)

regression("picks up instances tagged before the class existed", function(Component)
	local tag = newTag()
	local instance = newFolder(workspace)
	instance:AddTag(tag)

	local class = newClass(Component, { Tag = tag })
	expect(class:FromInstance(instance), nil, "component before deferring")
	settle()
	expect(class:FromInstance(instance) ~= nil, true, "component")
end)

regression("follows an instance in and out of its ancestors", function(Component)
	local inside, outside = newFolder(workspace), newFolder(workspace)
	local nested = newFolder(inside)
	local class = newClass(Component, { Ancestors = { inside } })
	local stopped = 0
	function class:Stop()
		stopped += 1
	end

	local instance = newTagged(class, outside)
	settle()
	expect(class:FromInstance(instance), nil, "component outside the ancestors")

	instance.Parent = inside
	settle()
	local component = class:FromInstance(instance)
	expect(component ~= nil, true, "component inside the ancestors")

	instance.Parent = nested
	settle()
	expect(class:FromInstance(instance), component, "component after moving within the ancestors")
	expect(stopped, 0, "stops after moving within the ancestors")

	instance.Parent = outside
	settle()
	expect(class:FromInstance(instance), nil, "component after leaving")
	expect(stopped, 1, "stops after leaving")

	instance.Parent = inside
	settle()
	expect(class:FromInstance(instance) ~= component, true, "a new component on return")
end)

regression("restarts a component whose instance leaves and returns in one frame", function(Component)
	local constructed, stopped = 0, 0
	local class = newClass(Component)
	function class:Construct()
		constructed += 1
	end
	function class:Stop()
		stopped += 1
	end

	local instance = newTagged(class, workspace)
	settle()
	instance.Parent = nil
	instance.Parent = workspace
	settle()

	expect(constructed, 2, "constructs")
	expect(stopped, 1, "stops")
	expect(#class:GetAll(), 1, "components")
end)

regression("applies UpdateAncestors to watched instances", function(Component)
	local first, second = newFolder(workspace), newFolder(workspace)
	local class = newClass(Component, { Ancestors = { first } })
	local inFirst, inSecond = newTagged(class, first), newTagged(class, second)
	settle()
	expect(class:FromInstance(inFirst) ~= nil, true, "first before")
	expect(class:FromInstance(inSecond), nil, "second before")

	class:UpdateAncestors({ second })
	settle()
	expect(class:FromInstance(inFirst), nil, "first after")
	expect(class:FromInstance(inSecond) ~= nil, true, "second after")

	local ancestors = class:GetAncestors()
	table.clear(ancestors)
	expect(#class:GetAncestors(), 1, "GetAncestors returns a copy")
end)

regression("resolves, times out and cleans up WaitForInstance", function(Component)
	local class = newClass(Component)
	local instance = newFolder(workspace)
	local waiting = class:WaitForInstance(instance, 5)
	instance:AddTag(class.Tag)

	local didResolve, component = waiting:await()
	expect(didResolve, true, "resolved")
	expect(component, class:FromInstance(instance), "component")
	expect(select(2, class:WaitForInstance(instance):await()), component, "component that is already started")

	local didResolveMissing = class:WaitForInstance(newFolder(workspace), 0.05):await()
	expect(didResolveMissing, false, "resolved for an instance without a component")
	expect(countListeners(class.Started), 0, "listeners left on Started")
end)

regression("runs update methods only while started", function(Component)
	local heartbeats, steps = 0, 0
	local class = newClass(Component)
	function class:HeartbeatUpdate(deltaTime)
		assert(type(deltaTime) == "number", "deltaTime is not a number")
		heartbeats += 1
	end
	function class:SteppedUpdate(deltaTime)
		assert(type(deltaTime) == "number", "deltaTime is not a number")
		steps += 1
	end

	local instance = newTagged(class, workspace)
	settle()
	settle()
	expect(heartbeats > 0, true, "heartbeats while started")
	expect(steps > 0, true, "steps while started")

	instance:RemoveTag(class.Tag)
	settle()
	local heartbeatsAtStop, stepsAtStop = heartbeats, steps
	settle()
	expect(heartbeats, heartbeatsAtStop, "heartbeats after stopping")
	expect(steps, stepsAtStop, "steps after stopping")
end)

regression("runs RenderSteppedUpdate on clients, with and without a priority", function(Component)
	for _, priority in { false, 100 } do
		local renders = 0
		local class = newClass(Component)
		class.RenderPriority = priority or nil
		function class:RenderSteppedUpdate()
			renders += 1
		end

		local instance = newTagged(class, workspace)
		settle()
		settle()
		expect(renders > 0, not RunService:IsServer(), "renders while started")

		instance:RemoveTag(class.Tag)
		settle()
		local rendersAtStop = renders
		settle()
		expect(renders, rendersAtStop, "renders after stopping")
	end
end)

regression("cancels Start when the component stops while it yields", function(Component)
	local finished, stopped = false, 0
	local class = newClass(Component)
	function class:Start()
		task.wait(0.1)
		finished = true
	end
	function class:Stop()
		stopped += 1
	end

	local instance = newTagged(class, workspace)
	settle()
	instance:RemoveTag(class.Tag)
	task.wait(0.2)

	expect(finished, false, "Start ran to the end")
	expect(stopped, 1, "stops")
end)

regression("stops once when Start destroys its own instance", function(Component)
	local stopped, heartbeats = 0, 0
	local class = newClass(Component)
	function class:Start()
		self.Instance:Destroy()
	end
	function class:Stop()
		stopped += 1
	end
	function class:HeartbeatUpdate()
		heartbeats += 1
	end

	newTagged(class, workspace)
	settle()
	local heartbeatsAfterStop = heartbeats
	settle()

	expect(stopped, 1, "stops")
	expect(heartbeats, heartbeatsAfterStop, "heartbeats after stopping")
	expect(#class:GetAll(), 0, "components left")
end)

regression("recovers from an error in Construct once the instance is tagged again", function(Component)
	local shouldError = true
	local class = newClass(Component)
	function class:Construct()
		if shouldError then
			error("expected by the suite: Construct")
		end
	end

	local instance = newTagged(class, workspace)
	settle()
	expect(class:FromInstance(instance), nil, "component after the error")
	expect(#class:GetAll(), 0, "components after the error")

	shouldError = false
	instance:RemoveTag(class.Tag)
	instance:AddTag(class.Tag)
	settle()
	expect(class:FromInstance(instance) ~= nil, true, "component after tagging again")
end)

regression("keeps and later stops a component whose Start errored", function(Component)
	local stopped = 0
	local class = newClass(Component)
	function class:Start()
		error("expected by the suite: Start")
	end
	function class:Stop()
		stopped += 1
	end

	local instance = newTagged(class, workspace)
	settle()
	expect(class:FromInstance(instance) ~= nil, true, "component after the error")

	instance:RemoveTag(class.Tag)
	settle()
	expect(stopped, 1, "stops")
	expect(class:FromInstance(instance), nil, "component after untagging")
end)

regression("waits for _setup when DelaySetup is set", function(Component)
	local class = newClass(Component, { DelaySetup = true })
	expect(table.find(Component.getUnsetupComponents(), class) ~= nil, true, "listed as not set up")

	local instance = newTagged(class, workspace)
	settle()
	expect(class:FromInstance(instance), nil, "component before _setup")

	Component._setup(class)
	settle()
	expect(class:FromInstance(instance) ~= nil, true, "component after _setup")
	expect(table.find(Component.getUnsetupComponents(), class), nil, "still listed as not set up")
end)

regression("makes a new component each time an instance is tagged again", function(Component)
	local constructed, stopped = 0, 0
	local class = newClass(Component)
	function class:Construct()
		constructed += 1
	end
	function class:Stop()
		stopped += 1
	end

	local instance = newTagged(class, workspace)
	settle()
	for _ = 1, 5 do
		instance:RemoveTag(class.Tag)
		settle()
		instance:AddTag(class.Tag)
		settle()
	end

	expect(constructed, 6, "constructs")
	expect(stopped, 5, "stops")
	expect(#class:GetAll(), 1, "components")
end)

regression("runs WhileHasComponent for as long as both components exist", function(Component)
	local class, sibling = newClass(Component), newClass(Component)
	local active, runs = 0, 0
	local connection
	function class:Start()
		connection = self:WhileHasComponent(sibling, function(_, janitor)
			active += 1
			runs += 1
			janitor:Add(function()
				active -= 1
			end, true)
		end)
	end

	local instance = newTagged(class, workspace)
	settle()
	expect(active, 0, "active without the sibling")

	for run = 1, 3 do
		instance:AddTag(sibling.Tag)
		settle()
		expect(active, 1, "active with the sibling")
		expect(runs, run, "runs")

		instance:RemoveTag(sibling.Tag)
		settle()
		expect(active, 0, "active once the sibling stops")
	end

	instance:AddTag(sibling.Tag)
	settle()
	instance:RemoveTag(class.Tag)
	settle()
	expect(active, 0, "active once the owner stops")
	expect(connection.IsConnected, false, "connected once the owner stops")

	instance:AddTag(class.Tag)
	settle()
	expect(active, 1, "active for the new owner")
	connection:Disconnect()
	expect(active, 0, "active once disconnected")
	settle()
	expect(countListeners(sibling.Started), 0, "listeners left on the sibling's Started")
	expect(countListeners(sibling.Stopped), 0, "listeners left on the sibling's Stopped")
	expect(countListeners(class.Stopped), 0, "listeners left on the owner's Stopped")
end)

fix("releases everything it held for an instance once it is untagged", function(Component)
	local class = newClass(Component)
	local instance = newTagged(class, workspace)
	settle()
	instance:RemoveTag(class.Tag)
	settle()
	local listeners = countListeners(class.AncestorsChanged)

	for _ = 1, 20 do
		instance:AddTag(class.Tag)
		settle()
		instance:RemoveTag(class.Tag)
		settle()
	end

	expect(countListeners(class.AncestorsChanged), listeners, "AncestorsChanged listeners")
end)

fix("forgets an instance that ShouldConstruct turned down", function(Component)
	local class = newClass(Component, {
		Extensions = { {
			ShouldConstruct = function()
				return false
			end,
		} },
	})
	local instance = newTagged(class, workspace)
	settle()
	instance:Destroy()
	settle()

	expect(count(getPrivate(class, "LockConstruct")), 0, "instances still referenced")
end)

fix("forgets an instance whose Construct errored", function(Component)
	local class = newClass(Component)
	function class:Construct()
		error("expected by the suite: Construct")
	end

	local instance = newTagged(class, workspace)
	settle()
	instance:Destroy()
	settle()

	expect(count(getPrivate(class, "LockConstruct")), 0, "instances still referenced")
end)

fix("does not construct an instance untagged in the same frame", function(Component)
	local class = newClass(Component)
	local instance = newTagged(class, workspace)
	instance:RemoveTag(class.Tag)
	settle()

	expect(class:FromInstance(instance), nil, "component")
	expect(#class:GetAll(), 0, "components")
end)

fix("does not construct an instance destroyed in the same frame", function(Component)
	local heartbeats = 0
	local class = newClass(Component)
	function class:HeartbeatUpdate()
		heartbeats += 1
	end

	newTagged(class, workspace):Destroy()
	settle()
	settle()

	expect(#class:GetAll(), 0, "components")
	expect(heartbeats, 0, "heartbeats")
end)

fix("does not start a component whose instance was removed while Construct yielded", function(Component)
	local started = 0
	local class = newClass(Component)
	function class:Construct()
		task.wait(0.05)
	end
	function class:Start()
		started += 1
	end

	local instance = newTagged(class, workspace)
	settle()
	instance:Destroy()
	task.wait(0.1)
	settle()

	expect(started, 0, "starts")
	expect(#class:GetAll(), 0, "components")
end)

fix("keeps one component when an instance is tagged again while Construct yields", function(Component)
	local constructs, started, stopped = 0, 0, 0
	local class = newClass(Component)
	function class:Construct()
		constructs += 1
		task.wait(if constructs == 1 then 0.1 elseif constructs == 2 then 0 else 0.2)
	end
	function class:Start()
		started += 1
	end
	function class:Stop()
		stopped += 1
	end

	local inside = newFolder(workspace)
	local instance = newTagged(class, workspace)
	settle()
	instance.Parent = inside
	task.wait(0.05)
	instance:RemoveTag(class.Tag)
	settle()
	instance:AddTag(class.Tag)
	task.wait(0.4)

	expect(#class:GetAll(), 1, "components")
	expect(started - stopped, 1, "components started and not stopped")
end)

fix("ignores an instance untagged before a new class picked it up", function(Component)
	local tag = newTag()
	local instance = newFolder(workspace)
	instance:AddTag(tag)

	local class = newClass(Component, { Tag = tag })
	instance:RemoveTag(tag)
	settle()

	expect(class:FromInstance(instance), nil, "component")
end)

fix("does not call Start after a Starting hook stopped the component", function(Component)
	local started, stopped = 0, 0
	local class
	class = newClass(Component, {
		Extensions = { {
			Starting = function(component)
				component.Instance:RemoveTag(class.Tag)
			end,
		} },
	})
	function class:Start()
		if stopped > 0 then
			started += 1
		end
	end
	function class:Stop()
		stopped += 1
	end

	newTagged(class, workspace)
	settle()

	expect(stopped, 1, "stops")
	expect(started, 0, "starts after stopping")
end)

fix("skips the remaining Starting hooks once one stops the component", function(Component)
	local log = {}
	local class
	local stopper = {
		Starting = function(component)
			component.Instance:RemoveTag(class.Tag)
		end,
	}
	-- Later extensions run first.
	class = newClass(Component, { Extensions = { newRecorder(log, "ext"), stopper } })
	class.Stopped:Connect(function()
		table.insert(log, "signal.Stopped")
	end)

	newTagged(class, workspace)
	settle()

	expect(log[#log], "signal.Stopped", "last step")
end)

fix("does not leave updates running when a Started hook stops the component", function(Component)
	local heartbeats, stopped = 0, 0
	local class
	class = newClass(Component, {
		Extensions = { {
			Started = function(component)
				component.Instance:RemoveTag(class.Tag)
			end,
		} },
	})
	function class:HeartbeatUpdate()
		heartbeats += 1
	end
	function class:Stop()
		stopped += 1
	end

	newTagged(class, workspace)
	settle()
	local heartbeatsAfterStop = heartbeats
	settle()

	expect(stopped, 1, "stops")
	expect(heartbeats, heartbeatsAfterStop, "heartbeats after stopping")
end)

fix("finishes stopping when Stop or a Stopping hook errors", function(Component)
	local log = {}
	local class = newClass(Component, {
		Extensions = {
			newRecorder(log, "ext"),
			{
				Stopping = function()
					error("expected by the suite: Stopping")
				end,
			},
		},
	})
	function class:Stop()
		table.insert(log, "Stop")
		error("expected by the suite: Stop")
	end
	class.Stopped:Connect(function()
		table.insert(log, "signal.Stopped")
	end)

	local instance = newTagged(class, workspace)
	settle()
	table.clear(log)
	instance:RemoveTag(class.Tag)
	settle()

	expect(table.concat(log, " "), "ext.Stopping Stop ext.Stopped signal.Stopped", "steps")
end)

fix("stops every component when the class is destroyed", function(Component)
	local stopped, heartbeats, signalled = 0, 0, 0
	local class = newClass(Component)
	function class:Stop()
		stopped += 1
	end
	function class:HeartbeatUpdate()
		heartbeats += 1
	end
	class.Stopped:Connect(function()
		signalled += 1
	end)

	local first = newTagged(class, workspace)
	newTagged(class, workspace)
	settle()
	class:Destroy()
	settle()
	local heartbeatsAfterDestroy = heartbeats
	settle()

	expect(stopped, 2, "stops")
	expect(signalled, 2, "Stopped fired")
	expect(heartbeats, heartbeatsAfterDestroy, "heartbeats after Destroy")
	expect(class:FromInstance(first), nil, "component after Destroy")
end)

regression("can be destroyed twice, with or without having been set up", function(Component)
	local class, unsetup = newClass(Component), newClass(Component, { DelaySetup = true })
	newTagged(class, workspace)
	settle()

	for _ = 1, 2 do
		class:Destroy()
		unsetup:Destroy()
	end
	expect(countListeners(class.AncestorsChanged), 0, "AncestorsChanged listeners")
end)

fix("constructs nothing after the class is destroyed", function(Component)
	local tag = newTag()
	newFolder(workspace):AddTag(tag)

	local constructed = 0
	local class = newClass(Component, { Tag = tag })
	function class:Construct()
		constructed += 1
	end
	newFolder(workspace):AddTag(tag)
	class:Destroy()
	settle()

	expect(constructed, 0, "constructs")
end)

fix("ignores a second _setup", function(Component)
	local class = newClass(Component)
	Component._setup(class)
	local constructed = 0
	function class:Construct()
		constructed += 1
	end
	newTagged(class, workspace)
	settle()

	expect(constructed, 1, "constructs")
	expect(countListeners(class.AncestorsChanged), 1, "AncestorsChanged listeners")
end)

fix("lets a class opt out of the global DelaySetup", function(Component)
	local previous = Component.DelaySetup
	Component.DelaySetup = true
	local class = newClass(Component, { DelaySetup = false })
	Component.DelaySetup = previous

	expect(table.find(Component.getUnsetupComponents(), class), nil, "listed as not set up")
end)

fix("asks ShouldExtend once per component", function(Component)
	local calls = 0
	local class = newClass(Component, {
		Extensions = {
			{},
			{
				ShouldExtend = function()
					calls += 1
					return true
				end,
				Extensions = { {}, {} },
			},
			{},
		},
	})
	newTagged(class, workspace)
	settle()

	expect(calls, 1, "calls")
end)

fix("passes WhileHasComponent the sibling, or every sibling of a list", function(Component)
	local class, first, second = newClass(Component), newClass(Component), newClass(Component)
	local single, list
	function class:Start()
		self:WhileHasComponent(first, function(component)
			single = component
		end)
		self:WhileHasComponent({ first, second }, function(components)
			list = components
		end)
	end

	local instance = newTagged(class, workspace)
	instance:AddTag(first.Tag)
	settle()
	expect(single, first:FromInstance(instance), "single sibling")
	expect(list, nil, "list before the second sibling exists")

	instance:AddTag(second.Tag)
	settle()
	expect(list[1], first:FromInstance(instance), "first of the list")
	expect(list[2], second:FromInstance(instance), "second of the list")
end)

regression("does not run WhileHasComponent once it is disconnected", function(Component)
	local class, sibling = newClass(Component), newClass(Component)
	local runs = 0
	local instance = newTagged(class, workspace)
	settle()

	local connection = class:FromInstance(instance):WhileHasComponent(sibling, function()
		runs += 1
	end)
	function sibling:Start()
		connection:Disconnect()
	end
	instance:AddTag(sibling.Tag)
	settle()

	expect(runs, 0, "runs")
end)

regression("cancels a WhileHasComponent callback that is still yielding", function(Component)
	local class, sibling = newClass(Component), newClass(Component)
	local finished = false
	function class:Start()
		self:WhileHasComponent(sibling, function()
			task.wait(0.1)
			finished = true
		end)
	end

	local instance = newTagged(class, workspace)
	instance:AddTag(sibling.Tag)
	settle()
	instance:RemoveTag(sibling.Tag)
	task.wait(0.2)

	expect(finished, false, "callback ran to the end")
end)

fix("releases WhileHasComponent when its owner is dropped before it starts", function(Component)
	local class, sibling = newClass(Component), newClass(Component)
	function class:Construct()
		self:WhileHasComponent(sibling, function() end)
	end

	local instance = newTagged(class, workspace)
	task.defer(instance.RemoveTag, instance, class.Tag)
	settle()

	expect(#class:GetAll(), 0, "components")
	expect(countListeners(sibling.Started), 0, "listeners left on the sibling's Started")
	expect(countListeners(sibling.Stopped), 0, "listeners left on the sibling's Stopped")
end)

fix("runs WhileHasComponent again when a sibling is replaced before it started", function(Component)
	local class, sibling = newClass(Component), newClass(Component)
	local active, latest = 0, nil
	local instance = newTagged(class, workspace)
	settle()
	local component = class:FromInstance(instance)
	function sibling:Construct()
		task.defer(function()
			component:WhileHasComponent(sibling, function(found, janitor)
				latest = if found.Instance then found else found[1]
				active += 1
				janitor:Add(function()
					active -= 1
				end, true)
			end)
			self.Instance:RemoveTag(sibling.Tag)
		end)
	end
	instance:AddTag(sibling.Tag)
	settle()

	expect(active, 0, "active once the sibling is dropped")

	sibling.Construct = nil
	instance:AddTag(sibling.Tag)
	settle()

	expect(latest, sibling:FromInstance(instance), "sibling")
	expect(active, 1, "active")
end)

local Suite = {}

function Suite.run(Component: any): { Result }
	local results: { Result } = {}
	for _, case in cases do
		local passed, message = xpcall(case.run, function(err)
			return debug.traceback(tostring(err), 2)
		end, Component)

		for index = #cleanups, 1, -1 do
			pcall(cleanups[index])
		end
		table.clear(cleanups)
		settle()

		table.insert(results, {
			name = case.name,
			kind = case.kind,
			passed = passed,
			message = if passed then nil else message,
		})
	end

	return results
end

return Suite
