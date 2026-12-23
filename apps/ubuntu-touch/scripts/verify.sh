#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/Env/bin:$HOME/Env/cargo/bin:$HOME/Env/.cargo/bin:$PATH"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$HOME/.cache/macrohard-todo-ut/target}" CARGO_INCREMENTAL=0
if [ -z "${MHT_BIN:-}" ]; then
    cargo build --release --locked -j "${CARGO_BUILD_JOBS:-1}"
    MHT_BIN="$CARGO_TARGET_DIR/release/macrohard-todo-ut"
fi
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software LIBGL_ALWAYS_SOFTWARE=1 MHT_DUMP_TREE=1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
launch() {
    timeout -k 5s 60s "$MHT_BIN" --data-dir "$work" --mock-webdav --smoke-test "$@" > "$work/tree.log"
    python3 scripts/smoke.py "$work" tree
}
launch --seed-demo
python3 scripts/smoke.py "$work" sync "$MHT_BIN"
launch
python3 scripts/smoke.py "$work" persisted
