// Runs the load report against small stand-in sites.
// Run: node --test tool/test_load_report.mjs
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";

import {
  compare,
  estimate,
  findBaseline,
  findChrome,
  main,
  measure,
  measureTogether,
  median,
  plainlyPasses,
  render,
  serve,
  summarize,
} from "./load_report.mjs";

// A page that loads one cacheable script and one revalidated file, then says
// its first screen is up, as Loom's page does. [wait] is how long it takes.
function site({ wait = 30, revision = "0123456789abcdef0123456789abcdef01234567" } = {}) {
  const dir = mkdtempSync(join(tmpdir(), "loom-load-test-"));
  mkdirSync(join(dir, "app"));
  writeFileSync(join(dir, "app", "main.js"), "window.started = true;");
  writeFileSync(join(dir, "version.json"), "{}");
  writeFileSync(join(dir, "loom-web-revision"), `${revision}\n`);
  writeFileSync(
    join(dir, "index.html"),
    `<!doctype html><link rel="icon" href="data:,"><script src="app/main.js"></script><script>
      fetch("version.json").then(() => setTimeout(() => dispatchEvent(new Event("loom-app-ready")), ${wait}));
    </script>`,
  );
  return dir;
}

test("median takes the middle load", () => {
  assert.equal(median([900, 300, 500]), 500);
  assert.equal(median([400, 200]), 300);
});

test("the error of a mean is worked out from the loads", () => {
  // Deviations -2, 0, 0, 2: variance 8/3, over four loads.
  const { mean, standardError, loads } = estimate([98, 100, 100, 102]);
  assert.equal(mean, 100);
  assert.equal(loads, 4);
  assert.ok(Math.abs(standardError - Math.sqrt(8 / 3 / 4)) < 1e-9);
  assert.equal(estimate([100, 100, 100]).standardError, 0);
});

test("one load has an unknown error, not none", () => {
  assert.deepEqual(estimate([250]), { mean: 250, standardError: null, loads: 1 });
  const load = { ms: 250, requests: 1, network: 1, bytes: 1 };
  const once = { signedIn: false, cold: [load], warm: [load] };
  assert.deepEqual(summarize(once).warm, { meanMs: 250, standardErrorMs: null, loads: 1 });
  assert.match(render({ target: "x", ...once }), /\| 0\.25 s ± unknown \| 1 \|/);
});

test("with several launches of Chrome the error is the one between them", () => {
  // Within a launch the loads agree; the launches are 90, 100 and 110.
  const { mean, standardError, loads } = estimate([90, 90, 100, 100, 110, 110], 3);
  assert.equal(mean, 100);
  assert.equal(loads, 6);
  assert.ok(Math.abs(standardError - 10 / Math.sqrt(3)) < 1e-9);
  assert.throws(() => estimate([1, 2, 3], 2), /same number/);
});

// Two launches' worth of pairs, six launches: what the baseline took, and the
// new build [factor] times that, off by [noise] one way and then the other.
const before = [600, 640, 610, 630, 620, 600, 650, 610, 600, 620, 640, 630];
const after = (factor, noise = 0.01) => before.map((ms, i) => ms * factor * (1 + (i % 4 < 2 ? noise : -noise)));

test("a build is too slow only when it is over 10% slower beyond the error", () => {
  const slow = compare(before, after(1.2), 6);
  assert.ok(Math.abs(slow.change - 0.2) < 0.005, `${slow.change}`);
  assert.ok(slow.atLeast > 0.18 && slow.atLeast < slow.change);
  assert.equal(slow.slower, true);

  // 14% slower, but the launches disagree by far more than 4%.
  const unsure = compare(before, after(1.14, 0.08), 6);
  assert.ok(unsure.change > 0.1 && unsure.atLeast < 0.1);
  assert.equal(unsure.slower, false);

  assert.equal(compare(before, after(1.08), 6).slower, false);
  const same = compare(before, before, 6);
  assert.deepEqual([same.change, same.standardError, same.slower], [0, 0, false]);
  const fast = compare(before, after(0.7), 6);
  assert.ok(fast.change < -0.29);
  assert.equal(fast.slower, false);
});

test("a few launches cannot fail a build", () => {
  assert.equal(compare([100, 100, 100, 100], [200, 200, 200, 200], 4).slower, false);
  assert.equal(compare([100, 100, 100, 100, 100], [200, 200, 200, 200, 200], 5).slower, true);
  const one = compare([100, 100], [150, 150], 1);
  assert.deepEqual([one.standardError, one.atLeast, one.slower], [null, null, false]);
  assert.throws(() => compare([1], [1, 2], 1), /pairs/);
});

