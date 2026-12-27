# Themes (`loom.theme.v1`)

Loom themes are device-local for now and shareable as portable JSON files
(`.loomtheme.json`) or pasted text. Every theme generates a full Material 3
`ColorScheme` for both light and dark modes, plus chat bubble geometry and
subtle conversation surface treatments.

## Curated themes

Loom ships with seven built-in presets, plus **Wallpaper** on Android 12+
devices that expose a dynamic wallpaper palette:

- **Loom** (`loom`) — Default Loom blue tonal palette.
- **OpenBubbles** (`openbubbles`) — Classic iOS blue with curved speech tails
  and true black dark mode.
- **Monochrome** (`monochrome`) — High-craft greyscale with crisp corners
  and a subtle dot grid.
- **OLED Pitch** (`oled`) — True `#000000` dark canvas with vibrant blue
  accents.
- **Petal** (`petal`) — Warm rose-blossom and dusk plum with a soft wash.
- **Matcha** (`matcha`) — Quiet sage and warm rice paper with an ambient glow.
- **Warm Paper** (`paper`) — Sunlit parchment and espresso with diagonal weave.

## Format (`loom.theme.v1`)

```json
{
  "format": "loom.theme.v1",
  "id": "custom-openbubbles",
  "name": "OpenBubbles",
  "author": "Loom",
  "seed": "#006CE0",
  "style": "fidelity",
  "contrast": "standard",
  "oled": true,
  "bubbles": {
    "style": "tailed",
    "radius": 18,
    "groupedRadius": 5,
    "density": "compact"
  },
  "background": {
    "kind": "solid",
    "intensity": 0.32
  },
  "light": {
    "accent": "#0064D6",
    "surface": "#FFFFFF",
    "chrome": "#F2F2F7",
    "sentBubble": "#006CE0",
    "sentInk": "#FFFFFF",
    "receivedBubble": "#E9E9EB",
    "receivedInk": "#000000"
  },
  "dark": {
    "accent": "#4DA3FF",
    "surface": "#000000",
    "chrome": "#1C1C1E",
    "sentBubble": "#0870E0",
    "sentInk": "#FFFFFF",
    "receivedBubble": "#262629",
    "receivedInk": "#FFFFFF"
  }
}
```

### Fields

| Field | Required | Values / Notes |
|---|---|---|
| `format` | Recommended | `"loom.theme.v1"` |
| `name` | Yes | Display name (up to 40 characters) |
| `seed` | Yes | Base hex color (`#RRGGBB`) used to derive all Material 3 roles |
| `id` | No | Local slug; imported themes never overwrite built-in ids |
| `author` | No | Optional creator credit |
| `style` | No | `tonalSpot` (default), `vibrant`, `expressive`, `neutral`, `monochrome`, `fidelity` |
| `contrast` | No | `standard` (default), `medium`, `high` |
| `oled` | No | `true` shifts derived dark surfaces down to `#000000` |
| `topBarScrollTint` | No | `everywhere` (default), `chatsOnly` (flat on home, tinted in chats), or `off` (flat everywhere) |
| `bubbles` | No | `style`: `rounded` \| `tailed` \| `sharp`; `radius`: `8..26`; `groupedRadius`: `2..12`; `density`: `compact` \| `standard` \| `cozy` |
| `background` | No | `kind`: `solid` \| `gradient` \| `mesh` \| `dots` \| `diagonal`; optional `lightTint` / `darkTint`; `intensity`: `0..1` |
| `light` / `dark` | No | Optional hex overrides: `accent`, `surface`, `chrome`, `topBarScroll`, `activeTab`, `sentBubble`, `sentInk`, `receivedBubble`, `receivedInk`, `ink`, `mutedInk` |

## Contrast & accessibility

- Omitted `sentInk`, `receivedInk`, `ink`, and `mutedInk` roles are computed
  automatically to meet WCAG AA (4.5:1) against their paired surface.
- Light-mode palettes keep sent and received bubbles visually separated, and
  dark-mode red palettes separate `error` from `primary`.
- System high-contrast mode automatically disables subtle chat background
  patterns in favor of solid surfaces.
- The live editor flags any manual override that falls below WCAG AA and
  provides a one-tap contrast fix.
