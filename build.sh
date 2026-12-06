#!/bin/zsh
# Build Telly FM.app (universal: Intel + Apple Silicon) into ~/Applications. Runs the selftest first.
# ./build.sh release  also writes dist/TellyFM-<version>.dmg (drag-to-Applications disk image) for GitHub Releases.
set -e
cd "${0:A:h}"
[ -f icon.icns ] || { cat make-icon.swift Mark.swift | swift - && iconutil -c icns icon.iconset -o icon.icns && rm -rf icon.iconset; }
src=(main.swift Library.swift Stream.swift Screen.swift Screens.swift Prefs.swift SettingsView.swift Radio.swift Server.swift Previews.swift Mark.swift Updater.swift Band.swift Composite.swift Logos.swift)
t=$(mktemp -d)
swiftc -O -target $(uname -m)-apple-macos12.0 $src -o $t/selftest 2>&1 | grep -v warning: || true
cp Phosphor-Fill.ttf phosphor-icons.tsv $t/; $t/selftest --selftest
app=~/Applications/"Telly FM.app"
tmp=$t/"Telly FM.app"
mkdir -p "$tmp/Contents/MacOS" "$tmp/Contents/Resources"
cp Info.plist "$tmp/Contents/"; cp icon.icns Phosphor-Fill.ttf Phosphor-LICENSE.txt phosphor-icons.tsv "$tmp/Contents/Resources/"
for arch in x86_64 arm64; do
  swiftc -O -target $arch-apple-macos12.0 $src -o $t/TellyFM-$arch
done
lipo -create $t/TellyFM-x86_64 $t/TellyFM-arm64 -output "$tmp/Contents/MacOS/TellyFM"
# ad-hoc signature, but the app is known by its bundle id instead of this build's hash: macOS keeps the Music and
# drive permissions across updates instead of asking again after every new version
codesign -s - --force -r='designated => identifier "com.hertn.tellyfm"' "$tmp"
rm -rf "$app"; mv "$tmp" "$app"
echo "built $app"
if [ "$1" = release ]; then
  v=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
  mkdir -p dist
  ./make-dmg.sh "$app" dist/TellyFM-$v.dmg dmg-background.tiff
fi
