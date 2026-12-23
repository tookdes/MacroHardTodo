#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
if [ -z "${CC:-}" ]; then
    if command -v clang >/dev/null 2>&1; then CC=clang; else CC=gcc; fi
fi
build=$(mktemp -d "${TMPDIR:-/tmp}/mht-ios6.XXXXXXXX")
trap 'rm -rf "$build"' EXIT

# NDK clang targeting Windows may lack a working linker driver. In a VS
# developer shell set MSVC_LINK to the absolute path of the MSVC link.exe
# (not Git's /usr/bin/link.exe) and pass the target triple in CFLAGS.
compile() {
    name=$1
    core=$2
    shift 2
    src=apps/ios6/tests/test_$name.c
    impl=apps/ios6/CoreC/$core.c
    set -- -std=c99 -O2 -Wall -Wextra ${CFLAGS:-} "$@"
    if [ -n "${MSVC_LINK:-}" ]; then
        "$CC" "$@" -c "$src" -o "$build/test.obj"
        "$CC" "$@" -c "$impl" -o "$build/core.obj"
        (cd "$build" && "$MSVC_LINK" -nologo "-out:$name.exe" test.obj core.obj libcmt.lib oldnames.lib)
    else
        "$CC" "$@" "$src" "$impl" -o "$build/$name.exe"
    fi
}

compile c99_core mht_crypto -DMHT_CRYPTO_TEST
"$build/c99_core.exe" tests/fixtures/mht1-golden-vector.json
compile holidays mht_cn_holidays
"$build/holidays.exe" packages/core/src/domain/cnHolidays.ts

if [ "$(uname -s)" = Darwin ]; then
    ios=apps/ios6
    app=$ios/MacroHardTodo
    tests=$ios/tests
    xcrun --sdk macosx clang -O2 -Wall -fobjc-arc -fblocks -Wno-deprecated-declarations \
        -I"$app" -I"$ios/CoreC" -framework Foundation -framework CoreFoundation -framework Security -framework CFNetwork \
        "$ios/CoreC/mht_crypto.c" "$ios/CoreC/mht_cn_holidays.c" \
        "$app/MHTModels.m" "$app/MHTMerge.m" "$app/MHTDomain.m" "$app/MHTStore.m" \
        "$app/MHTLogger.m" "$app/MHTWebDAVClient.m" "$app/MHTSyncEngine.m" \
        "$tests/test_models.m" "$tests/test_domain.m" "$tests/test_storage.m" \
        "$tests/test_objc_core.m" -o "$build/objc_core"
    python3 -B "$tests/mock_webdav.py" "$build/objc_core" tests/fixtures/legacy-native-roundtrip.json
else
    echo 'Foundation / WebDAV integration requires macOS and xcrun; not run on this host.'
fi
