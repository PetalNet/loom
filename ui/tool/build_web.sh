#!/usr/bin/env bash
# Package both halves of the bridge under a URL tied to their exact bytes.
set -euo pipefail
cd "$(dirname "$0")/.."
stem=rust_lib_loom_spike
files=("$stem.js" "${stem}_bg.wasm")
# LOOM_CORE_PKG names a directory for the core's wasm pair. CI restores it
# from cache when nothing the core builds from has changed, and then nothing
# here compiles Rust; otherwise the pair is built and left there for caching.
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
pkg=${LOOM_CORE_PKG:-$stage/out}
if [[ -s $pkg/${files[0]} && -s $pkg/${files[1]} ]]; then
  echo "Reusing the core's wasm from $pkg"
else
  export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-2}"
  # Thin LTO makes the wasm both slower to build and larger to download (on
  # an M-series Mac: core rebuild 59 s vs 33 s, gzip 10.6 MB vs 9.1 MB after
  # wasm-opt -O1). One codegen unit stops generic code being compiled once
  # per unit: 28.7 MB instead of 38.6 MB after -O1, 4.76 MB instead of
  # 5.23 MB at zstd -19 (#13). Android's .so keeps the release profile in
  # Cargo.toml.
  export CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1
  # core/ is a pub workspace member: its packages resolve from the root
  # pubspec.lock and .dart_tool.
  (
    cd ../core
    flutter_rust_bridge_codegen build-web --release --output "$stage" \
      --wasm-pack-rustup-toolchain "${LOOM_WASM_TOOLCHAIN:-nightly}" \
      --wasm-pack-rustflags '-C target-feature=+bulk-memory,+mutable-globals'
  )
  mkdir -p "$pkg"
  for file in "${files[@]}"; do cp "$stage/pkg/$file" "$pkg/"; done
fi
# The worker that runs the core (web/core_worker.js) ships beside it, so its
# bytes are part of the hash too.
revision=$({ (cd "$pkg" && sha256sum "${files[@]}"); sha256sum web/core_worker.js; } | sha256sum | cut -d' ' -f1)
# Bake in which build this is (#10): Settings › About shows it and the app
# compares the commit with the deployed /version.json. The version counts
# first parents, as the Android release does. Source maps ride along under
# the versioned path, so a console stack from the live site maps back to
# Dart; browsers fetch them only for devtools.
n=$(git rev-list --first-parent --count HEAD)
# The renderer comes from this site, not gstatic: the service worker already
# precaches it, and a cold start needs no second connection (#13).
flutter build web --release --wasm --source-maps --no-web-resources-cdn --dart-define="LOOM_CORE_REV=$revision" \
  --build-name "0.1.$n" --build-number "$n" --dart-define="GIT_SHA=$(git rev-parse HEAD)"
# Flutter also copies any old local web/pkg. Never ship that accidental pair.
rm -rf build/web/pkg
mkdir -p "build/web/pkg/$revision"
for file in "${files[@]}"; do
  cp "$pkg/$file" "build/web/pkg/$revision/$file"
done
mv build/web/core_worker.js "build/web/pkg/$revision/"

# Both renderers must resolve their entrypoint from the same Flutter build.
cd build/web
# Flutter loads every font in the manifest before main() and the service
# worker precaches them all. Loom draws only the Rounded symbols (*_rounded),
# and icon tree-shaking skips unused families, so the Outlined and Sharp ones
# would ship whole: 19 MB on every cold start (#13).
if grep -rhoE --include='*.dart' 'Symbols\.[a-z0-9_]+' ../../lib | grep -v '_rounded$'; then
  echo "Use the _rounded symbols; the other families are not shipped" >&2
  exit 1
fi
# The offline preview is for debug builds. Its button and a message from its
# fixture account show whether the compiler dropped both.
if grep -aF -e "Explore offline preview" -e "See you by the west doors." -o main.dart.*; then
  echo "The offline preview was compiled into a release build" >&2
  exit 1
