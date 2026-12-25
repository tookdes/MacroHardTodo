<div align="center">
  <img src="packages/assets/logo.png" alt="MacroHard Todo" width="84" height="84" />
  <h1>MacroHard Todo（iOS 6 &amp; Ubuntu Touch 原生分支）</h1>
  <p>专注于为 <strong>iOS 6（ARMv7）</strong> 与 <strong>Ubuntu Touch（armhf）</strong> 打造真原生待办客户端的 MacroHard Todo 维护分支，完整兼容共享数据模型、WebDAV 多端同步与 MHT1 端到端加密。</p>
  <p><a href="README.md">English</a> · <strong>简体中文</strong></p>
  <p>
    <a href="https://github.com/tookdes/MacroHardTodo/releases">下载 Release</a> ·
    <a href="apps/ios6/README.md">iOS 6 客户端说明</a> ·
    <a href="apps/ubuntu-touch/README.md">Ubuntu Touch 客户端说明</a> ·
    <a href="docs/README.zh-CN.md">使用文档</a>
  </p>
  <p>
    <a href="https://github.com/tookdes/MacroHardTodo/releases"><img src="https://img.shields.io/github/v/release/tookdes/MacroHardTodo?include_prereleases&style=flat-square&color=2564cf" alt="Release" /></a>
    <a href="https://github.com/tookdes/MacroHardTodo/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/tookdes/MacroHardTodo/ci.yml?branch=master&style=flat-square&label=CI" alt="CI" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green?style=flat-square" alt="MIT License" /></a>
    <img src="https://img.shields.io/badge/iOS-6.0--10.x_(ARMv7)-007AFF?style=flat-square" alt="iOS 6.0-10.x ARMv7" />
    <img src="https://img.shields.io/badge/Ubuntu_Touch-16.04_(armhf)-E95420?style=flat-square" alt="Ubuntu Touch 16.04 armhf" />
  </p>
</div>

