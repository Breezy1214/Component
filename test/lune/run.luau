--[[
	lune run test/lune/run [--packages <dir>] [--component <src dir>] [--behavior <Immediate|Deferred>]
		[--verbose] [--memory]

	`--packages` is a Wally `Packages` folder that holds the dependencies. If it contains
	raild3x/component, that package's dependency links are used so 0.2.0 can run too.

	`--memory` prints memory figures instead of running the suite. They are only meaningful
	here: in a running game, everything else allocating drowns them out.
]]

local fs = require("@lune/fs")
local process = require("@lune/process")
local task = require("@lune/task")

local Engine = require("./engine")
local Loader = require("./loader")

local UPSTREAM_LINKS = "raild3x_component@0.2.0"

local options = { packages = "Packages", component = "src", behavior = "", verbose = false, memory = false }
local index = 1
while index <= #process.args do
	local name = process.args[index]:gsub("^%-%-", "")
	if name == "" then
		index += 1
	elseif name == "verbose" or name == "memory" then
		options[name] = true
		index += 1
	else
		assert(options[name] ~= nil, `Unknown option {process.args[index]}`)
		options[name] = process.args[index + 1]
		index += 2
	end
end

local function loadModules(signalBehavior: Engine.SignalBehavior)
	local engine = Engine.new(signalBehavior)
	local packages = Loader.mount(nil, "Packages", options.packages)
	local links = packages._Index[UPSTREAM_LINKS] or packages
	Loader.mount(links, "ComponentUnderTest", options.component)
	Loader.mount(links, "Test", "test")

	local requireNode = Loader.newRequire(engine.globals)

	return requireNode(links.ComponentUnderTest), requireNode(links.Test.suite), requireNode(links.Test.bench), engine
end

if options.memory then
	local Component, _, Bench, engine = loadModules("Immediate")
	print(string.format("kept per tag and untag:   %.3f KB", Bench.leakPerCycle(Component, {})))
	print(string.format("held by one component:    %.3f KB", Bench.memoryPerComponent(Component, {})))
	print(string.format("held by WhileHasComponent: %.3f KB", select(2, Bench.whileHasComponent(Component))))
	engine.stop()
	process.exit(0)
end

local hasFailed = false
for _, signalBehavior in { "Immediate", "Deferred" } :: { Engine.SignalBehavior } do
	if options.behavior ~= "" and options.behavior ~= signalBehavior then
		continue
	end

	local Component, Suite, _, engine = loadModules(signalBehavior)
	local passed, total = { regression = 0, fix = 0 }, { regression = 0, fix = 0 }

	for _, result in Suite.run(Component) do
		total[result.kind] += 1
		if result.passed then
			passed[result.kind] += 1
		else
			hasFailed = true
			local message = if options.verbose then result.message else result.message:match("^[^\n]*")
			print(`  FAIL [{result.kind}] {result.name}\n       {message}`)
		end
	end

	print(`{signalBehavior}: regression {passed.regression}/{total.regression}, fix {passed.fix}/{total.fix}`)
	engine.stop()
end

process.exit(if hasFailed then 1 else 0)
