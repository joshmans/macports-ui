#!/bin/bash
# Builds MacPorts UI into build/MacPorts UI.app.
#
#   scripts/make-app.sh [debug|release]
#       Ad-hoc signed, no privileged helper: port changes ask for the administrator password.
#
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" scripts/make-app.sh release
#       Signed with your certificate (hardened runtime) with the privileged helper embedded.
#       The helper and the app only trust each other when signed by the same team.
#
#   NOTARY_PROFILE=name   Additionally notarizes and staples (profile from `xcrun notarytool store-credentials`).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-debug}"
IDENTITY="${SIGN_IDENTITY:--}"
APP_ID="com.otstechs.macportsui"
HELPER_ID="$APP_ID.helper"
APP="build/MacPorts UI.app"
VERSION="1.0.2"
BUILD="11"   # the helper refuses builds below HelperConstants.minimumAppBuild

# Release builds run natively on Intel and Apple Silicon. Debug builds are for this Mac only.
if [ "$CONFIG" = release ]; then ARCHS=(x86_64 arm64); else ARCHS=("$(uname -m)"); fi

# build_universal <package> <product> <output file>
build_universal() {
	local slices=() arch scratch
	for arch in "${ARCHS[@]}"; do
		scratch="build/$2-$arch"
		swift build --package-path "$1" -c "$CONFIG" --product "$2" --arch "$arch" --scratch-path "$scratch"
		slices+=("$(swift build --package-path "$1" -c "$CONFIG" --arch "$arch" --scratch-path "$scratch" --show-bin-path)/$2")
	done
	lipo -create "${slices[@]}" -output "$3"
}

echo "==> Building ($CONFIG: ${ARCHS[*]})"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
build_universal MacPortsUI MacPortsUI "$APP/Contents/MacOS/MacPortsUI"
echo "==> Rendering app icon"
mkdir -p "$APP/Contents/Resources" build/AppIcon.iconset
swift scripts/make-icon.swift build/icon-1024.png
for SZ in 16 32 128 256 512; do
	sips -z $SZ $SZ build/icon-1024.png --out "build/AppIcon.iconset/icon_${SZ}x${SZ}.png" >/dev/null
	sips -z $((SZ*2)) $((SZ*2)) build/icon-1024.png --out "build/AppIcon.iconset/icon_${SZ}x${SZ}@2x.png" >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf build/AppIcon.iconset build/icon-1024.png
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>CFBundleIdentifier</key><string>$APP_ID</string>
	<key>CFBundleName</key><string>MacPorts UI</string>
	<key>CFBundleDisplayName</key><string>MacPorts UI</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundleExecutable</key><string>MacPortsUI</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$VERSION</string>
	<key>CFBundleVersion</key><string>$BUILD</string>
	<key>LSMinimumSystemVersion</key><string>13.0</string>
	<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

OPTIONS=()
if [ "$IDENTITY" != "-" ]; then
	OPTIONS=(--options runtime --timestamp)
	echo "==> Building privileged helper"
	build_universal MacPortsKit MacPortsHelper "$APP/Contents/MacOS/$HELPER_ID"
	mkdir -p "$APP/Contents/Library/LaunchDaemons"
	cp "Helper/$HELPER_ID.plist" "$APP/Contents/Library/LaunchDaemons/"
	codesign --force "${OPTIONS[@]}" --sign "$IDENTITY" --identifier "$HELPER_ID" "$APP/Contents/MacOS/$HELPER_ID"
	# Tell launchd to start nothing but this team's helper as this daemon.
	TEAM="$(codesign -dvv "$APP/Contents/MacOS/$HELPER_ID" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
	[[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || { echo "The signing identity has no team identifier." >&2; exit 1; }
	/usr/libexec/PlistBuddy -c "Add :SpawnConstraint dict" \
		-c "Add :SpawnConstraint:team-identifier string $TEAM" \
		-c "Add :SpawnConstraint:signing-identifier string $HELPER_ID" \
		"$APP/Contents/Library/LaunchDaemons/$HELPER_ID.plist"
fi

echo "==> Signing app with: $IDENTITY"
codesign --force ${OPTIONS[@]+"${OPTIONS[@]}"} --sign "$IDENTITY" --identifier "$APP_ID" "$APP"
codesign --verify --deep --strict "$APP"

if [ -n "${NOTARY_PROFILE:-}" ] && [ "$IDENTITY" != "-" ]; then
	echo "==> Notarizing"
	ditto -c -k --keepParent "$APP" build/MacPortsUI.zip
	xcrun notarytool submit build/MacPortsUI.zip --keychain-profile "$NOTARY_PROFILE" --wait
	xcrun stapler staple "$APP"
	rm build/MacPortsUI.zip
fi

echo "==> Done: $APP (helper embedded: $([ "$IDENTITY" != "-" ] && echo yes || echo no))"
