# Legacy native clients: wire and UI boundaries

## 1. Scope / trigger

Apply when changing native persistence, syncing, the local QML bridge, or a core field read by these clients. The wire schema is the shared `DB`, not a projection of fields supported by an older screen. Do not copy personal data into tests.

## 2. Signatures

- Ubuntu Touch: `npm run ut:test` (Rust Release + Node bridge tests). `macrohard-todo-ut --no-ui --data-dir <dir> --bridge-file <path>` writes private `{baseUrl,token}`. In normal use the UI consumes `--bridge=<file URL>`; do not put the token on the command line.
- iOS 6: `sh apps/ios6/scripts/test-ios-host.sh` runs optimized C99 on every compiler host; on macOS, `xcrun` also builds the ARC Foundation suite and `tests/mock_webdav.py` launches the loopback tests. Missing Apple SDKs must be reported, not counted as passing. The Theos target is `iphone:clang:10.3:6.0`, armv7. Verify the extracted .deb, not a stale `.theos/obj` tree.
- iOS `MHTSyncEngine` methods `configure:error:`, `sync:`, `testConnection:`, `ensureAttachment:completion:` are main-thread APIs. Background work uses independent snapshots. Only `MHTStore` owns local files; mutable entity wrappers serialize `raw` directly.
- `GET /state` returns `seq`, settings, sidebar, counts, profile and sync status. `GET /tasks?view=planned` returns display rows. `PATCH /tasks/<id>` accepts an incremental patch. Qt 5.6 may require `POST` with `X-HTTP-Method-Override: PATCH` on the authenticated loopback bridge only.
- Step and attachment IDs are unique within a task, not across occurrences. Use `/tasks/<taskId>/steps/<stepId>` and `/tasks/<taskId>/attachments/<attachmentId>` (append `/open` to open). Never look up a child by scanning all tasks. Generate the next occurrence from live children only.
- Only `kind == "event"` disables todo completion and steps. An event or a legacy todo with `startDate` has a read-only date range; never patch its end independently.
- `PUT /sync/config` accepts `webdavUrl`, `webdavUser`, `webdavEncrypt`, `webdavAutoSyncOnChange`, `webdavAllowInsecure`, `webdavPassword`, `webdavPassphrase`. The last two are write-only. `POST /sync/test` probes the configured folder; `POST /sync/run` synchronizes.

## 3. Contracts

- Preserve unknown JSON values, absent vs null, nested extensions and untouched arrays. Native Rust wire types use flattened extras. Never synthesize a replacement entity from a rendered row. `settings` and `deviceId` remain local on merge. On upload retain *the downloaded remote settings* separately from local preferences; neither overwrite desktop widgets with local defaults nor apply a remote server URL locally.
- Only `secrets.json` (0600) stores credentials, insecure transport opt-in and sync validators. Reset them on account change. Do not follow redirects with credentials. Use one `attachments/` prefix for binary assets. Reject alternate paths, traversal and links.
- Take a snapshot, release the edit lock, run WebDAV, verify the configuration is still current, then merge against the latest local DB before persisting. An ETag belongs to the synchronized snapshot, not subsequent edits. Child steps and attachments merge separately from their parent task. `updatedAt` is integer milliseconds; tie-break by `updatedBy`.
- Save the synchronized snapshot directly if unchanged. For concurrent edits merge current memory with the **last successful peer GET**, not the already-purged PUT payload. Otherwise a winning expired tombstone disappears before it can remove its stale live copy. After 412 discard the first peer and require a fresh strong validator before retrying.
- The downloaded root wins conflicts (including explicit null); fill missing nested extension keys without changing array membership. Reject unsafe credential configuration intact, never strip keys and PUT. Check root configuration and nested settings, not task text or arbitrary task extensions; structured metadata such as `settings.token.label` is not a credential string.

## 4. Validation and error matrix

| Condition | Required outcome |
| --- | --- |
| Missing/wrong bridge token | 401 before dispatch; never log the header |
| Malformed local DB | Quarantine before recovery, log error and expose a warning |
| Missing remote DB | Create collection(s) then upload; never treat invalid content as missing |
| Invalid encrypted payload | Fail closed, no PUT or local DB replacement |
| Weak ETag / 412 / 429 | No weak If-Match / reload, remerge, retry once / bound Retry-After to 2–30 s |
| PUT 202 or 207 (including embedded 507) | Only 200, 201 and 204 confirm a PUT. Do not advance DB sync state on failed DB writes or cache failed binary uploads. PROPFIND 207 remains valid. |
| Account changed during sync | Do not install either obsolete data or old credentials |

## 5. Good / base / bad cases

- Good: change a title while offline, restart, then upload without changing another task's event times, reminders, list theme or profile avatar.
- Base: completing a recurring todo generates one next occurrence. Soft deletes propagate as tombstones for 60 days.
- Bad: passing back a whole JS task from a form; a round-trip through JS can discard unknown fields and lose numeric precision.

## 6. Required tests

`tests/fixtures/legacy-native-roundtrip.json` covers a real edit plus untouched desktop extensions at every level. Compare the entire document, except explicitly expected identity/timestamp and edited keys. Run both cleartext and MHT1 through loopback, plus `tests/fixtures/mht1-golden-vector.json` for key, ciphertext, envelope and authenticated plaintext. Check backups, credential redaction, invalid data, races and restart separately. `python -B tests/native_interop.py <Release daemon executable>` exercises the production C99 encryptor and decryptor on either side of a Rust WebDAV edit. This is distinct from the Objective-C model tests. Host unit tests do not prove UITK or UIKit rendering or device package compatibility.

## 7. Wrong vs correct

Wrong: `PUT { ...local, tasks: visibleTasks }` after an asynchronous GET.

Correct: keep the raw document; `PATCH /tasks/edit-me {"title":"After"}` → touch just that entity → merge all remote entities (including hidden events) → conditional upload → remerge with current memory before atomic save.
