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
/// The step that only a build the check accepted gets to run, and what it
/// uploads: one request lists a hundred of them, where asking each run whether
/// it was accepted takes one each.
export const acceptedStep = "Accept this build for later comparisons";
export const acceptedArtifact = "load-accepted";
/// The web job keeps its builds this long.
export const keptDays = 14;
/// A repository's jobs share 1,000 requests an hour, and an attestation or a
/// deployment that is refused fails the whole run. So a search makes at most
/// this many, and stops when no more than this many are left for the rest.
export const mostRequests = 60;
export const requestsLeft = 300;

/// The newest accepted build before run [number] of [repository], as
/// `{runId, revision}`, or `{revision: "none"}` or `{revision: "unknown", why}`.
/// [get] fetches a path of GitHub's API as JSON, or null where there is nothing.
///
/// With no accepted build, the answer is "unknown" while an earlier run that
/// has this check is unfinished, or finished without being accepted. That ends
/// by itself: once a run with the check is older than builds are kept and none
/// since was accepted, no build can be compared any more, the answer is "none"
/// whatever else is running, and the check starts over with the build that
/// asked. How many builds were refused in between makes no difference: the
/// runs and the accepted builds come in lists of a hundred.
export async function findBuild({ get, repository, runId, number, now = Date.now() }) {
  const oldest = now - keptDays * 24 * 60 * 60 * 1000;
  const old = ({ created_at }) => Date.parse(created_at) < oldest;
  const actions = `repos/${repository}/actions`;

  // Anybody's pull request can upload something of this name, so it only says
  // which of main's runs to look at.
  const marked = new Set();
  for (let page = 1; ; page++) {
    const { artifacts } = await get(`${actions}/artifacts?name=${acceptedArtifact}&per_page=100&page=${page}`);
    for (const { name, workflow_run: run } of artifacts) if (name === acceptedArtifact && run) marked.add(run.id);
    if (artifacts.length < 100 || artifacts.every(old)) break;
  }

  const hasCheck = (run) => get(`repos/${repository}/contents/tool/load_baseline.mjs?ref=${run.head_sha}`);
  const report = async (run) => {
    const { jobs } = await get(`${actions}/runs/${run.id}/jobs?per_page=100`);
    return jobs.find(({ name }) => name === job)?.steps ?? [];
  };

  const recent = [];
  search: for (let page = 1; ; page++) {
    const { workflow_runs: listed } = await get(
      `${actions}/workflows/ci.yml/runs?branch=main&event=push&per_page=100&page=${page}`,
    );
    for (const run of listed) {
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

      if (old(run)) {
        // The check has been here for as long as builds are kept: start over.
        if (await hasCheck(run)) return { revision: "none" };
        break search;
      }
      recent.push(run);
      if (!marked.has(run.id) || run.status !== "completed" || run.conclusion !== "success") continue;
      // The job may have been run again since, and refused the build.
      const steps = await report(run);
      if (!steps.some(({ name, conclusion }) => name === acceptedStep && conclusion === "success")) continue;
      const { artifacts } = await get(`${actions}/runs/${run.id}/artifacts?name=${artifact}&per_page=100`);
      if (artifacts.some(({ name, expired }) => name === artifact && expired === false)) {
        return { runId: run.id, revision: run.head_sha };
      }
    }
    if (listed.length < 100) break;
  }

  // Nothing to compare with. Is that because the check is new?
  for (const run of recent) {
    // This run is from before the check, and so is everything older.
    if (!(await hasCheck(run))) break;
    if (run.status !== "completed") return { revision: "unknown", why: `run ${run.id} before this one is unfinished` };
    // A job that never started has no steps: that run built nothing.
    if ((await report(run)).length > 0) {
      return { revision: "unknown", why: `run ${run.id} before this one has no build that passed` };
    }
  }
  return { revision: "none" };
}

/// Reads GitHub's API with [token], trying three times. Null for a 404. Fails
/// for good after [mostRequests], or once GitHub says that no more than
/// [requestsLeft] are left, or does not say how many.
export function github(token, api = "https://api.github.com", { request = fetch, pause = 2000 } = {}) {
  let made = 0;
  let stopped = null;
  return async (path) => {
    for (let attempt = 1; ; attempt++) {
      if (made === mostRequests) stopped ??= `${mostRequests} requests were not enough`;
      if (stopped) throw new Error(stopped);
      made++;
      try {
        const response = await request(`${api}/${path}`, {
          headers: { Accept: "application/vnd.github+json", Authorization: `Bearer ${token}` },
          signal: AbortSignal.timeout(20000),
        });
        const left = response.headers.get("x-ratelimit-remaining");
        if (!/^\d+$/.test(left ?? "")) stopped = `GitHub answered ${response.status} and not how many requests are left`;
        else if (Number(left) <= requestsLeft) stopped = `only ${left} requests are left for the repository's other jobs`;
        if (stopped) throw new Error(stopped);
        if (response.status === 404) return null;
        if (!response.ok) throw new Error(`GitHub answered ${response.status}`);
        return await response.json();
      } catch (error) {
        if (stopped || attempt === 3) throw error;
        await new Promise((done) => setTimeout(done, attempt * pause));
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
