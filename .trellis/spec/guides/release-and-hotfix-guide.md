# Release, Versioning & Hotfix Guide

> Standard workflow for Semantic Versioning, multi-package lockstep bumps, and isolated hotfix releases in MacroHard Todo.

---

## 1. Versioning Contract (SemVer 2.0.0 + Fixed Lockstep)

This monorepo follows **Semantic Versioning 2.0.0** (`MAJOR.MINOR.PATCH[-prerelease]`) with **Fixed / Lockstep Versioning** across all packages and platforms (desktop, mobile, core, and `macrohard-todo-mcp`).

### Version Selection Rules

| Segment | Example | When to Increment |
| --- | --- | --- |
| **MAJOR** (`X.0.0`) | `0.x.y → 1.0.0` | Breaking data/API changes, or graduating from initial development (`0.x.y`) to stable `1.0.0`. |
| **MINOR** (`0.X.0`) | `0.1.0 → 0.2.0` | Backward-compatible user-facing features (resets PATCH to `0`). |
| **PATCH** (`0.2.X`) | `0.2.1 → 0.2.2` | Backward-compatible bug fixes, crash hotfixes, small stability improvements. |
| **Prerelease** | `0.3.0-beta.1` | Optional suffix for test builds before final release (validated by `scripts/bump-version.mjs`). |

### Lockstep Files Updated per Release

Always run `npm run bump <semver>` (`scripts/bump-version.mjs`) instead of hand-editing individual files. It updates these 12 manifests in lockstep:

1. `package.json`
2. `packages/core/package.json`
3. `apps/desktop/package.json`
4. `apps/desktop/src-tauri/tauri.conf.json`
5. `apps/desktop/src-tauri/Cargo.toml`
6. `apps/mobile/package.json`
7. `apps/mobile/app.config.ts`
8. `apps/agent-bridge/package.json`
9. `apps/ubuntu-touch/click/manifest.json`
10. `apps/ubuntu-touch/Cargo.toml` (also sync `macrohard-todo-ut` in its `Cargo.lock`)
11. `apps/ios6/control` (`Version`)
12. `apps/ios6/Resources/Info.plist` (both `CFBundleVersion` and `CFBundleShortVersionString`)

After running `npm run bump <semver>`, also:
- Sync `apps/desktop/src-tauri/Cargo.lock` by running `cargo check --manifest-path apps/desktop/src-tauri/Cargo.toml`.
- Add a dated entry to `CHANGELOG.md` following **Keep a Changelog 1.1.0** (`Added` / `Changed` / `Fixed`).

### Hard Invariants

- **Never overwrite, re-tag, or delete an already-published `v*` tag.** GitHub Releases publish `SHA256SUMS.txt` and public binaries; modifying a published tag causes checksum mismatches and version confusion. Always cut the next PATCH version (`v0.2.1 → v0.2.2`).
- **Never push to remote unless explicitly requested / confirmed.**
- **Compatibility requires a real release, not just a tag.** Only versions that have both a `v*` tag and were actually published to users are compatibility baselines. Draft releases, tag-only snapshots and unreleased development versions do not require backward compatibility. Replace their old schemas, protocols, migrations and UI behavior freely, updating tests with the new contract. `v0.3.0` (2026-12-18) is the latest published compatibility baseline; do not add compatibility branches for earlier unreleased snapshots or future unreleased development versions. If actual release status is unclear, ask the project owner before adding compatibility work.

---

## 2. Release vs Hotfix Decision Flow

```text
                  [ Issue found in a published release ]
                                    │
                                    ▼
       Does `master` have commits NOT ready to ship in this patch?
                  ╱                                   ╲
                No                                    Yes
                 │                                     │
                 ▼                                     ▼
     [ Plan A: Direct on master ]          [ Plan B: Tag-based Hotfix ]
     1. Commit fix on `master`             1. git checkout -b hotfix/vX.Y.Z <last-tag>
     2. npm run bump X.Y.Z                 2. Commit ONLY the fix
     3. Sync Cargo.lock + CHANGELOG.md     3. npm run bump X.Y.Z + Cargo.lock + CHANGELOG.md
     4. Commit `chore(release): vX.Y.Z`    4. Commit `chore(release): vX.Y.Z` & `git tag vX.Y.Z`
     5. git tag vX.Y.Z                     5. Sync fix back to `master`:
     6. git push origin master --tags         - Unpushed commits on master -> `git rebase hotfix/vX.Y.Z`
                                              - Pushed commits on master   -> `git merge hotfix/vX.Y.Z`
                                                                              (or `cherry-pick` fix)
                                           6. Delete temporary branch: `git branch -d hotfix/vX.Y.Z`
                                           7. Push:
                                              - Ship hotfix ONLY (keep new commits local):
                                                `git push origin vX.Y.Z:master vX.Y.Z`
                                              - Or ship everything when ready:
                                                `git push origin master --tags`
```

---

## 3. Exact Commands for Plan B (Isolated Hotfix)

Assume `v0.2.1` is live and `master` has unpushed feature commits:

