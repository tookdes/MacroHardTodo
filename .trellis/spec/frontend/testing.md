# Testing & Quality Gate Specification

> Executable testing standard, coverage threshold contract, and verification workflow for MacroHard Todo.

---

## 1. Scope / Trigger

Apply this spec on every feature, refactor, dependency update, or bug fix across `packages/core`, `apps/desktop`, `apps/mobile`, `apps/agent-bridge`, `apps/desktop/src-tauri`, and `scripts/`.

**Core Rule**: Write tests in the **same commit/PR** as the implementation or bug fix — never defer tests until release.

---

## 2. Testing Pyramid & Project Layout

| Layer | Vitest / Cargo Project | Directory | Environment | When Run |
| --- | --- | --- | --- | --- |
| **L1 Static** | TypeScript (`core`, `desktop`, `agent-bridge`, `mobile`) + `cargo check` + `check:release` | All packages | Node / Rust | Every PR, push, pre-release |
| **L2 Unit (Core)** | `core` | `packages/core/tests/*.test.ts` | `node` (zero DOM) | Every PR, push, pre-release |
| **L2 Unit (Rust)** | `cargo test --lib` | `apps/desktop/src-tauri/src/*.rs` (`#[cfg(test)]`) | Native OS (Win/Mac/Linux) | Every PR, push, pre-release |
| **L3 Integration (Desktop Store)** | `desktop` | `apps/desktop/tests/*.test.ts` | `node` | Every PR, push, pre-release |
| **L3 Integration (Agent Bridge)** | `agent-bridge` | `apps/agent-bridge/tests/*.test.ts` | `node` | Every PR, push, pre-release |
| **L3 Cross-Package Contracts** | `assets` | `tests/*.test.ts` + `tests/fixtures/` | `node` | Every PR, push, pre-release |
| **L4 Pre-Release E2E / Smoke** | Manual / CDP / `adb` | Temporary artifacts in gitignored `.test-artifacts/` | Real Desktop / Android / iOS | Before tagging a release |

### Naming Conventions
- Test files: `<subject>.test.ts` matching the module or behavior under test (e.g. `logger.test.ts`, `merge.test.ts`, `crypto-golden.test.ts`, `release-check.test.ts`).
- Rust tests: `#[cfg(test)] mod tests` colocated in the module being tested (`crypto.rs`, `storage.rs`, `logging.rs`).
- Test descriptions: state behavior and expected outcome (`"redacts embedded URL credentials and Bearer/Basic tokens in text"`), not implementation details.

---

## 3. Progressive Coverage Gate Contract

Configured in [vitest.config.ts](../../../vitest.config.ts) with `@vitest/coverage-v8` (`text`, `html`, `json-summary` reporters):

| Scope | Lines | Statements | Branches | Functions | Rationale |
| --- | --- | --- | --- | --- | --- |
| `packages/core/src/sync/**/*.ts` | ≥ 90% | ≥ 90% | ≥ 75% | ≥ 90% | Sync, LWW merge, MHT1 crypto, and Graph import are data-integrity critical |
| `packages/core/src/domain/**/*.ts` | ≥ 80% | ≥ 80% | ≥ 75% | ≥ 75% | Task/list/group/recurrence/search/views/notifications business rules |
| `packages/core/src/logging/**/*.ts` | ≥ 80% | ≥ 80% | ≥ 75% | ≥ 80% | Redaction & formatting must never regress |
| UI components / legacy store files | Reported, not blocking | — | — | — | Avoid brittle snapshot tests; test behavior via pure helpers and store integration |

- CI publishes the full coverage table to `$GITHUB_STEP_SUMMARY` via `node scripts/coverage-summary.mjs`.
- Local command: `npm run test:coverage` (HTML report written to gitignored `coverage/`).

---

## 4. Mandatory Test Contracts & Rules

