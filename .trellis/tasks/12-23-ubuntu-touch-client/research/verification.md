# Review checkpoint — Ubuntu Touch

## Corrective pass

- Reproduced three failures in new tests against the old implementation: resurrected expired event, unconfirmed PUT reported as success, and wrong-owner attachment deletion. Fixed the live merge, strict PUT confirmation, strong retry validator, nested root extensions, and configuration handling. Child routes now require the owning task; event and span dates are read-only in QML and the bridge.
- Release: 58 Rust tests (51 library, 6 HTTP, 1 plaintext + encrypted document round trip) and 22 Node tests passed. `tests/native_interop.py` also ran the Release daemon against the iOS loopback server: 202, 207 with embedded 507, weak ETag after 412, a pending edit and two consecutive syncs after tombstone purge passed.
- `npm run verify -- --coverage` passed: 608 Vitest, 30 desktop Rust, 91.94% lines/statements, 91.45% functions and 86.55% branches. Isolated `gen:icons` reproduced all 39 legacy assets byte-for-byte; release check verified 15 version fields and CHANGELOG at v0.4.3-beta.2. No UITK rendering or ARMHF packaging on Windows.

## Initial implementation

- `task.py start` after shared gate; reviewed the Rust library independently, then full API/QML/Click integration. No commits or archive.
- `npm run verify`: all four TypeScript checks, 608 Vitest cases, builds, 21 Node bridge/forms tests, 51 Ubuntu Rust Release tests (44 library + 6 HTTP + 1 full-document fixture), 30 desktop Release tests, rustfmt and cargo checks passed. Also ran en_US suite. No workflow changes or tracked ref files.
- `tests/native_roundtrip.rs`: both plaintext and MHT1 download → edit → restart → upload checked against the entire shared fixture, including nested future data and raw remote settings. Golden-vector key, AEAD bytes, envelope and plaintext matched. Two separate Release processes ran the mock WebDAV LWW and restart check.
- Existing desktop rustfmt gate failed on the clean checkout. Ten desktop Rust files were formatted and independently compared to rustfmt output on HEAD (all exact matches); no gate disabled.
- Linux x86_64 cargo check passed using the NDK Clang freestanding mode for ring. Windows lacks UITK/qmlscene, Click and ARMHF Linux target; shell syntax checks are not a substitute for the two offscreen launches or device packaging. Ensure executable bits on POSIX when staging scripts (Windows core.filemode=false).
