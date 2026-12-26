--[[
	A small stand-in for the parts of the Roblox engine that Component touches, so the
	suite can run from the command line. Where this and the real engine disagree, the
	engine is right: test/README.md covers running the same suite in Studio.
]]

local task = require("@lune/task")

export type SignalBehavior = "Immediate" | "Deferred"

local Engine = {}

function Engine.new(signalBehavior: SignalBehavior)
	local isDeferred = signalBehavior == "Deferred"

	local typeNames = setmetatable({}, { __mode = "k" })
	local instanceData = setmetatable({}, { __mode = "k" })
	local tagSignals = {}
	local tagged = {}
	local game

	local Connection = {}
	Connection.__index = Connection

	function Connection:Disconnect()
		if not self.Connected then
			return
		end

		self.Connected = false
		self.dropped = true

		local connections = self.signal.connections
		table.remove(connections, table.find(connections, self))
	end

	local EngineSignal = {}
	EngineSignal.__index = EngineSignal

	local function newSignal()
		local signal = setmetatable({ connections = {} }, EngineSignal)
		typeNames[signal] = "RBXScriptSignal"

		return signal
	end

	function EngineSignal:Connect(callback)
		local connection =
			setmetatable({ Connected = true, dropped = false, signal = self, callback = callback }, Connection)
		typeNames[connection] = "RBXScriptConnection"
		table.insert(self.connections, connection)

		return connection
	end

	function EngineSignal:Once(callback)
		local connection
		connection = self:Connect(function(...)
			connection:Disconnect()
			callback(...)
		end)

		return connection
	end

	function EngineSignal:Wait()
		local thread = coroutine.running()
		self:Once(function(...)
			task.spawn(thread, ...)
		end)

		return coroutine.yield()
	end

	local function fire(signal, ...)
		for _, connection in table.clone(signal.connections) do
			if isDeferred then
				task.defer(function(...)
					if not connection.dropped then
						connection.callback(...)
					end
				end, ...)
			elseif connection.Connected then
				task.spawn(connection.callback, ...)
			end
		end
	end

	local function disconnectAll(signal)
		for _, connection in signal.connections do
			connection.Connected = false
		end

		table.clear(signal.connections)
	end

	local function getTagSignals(tag: string)
		local signals = tagSignals[tag]
		if not signals then
			signals = { added = newSignal(), removed = newSignal() }
			tagSignals[tag] = signals
			tagged[tag] = {}
		end

		return signals
	end

	local Instance = {}
	local methods = {}

	local function isDescendantOf(instance, ancestor): boolean
		local parent = instanceData[instance].Parent
		while parent do
			if parent == ancestor then
				return true
			end

			parent = instanceData[parent].Parent
		end

		return false
	end

	local function getSelfAndDescendants(instance, list)
		table.insert(list, instance)
		for _, child in instanceData[instance].children do
			getSelfAndDescendants(child, list)
		end

		return list
	end

	local function setTagged(instance, tag: string, isTagged: boolean)
		local signals = getTagSignals(tag)
		local instances = tagged[tag]
		if isTagged and not instances[instance] then
			instances[instance] = true
			fire(signals.added, instance)
		elseif not isTagged and instances[instance] then
			instances[instance] = nil
			fire(signals.removed, instance)
		end
	end

	local function setParent(instance, parent)
		local data = instanceData[instance]
		if data.locked and parent then
			error("The Parent property of " .. data.Name .. " is locked", 3)
		end
		if data.Parent == parent then
			return
		end

		local wasInGame = isDescendantOf(instance, game)
		if data.Parent then
			local siblings = instanceData[data.Parent].children
			table.remove(siblings, table.find(siblings, instance))
		end

		data.Parent = parent
		if parent then
			table.insert(instanceData[parent].children, instance)
		end

		local isInGame = isDescendantOf(instance, game)
		local affected = getSelfAndDescendants(instance, {})
		if wasInGame ~= isInGame then
			for _, member in affected do
				for tag in table.clone(instanceData[member].tags) do
					setTagged(member, tag, isInGame)
				end
			end
		end

		for _, member in affected do
			fire(instanceData[member].signals.AncestryChanged, instance, parent)
		end
	end

	local instanceMeta = {}

	function instanceMeta.__index(instance, key)
		local method = methods[key]
		if method then
			return method
		end

		local data = instanceData[instance]
		local signal = data.signals[key]
		if signal then
			return signal
		end
		if key == "Name" or key == "ClassName" or key == "Parent" then
			return data[key]
		end

		error(`{key} is not a valid member of {data.ClassName} "{data.Name}"`, 2)
	end

	function instanceMeta.__newindex(instance, key, value)
		if key == "Parent" then
			setParent(instance, value)
		else
			instanceData[instance][key] = value
		end
	end

	function instanceMeta.__tostring(instance)
		return instanceData[instance].Name
	end

	function Instance.new(className: string, parent)
		local instance = setmetatable({}, instanceMeta)
		typeNames[instance] = "Instance"
		instanceData[instance] = {
			Name = className,
			ClassName = className,
			children = {},
			tags = {},
			signals = {
				AncestryChanged = newSignal(),
				Destroying = newSignal(),
				Event = if className == "BindableEvent" then newSignal() else nil,
			},
		}

		if parent then
			setParent(instance, parent)
		end

		return instance
	end

	function methods:IsDescendantOf(ancestor): boolean
		return isDescendantOf(self, ancestor)
	end

	function methods:HasTag(tag: string): boolean
		return instanceData[self].tags[tag] == true
	end

	function methods:AddTag(tag: string)
		instanceData[self].tags[tag] = true
		if isDescendantOf(self, game) then
			setTagged(self, tag, true)
		end
	end

	function methods:RemoveTag(tag: string)
		instanceData[self].tags[tag] = nil
		if isDescendantOf(self, game) then
			setTagged(self, tag, false)
		end
	end

	function methods:Fire(...)
		fire(self.Event, ...)
	end

	function methods:Destroy()
		local data = instanceData[self]
		if data.locked then
			return
		end

		fire(data.signals.Destroying)
		setParent(self, nil)
		data.locked = true

		for _, signal in data.signals do
			disconnectAll(signal)
		end
		for _, child in table.clone(data.children) do
			child:Destroy()
		end
	end

	game = Instance.new("DataModel")

	local services = {}
	for _, name in { "Workspace", "Players", "ReplicatedStorage" } do
		services[name] = Instance.new(name, game)
	end

	function methods:GetService(name: string)
		return services[name] or error("The mock engine has no service " .. name, 2)
	end

	local CollectionService = {}
	services.CollectionService = CollectionService

	function CollectionService:GetInstanceAddedSignal(tag: string)
		return getTagSignals(tag).added
	end

	function CollectionService:GetInstanceRemovedSignal(tag: string)
		return getTagSignals(tag).removed
	end

	function CollectionService:GetTagged(tag: string)
		getTagSignals(tag)

		local list = {}
		for instance in tagged[tag] do
			table.insert(list, instance)
		end

		return list
	end

	function CollectionService:HasTag(instance, tag: string): boolean
		return instance:HasTag(tag)
	end

	local RunService = { Heartbeat = newSignal(), Stepped = newSignal(), RenderStepped = newSignal() }
	local renderBindings = {}
	services.RunService = RunService

	function RunService:IsServer(): boolean
		return false
	end

	function RunService:IsClient(): boolean
		return true
	end

	function RunService:IsStudio(): boolean
		return true
	end

	function RunService:BindToRenderStep(name: string, _priority: number, callback)
		renderBindings[name] = callback
	end

	function RunService:UnbindFromRenderStep(name: string)
		renderBindings[name] = nil
	end

	local frameThread = task.spawn(function()
		while true do
			local deltaTime = task.wait()
			fire(RunService.RenderStepped, deltaTime)
			for _, callback in table.clone(renderBindings) do
				task.spawn(callback, deltaTime)
			end
			fire(RunService.Stepped, os.clock(), deltaTime)
			fire(RunService.Heartbeat, deltaTime)
		end
	end)

	-- Lune's xpcall cannot yield, while Roblox's can.
	local function yieldableXpcall(callback, handler, ...)
		local results = table.pack(pcall(callback, ...))
		if results[1] then
			return table.unpack(results, 1, results.n)
		end

		return false, handler(results[2])
	end

	return {
		globals = {
			xpcall = yieldableXpcall,
			game = game,
			workspace = services.Workspace,
			Instance = Instance,
			task = task,
			typeof = function(value): string
				return typeNames[value] or typeof(value)
			end,
		},
		stop = function()
			task.cancel(frameThread)
		end,
	}
end

return Engine
