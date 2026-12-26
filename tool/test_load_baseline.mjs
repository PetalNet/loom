// Checks which build the load report is compared with, against made-up runs.
// Run: node --test tool/test_load_baseline.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import {
  acceptedArtifact,
  acceptedStep,
  artifact,
  findBuild,
  github,
  job,
  keptDays,
  mostRequests,
  requestsLeft,
  workflow,
} from "./load_baseline.mjs";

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
const accepts = (jobs) => jobs.some(({ steps }) => steps.some((step) => step.name === acceptedStep && step.conclusion === "success"));
/// GitHub's answers about [runs]. [marked] are the runs with an accepted
/// build's artifact, as (run, creation time); by default those that have one.
function answers(runs, { jobs = {}, artifacts = {}, unchecked = [], marked } = {}) {
  marked ??= runs.filter(({ id }) => accepts(jobs[id] ?? passed));
  const marks = marked.map(({ id, created_at }) => ({ name: acceptedArtifact, created_at, workflow_run: { id } }));
  return (path) => {
    const id = Number(/\/runs\/(\d+)\//.exec(path)?.[1]);
    const page = Number(/&page=(\d+)$/.exec(path)?.[1]);
    const part = (all) => all.slice((page - 1) * 100, page * 100);
    if (path.includes("/contents/")) {
      const sha = /^repos\/example\/loom\/contents\/tool\/load_baseline\.mjs\?ref=(\w{40})$/.exec(path)[1];
      return unchecked.includes(sha) ? null : { type: "file" };
    }
    if (path.includes("/jobs")) return { jobs: jobs[id] ?? passed };
    if (path.startsWith(`repos/example/loom/actions/artifacts?name=${acceptedArtifact}&per_page=100&`)) {
      return { artifacts: part(marks) };
    }
    if (path.includes("/artifacts")) return { artifacts: artifacts[id] ?? kept };
    assert.match(path, /^repos\/example\/loom\/actions\/workflows\/ci\.yml\/runs\?branch=main&event=push&per_page=100&/);
    return { workflow_runs: part(runs) };
  };
}
function find(runs, options) {
  const answer = answers(runs, options);
  return findBuild({ get: async (path) => answer(path), repository, runId: 1100, number: 100, now });
}

test("the baseline is the newest earlier build that the check accepted", async () => {
  assert.deepEqual(await find([run(101), run(100), run(99), run(98)]), { runId: 1099, revision: run(99).head_sha });
  // Too slow, never measured, never started, or no longer kept.
  const jobs = {
    1099: [{ name: job, conclusion: "failure", steps: [{ name: acceptedStep, conclusion: "skipped" }] }],
    1098: [{ name: job, conclusion: "success", steps: [{ name: acceptedStep, conclusion: "skipped" }] }],
    1097: [{ name: job, conclusion: "skipped", steps: [] }],
    1096: [{ name: "another", conclusion: "success", steps: passed[0].steps }],
  };
  const artifacts = { 1095: [{ name: artifact, expired: true }], 1094: [] };
  const runs = [99, 98, 97, 96, 95, 94, 93].map((number) => run(number));
  assert.equal((await find(runs, { jobs, artifacts })).runId, 1093);
  // Nothing before the first build with the check counts.
  const unchecked = [96, 95, 94, 93].map((number) => run(number).head_sha);
  const fresh = { jobs: { ...jobs, 1096: before, 1095: before, 1094: before, 1093: before }, unchecked };
  assert.equal((await find(runs, fresh)).revision, "unknown");
  assert.equal((await find(runs.slice(2), fresh)).revision, "none");
  assert.equal((await find(runs.slice(0, 6), { jobs, artifacts })).revision, "unknown");
  assert.deepEqual(await find([]), { revision: "none" });
});

const refused = [{ name: job, conclusion: "failure", steps: [{ name: acceptedStep, conclusion: "skipped" }] }];
const before = [{ name: job, conclusion: "success", steps: [{ name: "Time cold and warm loads", conclusion: "success" }] }];
const unstarted = [{ name: job, conclusion: "skipped", steps: [] }];
const unfinished = { status: "in_progress", conclusion: null };
const daysOld = (days) => ({ created_at: new Date(now - days * 24 * 60 * 60 * 1000).toISOString() });

test("the first build with the check has none before it, whatever is still running", async () => {
  // Main as it is when the check arrives: only runs from before it.
  const runs = [run(99, unfinished), run(98), run(97, { conclusion: "failure" }), run(50, daysOld(20))];
  const jobs = { 1098: before, 1097: unstarted, 1050: before };
  const unchecked = runs.map(({ head_sha }) => head_sha);
  assert.deepEqual(await find(runs, { jobs, unchecked }), { revision: "none" });
});

test("an earlier run that is unfinished may still be accepted, so it is not none", async () => {
  const found = await find([run(99, unfinished), run(98)], { jobs: { 1098: before } });
  assert.deepEqual([found.revision, found.runId], ["unknown", undefined]);
  assert.match(found.why, /1099 .*unfinished/);
  // An older accepted build is there to compare with, so there is no need to wait.
  assert.equal((await find([run(99, unfinished), run(98)])).runId, 1098);
});

test("earlier runs with the check but none accepted are not none", async () => {
  assert.equal((await find([run(99), run(98)], { jobs: { 1099: refused, 1098: before } })).revision, "unknown");
  // Cut short, so that the step is not listed.
  const cut = [{ name: job, conclusion: "cancelled", steps: [{ name: "Set up job", conclusion: "cancelled" }] }];
  assert.equal((await find([run(99)], { jobs: { 1099: cut } })).revision, "unknown");
  const old = { jobs: { 1099: cut }, unchecked: [run(99).head_sha] };
  assert.deepEqual(await find([run(99)], old), { revision: "none" });
  // Its build was accepted, but another job failed or the build is gone.
  assert.equal((await find([run(99, { conclusion: "failure" })])).revision, "unknown");
  assert.equal((await find([run(99)], { artifacts: { 1099: [] } })).revision, "unknown");
  // It was accepted at first, and refused when the job was run again.
  assert.equal((await find([run(99)], { jobs: { 1099: refused }, marked: [run(99)] })).revision, "unknown");
  assert.equal((await find([run(99, { conclusion: "failure" })], { jobs: { 1099: unstarted } })).revision, "none");
});

test("the check starts over once nothing it accepted is kept, even on a busy main", async () => {
  const runs = [run(99, unfinished), run(98), run(97), run(60, daysOld(keptDays + 1)), run(59, daysOld(keptDays + 2))];
  const jobs = { 1098: refused, 1097: refused, 1060: unstarted };
  // The last accepted build is no longer kept.
  assert.deepEqual(await find(runs, { jobs }), { revision: "none" });
  // None ever was, for as long as builds are kept.
  assert.deepEqual(await find(runs, { jobs: { ...jobs, 1059: refused } }), { revision: "none" });
  // The check is newer than that: not yet.
  const unchecked = [60, 59].map((number) => run(number).head_sha);
  assert.equal((await find(runs, { jobs: { ...jobs, 1059: before }, unchecked })).revision, "unknown");
});

test("whatever happens, some build is accepted within the time builds are kept", async () => {
  // Four pushes a day, each still running when the next comes. Every load
  // report is refused unless it is told there is none before it.
  const [runs, jobs, accepted] = [[], {}, []];
  for (let number = 1; number <= 200; number++) {
    const time = now + number * 6 * 60 * 60 * 1000;
    const listed = runs.map((earlier, i) => (i === 0 ? { ...earlier, ...unfinished } : earlier));
    const get = async (path) => {
      if (path.includes("/contents/")) return {};
      if (path.includes("/jobs")) return { jobs: jobs[/\/runs\/(\d+)\//.exec(path)[1]] };
      if (path.includes("/artifacts")) return { artifacts: [] };
      const page = Number(/&page=(\d+)/.exec(path)[1]);
      return { workflow_runs: listed.slice((page - 1) * 100, page * 100) };
    };
    const { revision } = await findBuild({ get, repository, runId: 1000 + number, number, now: time });
    // The very first is refused too, as when its measurement breaks.
    const ok = revision === "none" && number > 1;
    if (ok) accepted.push(number);
    jobs[1000 + number] = ok ? passed : refused;
    runs.unshift(run(number, { created_at: new Date(time).toISOString() }));
  }
  assert.ok(accepted[0] <= 1 + keptDays * 4 + 1, `${accepted[0]}`);
});

test("the baseline never comes from a fork, a pull request, another workflow or a failed run", async () => {
  assert.equal((await find([run(99, { conclusion: "failure" }), run(98)])).runId, 1098);
  for (const changes of [
    { event: "pull_request" },
    { event: "workflow_dispatch" },
    { head_branch: "feature" },
    { head_repository: { full_name: "someone/loom" } },
    { head_repository: null },
    { repository: { full_name: "someone/loom" } },
    { path: ".github/workflows/other.yml" },
    { head_sha: "main\nrun-id=1" },
    { id: "1; true" },
  ]) {
    // Such a run can upload an artifact that says its build was accepted.
    const other = run(99, changes);
    assert.deepEqual(await find([other], { marked: [other] }), { revision: "none" }, JSON.stringify(changes));
    assert.equal((await find([other, run(98)], { marked: [other, run(98)] })).runId, 1098);
  }
});

test("the search goes on past slow builds until builds are no longer kept", async () => {
  const jobs = {};
  const runs = [];
  for (let i = 0; i < 150; i++) {
    runs.push(run(99, { id: 5000 - i, created_at: new Date(now - i * 60 * 60 * 1000).toISOString() }));
    jobs[5000 - i] = refused;
  }
  jobs[5000 - 140] = passed;
  assert.equal((await find(runs, { jobs })).runId, 5000 - 140);
  const old = run(50, { created_at: new Date(now - (keptDays + 1) * 24 * 60 * 60 * 1000).toISOString() });
  assert.deepEqual(await find([old]), { revision: "none" });
});

// GitHub itself, as far as [github] sees it: [left] requests to begin with, or
// no word of how many.
function server(answer, left = 1000) {
  const asked = [];
  const request = async (url) => {
    asked.push(url);
    const body = answer(url.replace("https://api.github.com/", ""));
    const headers = left === null ? {} : { "x-ratelimit-remaining": String(left - asked.length) };
    return new Response(JSON.stringify(body), { status: body === null ? 404 : 200, headers });
  };
  return { asked, request };
}

test("the search leaves requests for the repository's other jobs", async () => {
  const runs = [run(99), run(98)];
  const search = (left) => {
    const { asked, request } = server(answers(runs), left);
    const get = github("token", undefined, { request, pause: 0 });
    return { asked, found: findBuild({ get, repository, runId: 1100, number: 100, now }) };
  };
  const enough = search(1000);
  assert.equal((await enough.found).runId, 1099);
  assert.equal(enough.asked.length, 4);

  const low = search(requestsLeft + 1);
  await assert.rejects(low.found, /only 300 requests are left/);
  assert.equal(low.asked.length, 1);
  // It runs low on the way.
  const lower = search(requestsLeft + 3);
  await assert.rejects(lower.found, /only 300 requests are left/);
  assert.equal(lower.asked.length, 3);

  const silent = search(null);
  await assert.rejects(silent.found, /not how many requests are left/);
  assert.equal(silent.asked.length, 1);
});

test("requests that fail are tried again, and count", async () => {
  let asked = 0;
  const request = async () => {
    asked++;
    return new Response("{}", { status: 502, headers: { "x-ratelimit-remaining": "900" } });
  };
  const get = github("token", undefined, { request, pause: 0 });
  await assert.rejects(get("a"), /502/);
  assert.equal(asked, 3);
  while (asked < mostRequests) await assert.rejects(get("b"));
  await assert.rejects(get("c"), /60 requests were not enough/);
  assert.equal(asked, mostRequests);
  await assert.rejects(get("d"), /not enough/);
  assert.equal(asked, mostRequests);
});

test("a search that takes too many requests stops", async () => {
  // A hundred builds that were accepted and then refused when run again.
  const runs = Array.from({ length: 100 }, (_, i) => run(99, { id: 5000 - i }));
  const jobs = Object.fromEntries(runs.map(({ id }) => [id, refused]));
  const { asked, request } = server(answers(runs, { jobs, marked: runs }));
  const get = github("token", undefined, { request, pause: 0 });
  await assert.rejects(findBuild({ get, repository, runId: 1100, number: 100, now }), /60 requests were not enough/);
  assert.equal(asked.length, mostRequests);
});

test("hundreds of slow builds in a row neither use up requests nor stop the check from starting over", async () => {
  // One every half hour for nearly 20 days, all refused, and one before them.
  const at = (i) => ({ id: 9000 - i, created_at: new Date(now - i * 30 * 60 * 1000).toISOString() });
  const search = async (count, good) => {
    const runs = Array.from({ length: count }, (_, i) => run(99, at(i)));
    const jobs = Object.fromEntries(runs.map(({ id }) => [id, refused]));
    jobs[9000 - good] = passed;
    const { asked, request } = server(answers(runs, { jobs }));
    const get = github("token", undefined, { request, pause: 0 });
    const found = await findBuild({ get, repository, runId: 1100, number: 100, now });
    assert.ok(asked.length < 15, `${asked.length} requests`);
    return found;
  };
  const kept = keptDays * 48;
  // The last good build is still kept: no slow one gets in.
  assert.equal((await search(950, kept - 10)).runId, 9000 - (kept - 10));
  // It is not any more: start over.
  assert.deepEqual(await search(950, kept + 10), { revision: "none" });
  // None was ever accepted, and the check is not that old yet.
  assert.equal((await search(kept - 10, kept)).revision, "unknown");
});

test("the workflow and the search agree on names and on how long builds are kept", () => {
  const ci = readFileSync(new URL(`../${workflow}`, import.meta.url), "utf8");
  const section = (name) => new RegExp(`\n  ${name}:\n(?:(?: {4}.*)?\n)+`).exec(ci)[0];
  assert.match(section("web"), new RegExp(`name: ${artifact}\n(?: {10}.*\n)* {10}retention-days: ${keptDays}\n`));
  const report = section(job);
  assert.ok(report.includes(`- name: ${acceptedStep}\n        if: steps.load.outputs.accepted == 'true'`));
  const accept = report.slice(report.indexOf(`- name: ${acceptedStep}`));
  assert.match(accept, new RegExp(`uses: actions/upload-artifact@v7\n(?: .*\n)* {10}name: ${acceptedArtifact}\n`));
  assert.match(accept, new RegExp(` {10}retention-days: ${keptDays}\n {10}overwrite: true\n`));
  // It runs two builds' pages and may fail, so it can do no harm with either.
  assert.match(report, /\n    continue-on-error: true\n/);
  assert.match(report, /\n    permissions:\n      contents: read\n      actions: read\n    steps:/);
  // A step's own limit ends it, never the job's, and a second attempt can
  // replace the first one's report.
  const [head, ...steps] = report.split(/\n      - /);
  const limits = steps.map((step) => Number(/\n        timeout-minutes: (\d+)\n/.exec(`${step}\n`)?.[1]));
  const total = limits.reduce((sum, limit) => sum + limit, 0);
  assert.ok(total + 3 <= Number(/\n    timeout-minutes: (\d+)\n/.exec(head)[1]), `${limits}`);
  assert.match(report, /name: load-report\n(?: {10}.*\n)* {10}overwrite: true\n/);
  assert.doesNotMatch(report, /secrets\./);
  assert.doesNotMatch(ci, /needs:.*load-report/);
});
