// Finds the build that the load report compares a new main build with (#13):
// the newest one that main made before it, still kept, that the same check
// accepted. A build that was too slow is therefore never what the next one is
// compared with.
//
//     GH_TOKEN=... node tool/load_baseline.mjs
//
// Runs in CI's load-report job, on the runner's own GITHUB_* variables, and
// needs only to read Actions. Writes two outputs for the job's next steps:
//
//   revision  the build's commit; "none" when there is no such build, so that
//             this one may be the first; or "unknown" when there should be one
//             or may soon be, or GitHub could not be asked. A build is not
//             accepted on "unknown", since nothing says it is not a slow one
//   run-id    the run that made it, when there is one
import { appendFileSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";

export const workflow = ".github/workflows/ci.yml";
export const job = "load-report";
export const artifact = "loom-web";
/// The step that only a build the check accepted gets to run.
export const acceptedStep = "Accept this build for later comparisons";
/// The web job keeps its builds this long.
export const keptDays = 14;

/// The newest accepted build before run [number] of [repository], as
/// `{runId, revision}`, or `{revision: "none"}` or `{revision: "unknown", why}`.
/// [get] fetches a path of GitHub's API as JSON, or null where there is nothing.
///
/// With no accepted build, the answer is "unknown" while an earlier run that
/// has this check is unfinished, or finished without being accepted. That ends
/// by itself: once a run with the check is older than builds are kept and none
/// since was accepted, no build can be compared any more, the answer is "none"
/// whatever else is running, and the check starts over with the build that
/// asked. Running the load-report job of the first run with the check again
/// ends it sooner: nothing comes before that one.
export async function findBuild({ get, repository, runId, number, now = Date.now() }) {
  const oldest = now - keptDays * 24 * 60 * 60 * 1000;
  const runs = `repos/${repository}/actions/workflows/ci.yml/runs?branch=main&event=push&per_page=100`;
  let why = null;
  const without = () => (why ? { revision: "unknown", why } : { revision: "none" });
  for (let page = 1; ; page++) {
    const { workflow_runs: listed } = await get(`${runs}&page=${page}`);
    // Asked ten at a time: with a slow build standing for days there are
    // hundreds to go through, and this step has two minutes.
    const jobsOf = new Map();
    const hasCheck = (run) => get(`repos/${repository}/contents/tool/load_baseline.mjs?ref=${run.head_sha}`);
    const jobs = (run) => {
      if (!jobsOf.has(run.id)) {
        const next = listed.slice(listed.indexOf(run)).filter(({ status }) => status === "completed");
        for (const { id } of next.slice(0, 10)) {
          const answer = get(`repos/${repository}/actions/runs/${id}/jobs?per_page=100`);
          // One that turns out not to be needed may fail.
          answer.catch(() => {});
          jobsOf.set(id, answer);
        }
      }
      return jobsOf.get(run.id);
    };
    for (const run of listed) {
      const expired = Date.parse(run.created_at) < oldest;
      if (expired && !why) return without();
      // The query asked for these; a pull request's run, or a fork's branch
      // that is also called main, must not get through if it answers loosely.
      const ours =
        run.repository?.full_name === repository &&
        run.head_repository?.full_name === repository &&
        run.head_branch === "main" &&
        run.event === "push" &&
        run.path === workflow;
      if (!ours || run.id === runId || !(run.run_number < number)) continue;
      if (!Number.isSafeInteger(run.id) || !/^[0-9a-f]{40}$/.test(run.head_sha)) continue;

      if (run.status !== "completed") {
        // Its jobs are not all listed yet, so its commit says whether it has
        // the check. One from before the check has nothing to wait for.
        if (!expired && (await hasCheck(run))) {
          why ??= `run ${run.id} before this one is unfinished`;
        }
        continue;
      }
      // GitHub lists the steps that were skipped too, but none for a job that
      // never started: that run built nothing to compare with.
      const report = (await jobs(run)).jobs.find(({ name }) => name === job);
      if (!report?.steps?.length) continue;
      const accepted = report.steps.find(({ name }) => name === acceptedStep);
      // This run is from before the check, and so is everything older. A job
      // that was cut short may not list all its steps, so its commit says.
      if (!accepted && (report.conclusion === "success" || !(await hasCheck(run)))) return without();
      if (expired) return { revision: "none" };
      why ??= `run ${run.id} before this one has no build that passed`;
      if (run.conclusion !== "success" || accepted?.conclusion !== "success") continue;

      const { artifacts } = await get(`repos/${repository}/actions/runs/${run.id}/artifacts?name=${artifact}&per_page=100`);
      if (artifacts.some(({ name, expired }) => name === artifact && expired === false)) {
        return { runId: run.id, revision: run.head_sha };
      }
    }
    if (listed.length < 100) return without();
  }
}

/// Reads GitHub's API with [token], trying three times. Null for a 404.
export function github(token, api = "https://api.github.com") {
  return async (path) => {
    for (let attempt = 1; ; attempt++) {
      try {
        const response = await fetch(`${api}/${path}`, {
          headers: { Accept: "application/vnd.github+json", Authorization: `Bearer ${token}` },
          signal: AbortSignal.timeout(20000),
        });
        if (response.status === 404) return null;
        if (!response.ok) throw new Error(`GitHub answered ${response.status}`);
        return await response.json();
      } catch (error) {
        if (attempt === 3) throw error;
        await new Promise((done) => setTimeout(done, attempt * 2000));
      }
    }
  };
}

async function main(env) {
  let found;
  try {
    found = await findBuild({
      get: github(env.GH_TOKEN, env.GITHUB_API_URL),
      repository: env.GITHUB_REPOSITORY,
      runId: Number(env.GITHUB_RUN_ID),
      number: Number(env.GITHUB_RUN_NUMBER),
    });
  } catch (error) {
    // The new build is still measured, and the report says there was nothing
    // to compare it with.
    console.log(`Could not look for an earlier build: ${error.message}`);
    appendFileSync(env.GITHUB_OUTPUT, "revision=unknown\n");
    return;
  }
  const { revision, runId, why } = found;
  console.log(runId ? `Comparing with ${revision} from run ${runId}` : `No earlier build to compare with${why ? `: ${why}` : ""}`);
  appendFileSync(env.GITHUB_OUTPUT, `revision=${revision}\n${runId ? `run-id=${runId}\n` : ""}`);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await main(process.env);
