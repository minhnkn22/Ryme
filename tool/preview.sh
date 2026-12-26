#!/usr/bin/env bash
# Isolate the web demo from the mobile plugin graph and any real health data.
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/rhythm_demo
mkdir -p "$out/lib/data" "$out/lib/rhythm" "$out/lib/ui2" "$out/web" "$out/assets/fonts"
cp lib/rhythm/{day,face,dashboard,stress,hubs,lab_view,open_models,score_lab,band_model,score_fit}.dart "$out/lib/rhythm/"
cp lib/data/{day_label,series_codec}.dart "$out/lib/data/"
cp lib/ui2/sleep_ring_model.dart "$out/lib/ui2/"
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
  lucide_icons_flutter: 3.1.17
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
flutter --no-version-check build web --no-pub --release --no-web-resources-cdn --no-wasm-dry-run --pwa-strategy=none
