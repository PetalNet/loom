// Runs the service worker, and the page a sign-in comes back to, against a
// made-up network and Cache Storage.
// Run: node --test tool/test_loom_sw.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const HASH = "a".repeat(64);
const RENDERER = `app/${HASH}/canvaskit/skwasm.wasm`;
const FILES = ["./", RENDERER, "splash/formation.webm"];
const HOME = "https://example.org/loom/";
const at = (url) => new URL(url, HOME).href;

class Request {
  constructor(url, { method = "GET", mode = "cors", headers = {} } = {}) {
    Object.assign(this, { url: at(url), method, mode, headers: new Headers(headers) });
  }
}

/// What the network answers, by default with a file worth keeping.
const reply = (body, { status = 200, type = "basic", redirected = false } = {}) => ({
  body, status, type, redirected,
  ok: status >= 200 && status < 300,
  clone() { return this; },
  json: async () => JSON.parse(body),
});

/// Cache Storage, as far as the worker uses it.
function storage() {
  const caches = new Map();
  const key = (request) => at(request.url ?? request);
  const path = (url) => url.split("?")[0];
  const find = (entries, request, { ignoreSearch = false } = {}) => {
    for (const [url, response] of entries) {
      if (url === key(request) || (ignoreSearch && path(url) === path(key(request)))) return response;
    }
  };
  const open = (name) => {
    if (!caches.has(name)) caches.set(name, new Map());
    const entries = caches.get(name);
    return {
      put: async (request, response) => void entries.set(key(request), response),
      match: async (request, options) => find(entries, request, options),
      keys: async () => [...entries.keys()].map((url) => new Request(url)),
      delete: async (request) => entries.delete(key(request)),
    };
  };
  return {
    open: async (name) => open(name),
    has: async (name) => caches.has(name),
    keys: async () => [...caches.keys()],
    delete: async (name) => caches.delete(name),
    match: async (request, options) => {
      for (const entries of caches.values()) {
        const hit = find(entries, request, options);
        if (hit) return hit;
      }
    },
  };
}

/// Release "test" of the worker. `respond(url, cacheMode)` answers each fetch,
/// with a status or a [reply], or throws as when offline.
function worker(respond, { files = FILES, renderer = "skwasm.wasm", active = null } = {}) {
  const handlers = {};
  const fetches = [];
  const did = [];
  const told = [];
  const caches = storage();
  const source = readFileSync(new URL("loom_sw.js", import.meta.url), "utf8")
    .replace("__LOOM_RELEASE__", "test")
    .replace("__LOOM_PRECACHE__", JSON.stringify(files));
  vm.runInNewContext(source, {
    URL,
    Request,
    Response,
    caches,
    self: {
      location: new URL(`sw.js?renderer=${renderer}`, HOME),
      registration: { active },
      clients: {
        claim: async () => did.push("claim"),
        matchAll: async () => [{ postMessage: (message) => told.push(message) }],
      },
      skipWaiting: () => did.push("skipWaiting"),
      addEventListener: (type, handler) => (handlers[type] = handler),
    },
    fetch: async (request, { cache: mode } = {}) => {
      const url = request.url ?? request;
      fetches.push([url, mode]);
      const answer = respond(url, mode);
      return typeof answer === "number" ? reply("", { status: answer }) : answer;
    },
  });
  return {
    caches, fetches, did, told,
    fail: (error) => handlers.error({ error }),
    /// Sends "install" or "activate" and waits until the worker is done.
    async lifecycle(type) {
      let done;
      handlers[type]({ waitUntil: (promise) => (done = promise) });
      await done;
    },
    message: (data) => handlers.message({ data }),
    /// The worker's answer, or undefined where it leaves [url] to the browser.
    ask(url, options) {
      let answer;
      handlers.fetch({ request: new Request(url, options), respondWith: (it) => (answer = Promise.resolve(it)) });
      return answer;
    },
    /// The body [name] has for [url], or undefined.
    kept: async (name, url) => (await (await caches.open(name)).match(url))?.body,
  };
}

const offline = () => { throw new TypeError("Failed to fetch"); };

