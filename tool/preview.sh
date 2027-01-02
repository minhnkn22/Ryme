#!/usr/bin/env bash
# Isolate the web demo from the mobile plugin graph and any real health data.
set -euo pipefail
cd "$(dirname "$0")/.."
# Keep the generated package separate from the app's analyzer and publish
# only the web artifact at the path used by the README.
web_out="$PWD/build/rhythm_demo/build/web"
out=.dart_tool/rhythm_demo
mkdir -p "$out/lib/data" "$out/lib/rhythm" "$out/lib/ui2" "$out/web" "$out/assets/fonts"
cp lib/rhythm/{day,face,dashboard,stress,hubs,lab_view,open_models,score_lab,band_model,score_fit}.dart "$out/lib/rhythm/"
cp lib/rhythm/{muscular_copy,parity_copy,healthspan_copy,healthspan_view,stress_day,stress_copy}.dart "$out/lib/rhythm/"
# Avoid the mobile-only 64-bit constants pulled in by the onehz barrel.
sed 's|openstrap_analytics/onehz.dart|openstrap_analytics/src/onehz/clinical/vo2max_standing.dart|' \
  lib/rhythm/healthspan.dart > "$out/lib/rhythm/healthspan.dart"
cp lib/data/{day_label,series_codec}.dart "$out/lib/data/"
cp lib/ui2/{sleep_ring_model,theme}.dart "$out/lib/ui2/"
cp -R assets/fonts/Manrope "$out/assets/fonts/"
sed "s|package:openstrap_edge/||g" tool/demo.dart > "$out/lib/main.dart"
cp assets/images/icon.png "$out/web/icon.png"
cp NOTICE.md "$out/web/NOTICE.txt"
cp docs/rhythm/Ryme-Score-Check.html "$out/web/score-check.html"
cd "$out"
cat > pubspec.yaml <<'YAML'
name: rhythm_preview
environment:
  sdk: ^3.11.4
dependencies:
  flutter:
    sdk: flutter
  collection: ^1.18.0
  lucide_icons_flutter: 3.1.17
YAML
# Healthspan uses the app's pinned, pure Dart analytics package.
awk '/^  openstrap_analytics:/{copying=1} copying && !/^[ ]*#/ {print} copying && /^      ref:/{exit}' ../../pubspec.yaml >> pubspec.yaml
cat >> pubspec.yaml <<'YAML'
flutter:
  uses-material-design: true
  fonts:
YAML
sed -n '/    - family: Manrope/,+11p' ../../pubspec.yaml >> pubspec.yaml
cat > web/index.html <<'HTML'
<!doctype html><html lang="en"><head><base href="/"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<meta name="theme-color" content="#101416"><title>Ryme • Sample week</title>
<link rel="icon" href="icon.png">
<style>body{background:#101416;color:#fff;font:600 16px system-ui;margin:0}#wait{height:100vh;display:grid;place-items:center;letter-spacing:.25em}</style></head>
<body><div id="wait">RYME</div><script>window.addEventListener('flutter-first-frame',()=>document.getElementById('wait')?.remove());</script><script src="flutter_bootstrap.js" async></script></body></html>
HTML
flutter --no-version-check pub get --offline
flutter --no-version-check build web --no-pub --release --no-web-resources-cdn --no-wasm-dry-run --pwa-strategy=none --output "$web_out"