// How often jobs fail and how many launches they take, with assumed noise:
// warm loads that vary by 12%, about as they did in CI, one in forty taking
// half as long again, and launches that favour one build by 6%. That last one
// is a guess, never measured in CI: at 3% a slowdown of 20% is caught 88% of
// the time, at 6% 80%, and at 12% 58%.
function simulate(slowdown, { jobs = 4000, launches = 12, runs = 4 } = {}) {
  let seed = 13;
  const random = () => {
    seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 2 ** 32;
  };
  const normal = () => Math.sqrt(-2 * Math.log(1 - random())) * Math.cos(2 * Math.PI * random());
  const load = () => 230 * Math.exp(0.12 * normal()) * (random() < 1 / 40 ? 1.5 : 1);
  let [failed, made] = [0, 0];
  for (let i = 0; i < jobs; i++) {
    const steady = Array(launches * runs).fill({ ms: 600 });
    const [old, now] = [0, 1].map(() => ({ launches: 0, cold: [], warm: [] }));
    do {
      const favour = Math.exp(0.06 * normal());
      for (let run = 0; run < runs; run++) {
        old.warm.push({ ms: Math.round(load()) });
        now.warm.push({ ms: Math.round(load() * favour * (1 + slowdown)) });
      }
      for (const build of [old, now]) build.cold = steady.slice(0, ++build.launches * runs);
    } while (now.launches < launches && !plainlyPasses([old, now]));
    made += now.launches;
    const ms = ({ warm }) => warm.map((one) => one.ms);
    if (compare(ms(old), ms(now), now.launches).slower) failed++;
  }
  return { failed: failed / jobs, launches: made / jobs };
}

test("a build like the last one passes, and soon; a much slower one seldom does", () => {
  const same = simulate(0);
  assert.ok(same.failed < 0.001, `${same.failed}`);
  assert.ok(same.launches < 9, `${same.launches}`);
  assert.ok(simulate(0.05).failed < 0.01);
  // Exactly at the limit is where the 95% is.
  assert.ok(simulate(0.1).failed < 0.065);
  const slow = simulate(0.2);
  assert.ok(slow.failed > 0.8, `${slow.failed}`);
  assert.ok(slow.launches > 11.9);
  assert.ok(simulate(0.3).failed > 0.99);
});

test("only a build that plainly passes ends a comparison early", () => {
  const loads = (all) => all.map((ms) => ({ ms }));
  const both = (ms, launches = 6) => ({ launches, cold: loads(ms), warm: loads(ms) });
  assert.equal(plainlyPasses([both(before), both(after(1))]), true);
  assert.equal(plainlyPasses([both(before.slice(0, 10), 5), both(after(1).slice(0, 10), 5)]), false);
  assert.equal(plainlyPasses([both(before), both(after(1.2))]), false);
  assert.equal(plainlyPasses([both(before), both(after(1.08, 0.08))]), false);
  // Cold passes plainly, warm does not.
  assert.equal(plainlyPasses([both(before), { ...both(after(1)), warm: loads(after(1.2)) }]), false);
});

test("the report states both means against the budgets", () => {
  const load = (ms) => ({ ms, requests: 12, network: 3, bytes: 4_200_000 });
  const text = render({
    revision: "0123456789abcdef0123456789abcdef01234567",
    target: "served locally",
    signedIn: false,
    cold: [load(2100), load(900), load(1100)],
    warm: [load(410), load(350), load(390)],
  });
  assert.match(text, /Build `0123456789ab`/);
  assert.match(text, /no account/);
  assert.match(text, /\| Cold [^|]*\| 1\.37 s ± 371 ms \| 3 \| 0\.90 s to 2\.10 s \| under 5\.00 s \| within \| 12 \| 3 \| 4\.20 MB \|/);
  assert.match(text, /\| Warm reload \| 0\.38 s ± 18 ms \| 3 \| [^|]*\| about 0\.20 s, ceiling 0\.50 s \| within ceiling, over target \|/);
  assert.match(text, /The first load of each kind in a launch is left out/);
  const slow = render({ target: "x", signedIn: true, cold: [load(6000)], warm: [load(700)] });
  assert.match(slow, /Build unknown/);
  assert.match(slow, /signed in/);
  assert.match(slow, /\| 6\.00 s ± unknown \| 1 \| [^|]* \| under 5\.00 s \| over \|/);
  assert.match(slow, /\| 0\.70 s ± unknown \| 1 \| [^|]* \| about 0\.20 s, ceiling 0\.50 s \| over \|/);
});

