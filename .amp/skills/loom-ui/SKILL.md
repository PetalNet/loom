---
name: loom-ui
description: Shows a Dart edit in Loom's running web app in about a second, opens the offline preview at a chosen width, theme and text size, and takes screenshots that report layout errors. Use when changing, checking or screenshotting anything under ui/lib in an Amp orb. Not for Android-only behaviour or Rust changes.
---

# Loom UI

The orb already serves a debug build of Loom, so check UI edits there instead of starting another `flutter run`. Run `scripts/ui.sh` from this skill's directory:

```bash
ui.sh open --width 390 --text 2   # offline preview, dark; add --light for light
ui.sh reload                      # after each Dart edit; keeps your place in the app
ui.sh shot /tmp/inbox.png         # exits 1 and lists errors if the page logged any
```

Look at each screenshot. A clean exit means no errors were logged; clipped text logs none.

Check the states a layout change can break: 390 and 1280 wide (the two-pane layout starts at 840), light and dark, and text at 1 and 2.

## Moving around the app

The page is in the `agent-browser` session `loom`. Flutter draws to a canvas, but `open` turns on its accessibility tree, so elements have names:

```bash
agent-browser --session loom find role button click --name "Channels"
agent-browser --session loom snapshot        # lists refs for everything else
agent-browser --session loom click @e12
```

## Gotchas

- Reload only code that compiles. A compile error breaks every later hot reload until the service restarts. `ui.sh reload` detects that and restarts it, which takes about 40 s and closes the page.
- Hot reload doesn't rerun `main()`, `initState` or initializers. For those edits, run `ui.sh reload`, then `ui.sh open`.
- After a pubspec, asset, `ui/web/` or Rust edit, run `amp orb service restart web`, then `ui.sh open`.
- Overflow errors give the size, not the widget. The striped edge in the screenshot shows where it is.
- Close other browser sessions on the app with `agent-browser --session <name> close`. An abandoned page makes every reload time out.
- The preview uses made-up people, so its screenshots are safe to share.
