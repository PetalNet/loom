// Runs the page's pinch zoom script (ui/web/index.html) against a made-up
// viewport and clock, listening as Flutter does.
// Run: node --test tool/test_web_pinch.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const html = readFileSync(new URL("../ui/web/index.html", import.meta.url), "utf8");
const script = html.match(/<script id="loom-pinch">([\s\S]*?)<\/script>/)[1];

/// A 1200 x 800 page. `redraws` holds the pixel ratios Flutter drew at.
function page() {
  let now = 0, last = 0;
  const timers = new Map();
  const listeners = {};
  const state = { scale: 1 };
  class VisualViewport {
    heard = [];
    get scale() { return state.scale; }
    get width() { return 1200 / state.scale; }
    get height() { return 800 / state.scale; }
    addEventListener(type, fn) { this.heard.push(fn); }
    removeEventListener() {}
    dispatchEvent(e) { this.heard.forEach((fn) => fn(e)); }
  }
  const visualViewport = new VisualViewport();
  const root = { clientWidth: 1200, clientHeight: 800, classList: { toggle() {} }, matches: () => false };
  const context = {
    VisualViewport, visualViewport, window: { visualViewport },
    document: { documentElement: root },
    navigator: { maxTouchPoints: 0 },
    devicePixelRatio: 1, innerWidth: 1200, innerHeight: 800,
    Event: class { isTrusted = false; },
    addEventListener: (type, fn) => (listeners[type] ??= []).push(fn),
    setTimeout: (fn, ms) => (timers.set(++last, { fn, at: now + ms }), last),
    clearTimeout: (id) => timers.delete(id),
  };
  vm.runInNewContext(script, context);
  const redraws = [];
  visualViewport.addEventListener("resize", () => redraws.push(visualViewport.scale));
  const fire = (type, event) => listeners[type]?.forEach((fn) => fn({ stopImmediatePropagation() {}, ...event }));
  const wait = (ms) => {
    const end = now + ms;
    for (;;) {
      const [id, due] = [...timers].filter(([, t]) => t.at <= end).sort((a, b) => a[1].at - b[1].at)[0] ?? [];
      if (!due) break;
      timers.delete(id);
      now = due.at;
      due.fn();
    }
    now = end;
  };
  /// The browser telling the page the viewport's new scale.
  const zoom = (scale) => {
    state.scale = scale;
    visualViewport.dispatchEvent({ isTrusted: true });
  };
  /// A trackpad pinch as Firefox sends it: ctrl+wheel all along, the viewport
  /// only now and then.
  const pinch = (...scales) => {
    for (const scale of scales) {
      for (let t = 0; t < 560; t += 16) {
        fire("wheel", { ctrlKey: true });
        wait(16);
      }
      zoom(scale);
    }
  };
  return { redraws, wait, zoom, pinch, fire };
}

test("a slow trackpad pinch redraws once, when it ends", () => {
  const p = page();
  p.pinch(1.4, 2, 2.6, 3);
  assert.deepEqual(p.redraws, []);
  p.wait(250);
  assert.deepEqual(p.redraws, [3]);
  p.pinch(2.2, 1.5, 1);
  assert.deepEqual(p.redraws, [3]);
  p.wait(250);
  assert.deepEqual(p.redraws, [3, 1]);
});

test("a pause part of the way out doesn't redraw at once", () => {
  const p = page();
  p.zoom(3);
  p.wait(250);
  p.pinch(1.8);
  p.wait(1000);
  p.pinch(1.5);
  p.wait(1999);
  assert.deepEqual(p.redraws, [3]);
  p.wait(1);
  assert.deepEqual(p.redraws, [3, 1.5]);
});

test("nothing redraws while fingers are on the screen", () => {
  const p = page();
  p.fire("touchstart", { touches: [1, 2] });
  p.zoom(2);
  p.wait(5000);
  p.fire("touchend", { touches: [2] });
  p.wait(5000);
  assert.deepEqual(p.redraws, []);
  p.fire("touchend", { touches: [] });
  p.wait(250);
  assert.deepEqual(p.redraws, [2]);
});