test("the report gives the change with its error, or says why there is none", () => {
  const loads = (all) => all.map((ms) => ({ ms, requests: 1, network: 1, bytes: 1 }));
  const build = { target: "x", signedIn: false, launches: 6 };
  const slow = after(1.2);
  const same = after(1);
  const text = render({
    ...build,
    cold: loads(slow),
    warm: loads(same),
    stuck: 3,
    baseline: { revision: "fedcba9876543210fedcba9876543210fedcba98", cold: loads(before), warm: loads(before), stuck: 1 },
    comparison: { cold: compare(before, slow, 6), warm: compare(before, same, 6) },
  });
  assert.match(text, /Compared with build `fedcba987654`/);
  assert.match(text, /\| Cold \| 0\.62 s \| \+(19|20)\.\d% ± 0\.\d% \| \+1\d\.\d% \| \*\*too slow\*\* \|/);
  assert.match(text, /\| Warm reload \| 0\.62 s \| [+-]0\.\d% ± 0\.\d% \| -\d\.\d% \| passes \|/);
  assert.match(text, /made again: 3 of this build, 1 of the earlier one\./);
  const alone = render({ ...build, stuck: 2, cold: loads(slow), warm: loads(same), note: "there is none" });
  assert.match(alone, /Not compared with an earlier build: there is none\./);
  assert.doesNotMatch(alone, /too slow/);
  assert.match(alone, /made again: 2 of this build\./);
});

test("a baseline has to be the build that was looked up", () => {
  const revision = "fedcba9876543210fedcba9876543210fedcba98";
  const dir = site({ revision });
  try {
    assert.deepEqual(findBaseline(dir, revision), { dir, known: true });
    assert.deepEqual(findBaseline(dir), { dir, known: true });
    // There being none is an answer; the others leave it open whether this
    // build is a slow one, so it is not to be compared with.
    assert.equal(findBaseline(dir, "none").known, true);
    for (const [where, wanted] of [
      [dir, "unknown"],
      [dir, ""],
      [dir, "0".repeat(40)],
      [join(dir, "missing"), revision],
    ]) {
      const found = findBaseline(where, wanted);
      assert.equal(found.dir, undefined);
      assert.equal(found.known, false);
      assert.ok(found.note);
    }
  } finally {
    rmSync(dir, { recursive: true });
  }
});

test("a link out of the site is not followed", async () => {
  const dir = site();
  const outside = site({ revision: "outside" });
  symlinkSync(join(outside, "loom-web-revision"), join(dir, "revision.txt"));
  symlinkSync(outside, join(dir, "app", "outside"));
  const server = await serve(dir);
  try {
    assert.equal((await fetch(server.url + "revision.txt")).status, 404);
    assert.equal((await fetch(server.url + "app/outside/version.json")).status, 404);
    assert.equal((await fetch(server.url + "version.json")).status, 200);
  } finally {
    await server.close();
    rmSync(dir, { recursive: true });
    rmSync(outside, { recursive: true });
  }
});

test("the server caches app/ for good and answers app routes with the page", async () => {
  const dir = site();
  const server = await serve(dir);
  try {
    const script = await fetch(server.url + "app/main.js");
    assert.match(script.headers.get("cache-control"), /immutable/);
    assert.equal(script.headers.get("cross-origin-opener-policy"), "same-origin");
    const page = await fetch(server.url + "room/abc");
    assert.equal(page.headers.get("cache-control"), "no-cache");
    assert.match(await page.text(), /loom-app-ready/);
    assert.equal((await fetch(server.url + "missing.js")).status, 404);
    const again = await fetch(server.url + "version.json", { headers: { "If-None-Match": page.headers.get("etag") } });
    assert.equal(again.status, 200);
    const same = await fetch(server.url + "version.json", { headers: { "If-None-Match": again.headers.get("etag") } });
    assert.equal(same.status, 304);
  } finally {
    await server.close();
    rmSync(dir, { recursive: true });
  }
});

const skip = !findChrome() ? "no Chrome" : typeof WebSocket === "undefined" ? "needs Node 22" : false;

test("a cold load fetches everything and a warm reload reuses the cache", { skip }, async () => {
  const dir = site();
  const server = await serve(dir);
  try {
    const { signedIn, cold, warm, discarded } = await measure({ url: server.url, runs: 2, workerWaitMs: 200 });
    assert.equal(signedIn, false);
    assert.equal(cold.length, 2);
    assert.equal(warm.length, 2);
    assert.equal(discarded.cold.length, 1);
    assert.equal(discarded.warm.length, 1);
    for (const load of [...cold, ...warm]) {
      assert.ok(load.ms > 0 && load.ms < 30000, `time ${load.ms}`);
      assert.equal(load.requests, 3);
    }
    // The page, its script and version.json all come over the network cold.
    for (const load of cold) {
      assert.equal(load.network, 3);
      assert.ok(load.bytes > 0);
    }
    // Warm, the immutable script is read from the cache.
    for (const load of warm) assert.equal(load.network, 2);
  } finally {
    await server.close();
    rmSync(dir, { recursive: true });
  }
});

