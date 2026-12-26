// Times a Loom web build's cold and warm loads in headless Chrome and counts
// the requests each makes (#13, #11). CI runs it on every main build, so each
// deployable build carries its report; it can also measure a live site.
// Given an earlier build too, it says how much slower or faster the new one
// is, and fails when that is over 10% slower even after allowing for error.
//
//     node tool/load_report.mjs --site ui/build/web
//     node tool/load_report.mjs --site ui/build/web --baseline ../before/web --launches 10
//     node tool/load_report.mjs --url https://loom.example/ --profile ~/loom-perf
//
// --site DIR      serve a built site from DIR and measure that
// --url URL       measure a site that is already being served
// --profile DIR   keep Chrome's profile in DIR, so a session signed in there
//                 is what gets measured; without it the profile is new and
//                 the load ends on the sign-in screen
// --baseline DIR  compare --site with the built site in DIR, loading them in
//                 turn in one browser: only times from the same machine at the
//                 same time can be compared, since machines differ by far more
//                 than the 10% this looks for
// --baseline-revision WHAT
//                 what tool/load_baseline.mjs found: the commit DIR has to be
//                 of, "none" when there is no earlier build to compare with,
//                 or "unknown" when it could not find out. Without a readable
//                 baseline the new build is still measured, and passes
// --runs N        loads of each kind that count, in each launch (default 5)
// --launches N    launches of Chrome (default 1). What differs from one launch
//                 to the next is part of the error, so a comparison takes at
//                 least 5 of them to fail a build. One that is plainly not too
//                 slow ends after 6 or more
// --json FILE     also write the numbers as JSON
//
// A load runs from navigation start until the splash leaves on the first real
// screen (the page's `loom-app-ready` event). Cold: Cache Storage and the
// service worker are cleared first and nothing is read from the HTTP cache;
// the app's own stores are kept. Warm: a reload once the service worker is
// active. The first of each kind in a launch does not count.
//
// Exit code 1 means that the build is over 10% slower, or that it could not be
// measured. The budgets are only reported.
//
// Needs Node 22 or newer (its built-in WebSocket) and Chrome or Chromium;
// LOOM_CHROME names the binary when it is not found.
import { spawn } from "node:child_process";
import {
  appendFileSync,
  existsSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { extname, join, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

/// The owner's budgets (#13): cold under 5 s; warm about 0.2 s, never over 0.5 s.
export const budgets = { coldMs: 5000, warmTargetMs: 200, warmCeilingMs: 500 };

export function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = sorted.length >> 1;
  return sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
}

/// How much slower than the baseline a build may be, and the fewest launches
/// of Chrome that can say it is.
export const slowdownLimit = 0.1;
const fewestLaunches = 5;
/// From this many launches on, a comparison that plainly passes ends early.
const firstLook = 6;

const mean = (values) => values.reduce((sum, value) => sum + value, 0) / values.length;

/// The mean of [values] and its standard error: how far the mean of this many
/// typically lands from the mean of very many. One value says nothing about
/// that, so its error is null, not 0.
///
/// The loads of one launch of Chrome are alike in ways the next launch's are
/// not, so with several [launches] each counts as one value, the mean of its
/// loads, and the error is s/√launches. With one it is s/√loads, and leaves
/// out what another launch would change.
export function estimate(values, launches = 1) {
  const each = values.length / launches;
  if (!Number.isInteger(each)) throw new Error("Each launch needs the same number of loads");
  const samples =
    launches === 1 ? values : Array.from({ length: launches }, (_, i) => mean(values.slice(i * each, (i + 1) * each)));
  const middle = mean(samples);
  if (samples.length < 2) return { mean: middle, standardError: null, loads: values.length };
  const variance = samples.reduce((sum, value) => sum + (value - middle) ** 2, 0) / (samples.length - 1);
  return { mean: middle, standardError: Math.sqrt(variance / samples.length), loads: values.length };
}

/// Student's t, one-sided 95%, for 1 to 30 degrees of freedom. Past 30 it
/// keeps falling, to 1.645, so the last one errs towards passing.
const T95 = [
  6.314, 2.92, 2.353, 2.132, 2.015, 1.943, 1.895, 1.86, 1.833, 1.812, 1.796, 1.782, 1.771, 1.761, 1.753, 1.746, 1.74,
  1.734, 1.729, 1.725, 1.721, 1.717, 1.714, 1.711, 1.708, 1.706, 1.703, 1.701, 1.699, 1.697,
];

/// How much slower [ms] is than [baselineMs]: times taken in pairs, over
/// [launches] of Chrome.
///
/// Each pair gives one number, the logarithm of new over old. What slowed both
/// loads of a pair cancels in it, so the spread of these numbers, and not of
/// the times themselves, is what makes the error. A launch counts as one value
/// here too (see [estimate]). `change` is their mean as a fraction (0.1 is 10%
/// slower) and `standardError` its error. `atLeast` is the one-sided 95%
/// bound: a build no slower than that would measure this slow at most one time
/// in twenty. `slower` is true when even that is over the limit.
/// `passes` is true when the same bound on the other side is under it.
export function compare(baselineMs, ms, launches) {
  if (baselineMs.length !== ms.length) throw new Error("The loads are not in pairs");
  const ratios = ms.map((value, i) => Math.log(value / baselineMs[i]));
  const { mean: middle, standardError } = estimate(ratios, launches);
  const change = Math.exp(middle) - 1;
  // Without a second launch there is no telling what one launch does.
  if (launches < 2) return { change, standardError: null, atLeast: null, passes: false, launches, slower: false };
  const margin = T95[Math.min(launches - 1, T95.length) - 1] * standardError;
  const atLeast = Math.exp(middle - margin) - 1;
  return {
    change,
    standardError: (1 + change) * standardError,
    atLeast,
    passes: Math.exp(middle + margin) - 1 < slowdownLimit,
    launches,
    slower: launches >= fewestLaunches && atLeast > slowdownLimit,
  };
}

const TYPES = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript",
  ".mjs": "text/javascript",
  ".json": "application/json",
  ".wasm": "application/wasm",
  ".css": "text/css",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".webp": "image/webp",
  ".webm": "video/webm",
  ".ico": "image/x-icon",
  ".ttf": "font/ttf",
  ".otf": "font/otf",
  ".woff2": "font/woff2",
  ".map": "application/json",
};

