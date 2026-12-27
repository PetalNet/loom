# The Rust checks of .github/workflows/ci.yml, for Six.
app [plan] { pf: platform ".out/platform/main.roc", roc: "0.1.0" }

import pf.Cargo
import pf.Ci
import pf.Plan

# The core shares its directory with the bridge and a Flutter package. Its tests
# also read core/testdata and the draft MSC.
core : Cargo.Member
core = {
	name: "//core",
	root: "",
	sources: ["core/Cargo.toml", "core/src", "core/examples", "core/testdata", "docs/draft-sync-msc.md"],
	member: "loom-core",
	features: [],
	settings: [
		# Backtraces keep line numbers, and the results are smaller.
		"profile.dev.debug=\"line-tables-only\"",
		# Every crate gets the features that the whole workspace asks for, so the
		# core is compiled once.
		"resolver.feature-unification=\"workspace\"",
	],
}

bridge : Cargo.Member
bridge = { ..core, name: "//bridge", member: "rust_lib_loom_spike" }

preview : Cargo.Member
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
					# Most tests wait on timeouts rather than the CPU, so more run at
					# once than the runner has cores.
					Ci.job("test", [Cargo.test_with(core, { threads: 8 })]),
				],
			},
		),
	],
}