fi
python3 - <<'PY'
import json, pathlib
manifest = pathlib.Path("assets/FontManifest.json")
unused = {f"packages/material_symbols_icons/MaterialSymbols{v}" for v in ("Outlined", "Sharp")}
fonts = json.loads(manifest.read_text())
assert unused <= {f["family"] for f in fonts}, "material_symbols_icons renamed its families"
for f in fonts:
    if f["family"] in unused:
        for a in f["fonts"]:
            pathlib.Path("assets", a["asset"]).unlink()
manifest.write_text(json.dumps([f for f in fonts if f["family"] not in unused]))
PY
app=$(sha256sum main.dart.* | sha256sum | cut -d' ' -f1)
mkdir -p "app/$app"
mv main.dart.* "app/$app/"
# The renderer can stay cached across Dart releases. Keep its own digest
# under app/ so the server and worker both treat it as immutable.
engine=$(find canvaskit -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -d' ' -f1)
mkdir -p "app/$engine"
mv canvaskit "app/$engine/"
grep -Fq 'entrypointBaseUrl: "./"' flutter_bootstrap.js
sed -i "s|entrypointBaseUrl: \"./\"|entrypointBaseUrl: \"app/$app/\", canvasKitBaseUrl: \"app/$engine/canvaskit/\"|" flutter_bootstrap.js
# Let the page start compiling the core before Dart asks for it (#13).
grep -Fq '<meta name="loom-core" content="">' index.html
sed -i "s|<meta name=\"loom-core\" content=\"\">|<meta name=\"loom-core\" content=\"pkg/$revision/$stem\">|" index.html
# flutter.js.map describes the standalone loader, not the assembled bootstrap.
sed -i '/^\/\/# sourceMappingURL=flutter\.js\.map$/d' flutter_bootstrap.js
# Say what this build is (#10): its commit, the same one baked in as
# GIT_SHA, and the digests the bootstrap loads. Like the bootstrap it sits at
# the root, which the site serves no-cache; open tabs poll it for updates.
commit=$(git rev-parse HEAD)
printf '{"commit": "%s", "app": "%s", "core": "%s", "built": "%s"}\n' \
  "$commit" "$app" "$revision" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > version.json
# Loom's service worker (tool/loom_sw.js): this release's commit and the
# files an offline reload needs first. Its own fetches add whatever else the
# page loads (assets, splash, other renderers) once seen.
python3 - "$commit" "app/$app" "pkg/$revision" "app/$engine/canvaskit" "$(git rev-parse --show-toplevel)/tool/loom_sw.js" <<'PY'
import json, pathlib, sys
revision, app, pkg, engine, template = sys.argv[1:]
files = [p for d in (app, pkg, engine) for p in sorted(pathlib.Path(d).rglob("*")) if p.suffix in (".js", ".mjs", ".wasm")]
files += sorted(p for p in pathlib.Path("splash").iterdir() if p.is_file())
files += [pathlib.Path("assets", n) for n in ("FontManifest.json", "AssetManifest.bin", "AssetManifest.bin.json")]
fonts = json.loads(pathlib.Path("assets/FontManifest.json").read_text())
files += [pathlib.Path("assets", a["asset"]) for f in fonts for a in f["fonts"]]
missing = [str(p) for p in files if not p.is_file()]
if missing:
    sys.exit(f"precache files missing: {missing}")
# Relative to sw.js, so the site also works under a subpath (GitHub Pages).
urls = ["./", "flutter_bootstrap.js"] + [p.as_posix() for p in files]
text = pathlib.Path(template).read_text()
assert "__LOOM_RELEASE__" in text and "__LOOM_PRECACHE__" in text
pathlib.Path("sw.js").write_text(text.replace("__LOOM_RELEASE__", revision).replace("__LOOM_PRECACHE__", json.dumps(urls, indent=1)))
PY
# The wasm the page loads, compressed once at zstd's best level next to each
# file, for a server set to serve precompressed files (Caddy's
# `file_server { precompressed zstd }`). The core drops from 8.3 MB, as Caddy
# compresses it per request, to 5.2 MB (#13). Level 19 keeps zstd's window at
# 8 MiB, the most a browser will decode; --ultra levels exceed it.
for f in pkg/"$revision"/*.wasm app/"$app"/*.wasm app/"$engine"/canvaskit/skwasm.wasm; do
  zstd -19 -T0 -q -f "$f" -o "$f.zst"
done