/// Serves a built site the way the live one is served: cross-origin isolated,
/// the content-addressed app/ and pkg/ trees cached for good, everything else
/// revalidated, precompressed .zst files used where they exist, and app routes
/// answered with index.html. A link that leads out of the folder is not
/// followed.
export async function serve(dir) {
  const root = realpathSync(dir);
  const server = createServer((req, res) => {
    const path = decodeURIComponent(new URL(req.url, "http://localhost").pathname);
    let file = resolve(join(root, path));
    if (file !== root && !file.startsWith(root + sep)) {
      res.writeHead(403).end();
      return;
    }
    const isFile = (candidate) =>
      existsSync(candidate) && realpathSync(candidate).startsWith(root + sep) && statSync(candidate).isFile();
    if (!isFile(file)) {
      if (extname(path)) {
        res.writeHead(404).end();
        return;
      }
      file = join(root, "index.html");
    }
    const stat = statSync(file);
    const etag = `"${stat.size}-${Math.round(stat.mtimeMs)}"`;
    const headers = {
      "Content-Type": TYPES[extname(file)] ?? "application/octet-stream",
      "Cache-Control": /^\/(app|pkg)\//.test(path) ? "private, max-age=31536000, immutable" : "no-cache",
      "Cross-Origin-Opener-Policy": "same-origin",
      "Cross-Origin-Embedder-Policy": "credentialless",
      ETag: etag,
      Vary: "Accept-Encoding",
    };
    if (req.headers["if-none-match"] === etag) {
      res.writeHead(304, headers).end();
      return;
    }
    const zstd = /\bzstd\b/.test(req.headers["accept-encoding"] ?? "") && isFile(file + ".zst");
    if (zstd) headers["Content-Encoding"] = "zstd";
    const body = readFileSync(zstd ? file + ".zst" : file);
    headers["Content-Length"] = body.length;
    res.writeHead(200, headers).end(req.method === "HEAD" ? undefined : body);
  });
  await new Promise((done) => server.listen(0, "127.0.0.1", done));
  return {
    url: `http://127.0.0.1:${server.address().port}/`,
    close: () => new Promise((done) => server.close(done)),
  };
}

