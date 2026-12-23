#!/bin/sh
# Verify the extracted package, not a previous build in .theos/obj.
set -eu
cd "$(dirname "$0")/.."
: "${THEOS:?Point THEOS at a Theos checkout with iPhoneOS10.3.sdk}"
test -d "$THEOS/sdks/iPhoneOS10.3.sdk" || { echo 'Missing iPhoneOS10.3.sdk' >&2; exit 1; }
for tool in make ldid file xcrun dpkg-deb python3; do
    command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 1; }
done
sh scripts/test-ios-host.sh
python3 -B tests/test_ui_contracts.py
mkdir -p packages
out=$(mktemp -d packages/ios6.XXXXXXXX)
trap 'rm -rf "$out"' EXIT
make clean DEBUG=0 FINALPACKAGE=1
make package DEBUG=0 FINALPACKAGE=1 THEOS_PACKAGE_DIR_NAME="$out"
set -- "$out"/*.deb
[ "$#" -eq 1 ] && [ -f "$1" ] || { echo 'Expected one fresh .deb' >&2; exit 1; }
package=$1
version=$(awk '$1=="Version:" {print $2}' control)
[ "$(dpkg-deb -f "$package" Package)" = com.macrohardtodo.ios6 ]
[ "$(dpkg-deb -f "$package" Architecture)" = iphoneos-arm ]
[ "$(dpkg-deb -f "$package" Version)" = "$version" ]
dpkg-deb -x "$package" "$out/unpack"
app="$out/unpack/Applications/MacroHardTodo.app"
bin="$app/MacroHardTodo"
test -x "$bin"
file "$bin" | grep -Ei 'Mach-O.*arm[_ ]?v7'
[ "$(xcrun lipo -archs "$bin")" = armv7 ]
# otool also works on Xcode 8 (the 10.3 SDK); vtool was introduced later.
xcrun otool -l "$bin" > "$out/commands"
awk '$1=="cmd" { old=($2=="LC_VERSION_MIN_IPHONEOS"); if ($2=="LC_CODE_SIGNATURE") signedApp=1 }
     old && $1=="version" && $2 ~ /^6\.0(\.0)?$/ { minimum=1 }
     END { exit !(minimum && signedApp) }' "$out/commands" || { echo 'Expected signed iOS 6.0 binary' >&2; exit 1; }
python3 scripts/check_bundle.py "$app" "$version"
dest="packages/$(basename "$package")"
if [ -e "$dest" ] && ! cmp -s "$package" "$dest"; then
    dest="${dest%.deb}-$(date +%Y%m%d-%H%M%S).deb"
    [ ! -e "$dest" ] || exit 1
fi
mv "$package" "$dest"
shasum -a 256 "$dest"
