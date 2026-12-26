# Tests

`suite.luau` holds the cases. `regression` cases must pass on raild3x/component 0.2.0 and on this fork; `fix` cases cover what the fork changed.

## From the command line

Needs [Lune](https://lune-org.github.io/docs) and the dependencies in `Packages` (`wally install`). Runs the suite against a mock engine, with immediate and with deferred signals:

```bash
lune run test/lune/run
```

`--component <dir>` runs it on another build, and `--packages <dir>` takes the dependencies from another Wally `Packages` folder. `--memory` prints memory figures.

## In Studio

The real engine is the authority. During a playtest, run this from the command bar on the server and on the client, with the `test` folder synced next to the package:

```lua
for _, result in require(test.suite).run(require(Packages.Component)) do
	print(if result.passed then "PASS" else "FAIL", result.name, result.message or "")
end
```

`integration.luau` checks BaseComponent and RemoteComponent across a real server and client. `bench.luau` measures timings; compare two builds in the same session.
