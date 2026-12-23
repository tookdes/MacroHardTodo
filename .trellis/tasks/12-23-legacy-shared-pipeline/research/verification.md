# Review checkpoint — shared pipeline

- Activated `12-23-legacy-shared-pipeline` via `task.py start` before changes. Root `0.4.3-beta.2` unchanged. No commit, tag or archive.
- `git check-ignore -v` matched `/ref/` and all seven build directories; `git ls-files ref/` and `git diff HEAD -- .github/workflows` empty.
- `npm run gen:icons`: 39 new resources; consecutive generations compared by SHA-256. Inspected the phone launch artwork, icons, star and check at native size. No existing shared/mobile/desktop assets changed.
- `node scripts/check-release.mjs`: 15 matching fields plus changelog. Bump exercised in a temporary fixture only. Review caught a nested JSON `version` hazard; fixed and regression-tested.
- `npx vitest run tests/icons.test.ts tests/release-check.test.ts`: 27 passed. `npm test`: 67 files, 608 passed. All four TypeScript checks passed. Initial Ubuntu manifest passed `cargo check --release --locked`.
- Updated release and test specs. Next owner: `12-23-ubuntu-touch-client`.