```bash
# 1. Branch from the live release tag (NOT master)
git checkout -b hotfix/v0.2.2 v0.2.1

# 2. Apply fix, verify, and commit
cargo check --manifest-path apps/desktop/src-tauri/Cargo.toml
npm test
git add <fixed-files>
git commit -m "fix(<scope>): <summary>"

# 3. Bump version, sync Cargo.lock, update CHANGELOG.md, commit & tag
npm run bump 0.2.2
cargo check --manifest-path apps/desktop/src-tauri/Cargo.toml
# (edit CHANGELOG.md)
git add CHANGELOG.md package.json packages/core/package.json \
  apps/ubuntu-touch/{click/manifest.json,Cargo.toml,Cargo.lock} \
  apps/ios6/{control,Resources/Info.plist} \
  apps/desktop/package.json apps/desktop/src-tauri/tauri.conf.json \
  apps/desktop/src-tauri/Cargo.toml apps/desktop/src-tauri/Cargo.lock \
  apps/mobile/package.json apps/mobile/app.config.ts \
  apps/agent-bridge/package.json
git commit -m "chore(release): v0.2.2"
git tag v0.2.2

# 4. Sync fix back into master (choose based on whether master commits were pushed)
git checkout master
git rebase hotfix/v0.2.2        # if master commits are local-only (linear history)
# OR: git merge hotfix/v0.2.2   # if master commits were already pushed to origin
git branch -d hotfix/v0.2.2

# 5. Push ONLY the hotfix + tag (triggers .github/workflows/release.yml)
git push origin v0.2.2:master v0.2.2
```

---

## 4. Continuous Delivery Pipeline & Automated Quality Gates

### Local Preflight
Run before opening a PR or cutting a release tag:
- `npm run check:release` — verifies all 12 lockstep manifests, both Cargo locks and `CHANGELOG.md` match.
- `npm run check:release -- --tag vX.Y.Z` — verifies tag version matches manifests and `CHANGELOG.md`.
- `npm run verify` — single-command local gate matching CI (`check:release`, `tsc` across core/desktop/agent-bridge/mobile, `npm test`, desktop + agent-bridge builds, `cargo fmt --check`, `cargo check`, `cargo test --lib`). Pass `--coverage` to enforce core coverage thresholds locally.

### CI Pipeline (`.github/workflows/ci.yml`)
Triggered on every `push` and `pull_request` to `master`:
- **Desktop & Core**: `npm run check:release` → `tsc` (`core` isolation + root) → `vitest --coverage` (enforcing progressive thresholds on `packages/core/src/{domain,sync,logging}/**/*.ts`) → Coverage summary published to `$GITHUB_STEP_SUMMARY` (`scripts/coverage-summary.mjs`) → `npm run build`.
- **Agent Bridge**: `agent:typecheck` → `agent:test` → `agent:build`.
- **Mobile**: `mobile:typecheck`.
- **Rust (Windows / macOS / Linux)**: `cargo check` → `cargo test --lib`.

### Release CD Pipeline (`.github/workflows/release.yml`)
Triggered on `v*` tag push or `workflow_dispatch`:
1. **`preflight` gate (blocking)**: validates `scripts/check-release.mjs --tag <TAG>`, detects `prerelease` (`-` suffix), runs full TS typechecks (core, desktop, agent-bridge, mobile) and `npm run test:coverage` before any artifact is built.
2. **`create-release`**: auto-extracts the exact `CHANGELOG.md` section via `scripts/check-release.mjs --extract-notes <TAG>`, composes the Draft GitHub Release body (with accurate `docs/ios-sideload.zh-CN.md` link), and marks `prerelease=true` automatically for pre-release tags.
3. **Parallel builds**: 4 Desktop targets (running `npm test` + `cargo test --lib` before bundling), Android APK, iOS unsigned IPA, and optional `macrohard-todo-mcp` npm publish (`--provenance`).
4. **`checksums`**: downloads all uploaded release artifacts and publishes `SHA256SUMS.txt`.

---

## 5. Pre-Release Checklist

- [ ] `npm run verify -- --coverage` passes locally (or CI green on the release commit)
- [ ] `npm run check:release -- --tag vX.Y.Z` passes (all 12 manifests, both Cargo locks and `CHANGELOG.md` match)
- [ ] `git log --oneline --decorate -n 5` confirms `vX.Y.Z` contains only intended commits
- [ ] Fix is synced back into `master` so the next release does not regress

---

## 6. Wrong vs Correct

### Wrong
- Re-tagging an already-published release (`git tag -f v0.2.1 && git push -f origin v0.2.1`) → corrupts `SHA256SUMS.txt` and misleads users who already installed `v0.2.1`.
- Fixing a bug directly on `master` and tagging when `master` contains half-finished features → leaks unreleased changes into an emergency patch.
- Rebasing commits that were already pushed to `origin/master` → rewrites shared remote history.
- Fixing only on a hotfix branch without merging/rebasing back to `master` → bug returns in the next minor release.

### Correct
- Always cut a new PATCH tag (`v0.2.2`) from the previous release tag (`v0.2.1`) when `master` has unready work.
- Always sync the hotfix back to `master` (`rebase` if local-only, `merge`/`cherry-pick` if already pushed).
- Use `git push origin vX.Y.Z:master vX.Y.Z` when shipping only the hotfix while keeping newer local commits on `master`.