### Determinism & Isolation
- **No wall-clock flakiness**: Use `vi.useFakeTimers()` / `vi.setSystemTime(...)` for date, recurrence, reminder, or overdue tests, and always restore with `vi.useRealTimers()` in `afterEach`.
- **Clean global state**: Reset Zustand stores, logger config (`resetLogger()`), and i18n locale in `beforeEach` / `afterEach`.
- **Temp filesystem isolation (Rust)**: Create unique per-test temp directories under `std::env::temp_dir()` cleaned up via RAII `Drop` guard — never touch the developer's real `%APPDATA%` or workspace files.
- **No live network calls**: Mock only at I/O boundaries (`SyncTransport`, `PlatformAdapter`, HTTP server on `127.0.0.1:0`).

### Bug Fix Regression Mandate
Every bug fix in `packages/core`, `apps/desktop/src/store`, `apps/agent-bridge`, or Rust `src-tauri/src` MUST include a regression test that:
1. Fails against the buggy behavior (verify mentally or by reverting the fix — never write tautological tests).
2. Passes with the fix in place.

### Cross-Language & Release Contracts
- **MHT1 Encryption (`tests/fixtures/mht1-golden-vector.json`)**: Any change to `cryptoSpec.ts`, `crypto.rs`, or `mobileCrypto.ts` MUST keep both `tests/crypto-golden.test.ts` and Rust `crypto::tests` green against the shared fixture.
- **Data Model (`DB`)**: Any new persisted field or schema evolution MUST update `normalizeDb`, add a backward-compatibility test for legacy `todo-data.json` shapes, and verify `mergeDB` LWW invariants.
- **Release Lockstep (`tests/release-check.test.ts`)**: `scripts/check-release.mjs` must verify the [12 lockstep manifests](../guides/release-and-hotfix-guide.md), Cargo package versions and `CHANGELOG.md` remain synchronized on every PR. Exercise `npm run bump <semver>` only on an isolated copy in tests. A drift in either iOS bundle string, Debian `Version` or the Click/Rust package is a failure, even when the desktop release tag matches.
- **Native assets**: `npm run gen:icons` consumes `packages/assets/logo.svg` and the two mobile WAVs. `tests/icons.test.ts` checks generated files, not hand-maintained copies. The iOS 6 application icons must have no alpha channel (opaque RGBA is still wrong); the paper slice is 48 pt high at both scales. Change the generator, never patch an output PNG.

---

## 5. Commands

```bash
# Fast inner loop
npm run test:watch

# Full JS/TS suite (all 4 Vitest projects)
npm test

# Full JS/TS suite + progressive coverage gate
npm run test:coverage

# Rust unit tests
cargo test --manifest-path apps/desktop/src-tauri/Cargo.toml --lib

# One-command full local verification (mirrors CI)
npm run verify
```

---

## 6. Good / Base / Bad Cases

- **Good**: Pure core logic tested directly with deterministic timestamps + edge cases (DST/month-end/leap-year recurrence, LWW tie-breaking, tombstone resurrection, credential redaction).
- **Base**: Desktop store tests (`apps/desktop/tests/`) injecting an in-memory `PlatformAdapter` stub to verify persistence, selection, and preference updates without launching Tauri.
- **Bad**:
  - Testing private implementation details or asserting `expect(true).toBe(true)` / tautological mocks.
  - Using `Date.now()` or `new Date()` without freezing time in date-boundary tests (breaks across timezones or midnight CI runs).
  - Leaving screenshots or test scripts outside `.test-artifacts/`.

---

## 7. Wrong vs Correct

### Wrong
```ts
// Depends on local system clock & leaves global logger mutated for later tests
it("marks overdue tasks", () => {
  setLogLevel("silent");
  const today = new Date().toISOString().slice(0, 10);
  expect(isOverdue("2026-01-01", today)).toBe(true);
});
```

### Correct
```ts
beforeEach(() => {
  vi.useFakeTimers();
  vi.setSystemTime(new Date("2026-06-15T10:00:00.000Z"));
});

afterEach(() => {
  vi.useRealTimers();
  resetLogger();
});

it("marks tasks with dueDate strictly before reference date as overdue", () => {
  expect(isOverdue("2026-06-14", "2026-06-15")).toBe(true);
  expect(isOverdue("2026-06-15", "2026-06-15")).toBe(false);
});
```
