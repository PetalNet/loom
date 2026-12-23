// Times a Loom web build's cold and warm loads in headless Chrome and counts
// the requests each makes (#13, #11). CI runs it on every main build, so each
// deployable build carries its report; it can also measure a live site.
//
//     node tool/load_report.mjs --site ui/build/web
//     node tool/load_report.mjs --url https://loom.example/ --profile ~/loom-perf
//
// --site DIR      serve a built site from DIR and measure that
// --url URL       measure a site that is already being served
// --profile DIR   keep Chrome's profile in DIR, so a session signed in there
//                 is what gets measured; without it the profile is new and
//                 the load ends on the sign-in screen
// --runs N        loads of each kind (default 5)
// --json FILE     also write the numbers as JSON
//
// A load runs from navigation start until the splash leaves on the first real
// screen (the page's `loom-app-ready` event). Cold: Cache Storage and the
// service worker are cleared first and nothing is read from the HTTP cache;
// the app's own stores are kept. Warm: a reload once the service worker is
// active.
//
// Needs Node 22 or newer (its built-in WebSocket) and Chrome or Chromium;
// LOOM_CHROME names the binary when it is not found.
import { spawn } from "node:child_process";
import { appendFileSync, existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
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
/// answered with index.html.
export async function serve(dir) {
  const root = resolve(dir);
  const server = createServer((req, res) => {
    const path = decodeURIComponent(new URL(req.url, "http://localhost").pathname);
    let file = resolve(join(root, path));
    if (file !== root && !file.startsWith(root + sep)) {
      res.writeHead(403).end();
      return;
    }
    const isFile = (candidate) => existsSync(candidate) && statSync(candidate).isFile();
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
/// `{signedIn, cold: [...], warm: [...]}`, each load as
/// `{ms, requests, network, bytes}`: time to the first real screen, requests
/// made by then, how many of those reached the network, and bytes transferred.
export async function measure({ url, chrome = findChrome(), profile, runs = 5, timeoutMs = 120000, workerWaitMs = 60000 }) {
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

    const once = async (navigate) => {
      seen.clear();
      const counts = (load = { requests: 0, network: 0, bytes: 0 });
      await navigate();
      const deadline = Date.now() + timeoutMs;
      for (;;) {
        // Mid-navigation the old page's context is gone; ask again.
        const ms = await evaluate("location.href !== 'about:blank' && window.__loomReady").catch(() => null);
        if (typeof ms === "number") {
          load = null;
          return { ms: Math.round(ms), ...counts };
        }
        if (Date.now() > deadline) throw new Error(`${url} did not show its first screen within ${timeoutMs / 1000} s`);
        await sleep(25);
      }
    };

    const origin = new URL(url).origin;
    const cold = [];
    // Responses are still stored, so the warm loads after these find them.
    // (Network.clearBrowserCache would empty the cache, but can take Chrome
    // half a minute.)
    await page("Network.setCacheDisabled", { cacheDisabled: (cacheDisabled = true) });
    for (let i = 0; i < runs; i++) {
      await page("Page.navigate", { url: "about:blank" });
      await page("Storage.clearDataForOrigin", { origin, storageTypes: "cache_storage,service_workers" });
      cold.push(await once(() => page("Page.navigate", { url })));
    }
    await page("Network.setCacheDisabled", { cacheDisabled: (cacheDisabled = false) });
    // A warm load is one the service worker can answer: wait for it to finish
    // installing. A site without one is warm from the HTTP cache alone.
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
    await sleep(500);
    const warm = [];
    for (let i = 0; i < runs; i++) {
      warm.push(await once(() => page("Page.reload")));
      await sleep(250);
    }
    const signedIn = await evaluate(`(() => {
      try { return localStorage.getItem("loom/session.json") !== null; } catch { return false; }
    })()`);
    return { signedIn: signedIn === true, cold, warm };
  } finally {
    await browser.close();
    if (scratch) rmSync(scratch, { recursive: true, force: true, maxRetries: 5 });
  }
}

const seconds = (ms) => `${(ms / 1000).toFixed(2)} s`;
const megabytes = (bytes) => (bytes < 1e5 ? `${(bytes / 1e3).toFixed(1)} kB` : `${(bytes / 1e6).toFixed(2)} MB`);

/// The report as Markdown, for the run summary.
export function render({ revision, target, signedIn, cold, warm }) {
  const row = (name, loads, verdict, budget) => {
    const ms = median(loads.map((load) => load.ms));
    const middle = (field) => Math.round(median(loads.map((load) => load[field])));
    return (
      `| ${name} | ${seconds(ms)} | ${budget} | ${verdict(ms)} | ${loads.map((load) => seconds(load.ms)).join(", ")} ` +
      `| ${middle("requests")} | ${middle("network")} | ${megabytes(middle("bytes"))} |`
    );
  };
  const warmVerdict = (ms) =>
    ms <= budgets.warmTargetMs ? "within target" : ms <= budgets.warmCeilingMs ? "within ceiling, over target" : "over";
  return [
    "## Load report",
    "",
    `${revision ? `Build \`${revision.slice(0, 12)}\`` : "Build unknown"}, ${target}, headless Chrome, ` +
      `${signedIn ? "signed in: loads end on the inbox" : "no account: loads end on the sign-in screen"}. ` +
      "A load runs from navigation start until the splash leaves on the first real screen.",
    "",
    "| Load | Median | Budget | Result | Runs | Requests | From network | Transferred |",
    "|---|---|---|---|---|---|---|---|",
    row("Cold (no cache, no service worker)", cold, (ms) => (ms < budgets.coldMs ? "within" : "over"), `under ${seconds(budgets.coldMs)}`),
    row("Warm reload", warm, warmVerdict, `about ${seconds(budgets.warmTargetMs)}, ceiling ${seconds(budgets.warmCeilingMs)}`),
    "",
    "Requests, network requests and bytes are medians per load, counted up to the first screen.",
    "",
  ].join("\n");
}

async function main(args) {
  const options = { runs: 5 };
  for (let i = 0; i < args.length; i += 2) {
    const name = args[i].replace(/^--/, "");
    if (!["site", "url", "profile", "runs", "json"].includes(name) || args[i + 1] === undefined) {
      throw new Error(`Usage: node tool/load_report.mjs (--site DIR | --url URL) [--profile DIR] [--runs N] [--json FILE]`);
    }
    options[name] = args[i + 1];
  }
  if (!options.site === !options.url) throw new Error("Give one of --site DIR or --url URL");
  const runs = Number(options.runs);
  if (!Number.isInteger(runs) || runs < 1) throw new Error("--runs takes a whole number of loads");

  const server = options.site ? await serve(options.site) : null;
  try {
    const url = server?.url ?? options.url;
    // The web job stamps main builds with their commit.
    let revision = null;
    if (options.site) {
      const stamp = join(options.site, "loom-web-revision");
      if (existsSync(stamp)) revision = readFileSync(stamp, "utf8").trim();
    } else {
      const stamp = await fetch(new URL("loom-web-revision", url)).then((res) => (res.ok ? res.text() : ""), () => "");
      if (/^[0-9a-f]{40}\s*$/.test(stamp)) revision = stamp.trim();
    }
    const result = await measure({ url, profile: options.profile && resolve(options.profile), runs });
    const report = { revision, target: options.site ? "served locally" : new URL(url).host, budgets, ...result };
    const text = render(report);
    console.log(text);
    if (options.json) writeFileSync(options.json, JSON.stringify(report, null, 2) + "\n");
    if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, text);
  } finally {
    await server?.close();
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).catch((error) => {
    console.error(error.message);
    process.exit(1);
  });
}
