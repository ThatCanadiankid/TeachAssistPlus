#!/usr/bin/env bash
# Copies the rendered icons from tool/icon/out into the Android resources.
set -euo pipefail
cd "$(dirname "$0")/../.."
RES=android/app/src/main/res
for d in mdpi hdpi xhdpi xxhdpi xxxhdpi; do
  cp "tool/icon/out/legacy_$d.png" "$RES/mipmap-$d/ic_launcher.png"
  cp "tool/icon/out/foreground_$d.png" "$RES/mipmap-$d/ic_launcher_foreground.png"
done
mkdir -p "$RES/mipmap-anydpi-v26"
cat > "$RES/mipmap-anydpi-v26/ic_launcher.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
    <monochrome android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
XML
echo "Icons installed."
