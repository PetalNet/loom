// Runs the web app's saved attachments (window.loomMediaDrafts in
// ui/web/index.html) against a real browser's IndexedDB and WebCrypto.
// Run: node --test tool/test_media_drafts.mjs
// Needs Chrome or Chromium; LOOM_CHROME names another binary.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";

import { findChrome } from "./load_report.mjs";

// Runs in the page. What it returns is compared below.
async function exercise() {
  const drafts = window.loomMediaDrafts;
  const id = (scope) => crypto.subtle.digest("SHA-256", new TextEncoder().encode(scope));
  const raw = (use) =>
    new Promise((done, fail) => {
      const open = indexedDB.open("loom-media-v1", 1);
      open.onerror = () => fail(open.error);
      open.onsuccess = () => {
        const tx = open.result.transaction("drafts", "readwrite");
        const request = use(tx.objectStore("drafts"));
        tx.oncomplete = () => {
          open.result.close();
          done(request.result);
        };
        tx.onabort = () => fail(tx.error);
      };
    });
  // Puts something of this size that no key opens in the draft's place.
  const damage = async (scope, size) => {
    const key = await id(scope);
    await raw((store) => store.put({ iv: new Uint8Array(12), body: new Uint8Array(size).buffer }, key));
  };
  const read = async (scope) => {
    const found = await drafts.read(scope);
    return found ? [...found] : found;
  };
  const seen = {};
  await drafts.write("a", new Uint8Array([1, 2]), false);
  await drafts.write("b", new Uint8Array([3]), false);
  seen.saved = [await read("a"), await read("b"), await read("c")];
  const sealed = await raw((store) => store.getAll());
  seen.sealed = sealed.filter((row) => row.body).map((row) => row.body.byteLength).sort();
  await damage("a", 21);
  seen.damaged = await read("a");
  await drafts.write("a", new Uint8Array([9]), true);
  seen.replaced = [await read("a"), await drafts.count()];
  // Only the first damaged one is kept apart.
  await damage("a", 22);
  await drafts.write("a", new Uint8Array([8]), true);
  const aside = await id("a aside");
  seen.again = [await read("a"), await read("b"), await drafts.count()];
  seen.apart = (await raw((store) => store.get(aside))).body.byteLength;
  await drafts.write("a", null, false);
  seen.cleared = [await read("a"), await drafts.count()];
  await drafts.discardAll();
  seen.discarded = [await read("b"), await drafts.count()];
  return seen;
}

test("saved attachments are sealed, and a damaged one is kept apart", { timeout: 60000 }, async (t) => {
  const chrome = findChrome();
  assert.ok(chrome, "Chrome was not found; set LOOM_CHROME to its binary");
  const page = await readFile(new URL("../ui/web/index.html", import.meta.url), "utf8");
  const source = /window\.loomMediaDrafts = \(\(\) => \{[\s\S]*?\n    \}\)\(\);/.exec(page)?.[0];
  assert.ok(source, "ui/web/index.html has no window.loomMediaDrafts");

  let report;
  const reported = new Promise((done) => (report = done));
  const server = createServer(async (request, response) => {
    if (request.method === "POST") {
      let body = "";
      for await (const part of request) body += part;
      report(JSON.parse(body));
      return response.end();
    }
    response.setHeader("content-type", "text/html");
    response.end(`<!doctype html><script>${source}
      (${exercise})().catch((error) => String(error)).then((seen) =>
        fetch("/", { method: "POST", body: JSON.stringify(seen) }));</script>`);
  });
  await new Promise((done) => server.listen(0, "127.0.0.1", done));
  const profile = await mkdtemp(join(tmpdir(), "loom-media-drafts-"));
  const browser = spawn(
    chrome,
    [
      "--headless=new",
      "--no-first-run",
      "--disable-gpu",
      // A hosted runner cannot build Chrome's sandbox.
      ...(process.env.CI ? ["--no-sandbox"] : []),
      `--user-data-dir=${profile}`,
      `http://127.0.0.1:${server.address().port}/`,
    ],
    { stdio: "ignore" },
  );
  const ended = new Promise((done) => browser.once("exit", done));
  t.after(async () => {
    browser.kill();
    await ended;
    server.closeAllConnections();
    server.close();
    await rm(profile, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  });
  const early = ended.then((code) => assert.fail(`Chrome exited (${code})`));
  early.catch(() => {});

  assert.deepEqual(await Promise.race([reported, early]), {
    saved: [[1, 2], [3], null],
    // AES-GCM adds 16 bytes to each.
    sealed: [17, 18],
    damaged: false,
    replaced: [[9], 3],
    again: [[8], [3], 3],
    apart: 21,
    cleared: [null, 2],
    discarded: [null, 0],
  });
});
