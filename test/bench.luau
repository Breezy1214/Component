--[[
	Measures the costs this fork set out to reduce. Run it on two builds of Component in
	the same place and compare. `extensions` lets Studio pass real ones, such as BaseComponent.
]]

local tagPrefix = `ComponentBench{tostring({}):match("%x+$")}_`
local tagId = 0

local function settle(frames: number?)
	for _ = 1, frames or 3 do
		task.wait()
	end
end

local function getMemory(): number
	local lowest = math.huge
	local unchanged = 0
	for _ = 1, 240 do
		-- Allocating drives the incremental collector, which cannot be forced from a script.
		for _ = 1, 400 do
			local _garbage = table.create(64, 0)
		end
		task.wait()

		local current = gcinfo()
		if current < lowest - 1 then
			lowest = current
			unchanged = 0
		else
			unchanged += 1
			if unchanged >= 60 then
				break
			end
		end
	end

	return lowest
end

local function newClass(Component: any, extensions: { any }): any
	tagId += 1
	return Component.new({ Tag = `{tagPrefix}{tagId}`, Extensions = extensions })
end

local function newInstances(count: number): ({ any }, any)
	local folder = Instance.new("Folder")
	folder.Parent = workspace

	local instances = table.create(count)
	for index = 1, count do
		local instance = Instance.new("Folder")
		instance.Parent = folder
		instances[index] = instance
	end

	return instances, folder
end

local Bench = {}

-- KB still held per tag and untag of an instance.
function Bench.leakPerCycle(Component: any, extensions: { any }): number
	local class = newClass(Component, extensions)
	local instances, folder = newInstances(500)

	local function cycle()
		for _, instance in instances do
			instance:AddTag(class.Tag)
		end
		settle()
		for _, instance in instances do
			instance:RemoveTag(class.Tag)
		end
		settle()
	end

	cycle()
	local before = getMemory()
	for _ = 1, 10 do
		cycle()
	end
	local after = getMemory()

	class:Destroy()
	folder:Destroy()

	return (after - before) / (10 * #instances)
end

-- KB held by one running component.
function Bench.memoryPerComponent(Component: any, extensions: { any }): number
	local class = newClass(Component, extensions)
	local instances, folder = newInstances(2000)
	local before = getMemory()
	for _, instance in instances do
		instance:AddTag(class.Tag)
	end
	settle()
	local after = getMemory()

	folder:Destroy()
	settle()
	class:Destroy()

	return (after - before) / #instances
end

-- Microseconds to remove one of `count` components when they all go at once.
function Bench.removal(Component: any, extensions: { any }, count: number): number
	local best = math.huge
	for _ = 1, 3 do
		local class = newClass(Component, extensions)
		local instances, folder = newInstances(count)
		for _, instance in instances do
			instance:AddTag(class.Tag)
		end
		settle()

		-- Removal handlers run inside RemoveTag, or before the next deferred thread.
		local start = os.clock()
		for _, instance in instances do
			instance:RemoveTag(class.Tag)
		end
		local thread = coroutine.running()
		task.defer(task.defer, task.spawn, thread)
		coroutine.yield()
		best = math.min(best, os.clock() - start)

		class:Destroy()
		folder:Destroy()
		settle()
	end

	return best / count * 1e6
end

-- Microseconds to build one component, without the engine's own tagging work.
function Bench.instantiate(Component: any, extensions: { any }): number
	local class = newClass(Component, extensions)
	local instances, folder = newInstances(1000)
	local best = math.huge
	for _ = 1, 5 do
		local start = os.clock()
		for _, instance in instances do
			class:_instantiate(instance)
		end
		best = math.min(best, os.clock() - start)
		settle()
	end

	class:Destroy()
	folder:Destroy()

	return best / #instances * 1e6
end

-- Microseconds and KB for one WhileHasComponent with its sibling present.
function Bench.whileHasComponent(Component: any): (number, number)
	local class, sibling = newClass(Component, {}), newClass(Component, {})
	local instances, folder = newInstances(1)
	instances[1]:AddTag(class.Tag)
	instances[1]:AddTag(sibling.Tag)
	settle()

	local component = class:FromInstance(instances[1])
	local count = 500
	local connections = table.create(count)
	local before = getMemory()
	local start = os.clock()
	for index = 1, count do
		connections[index] = component:WhileHasComponent(sibling, function() end)
	end
	local elapsed = os.clock() - start
	local after = getMemory()

	for _, connection in connections do
		connection:Disconnect()
	end
	folder:Destroy()
	settle()
	class:Destroy()
	sibling:Destroy()

	return elapsed / count * 1e6, (after - before) / count
end

return Bench
