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
//   revision  the build's commit, "none" when there is no such build, or
//             "unknown" when GitHub could not be asked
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
/// `{runId, revision}`, or null. [get] fetches a path of GitHub's API as JSON.
export async function findBuild({ get, repository, runId, number, now = Date.now() }) {
  const oldest = now - keptDays * 24 * 60 * 60 * 1000;
  const runs = `repos/${repository}/actions/workflows/ci.yml/runs?branch=main&event=push&status=success&per_page=100`;
  for (let page = 1; ; page++) {
    const { workflow_runs: listed } = await get(`${runs}&page=${page}`);
    for (const run of listed) {
      if (Date.parse(run.created_at) < oldest) return null;
      // The query asked for these; a pull request's run, or a fork's branch
      // that is also called main, must not get through if it answers loosely.
      const ours =
        run.repository?.full_name === repository &&
        run.head_repository?.full_name === repository &&
        run.head_branch === "main" &&
        run.event === "push" &&
        run.path === workflow &&
        run.status === "completed" &&
        run.conclusion === "success";
      if (!ours || run.id === runId || !(run.run_number < number)) continue;
      if (!Number.isSafeInteger(run.id) || !/^[0-9a-f]{40}$/.test(run.head_sha)) continue;

      const { jobs } = await get(`repos/${repository}/actions/runs/${run.id}/jobs?per_page=100`);
      const steps = jobs.find(({ name }) => name === job)?.steps ?? [];
      if (!steps.some(({ name, conclusion }) => name === acceptedStep && conclusion === "success")) continue;

      const { artifacts } = await get(`repos/${repository}/actions/runs/${run.id}/artifacts?name=${artifact}&per_page=100`);
      if (artifacts.some(({ name, expired }) => name === artifact && expired === false)) {
        return { runId: run.id, revision: run.head_sha };
      }
    }
    if (listed.length < 100) return null;
  }
}

/// Reads GitHub's API with [token], trying three times.
export function github(token, api = "https://api.github.com") {
  return async (path) => {
    for (let attempt = 1; ; attempt++) {
      try {
        const response = await fetch(`${api}/${path}`, {
          headers: { Accept: "application/vnd.github+json", Authorization: `Bearer ${token}` },
          signal: AbortSignal.timeout(20000),
        });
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
  console.log(found ? `Comparing with ${found.revision} from run ${found.runId}` : "No earlier build to compare with");
  appendFileSync(env.GITHUB_OUTPUT, found ? `revision=${found.revision}\nrun-id=${found.runId}\n` : "revision=none\n");
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await main(process.env);
