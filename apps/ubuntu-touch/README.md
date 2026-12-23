# MacroHard Todo for Ubuntu Touch

Ubuntu Touch 16.04 (`ubuntu-sdk-16.04`, armhf). The Qt 5.6 / Ubuntu.Components 1.3 UI uses a local Rust bridge. No account is required. WebDAV is optional; enable insecure HTTP or self-signed certificates only on a trusted network.

## Build and install

Run from `apps/ubuntu-touch` on Linux. Supply Rust/Cargo compatible with `Cargo.lock`, a C compiler for ring, Python 3, binutils and Ubuntu's `click` tooling. The scripts look in `$HOME/Env/bin`, `$HOME/Env/cargo/bin` and `$HOME/Env/.cargo/bin` before the existing PATH. For a custom Rust installation, export its `CARGO_HOME` and `RUSTUP_HOME` first. Release builds default to one job and `$HOME/.cache/macrohard-todo-ut/target`; override `CARGO_BUILD_JOBS` or `CARGO_TARGET_DIR` as needed.

On a build host, supply the Rust `armv7-unknown-linux-gnueabihf` target and an `arm-linux-gnueabihf-gcc` cross toolchain with a Xenial-compatible sysroot. For a custom compiler, set `CARGO_TARGET_ARMV7_UNKNOWN_LINUX_GNUEABIHF_LINKER` and `CC_armv7_unknown_linux_gnueabihf`. An armhf phone can build natively with the same script.

```sh
./scripts/build.sh
# Copy dist/com.macrohardtodo.ut_<version>_armhf.click to the phone, then:
./scripts/install.sh /path/to/package.click
```

The build checks the release ELF for 32-bit ARM hard-float ABI, packages `bin/`, `qml/` and `assets/`, runs `click verify` and reports SHA-256. With no argument, `install.sh` selects the manifest version under `dist/`. It uses `pkcon install-local --allow-untrusted`; only install a trusted local build.

## Verify

```sh
cargo test --release --locked
node --test tests/api_js.test.cjs
./scripts/verify.sh
```

The first two checks do not require Qt. The last needs a Linux host with `qmlscene`, UITK 1.3, Qt Multimedia, offscreen Qt support, Python 3 and `timeout`. It builds a **native** release binary unless `MHT_BIN` points to an existing runnable binary. Use a source checkout or the installed `bin/` + `qml/` + `assets/` layout. It runs two offscreen UI sessions, seeding only the first. Between them, two independent bridge clients exchange conflicting edits over a loopback mock WebDAV server. Both must converge on the newer edit, and that task must survive the second UI launch. All data lives in a temporary directory.

## Runtime

- Linux starts a `--no-ui` daemon and replaces the original process with `qmlscene` for Mir. The child receives SIGTERM when the UI dies. A private descriptor carries the random loopback port and bearer token; only its file URL is passed to QML. Qt 5.6 sends patches as authenticated POST with `X-HTTP-Method-Override: PATCH`.
- Default data: `${XDG_DATA_HOME:-$HOME/.local/share}/com.macrohardtodo.ut`. `--data-dir PATH` overrides it. `--mock-webdav` uses a separate `mock-webdav/` subdirectory and a fresh in-memory remote on every run. Use `--seed-demo` only with scratch data.
- `--no-ui` writes `bridge.json` there unless `--bridge-file PATH` selects a new file. Never share this file. Remove it to stop the daemon. Existing descriptors are not overwritten.
- `MHT_DUMP_TREE=1` enables filtered `[ui-tree]` diagnostics. `--smoke-test` also enables the report and asks QML to sync and quit; use it with `--mock-webdav` and a temporary `--data-dir`.
