# Review checkpoint — iOS 6

## Corrective pass

- Skip deleted steps and attachments when creating a new occurrence; keep original tombstones intact. Only `kind: event` blocks completion. A legacy span remains a todo, with range dates read-only. Credential checks are limited to configuration instead of scanning free-form task content. Added Foundation regressions for these data paths, 202 and weak-validator conflict handling.
- Windows: optimized `test-ios-host.sh` C99 tests, five UIKit source checks, 35 resources, and `tests/native_interop.py` passed. The latter exercises the actual iOS C99 codec and the Python WebDAV peer with a Rust daemon, **not** the Objective-C client. The Foundation/WebDAV suite, UIKit build, .deb and device interactions remain unverified here.

## Initial implementation

- Activated `12-23-ios6-client` via `task.py start` after Ubuntu Touch checks passed. No commits, staging, or archiving.
- Pure C99 core (`CoreC/mht_crypto.{h,c}`, `CoreC/mht_cn_holidays.{h,c}`): verified with NDK Clang targeting Windows MSVC (`-std=c99 -O2 -Wall -Wextra -Werror`) via `sh apps/ios6/scripts/test-ios-host.sh`. Shared `tests/fixtures/mht1-golden-vector.json` derived key, ciphertext+tag, Base64 payload, UTF-8 decryption, tamper/truncation rejection, random salt/nonce round trips, and 2024–2028 CN statutory workday parity (1,827 dates vs `cnHolidays.ts`) all passed.
- Cross-client interop (`tests/native_interop.py`): production C99 `mht1_encrypt` -> Ubuntu Touch Release daemon WebDAV sync & single-task edit -> production C99 `mht1_decrypt` preserved the entire `tests/fixtures/legacy-native-roundtrip.json` fixture.
- Foundation/WebDAV review (`MHTModels`, `MHTMerge`, `MHTDomain`, `MHTStore`, `MHTLogger`, `MHTWebDAVClient`, `MHTSyncEngine` + `tests/test_*.m`, `tests/mock_webdav.py`): fixed expired remote tombstone resurrection, nested root extension + explicit null handling, unified credential validation, and strict PUT 2xx confirmation.
- UIKit & Theos review (`MHTAppDelegate`, `MHTListsViewController`, `MHTTasksViewController`, `MHTDetailViewController`, `MHTDatePickerSheet`, `MHTSettings/WebDAV/ProfileViewController`, `Makefile`, `scripts/build-ios-deb.sh`): fixed cold-start view restoration, step draft preservation on failed save, IME composition guard, swipe-delete snapshot lock during sync, and removed redundant `vtool` dependency from packaging. Added `tests/test_ui_contracts.py` (4 checks) and `scripts/check_bundle.py` (35 resources).
- Unverified on this Windows host (requires macOS + Xcode / Theos `iPhoneOS10.3.sdk` / device): `xcrun` Foundation + loopback WebDAV execution of `test_objc_core.m`, UIKit compilation, ARMv7 `.deb` packaging, and on-device interaction testing.
