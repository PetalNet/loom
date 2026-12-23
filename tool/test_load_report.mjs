// Runs the load report against a small stand-in site.
// Run: node --test tool/test_load_report.mjs
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";

import { findChrome, measure, median, render, serve } from "./load_report.mjs";

// A page that loads one cacheable script and one revalidated file, then says
// its first screen is up, as Loom's page does.
function site() {
  const dir = mkdtempSync(join(tmpdir(), "loom-load-test-"));
  mkdirSync(join(dir, "app"));
  writeFileSync(join(dir, "app", "main.js"), "window.started = true;");
  writeFileSync(join(dir, "version.json"), "{}");
  writeFileSync(join(dir, "loom-web-revision"), "0123456789abcdef0123456789abcdef01234567\n");
  writeFileSync(
    join(dir, "index.html"),
    `<!doctype html><link rel="icon" href="data:,"><script src="app/main.js"></script><script>
      fetch("version.json").then(() => setTimeout(() => dispatchEvent(new Event("loom-app-ready")), 30));
    </script>`,
  );
  return dir;
}

test("median takes the middle load", () => {
  assert.equal(median([900, 300, 500]), 500);
  assert.equal(median([400, 200]), 300);
});

test("the report states both medians against the budgets", () => {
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
  assert.match(text, /\| Cold [^|]*\| 1\.10 s \| under 5\.00 s \| within \| 2\.10 s, 0\.90 s, 1\.10 s \| 12 \| 3 \| 4\.20 MB \|/);
  assert.match(text, /\| Warm reload \| 0\.39 s \| about 0\.20 s, ceiling 0\.50 s \| within ceiling, over target \|/);
  const slow = render({ target: "x", signedIn: true, cold: [load(6000)], warm: [load(700)] });
  assert.match(slow, /Build unknown/);
  assert.match(slow, /signed in/);
  assert.match(slow, /\| 6\.00 s \| under 5\.00 s \| over \|/);
  assert.match(slow, /\| 0\.70 s \| about 0\.20 s, ceiling 0\.50 s \| over \|/);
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
    const { signedIn, cold, warm } = await measure({ url: server.url, runs: 2, workerWaitMs: 200 });
    assert.equal(signedIn, false);
    assert.equal(cold.length, 2);
    assert.equal(warm.length, 2);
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
