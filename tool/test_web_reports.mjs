// Runs the page's error reporting (the script in ui/web/index.html), and the
// core worker's forwarding to it, against a made-up page.
// Run: node --test tool/test_web_reports.mjs
import assert from "node:assert/strict";
import { webcrypto } from "node:crypto";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const source = (path) => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");
const script = source("ui/web/index.html").match(/<script id="loom-report">([\s\S]*?)<\/script>/)[1];
const ORIGIN = "https://example.org";

/// The page, and what it posted.
function page({ chosen = "true", dsn = "https://madeupkey@reports.example.net/7" } = {}) {
  const posted = [];
  const listeners = {};
  const settings = new Map([["flutter.preferences.errorReports", chosen]]);
  const hear = (where) => (type, fn) => (listeners[where + type] ??= []).push(fn);
  const window = { addEventListener: hear("") };
  vm.runInNewContext(script, {
    window,
    location: { origin: ORIGIN },
    localStorage: { getItem: (key) => settings.get(key) ?? null },
    document: { querySelector: () => ({ content: dsn, dataset: { release: "loom@0.1.1+abc1234" } }) },
    navigator: { serviceWorker: { addEventListener: hear("sw:"), startMessages() {} } },
    fetch: async (url, options) => void posted.push({ url, ...options }),
    crypto: webcrypto, TextEncoder, URL,
  });
  const fire = (type, event) => listeners[type]?.forEach((fn) => fn(event));
  return { window, posted, settings, fire };
}

const event = (post) => JSON.parse(post.body.split("\n")[2]);
const trace = (post) => event(post).exception.values[0].stacktrace.frames;

// All made up: nobody's name, server, message or token.
const PRIVATE = "Pat Quill @pat.quill:example.org !kitchen:example.org syt_madeUpToken see you at seven";

/// An error from Loom's scripts whose every readable part is private.
function leaky(name = "TypeError") {
  const message = `${PRIVATE}\n    at Rowan (${ORIGIN}/loom/sw.js:1:1)`;
  return {
    name,
    message,
    stack: `${name}: ${message}
    at openChat (${ORIGIN}/loom/flutter_bootstrap.js?token=syt_madeUpToken:3:14)
    at ${ORIGIN}/loom/room/!kitchen:example.org?loginToken=syt_madeUpToken:120:9
    at quill (chrome-extension://abcdef/content.js:1:1)
    at seven (https://matrix.example.org/_matrix/client/v3/sync:1:1)`,
  };
}

function holdsNothingPrivate(post) {
  const sent = JSON.stringify(post);
  for (const secret of ["Pat", "pat", "quill", "kitchen", "syt_", "seven", "Rowan", "Token", "_matrix", "room", "extension"]) {
    assert.ok(!sent.includes(secret), `${secret} in ${sent}`);
  }
}

test("a page error is sent as positions in Loom's scripts", () => {
  const p = page();
  p.fire("error", { error: leaky() });
  assert.equal(p.posted.length, 1);
  assert.equal(p.posted[0].url, "https://reports.example.net/api/7/envelope/?sentry_key=madeupkey&sentry_version=7");
  assert.equal(event(p.posted[0]).logger, "web-page");
  assert.equal(event(p.posted[0]).exception.values[0].type, "TypeError");
  assert.deepEqual(JSON.parse(JSON.stringify(trace(p.posted[0]))), [
    { function: "", filename: "page", lineno: 120, colno: 9, in_app: true },
    { function: "openChat", filename: "flutter_bootstrap.js", lineno: 3, colno: 14, in_app: true },
  ]);
  holdsNothingPrivate(p.posted[0]);
});

test("a name nobody compiled in is sent as Error", () => {
  const p = page();
  p.fire("unhandledrejection", { reason: leaky("PatQuillError") });
  assert.equal(event(p.posted[0]).exception.values[0].type, "Error");
  holdsNothingPrivate(p.posted[0]);
});

test("nothing is sent unless reports are on", () => {
  for (const chosen of ["false", null]) {
    const p = page({ chosen });
    p.fire("error", { error: leaky() });
    assert.equal(p.posted.length, 0);
  }
  const unset = page({ dsn: "" });
  unset.fire("error", { error: leaky() });
  assert.equal(unset.posted.length, 0);
});

test("turning reports off holds at once, for forwarded errors too", () => {
  const p = page();
  p.settings.set("flutter.preferences.errorReports", "false");
  p.fire("error", { error: leaky() });
  p.fire("sw:message", { data: { loomFault: leaky() } });
  p.window.loomReportFault("core-worker", leaky());
  assert.equal(p.posted.length, 0);
});

test("the service worker's errors are sent", () => {
  const p = page();
  p.fire("sw:message", { data: { loomFault: leaky() } });
  assert.equal(event(p.posted[0]).logger, "service-worker");
  holdsNothingPrivate(p.posted[0]);
});

test("a wasm trap keeps the function's number and the offset", () => {
  const p = page();
  p.window.loomReportFault("core-worker", {
    name: "RuntimeError",
    message: "unreachable",
    stack: `RuntimeError: unreachable
    at ${ORIGIN}/loom/pkg/0a/rust_lib_loom_spike_bg.wasm:wasm-function[29219]:0x1f
    at self.onmessage (${ORIGIN}/loom/pkg/0a/core_worker.js:20:5)`,
  });
  assert.deepEqual(trace(p.posted[0]).map((f) => [f.function, f.filename, f.colno]), [
    ["self.onmessage", "core_worker.js", 5],
    ["wasm-function[29219]", "rust_lib_loom_spike_bg.wasm", 32],
  ]);
});

test("another script's error, and one with no frame of Loom's, are not sent", () => {
  const p = page();
  p.fire("error", { error: null });
  p.fire("unhandledrejection", { reason: "see you at seven" });
  p.fire("error", { error: { name: "Error", message: "", stack: "Error\n    at x (chrome-extension://a/b.js:1:1)" } });
  assert.equal(p.posted.length, 0);
});

test("once Dart is up, its errors are left to it", () => {
  const p = page();
  const dart = { name: "Error", message: "", stack: `Error\n    at M (${ORIGIN}/loom/app/0a/main.dart.wasm:wasm-function[1]:0x2)` };
  p.fire("error", { error: dart });
  assert.equal(p.posted.length, 1, "a failed start is the page's to report");
  p.fire("loom-app-ready", {});
  p.fire("error", { error: { ...dart, name: "TypeError" } });
  assert.equal(p.posted.length, 1);
});

test("a repeat is sent once, and a page load has a limit", () => {
  const p = page();
  const at = (line) => ({ name: "Error", message: "", stack: `Error\n    at f (${ORIGIN}/loom/sw.js:${line}:1)` });
  p.fire("error", { error: at(1) });
  p.fire("error", { error: at(1) });
  assert.equal(p.posted.length, 1);
  for (let line = 2; line < 30; line++) p.fire("error", { error: at(line) });
  assert.equal(p.posted.length, 10);
});

test("the core worker hands the page its errors", () => {
  const posted = [];
  const listeners = {};
  const self = { addEventListener: (type, fn) => (listeners[type] = fn) };
  vm.runInNewContext(source("ui/web/core_worker.js"), { self, postMessage: (m) => posted.push(m) });
  listeners.error({ error: { name: "RuntimeError", message: "unreachable", stack: "s" } });
  listeners.unhandledrejection({ reason: { name: "Error", message: "m", stack: "t" } });
  assert.deepEqual(posted.map((m) => m.loomFault.stack), ["s", "t"]);
});