export function findChrome() {
  const named = process.env.LOOM_CHROME ?? process.env.CHROME_BIN;
  if (named) return named;
  const candidates = [
    "/usr/bin/google-chrome",
    "/usr/bin/google-chrome-stable",
    "/usr/bin/chromium",
    "/usr/bin/chromium-browser",
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
  ];
  return candidates.find((path) => existsSync(path)) ?? null;
}

/// A DevTools connection to one headless Chrome that this process started.
async function launch(chrome, profile) {
  const child = spawn(
    chrome,
    [
      "--headless=new",
      "--remote-debugging-port=0",
      `--user-data-dir=${profile}`,
      "--no-first-run",
      "--no-default-browser-check",
      // A hosted runner cannot build Chrome's sandbox.
      ...(process.env.CI ? ["--no-sandbox"] : []),
      "about:blank",
    ],
    { stdio: ["ignore", "ignore", "pipe"] },
  );
  const endpoint = await new Promise((found, failed) => {
    let log = "";
    child.stderr.on("data", (chunk) => {
      log += chunk;
      const match = /DevTools listening on (ws:\/\/\S+)/.exec(log);
      if (match) found(match[1]);
    });
    child.once("exit", (code) => failed(new Error(`Chrome exited (${code}) before it was ready:\n${log}`)));
    child.once("error", failed);
  });
  const socket = new WebSocket(endpoint);
  await new Promise((open, failed) => {
    socket.addEventListener("open", open, { once: true });
    socket.addEventListener("error", () => failed(new Error("Could not reach Chrome's DevTools")), { once: true });
  });
  let lastId = 0;
  const pending = new Map();
  const listeners = new Set();
  socket.addEventListener("message", ({ data }) => {
    const message = JSON.parse(data);
    if (message.id === undefined) {
      for (const listener of listeners) listener(message);
      return;
    }
    const { done, failed } = pending.get(message.id);
    pending.delete(message.id);
    if (message.error) failed(new Error(message.error.message));
    else done(message.result);
  });
  return {
    send(method, params = {}, sessionId) {
      const id = ++lastId;
      socket.send(JSON.stringify({ id, method, params, sessionId }));
      return new Promise((done, failed) => pending.set(id, { done, failed }));
    },
    on: (listener) => listeners.add(listener),
    async close() {
      // Chrome's network process can outlive the main one and still write to
      // the profile. It holds stderr open, so "close" waits for it where
      // "exit" does not.
      const exited = new Promise((done) => child.once("close", done));
      socket.close();
      child.kill();
      await exited;
    },
  };
}

const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

/// Loads [url] cold and warm [runs] times each. Returns
/// `{signedIn, launches, cold: [...], warm: [...], discarded: {cold, warm}, stuck}`,
/// each load as `{ms, requests, network, bytes}`: time to the first real
/// screen, requests made by then, how many of those reached the network, and
/// bytes transferred.
export async function measure({ url, ...options }) {
  return (await measureTogether({ urls: [url], ...options }))[0];
}

/// Measures several sites in the same Chrome, a load of each in turn, so that
/// whatever slows the machine for a while slows them alike. Load i of one site
/// and load i of the next were made one after the other, and which of them
/// went first alternates. Returns what [measure] does for each of [urls].
///
/// Does so [launches] times, each in a Chrome of its own, and returns the
/// [runs] loads of each launch one after the other. What Chrome happens to
/// keep of a site, such as its compiled code, stays for the whole launch: the
/// same build served twice has differed by 15% throughout one launch and not
/// in the next. More loads in one launch do not average that out; launches do.
///
/// Chrome's first load after it starts typically takes 1.7 times as long as those
/// after it, and so, by less, does a site's first reload. Each site therefore
/// gets one cold and one warm load that are kept apart in `discarded`.
///
/// Now and then a load gets stuck in Chrome. One that shows nothing
/// within [timeoutMs] is made once more and counted in `stuck`; if it fails
/// again the site is broken, and the error names it in `url`.
///
/// Ends before the last launch once [settled], given the results so far, says
/// that more would change nothing.
export async function measureTogether({ urls, launches = 1, settled = () => false, ...options }) {
  const sites = urls.map((url) => ({
    url,
    signedIn: false,
    launches: 0,
    cold: [],
    warm: [],
    discarded: { cold: [], warm: [] },
    stuck: 0,
  }));
  for (let turn = 0; turn < launches; turn++) {
    await measureOnce({ sites, turn, ...options });
    for (const site of sites) site.launches++;
    if (settled(sites)) break;
  }
  return sites.map(({ url, ...site }) => site);
}