async function install(respond, options) {
  const it = worker(respond, options);
  await it.lifecycle("install");
  const stored = (await (await it.caches.open("loom-test")).keys()).map(({ url }) => url);
  return { ...it, stored };
}

test("the worker's errors go to a page to report", async () => {
  const it = worker(() => 404);
  await assert.rejects(it.lifecycle("install"));
  it.fail(new RangeError("made up"));
  await new Promise(setImmediate);
  assert.deepEqual(it.told.map((m) => m.loomFault.name), ["Error", "RangeError"]);
  assert.ok(it.told.every((m) => m.loomFault.stack.includes("at ")));
});

test("a partly cached splash video is downloaded whole", async () => {
  const { stored, fetches, caches } = await install((url, mode) =>
    url.endsWith(".webm") && mode !== "reload" ? 206 : 200);
  assert.deepEqual(stored, FILES.map(at));
  assert.equal((await caches.match("splash/formation.webm")).status, 200);
  assert.deepEqual(fetches.filter(([, mode]) => mode === "reload"), [["splash/formation.webm", "reload"]]);
});

test("complete cached files are not downloaded again", async () => {
  const { fetches } = await install(() => 200);
  assert.deepEqual(fetches, FILES.map((url) => [url, "force-cache"]));
});

test("an update in the background asks again for what can have changed", async () => {
  const { fetches } = await install(() => 200, { active: {} });
  assert.deepEqual(fetches, [["./", "no-cache"], [RENDERER, "force-cache"], ["splash/formation.webm", "no-cache"]]);
});

test("a hashed file the last release has is taken from it", async () => {
  const it = worker(() => reply("downloaded"));
  await (await it.caches.open("loom-last")).put(RENDERER, reply("had"));
  await it.lifecycle("install");
  assert.equal(await it.kept("loom-test", RENDERER), "had");
  assert.deepEqual(it.fetches.map(([url]) => url), ["./", "splash/formation.webm"]);
});

test("a file that stays partial or fails still stops the install", async () => {
  for (const status of [206, 404]) {
    await assert.rejects(install((url) => (url.endsWith(".webm") ? status : 200)),
      new RegExp(`splash/formation.webm: HTTP ${status}`));
  }
});

