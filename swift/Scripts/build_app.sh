#!/bin/sh
# Build swift/dist/PicDB.app: release build, Info.plist from
# swift/Config/Version.xcconfig, icon and default configuration, ad-hoc
# signature (runs on this Mac; notarization needs a Developer ID).
#
# Usage (from anywhere): swift/Scripts/build_app.sh
# or: make swift-app

set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
swift_dir="$root/swift"
dist="$swift_dir/dist"
app="$dist/PicDB.app"

setting() {
    sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\([^[:space:]]*\).*/\1/p" \
        "$swift_dir/Config/Version.xcconfig"
}
version=$(setting MARKETING_VERSION)
build=$(setting CURRENT_PROJECT_VERSION)
if [ -z "$version" ] || [ -z "$build" ]; then
    echo "swift/Config/Version.xcconfig is incomplete" >&2
    exit 1
fi

echo "Building PicDB $version ($build) ..."
(cd "$swift_dir" && swift build -c release --product PicDB)
binary="$(cd "$swift_dir" && swift build -c release --show-bin-path)/PicDB"

# Replace an earlier build. Guarded: only ever this exact bundle path.
case "$app" in
    */swift/dist/PicDB.app) ;;
    *) echo "refusing to replace unexpected path: $app" >&2; exit 1 ;;
esac
if [ -d "$app" ]; then rm -r "$app"; fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

cp "$binary" "$app/Contents/MacOS/PicDB"
sed -e "s/\$(MARKETING_VERSION)/$version/" -e "s/\$(CURRENT_PROJECT_VERSION)/$build/" \
    "$swift_dir/Packaging/Info.plist" > "$app/Contents/Info.plist"
plutil -lint -s "$app/Contents/Info.plist"
cp "$root/resrc/Icon.icns" "$app/Contents/Resources/Icon.icns"
cp "$swift_dir/Sources/PicDBCore/Resources/config_app.yaml" "$app/Contents/Resources/"
printf 'APPL????' > "$app/Contents/PkgInfo"

codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=1 "$app"
echo "Built $app"
