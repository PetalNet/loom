// Runs the service worker's install step against a fake HTTP cache.
// Run: node --test tool/test_loom_sw.mjs
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const HASH = "a".repeat(64);
const RENDERER = `app/${HASH}/canvaskit/skwasm.wasm`;
const FILES = ["./", RENDERER, "splash/formation.webm"];

// `respond(url, cacheMode)` returns the status of each fetch.
async function install(respond, { files = FILES, renderer = "skwasm.wasm" } = {}) {
  const handlers = {};
  const stored = new Map();
  const fetches = [];
  const cache = { put: async (url, res) => void stored.set(url, res.status) };
  const source = readFileSync(new URL("loom_sw.js", import.meta.url), "utf8")
    .replace("__LOOM_RELEASE__", "test")
    .replace("__LOOM_PRECACHE__", JSON.stringify(files));
  vm.runInNewContext(source, {
    URL,
    self: {
      location: new URL(`https://example.org/loom/sw.js?renderer=${renderer}`),
      registration: { active: null },
      addEventListener: (type, handler) => (handlers[type] = handler),
    },
    caches: { open: async () => cache, match: async () => undefined },
    fetch: async (url, { cache: mode }) => {
      fetches.push([url, mode]);
      const status = respond(url, mode);
      return { status, ok: status >= 200 && status < 300, type: "basic", redirected: false };
    },
  });
  let done;
  handlers.install({ waitUntil: (promise) => (done = promise) });
  await done;
  return { stored, fetches, handlers };
}

test("a partly cached splash video is downloaded whole", async () => {
  const { stored, fetches } = await install((url, mode) =>
    url.endsWith(".webm") && mode !== "reload" ? 206 : 200);
  assert.deepEqual([...stored], FILES.map((url) => [url, 200]));
  assert.deepEqual(fetches.filter(([, mode]) => mode === "reload"), [["splash/formation.webm", "reload"]]);
});

test("complete cached files are not downloaded again", async () => {
  const { fetches } = await install(() => 200);
  assert.deepEqual(fetches, FILES.map((url) => [url, "force-cache"]));
});

test("a file that stays partial or fails still stops the install", async () => {
  for (const status of [206, 404]) {
    await assert.rejects(install((url) => (url.endsWith(".webm") ? status : 200)),
      new RegExp(`splash/formation.webm: HTTP ${status}`));
  }
});

test("each compiler's deferred parts are kept with its entrypoint", async () => {
  const app = (name) => `app/${HASH}/${name}`;
  const js = ["main.dart.js", "main.dart.js_1.part.js", "main.dart.js_3.part.js"].map(app);
  const wasm = ["main.dart.mjs", "main.dart.wasm", "main.dart_module1.wasm", "main.dart_module2.wasm"].map(app);
  const canvaskit = `app/${HASH}/canvaskit/canvaskit.wasm`;
  const files = ["./", RENDERER, canvaskit, ...js, ...wasm];
  const skwasm = await install(() => 200, { files });
  assert.deepEqual([...skwasm.stored.keys()], ["./", RENDERER, ...wasm]);
  const fallback = await install(() => 200, { files, renderer: "canvaskit.wasm" });
  assert.deepEqual([...fallback.stored.keys()], ["./", canvaskit, ...js]);
});

test("the page a sign-in comes back to is left to the browser", async () => {
  const { handlers } = await install(() => 200);
  const handled = (url) => {
    let hit = false;
    handlers.fetch({
      request: { method: "GET", url, mode: "navigate", headers: new Map() },
      respondWith: (reply) => {
        hit = true;
        Promise.resolve(reply).catch(() => {});
      },
    });
    return hit;
  };
  // Its address carries a one-time code, and it must never become the
  // cached app page.
  assert.equal(handled("https://example.org/loom/signin.html?code=one-time&state=abc"), false);
  assert.equal(handled("https://example.org/loom/"), true);
});

test("the page a sign-in comes back to runs its own script alone, and forgets the code first", () => {
  const html = readFileSync(new URL("../ui/web/signin.html", import.meta.url), "utf8");
  const policy = html.match(/http-equiv="Content-Security-Policy" content="([^"]+)"/)[1];
  assert.match(policy, /default-src 'none'/);
  for (const kind of ["script", "style"]) {
    const [, text] = html.match(new RegExp(`<${kind}>([^]*?)</${kind}>`));
    const hash = `'sha256-${createHash("sha256").update(text).digest("base64")}'`;
    assert.ok(policy.includes(`${kind}-src ${hash};`), `${kind}-src should be ${hash}`);
  }
  assert.ok(!/<script[^>]+src=|https?:|innerHTML|postMessage\([^)]*,/.test(html));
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
