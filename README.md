# Component

Bind components to Roblox instances using `CollectionService` tags.

This is a fork of [raild3x/component](https://github.com/raild3x/ModulesOnRails) 0.2.0 by Logan Hunt (Raildex), which is itself a fork of [Component](https://github.com/Sleitnick/RbxUtil) by Stephen Leitnick. It keeps the same API and lifecycle, and fixes memory leaks, components that outlive their instance, and per-instance overhead. [CHANGELOG.md](CHANGELOG.md) lists every difference.

## Installation

Add the package to your [Wally](https://wally.run) manifest:

```toml
[dependencies]
Component = "breezy1214/component@0.3.0"
```

It replaces `raild3x/component` without code changes. `raild3x/basecomponent` and `raild3x/remotecomponent` work with it as they are.

## Usage

```lua
local Component = require(ReplicatedStorage.Packages.Component)

local Spinner = Component.new({
	Tag = "Spinner",
	Ancestors = { workspace },
})

function Spinner:Construct()
	self.Speed = self.Instance:GetAttribute("Speed") or 1
end

function Spinner:Start()
	print("Spinning", self.Instance:GetFullName())
end

function Spinner:HeartbeatUpdate(deltaTime)
	self.Instance.CFrame *= CFrame.Angles(0, self.Speed * deltaTime, 0)
end

function Spinner:Stop()
	print("Stopped", self.Instance.Name)
end

return Spinner
```

The full API, including extensions, is documented in [src/init.luau](src/init.luau).

### Create long-lived things in Start

A component whose instance is removed after `Construct` but before `Start` is dropped without `Stop` or the stopping hooks running, as in the original. If `Construct` yields, anything it connects afterwards may never be cleaned up, so connect it in `Start` instead.

## Tests

See [test/README.md](test/README.md).

## License

MIT
