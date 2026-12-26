# Changelog

## 0.3.0

First release of this fork, based on raild3x/component 0.2.0.

### Fixed: leaks

- Every tagged instance left a listener on the class-wide `AncestorsChanged` signal after it was untagged or streamed out. Classes now hold one listener in total.
- An instance that `ShouldConstruct` turned down, or whose `Construct` errored, was referenced for the rest of the session.
- An error in `Stop`, or in a `Stopping` or `Stopped` hook, skipped every step after it, including the hooks that clean up a component's janitor. Each step now runs, and the error is still reported.
- `Component:Destroy()` left every component running, with nothing able to stop it.

### Fixed: components that outlive their instance

- An instance untagged, destroyed or moved out of its ancestors before its deferred `Construct` ran, or while `Construct` yielded, still got a component that started and never stopped.
- Tagging an instance again while `Construct` yielded could start two components for it.
- An instance untagged right after a class was created could still get a component.
- After a `Starting` or `Started` hook stopped the component, the remaining hooks, `Start` and the update connections still ran.

### Fixed: WhileHasComponent

- A single class now passes its component, as documented, instead of a one-element array. An array of classes now passes the array, instead of only its first component.
- A sibling removed before it started now ends the callback, and a replacement runs it again.

### Fixed: setup

- `DelaySetup = false` in a class's configuration now overrides a global `Component.DelaySetup = true`.
- Calling `_setup` twice warns and returns, instead of connecting everything twice.

### Faster

- Components of a class share one extension list unless an extension uses `ShouldExtend`, which is now called once per component.
- Untagging no longer searches a list of every watched instance.
- `WhileHasComponent` uses signal connections instead of chains of promises.
- RailUtil and Trove are no longer dependencies. Janitor does the work Trove did.

### Behaviour to be aware of

- `Component:Destroy()` now stops running components, so their `Stop` methods and hooks run.
- `UpdateAncestors` visits instances in no particular order. It used to visit the most recently tagged first.
- `Extensions` arrays are read when the class is set up. Extensions added to the array later were picked up before.