test("a login page or another site's answer stops the install", async () => {
  for (const odd of [{ redirected: true }, { type: "cors" }]) {
    await assert.rejects(install((url) => (url === "./" ? reply("Log in", odd) : 200)), /precache \.\//);
  }
});

test("each compiler's deferred parts are kept with its entrypoint", async () => {
  const app = (name) => `app/${HASH}/${name}`;
  const js = ["main.dart.js", "main.dart.js_1.part.js", "main.dart.js_3.part.js"].map(app);
  const wasm = ["main.dart.mjs", "main.dart.wasm", "main.dart_module1.wasm", "main.dart_module2.wasm"].map(app);
  const canvaskit = `app/${HASH}/canvaskit/canvaskit.wasm`;
  const files = ["./", RENDERER, canvaskit, ...js, ...wasm];
  const skwasm = await install(() => 200, { files });
  assert.deepEqual(skwasm.stored, ["./", RENDERER, ...wasm].map(at));
  const fallback = await install(() => 200, { files, renderer: "canvaskit.wasm" });
  assert.deepEqual(fallback.stored, ["./", canvaskit, ...js].map(at));
});

test("a new release keeps the one before it, and no older one", async () => {
  const it = worker(offline);
  for (const name of ["loom-oldest", "loom-last", "loom-test", "other-site"]) {
    const cache = await it.caches.open(name);
    await cache.put("./", reply(name));
    await cache.put("/_preview/preview?url=a", reply("a link"));
  }
  const releases = await it.caches.open("loom-releases");
  await releases.put("releases", reply(JSON.stringify(["loom-last", "loom-oldest"])));
  await it.lifecycle("activate");
  assert.deepEqual((await it.caches.keys()).sort(), ["loom-last", "loom-releases", "loom-test", "other-site"]);
  assert.deepEqual(await (await releases.match("releases")).json(), ["loom-test", "loom-last"]);
  // Link previews stored by earlier releases go; their other files stay.
  for (const name of ["loom-last", "loom-test"]) {
    assert.equal(await it.kept(name, "./"), name);
    assert.equal(await it.kept(name, "/_preview/preview?url=a"), undefined);
  }
  assert.deepEqual(it.did, ["claim"]);
});

test("a release whose cache was cleared doesn't come back empty", async () => {
  const it = worker(offline);
  await (await it.caches.open("loom-releases")).put("releases", reply('["loom-last"]'));
  await it.lifecycle("activate");
  assert.deepEqual(await it.caches.keys(), ["loom-releases"]);
});

test("a waiting release takes over when the app says so", () => {
  const it = worker(offline);
  it.message("something else");
  assert.deepEqual(it.did, []);
  it.message("skip-waiting");
  assert.deepEqual(it.did, ["skipWaiting"]);
});

test("what isn't the app's to keep is left to the browser", () => {
  const it = worker(() => 200);
  for (const [url, options] of [
    ["version.json"],
    ["sw.js"],
    // Its address carries a one-time code, and it must never become the
    // cached app page.
    ["signin.html?code=one-time&state=abc", { mode: "navigate" }],
    ["/_preview/preview?url=a"],
    ["/outpost.goauthentik.io/start", { mode: "navigate" }],
    ["https://matrix.example.org/loom/flags.json"],
    ["flags.json", { method: "POST" }],
    ["splash/formation.webm", { headers: { range: "bytes=0-" } }],
  ]) {
    assert.equal(it.ask(url, options), undefined, url);
  }
  assert.ok(it.ask("flags.json"));
  assert.ok(it.ask("./", { mode: "navigate" }));
});

test("offline, every app route opens the page last seen", async () => {
  let respond = () => reply("the app");
  const it = worker((url) => respond(url));
  const open = async (route) => (await it.ask(route, { mode: "navigate" }));
  assert.equal((await open("room/a")).body, "the app");
  // A login proxy's page is shown, and not kept.
  respond = () => reply("Log in", { redirected: true });
  assert.equal((await open("room/a")).body, "Log in");
  respond = offline;
  assert.equal((await open("room/b?from=c")).body, "the app");
  assert.equal((await worker(offline).ask("./", { mode: "navigate" })).type, "error");
});

test("a file is asked for again, and offline only its own address answers", async () => {
  let respond = () => reply("first");
  const it = worker((url) => respond(url));
  assert.equal((await it.ask("card?of=a")).body, "first");
  respond = () => reply("second");
  assert.equal((await it.ask("card?of=a")).body, "second");
  respond = offline;
  assert.equal((await it.ask("card?of=a")).body, "second");
  // By path alone, one link's card once answered for every other link.
  await assert.rejects(it.ask("card?of=b"), /Failed to fetch/);
});

test("a hashed file is downloaded once", async () => {
  const it = worker(() => reply("bytes"));
  for (const url of [RENDERER, `${RENDERER}?again`]) assert.equal((await it.ask(url)).body, "bytes");
  assert.equal(it.fetches.length, 1);
});

test("the page a sign-in comes back to forgets the code first", () => {
  const html = readFileSync(new URL("../ui/web/signin.html", import.meta.url), "utf8");
  const run = (search) => {
    const did = [];
    const [, script] = html.match(/<script>([^]*?)<\/script>/);
    class BroadcastChannel {
      constructor(name) { did.push(["open", name]); }
      postMessage(data) { did.push(["post", data]); }
      close() {}
    }
    vm.runInNewContext(script, {
      location: { search, pathname: "/app/signin.html" },
      history: { replaceState: (_, __, url) => did.push(["replace", url]) },
      BroadcastChannel,
      window: { close: () => did.push(["close"]) },
    });
    return did;
  };
  assert.deepEqual(run("?code=made-up&state=s"), [
    ["replace", "/app/signin.html"],
    ["open", "loom-signin"],
    ["post", "code=made-up&state=s"],
    ["close"],
  ]);
  assert.deepEqual(run(""), [["replace", "/app/signin.html"], ["close"]]);
});
