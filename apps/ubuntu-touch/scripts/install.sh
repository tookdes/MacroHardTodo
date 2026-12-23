#!/bin/sh
set -eu
if [ "$#" -eq 0 ]; then
    cd "$(dirname "$0")/.."
    version=$(python3 -c 'import json; print(json.load(open("click/manifest.json"))["version"])')
    set -- "dist/com.macrohardtodo.ut_${version}_armhf.click"
fi
if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
    echo 'Usage: install.sh [path/to/package.click]' >&2
    exit 1
fi
[ "$(dpkg --print-architecture)" = armhf ] || { echo 'Requires an armhf device' >&2; exit 1; }
click verify --allow-unauthenticated "$1"
exec pkcon install-local --allow-untrusted "$(realpath "$1")"
