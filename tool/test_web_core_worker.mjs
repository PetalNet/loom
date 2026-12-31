// Runs the web core loader (ui/web/index.html) and ui/web/core_worker.js
// against a simulated multi-tab BroadcastChannel bus and worker lifecycle.
// Run: node --test tool/test_web_core_worker.mjs
import assert from "node:assert/strict";
import { webcrypto } from "node:crypto";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const source = (path) => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");
const coreScript = source("ui/web/index.html").match(/<script id="loom-core">([\s\S]*?)<\/script>/)[1];
const workerScript = source("ui/web/core_worker.js");

/// Origin-wide BroadcastChannel bus shared across simulated tabs and workers.
function createChannelBus() {
  const peers = new Map();
  class FakeBroadcastChannel {
    constructor(name) {
      this.name = String(name);
      this.closed = false;
      this.onmessage = null;
      this._listeners = new Set();
      let set = peers.get(this.name);
      if (!set) peers.set(this.name, (set = new Set()));
      set.add(this);
    }
    addEventListener(type, fn) {
      if (type === "message") this._listeners.add(fn);
    }
    removeEventListener(type, fn) {
      if (type === "message") this._listeners.delete(fn);
    }
    postMessage(data) {
      if (this.closed) throw new Error("channel closed");
      for (const peer of [...(peers.get(this.name) ?? [])]) {
        if (peer === this || peer.closed) continue;
        const event = { data };
        peer.onmessage?.(event);
        for (const fn of peer._listeners) fn(event);
      }
    }
    close() {
      this.closed = true;
      peers.get(this.name)?.delete(this);
    }
  }
  return { FakeBroadcastChannel, peers };
}

/// Simulates a tab loading <script id="loom-core"> plus its core_worker.js.
function createTab(bus, { withRandomUUID = true, workerImpl } = {}) {
  const faults = [];
  const workers = [];
  const cryptoObj = withRandomUUID
    ? webcrypto
    : { getRandomValues: (arr) => webcrypto.getRandomValues(arr) };

  class FakeWorker {
    constructor(url) {
      this.url = url;
      this.terminated = false;
      this.onmessage = null;
      this.onerror = null;
      this.onmessageerror = null;
      this.workerListeners = {};
      const selfObj = {
        addEventListener: (type, fn) => (this.workerListeners[type] = fn),
      };
      this.workerCtx = {
        self: selfObj,
        BroadcastChannel: bus.FakeBroadcastChannel,
        WebAssembly,
        postMessage: (data) => {
          if (!this.terminated) this.onmessage?.({ data });
        },
        importScripts: (glue) => {
          this.importedGlue = glue;
        },
        wasm_bindgen: workerImpl ?? Object.assign(
          async () => {},
          {
            frb_get_rust_content_hash: () => 42,
            frb_pde_ffi_dispatcher_primary: (_funcId, _port) => {},
            ping: () => {},
          },
        ),
      };
      vm.runInNewContext(workerScript, this.workerCtx);
      this.workerSelf = selfObj;
      workers.push(this);
    }
    postMessage(data) {
      if (this.terminated) return;
      queueMicrotask(() => {
        if (!this.terminated) this.workerSelf.onmessage?.({ data });
      });
    }
    terminate() {
      this.terminated = true;
    }
  }

  const windowObj = {
    addEventListener: () => {},
    loomReportFault: (from, fault) => faults.push({ from, fault }),
  };
  const ctx = {
    window: windowObj,
    BroadcastChannel: bus.FakeBroadcastChannel,
    Worker: FakeWorker,
    WebAssembly: { compileStreaming: async () => ({ fakeModule: true }) },
    fetch: async () => ({}),
    document: {
      baseURI: "https://example.org/loom/",
      querySelector: () => ({ content: "" }),
    },
    location: { search: "" },
    localStorage: { getItem: () => null },
    performance: { getEntriesByType: () => [] },
    navigator: {},
    crypto: cryptoObj,
    URL,
  };
  vm.runInNewContext(coreScript, ctx);
  return {
    ctx,
    window: windowObj,
    BroadcastChannel: ctx.BroadcastChannel,
    workers,
    faults,
  };
}

