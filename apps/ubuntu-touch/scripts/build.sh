#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/Env/bin:$HOME/Env/cargo/bin:$HOME/Env/.cargo/bin:$PATH"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$HOME/.cache/macrohard-todo-ut/target}" CARGO_INCREMENTAL=0
export LC_ALL=C
target=armv7-unknown-linux-gnueabihf
if [ "$(rustc -vV | awk '/^host:/ {print $2}')" != "$target" ]; then
    export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_GNUEABIHF_LINKER="${CARGO_TARGET_ARMV7_UNKNOWN_LINUX_GNUEABIHF_LINKER:-arm-linux-gnueabihf-gcc}"
    export CC_armv7_unknown_linux_gnueabihf="${CC_armv7_unknown_linux_gnueabihf:-$CARGO_TARGET_ARMV7_UNKNOWN_LINUX_GNUEABIHF_LINKER}"
fi
version=$(python3 -c 'import json; print(json.load(open("click/manifest.json"))["version"])')
grep -Fxq "version = \"$version\"" Cargo.toml || { echo 'Click/Cargo version mismatch' >&2; exit 1; }
cargo build --release --locked --target "$target" -j "${CARGO_BUILD_JOBS:-1}"
binary="$CARGO_TARGET_DIR/$target/release/macrohard-todo-ut"
header=$(readelf -h "$binary")
for field in 'Class:.*ELF32' 'Machine:.*ARM$' 'Flags:.*hard-float ABI'; do
    printf '%s\n' "$header" | grep -Eq "$field" || { echo "Not ARMHF: $binary" >&2; exit 1; }
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
stage="$work/package"
mkdir -p "$stage/bin" dist
install -m 755 "$binary" "$stage/bin/"
cp click/manifest.json click/MacroHardTodo.desktop click/apparmor.json "$stage/"
cp -R assets qml "$stage/"
# Xenial Click writes to its working directory, not a second positional argument.
(cd "$work" && click build package)
name="com.macrohardtodo.ut_${version}_armhf.click"
# Local builds are unsigned; cross hosts need not have the phone framework.
click verify --allow-unauthenticated --force-missing-framework "$work/$name"
mv "$work/$name" "dist/$name"
sha256sum "dist/$name"
