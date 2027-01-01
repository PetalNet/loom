# Inline widget prototype findings

**Keep custom HTML disabled.** The native renderer can operate independently.
These checks used synthetic content in a standalone Flutter app and loopback
servers. No Matrix payload or production credentials were involved.

## Browser isolation

In Chromium 157.0.8103.38 a sandboxed srcdoc frame with only allow-scripts
ran an inline readiness script. The frame declared default-src, connect-src,
frame-src, form-action, base-uri and object-src 'none', with inline scripts and
styles enabled. Its attempt to navigate itself to a second loopback origin
still reached that server.

With frame-src 'none' applied to the **parent** before inserting the frame,
the script still reported ready but the second server saw no request. This
worked with both a response header and an early meta policy. A child-only
policy is insufficient. Verify the parent control and other outbound paths
in each supported browser before enabling an offline mode. This single
navigation test cannot establish general network isolation.

## Input and frame limits

The fixture used a 60-row ListView, 216 logical pixels per row, a bounded
184-pixel interactive surface and at most three active frames. Other rows
kept their height. Flutter replaced the frames with placeholders before
showing a modal sheet and remounted them after dismissal.

- Web taps worked. A wheel event over the iframe initially left the chat at
  offset 0. An equivalent event in the gutter moved it to 350. After adding
  a bounded scroll relay checked against the originating window and opaque
  origin, the same two inputs moved the list to 350 and 700. The DOM had
  three frames before the modal, zero during it and three after dismissal.
  The relay was a test fixture. A real bridge also needs capability validation,
  rate limiting and touch and focus handling. Window identity checks used
  JavaScript Object.is to avoid a cross-origin Dart object property read.
- Android 16 on an x86_64 emulator accepted a WebView button tap and vertical
  gestures beginning over a view. The list reached offset 561 and retained
  it through the overlay. The debug build reported 40 janky frames of 136
  after resetting graphics counters before the swipes. Flutter reported
  205 ms at the 90th percentile across 67 frames including startup. An
  earlier run showed black surfaces under emulator load. These numbers
  cannot predict physical release performance.

## Remaining gates

Profile frame churn on physical Android hardware with a release-equivalent
build and a plain-list control. Defer new mounts during a fling, retain the
focused frame, preserve widget state across remounts and test scroll and
keyboard behavior with real touch input. Verify isolation on each platform,
including redirects, child windows and externally handed-off URLs. Keep the
readable Matrix fallback available on unsupported devices.
