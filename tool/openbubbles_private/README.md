# Local OpenBubbles worker

Loom includes source bindings and a private worker process. The APK does not
ship the OpenBubbles binary. On Android arm64, use Settings → Networks →
iMessage to import the original arm64 library from your own compatible
OpenBubbles 1.15.0 installation (version code 20002229). The picker accepts
the raw library, optionally named OpenBubbles-1.15.0-arm64.loomengine. An
APK, chat export or Mac registration key is a different file.

EngineFile.kt checks 36,744,984 bytes and SHA-256
`d8e7fc7f7a56d93634b7fe827ae7f2a8be3a39dd29d4a200a81cb7d959c110da`
during import and again in the worker before loading. An invalid import
cannot replace an existing file. Only the private read-only copy is loaded.
Import does not contact Apple. Start setup separately to register the Mac,
sign in and verify the account.

The worker runs in its own process under the app UID. Its bindings and
Android Keystore namespace are separate from the Matrix client. Only
one-to-one live text is currently supported. The live view is transient.
A submitted message does not establish recipient delivery. The bridge never
automatically resends an uncertain message. Device testing is required for
registration and live messaging. There is no relay to Matrix.

## Source provenance

The generated Dart and UniFFI bindings in loom_openbubbles_engine/lib/src/upstream
and ui/android/app/src/main/kotlin/uniffi are from
[OpenBubbles](https://github.com/OpenBubbles/openbubbles-app/tree/eed1b6332efbb17adbf5ebfa2263ad770169f75e),
with the Dart runtime imports renamed. See loom_openbubbles_engine/LICENSE.
The namespaced flutter_rust_bridge 2.3.0 runtime retains its MIT license in
loom_openbubbles_frb/LICENSE. The integration uses Loom's existing Android
worker and account adapter. Only the verified file path is passed to FRB
and UniFFI, preserving their ABI checks. Updating the binary pin requires
reviewing and testing both bindings together.
