# Frontend Development Guidelines

> Conventions for the MacroHard Todo desktop frontend (React 18 + TypeScript + Tauri 2).

---

## Stack

- React 18 function components, Vite, Zustand, dnd-kit, date-fns, react-day-picker, lucide-react
- Tauri 2 (WebView2) shell; OS, file, WebDAV and Graph work goes through Rust commands
- One global stylesheet with design tokens: `src/styles.css` (no CSS-in-JS, no Tailwind classes in markup — Tailwind is only imported for reset/utilities)

---

## Pre-Development Checklist

- Read `packages/core/src/domain/model.ts` (data shapes) and `packages/core/src/store/store.ts` / `apps/desktop/src/store/useStore.ts` (mutations) before adding a field or action.
- Decide whether the state is **persisted/synced** (goes into `DB`) or **local UI state** (stays in the component).
- Search `packages/core/src/{domain,sync,theme,store}/` for an existing pure helper before writing new logic (`merge.ts`, `recurrence.ts`, `views.ts`, `themes.ts`, `graphImport.ts`, `syncClient.ts`).
- If data is synced, update `mergeDB`/`fingerprint` semantics and add a Vitest case under `packages/core/tests/`.
- Check whether the change also needs a Rust command (`apps/desktop/src-tauri/src/*.rs`) and a typed wrapper in `apps/desktop/src/adapter/api.ts`.
- All new user-facing copy MUST be added to both `packages/core/src/i18n/zh-CN.ts` and `en.ts` and consumed via `useI18n()` / `t()` (see [i18n](./i18n.md)).

---

## Quality Check

- Full preflight (all layers): `npm run verify` (and `npm run check:release` for manifest / `Cargo.lock` / `CHANGELOG.md` lockstep)
- TypeScript (core isolation + desktop/root): `npx tsc --noEmit -p packages/core/tsconfig.json && npx tsc --noEmit`
- Unit & integration tests (all projects: core, desktop, assets, agent-bridge): `npm test` (progressive coverage gate: `npm run test:coverage`)
- Agent bridge: `npm run agent:typecheck && npm run agent:test && npm run agent:build`
- Mobile: `npm run mobile:typecheck`
- Rust: `cargo check --manifest-path apps/desktop/src-tauri/Cargo.toml && cargo test --manifest-path apps/desktop/src-tauri/Cargo.toml --lib`
- Manual: `npm run tauri dev` (hot reload) for Tauri APIs; `npm run dev` + a browser for pure UI work
- UI regression: when automation is needed, drive the app through Chrome DevTools Protocol on `127.0.0.1:9222`; keep temporary scripts, screenshots and test data under the project's gitignored `.test-artifacts/`, never in directories outside the repo

---

## Guidelines Index

| Guide | Description | Status |
|-------|-------------|--------|
| [Directory Structure](./directory-structure.md) | Module organization and file layout | Filled |
| [Component Guidelines](./component-guidelines.md) | Component patterns, props, composition | Filled |
| [Hook Guidelines](./hook-guidelines.md) | Effects, selectors, async patterns | Filled |
| [State Management](./state-management.md) | Zustand store, DB document, persistence | Filled |
| [Quality Guidelines](./quality-guidelines.md) | Commands, testing, forbidden patterns | Filled |
| [Logging & Observability](./logging.md) | Structured logger, redaction, Rust `logs/app.log` rotation, MCP `stderr` isolation | Filled |
| [Testing & Quality Gates](./testing.md) | 4-layer testing pyramid, progressive coverage thresholds, determinism & regression rules | Filled |
| [Type Safety](./type-safety.md) | Type organization, validation, casts | Filled |
| [Internationalization (i18n)](./i18n.md) | EN/ZH dictionary contract, OS locale detection, tray & mobile rules | Filled |
| [Notifications & App Badge](./notifications.md) | Reminder scheduling, badge modes, dev-mode toast limits, taskbar overlay rendering | Filled |
| [Background Assets Pipeline](./backgrounds.md) | SVG preset sources, mobile WebP exports, tone-based contrast rules | Filled |
| [Legacy native clients](./legacy-native.md) | Native wire fidelity, QML bridge, storage isolation and sync regression tests | Filled |
| [Mobile Builds](./mobile-builds.md) | Dev client/release builds, HTTPS tunnel, icons, free iOS signing | Filled |
