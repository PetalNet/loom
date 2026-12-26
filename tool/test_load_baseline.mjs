// Checks which build the load report is compared with, against made-up runs.
// Run: node --test tool/test_load_baseline.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import { acceptedStep, artifact, findBuild, job, keptDays, workflow } from "./load_baseline.mjs";

// Main's runs as GitHub lists them, newest first, and what else it is asked.
const repository = "example/loom";
const now = Date.parse("2026-12-26T12:00:00Z");
const run = (number, changes = {}) => ({
  id: 1000 + number,
  run_number: number,
  head_sha: String(number).padStart(40, "a"),
  head_branch: "main",
  event: "push",
  path: workflow,
  status: "completed",
  conclusion: "success",
  created_at: new Date(now - (100 - number) * 60 * 60 * 1000).toISOString(),
  repository: { full_name: repository },
  head_repository: { full_name: repository },
  ...changes,
});
const passed = [{ name: job, conclusion: "success", steps: [{ name: acceptedStep, conclusion: "success" }] }];
const kept = [{ name: artifact, expired: false }];
function find(runs, { jobs = {}, artifacts = {} } = {}) {
  const get = async (path) => {
    const id = Number(/\/runs\/(\d+)\//.exec(path)?.[1]);
    if (path.includes("/jobs")) return { jobs: jobs[id] ?? passed };
    if (path.includes("/artifacts")) return { artifacts: artifacts[id] ?? kept };
    assert.match(path, /^repos\/example\/loom\/actions\/workflows\/ci\.yml\/runs\?branch=main&event=push&status=success&/);
    const page = Number(/&page=(\d+)/.exec(path)[1]);
    return { workflow_runs: runs.slice((page - 1) * 100, page * 100) };
  };
  return findBuild({ get, repository, runId: 1100, number: 100, now });
}

test("the baseline is the newest earlier build that the check accepted", async () => {
  assert.deepEqual(await find([run(101), run(100), run(99), run(98)]), { runId: 1099, revision: run(99).head_sha });
  // Too slow, never measured, from before the check, or no longer kept.
  const jobs = {
    1099: [{ name: job, conclusion: "failure", steps: [{ name: acceptedStep, conclusion: "skipped" }] }],
    1098: [{ name: job, conclusion: "success", steps: [{ name: acceptedStep, conclusion: "skipped" }] }],
    1097: [{ name: job, conclusion: "success", steps: [] }],
    1096: [{ name: "another", conclusion: "success", steps: passed[0].steps }],
  };
  const artifacts = { 1095: [{ name: artifact, expired: true }], 1094: [] };
  const runs = [99, 98, 97, 96, 95, 94, 93].map((number) => run(number));
  assert.equal((await find(runs, { jobs, artifacts })).runId, 1093);
  assert.equal(await find(runs.slice(0, 6), { jobs, artifacts }), null);
  assert.equal(await find([]), null);
});

test("the baseline never comes from a fork, a pull request or another workflow", async () => {
  for (const changes of [
    { event: "pull_request" },
    { event: "workflow_dispatch" },
    { head_branch: "feature" },
    { head_repository: { full_name: "someone/loom" } },
    { head_repository: null },
    { repository: { full_name: "someone/loom" } },
    { path: ".github/workflows/other.yml" },
    { conclusion: "failure" },
    { status: "in_progress", conclusion: null },
    { head_sha: "main\nrun-id=1" },
    { id: "1; true" },
  ]) {
    assert.equal(await find([run(99, changes)]), null, JSON.stringify(changes));
  }
});

test("the search goes on past slow builds until builds are no longer kept", async () => {
  const jobs = {};
  const runs = [];
  for (let i = 0; i < 150; i++) {
    runs.push(run(99, { id: 5000 - i, created_at: new Date(now - i * 60 * 60 * 1000).toISOString() }));
    jobs[5000 - i] = [];
  }
  jobs[5000 - 140] = passed;
  assert.equal((await find(runs, { jobs })).runId, 5000 - 140);
  const old = run(50, { created_at: new Date(now - (keptDays + 1) * 24 * 60 * 60 * 1000).toISOString() });
  assert.equal(await find([old]), null);
});

test("the workflow and the search agree on names and on how long builds are kept", () => {
  const ci = readFileSync(new URL(`../${workflow}`, import.meta.url), "utf8");
  const section = (name) => new RegExp(`\n  ${name}:\n(?:(?: {4}.*)?\n)+`).exec(ci)[0];
  assert.match(section("web"), new RegExp(`name: ${artifact}\n(?: {10}.*\n)* {10}retention-days: ${keptDays}\n`));
  const report = section(job);
  assert.ok(report.includes(`- name: ${acceptedStep}\n        if: steps.load.outputs.accepted == 'true'`));
  // It runs two builds' pages and may fail, so it can do no harm with either.
  assert.match(report, /\n    continue-on-error: true\n/);
  assert.match(report, /\n    permissions:\n      contents: read\n      actions: read\n    steps:/);
  assert.doesNotMatch(report, /secrets\./);
  assert.doesNotMatch(ci, /needs:.*load-report/);
});