**目录** · [分支定位](#分支定位) · [原生客户端特性](#原生客户端特性) · [下载与安装](#下载与安装) · [WebDAV 同步与跨端互通](#webdav-同步与跨端互通) · [本地构建与测试](#本地构建与测试) · [反馈与上游项目](#反馈与上游项目) · [开源协议](#开源协议)

## 分支定位

本仓库（`tookdes/MacroHardTodo`，Fork 自 [`lei-ctyh/MacroHardTodo`](https://github.com/lei-ctyh/MacroHardTodo)）重点维护面向经典移动设备与开源手机系统的原生客户端——**iOS 6（Objective-C + C99）** 与 **Ubuntu Touch（Qt 5.6 / QML + Rust）**。

两款原生客户端均直接遵循主项目 `packages/core` 的 `data.json` 数据契约、实体级 Last-Writer-Wins 合并规则、**MHT1** 加密规范（`Argon2id` + `AES-256-GCM`）与 `attachments/` 目录布局，可与上游的桌面端（`apps/desktop`）、现代移动端（`apps/mobile`）以及 AI 助手桥接（`apps/agent-bridge`）无缝同步并互相保留扩展字段。

## 原生客户端特性

### 1. iOS 6 客户端（`apps/ios6`）—— 通用 ARMv7（`iOS 6.0–10.x`）

使用 Theos 编译 Objective-C (ARC) + C99，安装至 `/Applications/MacroHardTodo.app`，适配 3.5 寸 / 4 寸 iPhone 与 iPad 分栏视图（`UISplitViewController`）。

- **经典拟物 UIKit + 浅色/深色主题**：保留皮革侧栏与亚麻/纸张质感界面，支持「跟随系统 / 浅色 / 深色」主题切换、高对比深色分组页眉、清单色点及个人资料头像同步。
- **完整任务规划**：支持「我的一天」「明天」「重要」「计划内」「日历」「全部」「已完成」智能视图，支持顶层清单与可折叠分组混排、全局搜索、子步骤、重要任务置顶排序、标签、备注、完成提示音、本地通知提醒与应用角标模式。
- **重复与中国法定节假日**：内建 C99 `CoreC/mht_cn_holidays.c`，支持每日 / 每周 / 每月 / 每年 / 中国法定工作日重复规则。
- **附件与多端同步**：支持相机/相册照片与文档附件缓存、头像按需拉取、21 天本地备份与 WebDAV 同步，支持 **MHT1** 端到端加密（`CoreC/mht_crypto.c`）与可信网络下的自签名/HTTP 开关。
- **双语界面**：完整支持简体中文（`zh-Hans`）与英文（`en`）。

主机自检与 `.deb` 打包细节见 [apps/ios6/README.md](apps/ios6/README.md)。

### 2. Ubuntu Touch 客户端（`apps/ubuntu-touch`）—— `ubuntu-sdk-16.04`（`armhf`）

前端采用 Qt 5.6 / `Ubuntu.Components` 1.3 QML，后台由本地 Rust 守护进程（`macrohard-todo-ut`）通过带令牌认证的环回 HTTP 桥接驱动。

- **原生 UITK 交互体验**：支持跟随系统 / 浅色（Ambiance）/ 深色（SuruDark）主题，自适应多栏布局、下拉刷新同步、个人资料弹窗及中英双语界面。
- **视图、分组与任务详情**：支持「我的一天」「明天」「重要」「计划内」「全部」「已完成」及列表内可折叠「已完成」分组、清单与分组管理、子步骤、重复规则、系统闹钟提醒与 Content Hub 附件。
- **Rust 同步内核**：完整透传保留其他客户端扩展字段、私有文件隔离凭据、防抖自动同步、强 ETag `If-Match` 冲突重试及 **MHT1** 加密 WebDAV 同步。

交叉编译、`.click` 打包与无屏冒烟验证见 [apps/ubuntu-touch/README.md](apps/ubuntu-touch/README.md)。

## 下载与安装

### iOS 6（已越狱 ARMv7 设备，iOS 6.0–10.x）

前往本仓库 [**Releases**](https://github.com/tookdes/MacroHardTodo/releases) 下载对应版本的 `com.macrohardtodo.ios6_<version>_iphoneos-arm.deb`（可核对 `SHA256SUMS.txt`），通过 Filza、Cydia 或 SSH 安装：

```sh
dpkg -i com.macrohardtodo.ios6_<version>_iphoneos-arm.deb
su mobile -c uicache
killall SpringBoard
```

升级或测试前建议先备份设备上的 `/var/mobile/Library/Application Support/MacroHardTodo`。

### Ubuntu Touch（`armhf`）

在 Linux 环境下进入 `apps/ubuntu-touch` 编译并安装 `.click` 包（需准备 `ubuntu-sdk-16.04` `armhf` 交叉工具链与 `click`）：

```sh
cd apps/ubuntu-touch
./scripts/build.sh
./scripts/install.sh
```

### 桌面端、现代移动端与 MCP

工作区仍保留 Tauri v2 桌面端（`apps/desktop`）、Expo 移动端（`apps/mobile`，Android / iOS 16.4+）和 AI 桥接（`apps/agent-bridge` / `macrohard-todo-mcp`）源码，如需自行编译可查阅 [docs/development.zh-CN.md](docs/development.zh-CN.md)。

## WebDAV 同步与跨端互通

1. 在任一客户端的 **设置 → WebDAV 多端同步** 填写服务器地址、用户名与密码/应用专用密码，按需开启 **MHT1** 端到端加密。
2. 将 iOS 6、Ubuntu Touch、桌面端或 AI Agent 指向同一 WebDAV 目录即可跨端同步，不会破坏其它平台独有字段（如桌面排期时间块等）。
3. 如需接入 AI 助手（Claude Code、Cursor、Codex），配置示例：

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

## 本地构建与测试

| 验证项目 | 命令 | 说明 |
| --- | --- | --- |
| **iOS 6 主机与环回测试** | `npm run ios6:test` | 运行 C99（`MHT1`、法定节假日）及 macOS Foundation/WebDAV 测试 |
| **iOS 6 UI 合约测试** | `python3 -B apps/ios6/tests/test_ui_contracts.py` | 验证主题、对比度与 iOS 6 运行时合约 |
| **iOS 6 `.deb` Release 打包** | `sh apps/ios6/scripts/build-ios-deb.sh` | 需配置 Theos 与 `iPhoneOS10.3.sdk` |
| **Ubuntu Touch 单元测试** | `npm run ut:test` | 运行 Rust `cargo test --release --locked` 与 Node QML 桥接测试 |
| **Ubuntu Touch 无屏冒烟** | `cd apps/ubuntu-touch && ./scripts/verify.sh` | 需在含 UITK 1.3 与 `qmlscene` 的 Linux 环境运行 |
| **跨端 MHT1 互通测试** | `python3 -B tests/native_interop.py <ut-release-bin>` | 使用生产 C99 编解码器与 Rust 守护进程进行双向 WebDAV 互通校验 |
| **Monorepo 版本一致性** | `npm run check:release` | 校验 12 处锁步版本清单、Cargo.lock 与 `CHANGELOG.md` |
| **全仓验证门禁** | `npm run verify -- --coverage` | 运行 TS 检查、Vitest 覆盖率、构建、Ubuntu Touch 与桌面 Rust 测试 |

更多说明请参阅 [docs/README.zh-CN.md](docs/README.zh-CN.md) 与 [docs/development.zh-CN.md](docs/development.zh-CN.md)。

## 反馈与上游项目

- **问题反馈**：[tookdes/MacroHardTodo/issues](https://github.com/tookdes/MacroHardTodo/issues) — 反馈问题请附带客户端类型（iOS 6 / Ubuntu Touch）、系统版本与复现步骤。
- **上游项目**：[`lei-ctyh/MacroHardTodo`](https://github.com/lei-ctyh/MacroHardTodo) — 提供 Tauri v2 桌面端、Expo 移动端、共享内核 `@macrohard-todo/core` 及 MCP/CLI 工具链。

## 开源协议

MacroHard Todo 是独立开源项目，与 Microsoft 无关联。

- 代码：[MIT License](LICENSE)
- 图标：[Lucide](https://lucide.dev/)（ISC License）
- 原创 Logo 与内置矢量图素材版权归 MacroHard Todo 项目所有
