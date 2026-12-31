// The Rust core (matrix-rust-sdk through flutter_rust_bridge) on its own
// thread. Flutter's frames and the SDK's IndexedDB callbacks would otherwise
// share the page's one thread and delay each other: an animating splash held
// each storage request back ~80 ms and stretched a 200-room first sync from
// 9 s to 97 s. index.html's loomLoadCore starts this worker with the module it
// compiled and gives Dart a wasm_bindgen that posts every call here, in order.
//
// From the page: {glue, module, search, tabId} once, then [name, args] calls.
// To the page: {names, hash} when the core is up (or {error}), then
// [port, value] for each async call's result, {loomCrash} on a fatal wasm
// error, and {loomFault} for an error, which the page reports if error reports
// are on (index.html).
const fault = (e) => postMessage({loomFault: {name: e?.name, message: e?.message, stack: e?.stack}});
// A wasm trap or an error in a call's own task ends up here.
self.addEventListener("error", (event) => fault(event.error));
self.addEventListener("unhandledrejection", (event) => {
  fault(event.reason);
  if (typeof WebAssembly !== "undefined" && event.reason instanceof WebAssembly.RuntimeError) {
    postMessage({loomCrash: String(event.reason?.message ?? event.reason)});
  }
});
self.onmessage = async ({data: {glue, module, search, tabId}}) => {
  try {
    // Namespace flutter_rust_bridge BroadcastChannels (__frb_*) to this tab,
    // matching index.html so two tabs never collide on origin-global names.
    if (tabId && typeof globalThis.BroadcastChannel === "function") {
      const NativeBroadcastChannel = globalThis.BroadcastChannel;
      globalThis.BroadcastChannel = class BroadcastChannel extends NativeBroadcastChannel {
        constructor(name) {
          const key = String(name);
          super(key.startsWith("__frb_") ? `${tabId}:${key}` : name);
        }
      };
    }
    // web_logging.rs reads ?debug=1 and ?debugRust=1 from the page's URL.
    self.loomPageSearch = search;
    importScripts(glue);
    await wasm_bindgen({module_or_path: module});
    self.onmessage = ({data: [name, args]}) => {
      // An async call's reply port stays on the page (see loomLoadCore).
      if (name === 'frb_pde_ffi_dispatcher_primary') {
        const id = args[1];
        args[1] = {postMessage: (value) => postMessage([id, value]), close() {}};
      }
      try {
        wasm_bindgen[name](...args);
      } catch (e) {
        fault(e);
        postMessage({loomCrash: String(e?.message ?? e)});
      }
    };
    const names = Object.keys(wasm_bindgen).filter((name) => typeof wasm_bindgen[name] === 'function');
    postMessage({names, hash: wasm_bindgen.frb_get_rust_content_hash()});
  } catch (e) {
    fault(e);
    postMessage({error: String(e?.stack ?? e)});
  }
};
