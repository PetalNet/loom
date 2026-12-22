# The Rust checks of .github/workflows/ci.yml, for Six.
app [plan] { pf: platform ".out/platform/main.roc", roc: "0.1.0" }

import pf.Cargo
import pf.Ci
import pf.Plan

# The core shares its directory with the bridge and a Flutter package.
core = { name: "//core", root: "", sources: ["core/Cargo.toml", "core/src", "core/examples"], member: "loom-core", features: [] }

bridge = { ..core, name: "//bridge", member: "rust_lib_loom_spike" }

preview = { ..core, name: "//preview", member: "loom-preview" }

plan : Plan
plan = {
	outputs: [],
	workflows: [
		Ci.workflow(
			"ci",
			{
				on: [Push("main"), PullRequest],
				jobs: [
					Ci.job("format", [Cargo.format(core), Cargo.format(bridge)]),
					Ci.job("clippy", [Cargo.clippy(core), Cargo.clippy(bridge), Cargo.clippy(preview)]),
					Ci.job("test", [Cargo.test(core)]),
				],
			},
		),
	],
}
