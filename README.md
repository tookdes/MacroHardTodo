<div align="center">
  <img src="packages/assets/logo.png" alt="MacroHard Todo" width="84" height="84" />
  <h1>MacroHard Todo — Legacy &amp; Native Mobile Fork</h1>
  <p>Focused fork of MacroHard Todo maintaining native clients for <strong>iOS 6 (ARMv7)</strong> and <strong>Ubuntu Touch (armhf)</strong> with shared WebDAV sync and MHT1 end-to-end encryption.</p>
  <p><strong>English</strong> · <a href="README.zh-CN.md">简体中文</a></p>
  <p>
    <a href="https://github.com/tookdes/MacroHardTodo/releases">Releases</a> ·
    <a href="apps/ios6/README.md">iOS 6 Client</a> ·
    <a href="apps/ubuntu-touch/README.md">Ubuntu Touch Client</a> ·
    <a href="docs/README.md">Documentation</a>
  </p>
  <p>
    <a href="https://github.com/tookdes/MacroHardTodo/releases"><img src="https://img.shields.io/github/v/release/tookdes/MacroHardTodo?include_prereleases&style=flat-square&color=2564cf" alt="Release" /></a>
    <a href="https://github.com/tookdes/MacroHardTodo/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/tookdes/MacroHardTodo/ci.yml?branch=master&style=flat-square&label=CI" alt="CI" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green?style=flat-square" alt="MIT License" /></a>
    <img src="https://img.shields.io/badge/iOS-6.0--10.x_(ARMv7)-007AFF?style=flat-square" alt="iOS 6.0-10.x ARMv7" />
    <img src="https://img.shields.io/badge/Ubuntu_Touch-16.04_(armhf)-E95420?style=flat-square" alt="Ubuntu Touch 16.04 armhf" />
  </p>
</div>