async function measureOnce({
  sites,
  turn,
  chrome = findChrome(),
  profile,
  runs = 5,
  timeoutMs = 120000,
  workerWaitMs = 60000,
}) {
  if (typeof WebSocket === "undefined") throw new Error("load_report needs Node 22 or newer");
  if (!chrome) throw new Error("Chrome was not found; set LOOM_CHROME to its binary");
  const scratch = profile ? null : mkdtempSync(join(tmpdir(), "loom-load-"));
  const browser = await launch(chrome, profile ?? scratch);
  try {
    const { targetId } = await browser.send("Target.createTarget", { url: "about:blank" });
    const { sessionId } = await browser.send("Target.attachToTarget", { targetId, flatten: true });
    const page = (method, params) => browser.send(method, params, sessionId);

    // Every request, including the core worker's and the service worker's.
    let load = null;
    let cacheDisabled = false;
    const seen = new Map();
    browser.on(({ method, params, sessionId: from }) => {
      if (method === "Target.attachedToTarget") {
        browser.send("Network.enable", {}, params.sessionId).catch(() => {});
        browser.send("Network.setCacheDisabled", { cacheDisabled }, params.sessionId).catch(() => {});
        browser.send("Runtime.runIfWaitingForDebugger", {}, params.sessionId).catch(() => {});
        return;
      }
      if (!load) return;
      const key = `${from}/${params?.requestId}`;
      if (method === "Network.requestWillBeSent") {
        if (!/^https?:/.test(params.request.url) || seen.has(key)) return;
        seen.set(key, true);
        load.requests++;
        load.network++;
      } else if (method === "Network.requestServedFromCache") {
        if (seen.get(key)) load.network--;
        seen.set(key, false);
      } else if (method === "Network.responseReceived") {
        const { fromDiskCache, fromServiceWorker, fromPrefetchCache } = params.response;
        if (seen.get(key) && (fromDiskCache || fromServiceWorker || fromPrefetchCache)) {
          load.network--;
          seen.set(key, false);
        }
      } else if (method === "Network.loadingFinished") {
        if (seen.get(key)) load.bytes += params.encodedDataLength;
      }
    });
    await page("Target.setAutoAttach", { autoAttach: true, waitForDebuggerOnStart: false, flatten: true });
    await page("Network.enable");
    await page("Page.enable");
    await page("Page.addScriptToEvaluateOnNewDocument", {
      source: `addEventListener("loom-app-ready", () => { window.__loomReady ??= performance.now(); }, {once: true});`,
    });
    const evaluate = async (expression) =>
      (await page("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true })).result.value;

    const once = async (url, navigate) => {
      seen.clear();
      const before = await evaluate("performance.timeOrigin");
      const counts = (load = { requests: 0, network: 0, bytes: 0 });
      await navigate();
      const deadline = Date.now() + timeoutMs;
      for (;;) {
        // Until the new page takes over, the old one still answers with its own
        // time; in between there is no page to ask.
        const ms = await evaluate(`performance.timeOrigin !== ${before} && window.__loomReady`).catch(() => null);
        if (typeof ms === "number") {
          load = null;
          return { ms: Math.round(ms), ...counts };
        }
        if (Date.now() > deadline) {
          const late = new Error(`${url} did not show its first screen within ${timeoutMs / 1000} s`);
          throw Object.assign(late, { url });
        }
        await sleep(25);
      }
    };
    const open = (url) => once(url, () => page("Page.navigate", { url }));

    const twice = (site, load) =>
      load().catch((error) => {
        if (error.url !== site.url) throw error;
        site.stuck++;
        return load();
      });

    // Neither site is always the first.
    const order = (round) => ((turn + round) % 2 ? sites : [...sites].reverse());
    // Round 0 is the one that does not count.
    const rounds = async (kind, load) => {
      for (let round = 0; round <= runs; round++) {
        for (const site of order(round)) {
          (round === 0 ? site.discarded : site)[kind].push(await twice(site, () => load(site)));
        }
      }
    };

    // Responses are still stored, so the warm loads after these find them.
    // (Network.clearBrowserCache would empty the cache, but can take Chrome
    // half a minute.)
    await page("Network.setCacheDisabled", { cacheDisabled: (cacheDisabled = true) });
    await rounds("cold", async ({ url }) => {
      await page("Page.navigate", { url: "about:blank" });
      // Every site's worker goes, not only this one's: the one that loaded
      // last may still be installing.
      for (const { url } of sites) {
        const { origin } = new URL(url);
        await page("Storage.clearDataForOrigin", { origin, storageTypes: "cache_storage,service_workers" });
      }
      return open(url);
    });
    await page("Network.setCacheDisabled", { cacheDisabled: (cacheDisabled = false) });
    // A warm load is one the service worker can answer: wait for it to finish
    // installing. A site without one is warm from the HTTP cache alone.
    for (const site of order(0)) {
      await twice(site, () => open(site.url));
      await evaluate(`(async () => {
        const started = Date.now();
        const deadline = started + ${workerWaitMs};
        while (Date.now() < deadline) {
          const registration = await navigator.serviceWorker?.getRegistration();
          if (registration?.active) return;
          // The page registers its worker as soon as the first screen is up.
          if (!registration && Date.now() > started + 10000) return;
          await new Promise((done) => setTimeout(done, 100));
        }
      })()`);
    }
    await sleep(500);
    await rounds("warm", async (site) => {
      if (sites.length > 1) await open(site.url);
      await sleep(250);
      const load = await once(site.url, () => page("Page.reload"));
      site.signedIn = (await evaluate(`(() => {
        try { return localStorage.getItem("loom/session.json") !== null; } catch { return false; }
      })()`)) === true;
      return load;
    });
  } finally {
    await browser.close();
    if (scratch) rmSync(scratch, { recursive: true, force: true, maxRetries: 5 });
  }
}

const seconds = (ms) => `${(ms / 1000).toFixed(2)} s`;
const megabytes = (bytes) => (bytes < 1e5 ? `${(bytes / 1e3).toFixed(1)} kB` : `${(bytes / 1e6).toFixed(2)} MB`);
const percent = (fraction) => `${fraction < 0 ? "" : "+"}${(fraction * 100).toFixed(1)}%`;
const withError = (value, error) => `${value} ± ${error ?? "unknown"}`;
const times = (loads) => loads.map((load) => load.ms);

/// The centre, error and count of each kind of load, for the JSON.
export function summarize({ cold, warm, launches }) {
  const summary = (loads) => {
    const { mean, standardError, loads: count } = estimate(times(loads), launches);
    return { meanMs: mean, standardErrorMs: standardError, loads: count };
  };
  return { cold: summary(cold), warm: summary(warm) };
}

/// The report as Markdown, for the run summary. [baseline] is the earlier
/// build's own `{revision, cold, warm}`, or null with the reason in [note].
export function render({ revision, target, signedIn, launches = 1, cold, warm, stuck = 0, baseline, comparison, note }) {
  const row = (name, loads, verdict, budget) => {
    const { mean: ms, standardError } = estimate(times(loads), launches);
    const middle = (field) => Math.round(median(loads.map((load) => load[field])));
    return (
      `| ${name} | ${withError(seconds(ms), standardError === null ? null : `${standardError.toFixed(0)} ms`)} ` +
      `| ${loads.length} | ${seconds(Math.min(...times(loads)))} to ${seconds(Math.max(...times(loads)))} ` +
      `| ${budget} | ${verdict(ms)} | ${middle("requests")} | ${middle("network")} | ${megabytes(middle("bytes"))} |`
    );
  };
  const warmVerdict = (ms) =>
    ms <= budgets.warmTargetMs ? "within target" : ms <= budgets.warmCeilingMs ? "within ceiling, over target" : "over";
  const build = (revision) => (revision ? `\`${revision.slice(0, 12)}\`` : "unknown");
  const lines = [
    "## Load report",
    "",
    `Build ${build(revision)}, ${target}, headless Chrome, ` +
      `${signedIn ? "signed in: loads end on the inbox" : "no account: loads end on the sign-in screen"}. ` +
      "A load runs from navigation start until the splash leaves on the first real screen.",
    "",
    "| Load | Mean ± standard error | Loads | Range | Budget | Result | Requests | From network | Transferred |",
    "|---|---|---|---|---|---|---|---|---|",
    row("Cold (no cache, no service worker)", cold, (ms) => (ms < budgets.coldMs ? "within" : "over"), `under ${seconds(budgets.coldMs)}`),
    row("Warm reload", warm, warmVerdict, `about ${seconds(budgets.warmTargetMs)}, ceiling ${seconds(budgets.warmCeilingMs)}`),
    "",
    `${launches === 1 ? "One launch" : `${launches} launches`} of Chrome. The first load of each kind in a launch is ` +
      "left out: Chrome is slower just after it starts. " +
      "Requests, network requests and bytes are medians per load, counted up to the first screen. " +
      "Going over a budget is reported and fails nothing.",
    "",
  ];
  if (stuck || baseline?.stuck) {
    const earlier = baseline ? `, ${baseline.stuck ?? 0} of the earlier one` : "";
    lines.push(`Loads that got stuck and were made again: ${stuck} of this build${earlier}.`, "");
  }
  if (comparison) {
    const versus = (name, kind) => {
      const { change, standardError, atLeast, slower } = comparison[kind];
      const before = estimate(times(baseline[kind]));
      const verdict = slower
        ? "**too slow**"
        : launches < fewestLaunches
          ? "too few launches to judge"
          : change > slowdownLimit
            ? "passes: within error of the limit"
            : "passes";
      return (
        `| ${name} | ${seconds(before.mean)} | ${withError(percent(change), standardError === null ? null : `${(standardError * 100).toFixed(1)}%`)} ` +
        `| ${atLeast === null ? "unknown" : percent(atLeast)} | ${verdict} |`
      );
    };
    lines.push(
      `### Compared with build ${build(baseline.revision)}`,
      "",
      "| Load | Before | Change ± standard error | At least (95%) | Result |",
      "|---|---|---|---|---|",
      versus("Cold", "cold"),
      versus("Warm reload", "warm"),
      "",
      "Both builds were loaded in turn in one browser. A build is too slow when it is over " +
        `${slowdownLimit * 100}% slower even at the lower end of the error.`,
      "",
    );
  } else if (note) {
    lines.push(`Not compared with an earlier build: ${note}.`, "");
  }
  return lines.join("\n");
}

const compareBoth = (before, after) => ({
  cold: compare(times(before.cold), times(after.cold), after.launches),
  warm: compare(times(before.warm), times(after.warm), after.launches),
});

/// Whether both kinds of load are plainly within the limit already. Only a
/// pass ends a comparison early: a build is called too slow after every launch
/// there is, so looking after each one makes no build fail that would not.
export function plainlyPasses([before, after]) {
  if (after.launches < firstLook) return false;
  const { cold, warm } = compareBoth(before, after);
  return cold.passes && warm.passes;
}

/// The commit a main build was stamped with by the web job, or null.
const readRevision = (text) => (/^[0-9a-f]{40}\s*$/.test(text) ? text.trim() : null);
function siteRevision(dir) {
  const stamp = join(dir, "loom-web-revision");
  return existsSync(stamp) ? readRevision(readFileSync(stamp, "utf8")) : null;
}

/// Whether [dir] holds the build to compare with: `{dir}`, or `{note}` saying
/// why there is none. `known` is false when there may be one all the same.
export function findBaseline(dir, wanted) {
  if (wanted === "none") return { note: "there is none that passed and is still kept", known: true };
  if (wanted !== undefined && !/^[0-9a-f]{40}$/.test(wanted)) return { note: "none that passed was found, though there may be one", known: false };
  if (!existsSync(join(dir, "index.html"))) return { note: "it could not be downloaded", known: false };
  if (wanted !== undefined && siteRevision(dir) !== wanted) {
    return { note: "what was downloaded is not that build", known: false };
  }
  return { dir, known: true };
}

const names = ["site", "url", "profile", "runs", "launches", "json", "baseline", "baseline-revision"];

/// Runs the command and returns its exit code. [waits] is for tests.
export async function main(args, waits = {}) {
  const options = { runs: 5, launches: 1 };
  for (let i = 0; i < args.length; i += 2) {
    const name = args[i].replace(/^--/, "");
    if (!names.includes(name) || args[i + 1] === undefined) {
      throw new Error(
        "Usage: node tool/load_report.mjs (--site DIR [--baseline DIR [--baseline-revision WHAT]] | --url URL) " +
          "[--profile DIR] [--runs N] [--launches N] [--json FILE]",
      );
    }
    options[name] = args[i + 1];
  }
  if (!options.site === !options.url) throw new Error("Give one of --site DIR or --url URL");
  if (options.baseline && !options.site) throw new Error("--baseline compares with --site");
  const [runs, launches] = ["runs", "launches"].map((name) => {
    const count = Number(options[name]);
    if (!Number.isInteger(count) || count < 1) throw new Error(`--${name} takes a whole number`);
    return count;
  });

  const earlier = options.baseline ? findBaseline(options.baseline, options["baseline-revision"]) : { known: true };
  const servers = [];
  try {
    const open = async (dir) => {
      servers.push(await serve(dir));
      return servers.at(-1).url;
    };
    const url = options.site ? await open(options.site) : options.url;
    const revision = options.site
      ? siteRevision(options.site)
      : readRevision(await fetch(new URL("loom-web-revision", url)).then((res) => (res.ok ? res.text() : ""), () => ""));
    const settings = { profile: options.profile && resolve(options.profile), runs, launches, ...waits };

    let result;
    let before = null;
    if (earlier.dir) {
      const baselineUrl = await open(earlier.dir);
      try {
        // Both are local, so what takes this long is stuck.
        const limits = { timeoutMs: 30000, workerWaitMs: 10000, settled: plainlyPasses };
        [before, result] = await measureTogether({ urls: [baselineUrl, url], ...limits, ...settings });
      } catch (error) {
        // An earlier build that no longer loads is not this one's fault.
        if (error.url !== baselineUrl) throw error;
        Object.assign(earlier, { note: "it did not load", known: false });
      }
    }
    if (!result) {
      // With nothing to decide, a build that should have been compared is not
      // worth every launch.
      const enough = options.baseline ? Math.min(launches, firstLook) : launches;
      result = await measure({ url, ...settings, launches: enough });
    }

    const comparison = before && compareBoth(before, result);
    const slower = comparison !== null && (comparison.cold.slower || comparison.warm.slower);
    const report = {
      revision,
      target: options.site ? "served locally" : new URL(url).host,
      budgets,
      summary: summarize(result),
      ...result,
      baseline: before && { revision: siteRevision(earlier.dir), summary: summarize(before), ...before },
      comparison,
      note: earlier.note ?? null,
    };
    const text = render(report);
    console.log(text);
    if (options.json) writeFileSync(options.json, JSON.stringify(report, null, 2) + "\n");
    if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, text);
    // Later builds are compared with this one only when it is known not to be
    // a slow one: a lookup that failed must not let one in.
    if (process.env.GITHUB_OUTPUT) {
      appendFileSync(process.env.GITHUB_OUTPUT, `accepted=${!slower && earlier.known}\n`);
    }
    if (process.env.GITHUB_ACTIONS) {
      if (slower) console.log("::error title=The web build loads over 10% slower::See the load report in the run's summary");
      else if (!earlier.known) console.log(`::warning title=The web build's speed was not checked::No comparison: ${earlier.note}`);
    }
    return slower ? 1 : 0;
  } finally {
    for (const server of servers) await server.close();
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).then(
    (code) => (process.exitCode = code),
    (error) => {
      console.error(error.message);
      process.exit(1);
    },
  );
}
