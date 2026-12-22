// Runs the service worker's install step against a fake HTTP cache.
// Run: node --test tool/test_loom_sw.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const HASH = "a".repeat(64);
const RENDERER = `app/${HASH}/canvaskit/skwasm.wasm`;
const FILES = ["./", RENDERER, "splash/formation.webm"];

// `respond(url, cacheMode)` returns the status of each fetch.
async function install(respond) {
  const handlers = {};
  const stored = new Map();
  const fetches = [];
  const cache = { put: async (url, res) => void stored.set(url, res.status) };
  const source = readFileSync(new URL("loom_sw.js", import.meta.url), "utf8")
    .replace("__LOOM_RELEASE__", "test")
    .replace("__LOOM_PRECACHE__", JSON.stringify(FILES));
  vm.runInNewContext(source, {
    URL,
    self: {
      location: new URL("https://example.org/loom-core/sw.js?renderer=skwasm.wasm"),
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
  return { stored, fetches };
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
