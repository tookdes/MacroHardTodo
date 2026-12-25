# 本地开发与构建

[文档中心](README.zh-CN.md) · [English](development.md)

## 准备环境

使用 Node.js 20 系列的最新补丁版（与 CI 主版本一致）、npm 和 Rust stable。Windows 使用 Volta 管理 Node，准备 Visual Studio C++ 桌面开发工具、Windows SDK 和 WebView2。macOS 需要 Xcode 命令行工具。Ubuntu/Debian 需安装 WebKitGTK 4.1、AppIndicator、librsvg、libsecret 开发包和 patchelf。

## 从仓库根目录运行

根工作区和移动端各自有锁文件。首次运行先安装两套依赖。

```bash
npm ci
npm --prefix apps/mobile ci
npm run tauri dev
```

确认桌面窗口正常打开。移动端开发服务可在另一终端运行 `npm run mobile:start`。

## 测试与构建

按需在根目录运行下列命令。

| 目标 | 命令 |
| --- | --- |
| iOS 6 主机与环回测试 | `npm run ios6:test` |
| iOS 6 UI 合约测试 | `python3 -B apps/ios6/tests/test_ui_contracts.py` |
| iOS 6 Release `.deb` 打包 | `sh apps/ios6/scripts/build-ios-deb.sh` |
| Ubuntu Touch Rust 与桥接测试 | `npm run ut:test` |
| 跨端 MHT1 互通测试 | `python3 -B tests/native_interop.py <ut-release-bin>` |
| Vitest | `npm test` |
| 前端构建 | `npm run build` |
| 桌面安装包 | `npm run tauri build` |
| CLI / MCP | `npm run agent:build` |
| 完整检查与覆盖率 | `npm run verify -- --coverage` |

检查应以退出码 0 结束。移动端缺少模块时核对独立安装步骤。桌面编译失败时先检查对应系统的原生开发依赖。

## 目录速查

- [apps/ios6](../apps/ios6) — iOS 6（ARMv7 Objective-C + C99）原生客户端
- [apps/ubuntu-touch](../apps/ubuntu-touch) — Ubuntu Touch（Qt 5.6 / QML + Rust）原生客户端
- [packages/core](../packages/core) — 共享数据模型、状态与同步逻辑
- [apps/desktop](../apps/desktop) — React / Tauri
- [apps/mobile](../apps/mobile) — Expo / React Native
- [apps/agent-bridge](../apps/agent-bridge) — CLI / MCP
- [website](../website) — 官网与在线演示
- [scripts](../scripts) — 版本与构建检查