test("FRB BroadcastChannels are isolated per tab while non-FRB channels stay shared", async () => {
  const bus = createChannelBus();
  const tab1 = createTab(bus, { withRandomUUID: true });
  const tab2 = createTab(bus, { withRandomUUID: false });

  await tab1.window.loomLoadCore("pkg/core");
  await tab2.window.loomLoadCore("pkg/core");

  // Both tabs open the same FRB stream name and non-FRB loom-signin channel.
  const t1Recv = new tab1.BroadcastChannel("__frb_streamsink_RustStreamSink_0");
  const t2Recv = new tab2.BroadcastChannel("__frb_streamsink_RustStreamSink_0");
  assert.ok(t1Recv instanceof bus.FakeBroadcastChannel);
  assert.ok(t1Recv instanceof tab1.BroadcastChannel);
  assert.notEqual(t1Recv.name, t2Recv.name);
  assert.ok(t1Recv.name.endsWith(":__frb_streamsink_RustStreamSink_0"));
  assert.ok(t2Recv.name.endsWith(":__frb_streamsink_RustStreamSink_0"));

  const seen1 = [];
  const seen2 = [];
  t1Recv.onmessage = (e) => seen1.push(e.data);
  t2Recv.onmessage = (e) => seen2.push(e.data);

  // Worker in tab 1 opens the channel either by raw __frb_ name or by serialized
  // channel.name (already prefixed): both reach tab 1 only, never tab 2.
  const WorkerBC1 = tab1.workers[0].workerCtx.BroadcastChannel;
  const w1ByRaw = new WorkerBC1("__frb_streamsink_RustStreamSink_0");
  const w1ByName = new WorkerBC1(t1Recv.name);
  assert.equal(w1ByRaw.name, t1Recv.name);
  assert.equal(w1ByName.name, t1Recv.name);

  w1ByRaw.postMessage("delta-from-raw");
  w1ByName.postMessage("delta-from-serialized");
  assert.deepEqual(seen1, ["delta-from-raw", "delta-from-serialized"]);
  assert.deepEqual(seen2, []);

  // Closing tab 2's channel does not affect tab 1.
  t2Recv.close();
  w1ByRaw.postMessage("still-alive");
  assert.deepEqual(seen1, ["delta-from-raw", "delta-from-serialized", "still-alive"]);

  // Non-FRB channels like loom-signin remain origin-global across tabs.
  const signIn1 = new tab1.BroadcastChannel("loom-signin");
  const signIn2 = new tab2.BroadcastChannel("loom-signin");
  assert.equal(signIn1.name, "loom-signin");
  assert.equal(signIn2.name, "loom-signin");
  const auth = [];
  signIn1.onmessage = (e) => auth.push(e.data);
  signIn2.postMessage({ callback: "https://example.org/signin?code=madeup" });
  assert.deepEqual(auth, [{ callback: "https://example.org/signin?code=madeup" }]);

  t1Recv.close();
  w1ByRaw.close();
  w1ByName.close();
  signIn1.close();
  signIn2.close();
});

test("post-startup worker.onerror rejects pending ports, active streams and subsequent calls", async () => {
  const bus = createChannelBus();
  const tab = createTab(bus);
  await tab.window.loomLoadCore("pkg/core");

  const core = tab.window.wasm_bindgen;
  const worker = tab.workers[0];

  const replies1 = [];
  const replies2 = [];
  const port1 = { postMessage: (v) => replies1.push(v) };
  const port2 = { postMessage: (v) => replies2.push(v) };
  core.frb_pde_ffi_dispatcher_primary(1, port1);
  core.frb_pde_ffi_dispatcher_primary(2, port2);

  const streamCh = new tab.BroadcastChannel("__frb_streamsink_RustStreamSink_0");
  const streamMsgs = [];
  streamCh.onmessage = (e) => streamMsgs.push(e.data);

  // Crash the worker after startup.
  worker.onerror({ message: "memory access out of bounds" });

  assert.equal(worker.terminated, true);
  assert.equal(replies1.length, 1);
  assert.equal(replies1[0][0], 3);
  assert.match(replies1[0][1], /CoreWorkerCrashed.*memory access out of bounds/);
  assert.equal(replies2.length, 1);
  assert.equal(replies2[0][0], 3);
  assert.match(replies2[0][1], /CoreWorkerCrashed/);
  assert.equal(streamMsgs.length, 1);
  assert.equal(streamMsgs[0][0], 3);
  assert.match(streamMsgs[0][1], /CoreWorkerCrashed/);

  // Subsequent primary calls reject immediately on their port instead of hanging.
  const replies3 = [];
  core.frb_pde_ffi_dispatcher_primary(3, { postMessage: (v) => replies3.push(v) });
  assert.equal(replies3.length, 1);
  assert.equal(replies3[0][0], 3);
  assert.match(replies3[0][1], /CoreWorkerCrashed/);

  // Subsequent direct calls throw immediately.
  assert.throws(() => core.ping(), /CoreWorkerCrashed/);
  streamCh.close();
});

test("wasm RuntimeError in worker propagates as CoreWorkerCrashed to pending ports", async () => {
  const bus = createChannelBus();
  const tab = createTab(bus, {
    workerImpl: Object.assign(async () => {}, {
      frb_get_rust_content_hash: () => 99,
      frb_pde_ffi_dispatcher_primary: (funcId) => {
        if (funcId === 7) throw new WebAssembly.RuntimeError("unreachable");
      },
    }),
  });
  await tab.window.loomLoadCore("pkg/core");

  const core = tab.window.wasm_bindgen;
  const replies = [];
  core.frb_pde_ffi_dispatcher_primary(7, { postMessage: (v) => replies.push(v) });

  // Wait a microtask for worker onmessage to run and post loomCrash back.
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(replies.length, 1);
  assert.equal(replies[0][0], 3);
  assert.match(replies[0][1], /CoreWorkerCrashed.*unreachable/);
  assert.equal(tab.workers[0].terminated, true);
});