**Contents** · [Fork Scope](#fork-scope) · [Native Clients](#native-clients) · [Installation](#installation) · [WebDAV Sync & Interop](#webdav-sync--interop) · [Development & Testing](#development--testing) · [Community & Upstream](#community--upstream) · [License](#license)

## Fork Scope

This repository (`tookdes/MacroHardTodo`, forked from [`lei-ctyh/MacroHardTodo`](https://github.com/lei-ctyh/MacroHardTodo)) focuses on building and maintaining lightweight, truly native **iOS 6** and **Ubuntu Touch** task clients that stay wire-compatible with the MacroHard Todo ecosystem (`packages/core`).

Instead of shipping Electron/React Native wrappers to constrained or legacy hardware, both native clients speak the exact shared `data.json` schema, entity-level last-writer-wins merge rules, **MHT1** encryption (`Argon2id` + `AES-256-GCM`), and `attachments/` WebDAV layout—allowing seamless multi-device sync alongside desktop (`apps/desktop`), modern mobile (`apps/mobile`), and AI tools (`apps/agent-bridge`).

## Native Clients

### 1. iOS 6 Client (`apps/ios6`) — Universal ARMv7 (`iOS 6.0–10.x`)

Built in Objective-C (ARC) + C99 with Theos, targeting `/Applications/MacroHardTodo.app` across 3.5-inch iPhones, 4-inch iPhones, and iPad (`UISplitViewController`).

- **Classic UIKit + Light/Dark Themes**: Textured leather sidebar & paper/linen views with configurable **System / Light / Dark** appearance, high-contrast dark grouped headers/surfaces, custom profile name/subtitle/avatar sync, and list accent colors.
- **Full Task Workflow**: Smart views (**My Day**, **Tomorrow**, **Important**, **Planned**, **Calendar**, **All**, **Completed**), mixed top-level lists & collapsible groups, search bar, sub-steps, starred-task top ordering, tags, notes, completion sounds, local notifications, and app badge modes.
- **Recurrence & CN Holidays**: Daily, weekly, monthly, yearly, and Chinese statutory workday recurrence powered by the shared C99 table (`CoreC/mht_cn_holidays.c`).
- **Attachments & Sync**: Photo/camera/document attachments with offline caching, lazy avatar fetch, 21-day backup rotation, and WebDAV sync with optional **MHT1** E2EE (`CoreC/mht_crypto.c`) and per-endpoint TLS opt-in.
- **Localization**: Simplified Chinese (`zh-Hans`) and English (`en`).

See [apps/ios6/README.md](apps/ios6/README.md) for host tests and `.deb` packaging details.

### 2. Ubuntu Touch Client (`apps/ubuntu-touch`) — `ubuntu-sdk-16.04` (`armhf`)

Built with a Qt 5.6 / `Ubuntu.Components` 1.3 QML UI backed by a local Rust daemon (`macrohard-todo-ut`) communicating over an authenticated loopback HTTP bridge.

- **Native UITK Interface**: Automatic/selectable **Ambiance** & **SuruDark** themes, responsive multi-column layout, pull-to-refresh sync, profile dialog, and bilingual UI (`en` / `zh-CN`).
- **Tasks, Lists & Smart Views**: Smart views (**My Day**, **Tomorrow**, **Important**, **Planned**, **All**, **Completed**) with collapsible completed sections, list & folder management, sub-steps, recurrence, system alarms, and Content Hub attachments.
- **Rust Sync Engine**: Preserves unknown desktop extension fields cleanly, validates credentials in private storage, supports debounced auto-sync, strong ETag `If-Match` retries, and **MHT1** encrypted WebDAV sync.

See [apps/ubuntu-touch/README.md](apps/ubuntu-touch/README.md) for Linux cross-compilation, `.click` packaging, and offscreen UI smoke tests.

## Installation

### iOS 6 (Jailbroken `ARMv7`, iOS 6.0–10.x)

Download `com.macrohardtodo.ios6_<version>_iphoneos-arm.deb` from [**Releases**](https://github.com/tookdes/MacroHardTodo/releases), verify against `SHA256SUMS.txt`, and install via Filza, Cydia, or SSH:

```sh
dpkg -i com.macrohardtodo.ios6_<version>_iphoneos-arm.deb
su mobile -c uicache
killall SpringBoard
```

Back up `/var/mobile/Library/Application Support/MacroHardTodo` before upgrading if needed.

### Ubuntu Touch (`armhf`)

Build and install the `.click` package from `apps/ubuntu-touch` on Linux (requires the `ubuntu-sdk-16.04` `armhf` toolchain & `click`):

```sh
cd apps/ubuntu-touch
./scripts/build.sh
./scripts/install.sh
```

### Desktop, Modern Mobile & MCP

Source for the Tauri v2 desktop app (`apps/desktop`), Expo mobile app (`apps/mobile`, Android / iOS 16.4+), and AI bridge (`apps/agent-bridge` / `macrohard-todo-mcp`) remains available in this workspace. See [docs/development.md](docs/development.md) to build them from source.

## WebDAV Sync & Interop

1. Configure **WebDAV Multi-Device Sync** in Settings (`webdavUrl`, username, password/app password) and optionally enable **MHT1** end-to-end encryption.
2. Point your iOS 6, Ubuntu Touch, desktop, or AI agent clients to the same WebDAV folder. Entities merge cleanly per record without overwriting unknown fields from other platforms.
3. For AI agents (Claude Code, Cursor, Codex), copy the WebDAV environment variables into your MCP client config:

```json
{
  "mcpServers": {
    "macrohard-todo": {
      "command": "npx",
      "args": ["-y", "macrohard-todo-mcp"],
      "env": {
        "TODO_WEBDAV_URL": "https://your-webdav.example/dav/macrohard-todo",
        "TODO_WEBDAV_USER": "your-username",
        "TODO_WEBDAV_PASSWORD": "your-app-password"
      }
    }
  }
}
```

## Development & Testing

| Target | Command | Notes |
| --- | --- | --- |
| **iOS 6 Host & Loopback WebDAV** | `npm run ios6:test` | Runs C99 (`MHT1`, CN holidays) + macOS Foundation/WebDAV suite |
| **iOS 6 UI Contracts** | `python3 -B apps/ios6/tests/test_ui_contracts.py` | Verifies theme, contrast, and iOS 6 runtime contracts |
| **iOS 6 `.deb` Release Build** | `sh apps/ios6/scripts/build-ios-deb.sh` | Requires Theos + `iPhoneOS10.3.sdk` |
| **Ubuntu Touch Tests** | `npm run ut:test` | Runs Rust `cargo test --release --locked` + Node QML bridge tests |
| **Ubuntu Touch Offscreen Smoke** | `cd apps/ubuntu-touch && ./scripts/verify.sh` | Linux with UITK 1.3 + `qmlscene` |
| **Cross-Client MHT1 Interop** | `python3 -B tests/native_interop.py <ut-release-bin>` | Runs production C99 codec + Rust WebDAV daemon roundtrip |
| **Monorepo Consistency** | `npm run check:release` | Checks 12 lockstep manifests, Cargo locks, and `CHANGELOG.md` |
| **Full Monorepo Gate** | `npm run verify -- --coverage` | Typechecks, Vitest coverage, builds, Ubuntu Touch checks, Tauri Rust checks |

For environment prerequisites and general workspace docs, see [docs/README.md](docs/README.md) and [docs/development.md](docs/development.md).

## Community & Upstream

- **Fork Issues**: [tookdes/MacroHardTodo/issues](https://github.com/tookdes/MacroHardTodo/issues) — include client target (iOS 6 / Ubuntu Touch), OS version, and reproduction steps.
- **Upstream Project**: [`lei-ctyh/MacroHardTodo`](https://github.com/lei-ctyh/MacroHardTodo) — original Tauri v2 desktop, Expo mobile, shared `@macrohard-todo/core`, and MCP/CLI ecosystem.

## License

MacroHard Todo is an independent open-source project unaffiliated with Microsoft.

- Code: [MIT License](LICENSE)
- Icons: [Lucide](https://lucide.dev/) (ISC License)
- Original MacroHard Todo logo and built-in vector artwork: created for MacroHard Todo