test("two sites are loaded in turn, and each load is timed on its own page", { skip }, async () => {
  const [quick, slow] = [site(), site({ wait: 330 })];
  const servers = [await serve(quick), await serve(slow)];
  try {
    const urls = servers.map(({ url }) => url);
    const [a, b] = await measureTogether({ urls, runs: 2, launches: 2, workerWaitMs: 200 });
    for (const kind of ["cold", "warm"]) {
      assert.equal(a[kind].length, 4);
      assert.equal(a.discarded[kind].length, 2);
      for (const load of a[kind]) assert.ok(load.ms >= 30, `${kind} ${load.ms}`);
      for (const load of b[kind]) assert.ok(load.ms >= 330, `${kind} ${load.ms}`);
      assert.ok(median(b[kind].map(({ ms }) => ms)) > median(a[kind].map(({ ms }) => ms)) + 150);
    }
  } finally {
    for (const server of servers) await server.close();
    for (const dir of [quick, slow]) rmSync(dir, { recursive: true });
  }
});

test("the launches end when the results are settled", { skip }, async () => {
  const dir = site();
  const server = await serve(dir);
  try {
    const settled = ([{ launches }]) => launches === 2;
    const [result] = await measureTogether({ urls: [server.url], runs: 1, launches: 9, workerWaitMs: 200, settled });
    assert.deepEqual([result.launches, result.cold.length, result.warm.length], [2, 2, 2]);
  } finally {
    await server.close();
    rmSync(dir, { recursive: true });
  }
});

test("a page that never shows its first screen is named, after a second try", { skip }, async () => {
  const [good, bad] = [site(), site({ wait: 1e6 })];
  const servers = [await serve(good), await serve(bad)];
  try {
    const urls = servers.map(({ url }) => url);
    await assert.rejects(measureTogether({ urls, runs: 1, timeoutMs: 1500, workerWaitMs: 200 }), { url: urls[1] });
  } finally {
    for (const server of servers) await server.close();
    for (const dir of [good, bad]) rmSync(dir, { recursive: true });
  }
});

// The whole command as CI runs it, with the runner's files.
async function report(args) {
  const dir = mkdtempSync(join(tmpdir(), "loom-load-out-"));
  const files = { GITHUB_OUTPUT: join(dir, "output"), GITHUB_STEP_SUMMARY: join(dir, "summary") };
  const saved = Object.fromEntries(Object.keys(files).map((name) => [name, process.env[name]]));
  Object.assign(process.env, files);
  try {
    const code = await main([...args, "--json", join(dir, "report.json")], { workerWaitMs: 200 });
    const read = (name) => readFileSync(join(dir, name), "utf8");
    return { code, output: read("output"), summary: read("summary"), json: JSON.parse(read("report.json")) };
  } finally {
    for (const [name, value] of Object.entries(saved)) {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
    rmSync(dir, { recursive: true });
  }
}

test("a much slower build fails and is not accepted; its report is still written", { skip }, async () => {
  const revision = "fedcba9876543210fedcba9876543210fedcba98";
  const [quick, slow] = [site({ revision }), site({ wait: 1500 })];
  try {
    const args = ["--site", slow, "--baseline", quick, "--baseline-revision", revision, "--runs", "1", "--launches", "5"];
    const { code, output, summary, json } = await report(args);
    assert.equal(code, 1);
    assert.equal(output, "accepted=false\n");
    assert.match(summary, /too slow/);
    assert.equal(json.comparison.cold.slower, true);
    assert.equal(json.baseline.revision, revision);
    assert.equal(json.summary.cold.loads, 5);
    assert.ok(json.summary.cold.standardErrorMs > 0);
  } finally {
    for (const dir of [quick, slow]) rmSync(dir, { recursive: true });
  }
});

test("without a baseline the build is reported and passes", { skip }, async () => {
  const dir = site();
  try {
    const args = ["--site", dir, "--baseline", join(dir, "none"), "--runs", "2", "--baseline-revision"];
    const none = await report([...args, "none"]);
    assert.deepEqual([none.code, none.output, none.json.comparison], [0, "accepted=true\n", null]);
    assert.match(none.summary, /Not compared with an earlier build/);
    const unknown = await report([...args, "unknown"]);
    assert.deepEqual([unknown.code, unknown.output], [0, "accepted=false\n"]);
  } finally {
    rmSync(dir, { recursive: true });
  }
});
