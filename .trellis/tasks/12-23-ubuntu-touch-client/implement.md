# Ubuntu Touch 子任务实施清单

## 实施步骤

- [ ] **1. Rust 模型、无损序列化与 LWW 合并（`model.rs`, `merge.rs`）**：
  - 定义带 `#[serde(flatten)] extra` 的全套结构体；编写单测构造含 `desktopWidgets`、`kind: "event"`、`timeblock`、`reminders`、`theme.accent` 的复杂 JSON，验证反序列化→修改任务→`merge_db`→序列化后未知键零丢失。
  - 编写单测覆盖 LWW 时间戳与 `updatedBy` 决胜、步骤/附件子实体独立合并、`occurrenceKey` 去重、60 天墓碑保留/清理、`shared["profile"]` LWW 及 `fingerprint` 稳定性。
- [ ] **2. `MHT1` 加密、存储备份与脱敏日志（`crypto.rs`, `storage.rs`, `logging.rs`）**：
  - 实现 `MHT1` 加解密并编写读取 `../../tests/fixtures/mht1-golden-vector.json` 的黄金向量测试。
  - 实现 `todo-data.json` 原子写入、损坏文件隔离备份、21 天每日备份、`0600` `secrets.json`、`attachments/<uuid>.<ext>` 路径防穿越校验及 512 KB 日志轮转脱敏单测。
- [ ] **3. 领域逻辑与 WebDAV 同步引擎（`cn_holidays.rs`, `domain.rs`, `webdav.rs`, `mock_webdav.rs`）**：
  - 实现 6 类智能视图、计划内分组、排序、`cn_workday` 2025–2027 重复任务生成、`myDayRollover`、快捷输入词法解析。
  - 实现 WebDAV 客户端与进程内 `mock_webdav` 服务器，编写单测覆盖首次 `404 -> MKCOL -> PUT`、`304 Not Modified`、`412 Precondition Failed` 自动重拉合并重试、明密文切换同步、同步期间并发本地修改保护，以及头像/附件二进制上传与懒下载。
- [ ] **4. 本地 HTTP JSON API 与启动器（`api.rs`, `main.rs`）**：
  - 实现 REST 路由、`--data-dir`、`--no-ui`、`--mock-webdav`、`--seed-demo`、`--smoke-test` 与 `[ui-tree]` 输出钩子，编写 HTTP API 集成单测。
- [ ] **5. 原生 Suru/UITK 1.3 QML 界面与 JS 桥接测试（`qml/`, `tests/api_js.test.cjs`）**：
  - 实现 `Main.qml`（`Theme.name` + `AdaptivePageLayout`）、`HomePage.qml`（头像资料卡 + 智能视图 + 可折叠文件夹分组 + 清单侧滑）、`TasksPage.qml`（`Sections` + `PullToRefresh` + 左右 `ListItemActions` + 行尾可点星标 + 快添栏）、`DetailPage.qml`（`DatePicker` 滚轮 + 重复/移动选择器 + 行内步骤 + 动态 `ContentHub` 附件）、`SettingsPage.qml` 与 `WebDavPage.qml`。
  - 编写并跑通 `node --test apps/ubuntu-touch/tests/api_js.test.cjs`。
- [ ] **6. Click 打包脚本与 Monorepo `verify.mjs` 接入**：
  - 完善 `click/` 清单与 `scripts/{build.sh,install.sh,verify.sh}`（可执行权限）。
  - 在根 `package.json` 增加 `"ut:test"` 并在 `scripts/verify.mjs`（`!skipRust` 分支）加入 `apps/ubuntu-touch/Cargo.toml` 的 `cargo fmt --check`、`cargo check` 与 `cargo test`。

## 验证命令

```bash
cargo fmt --manifest-path apps/ubuntu-touch/Cargo.toml --check
cargo test --manifest-path apps/ubuntu-touch/Cargo.toml
node --test apps/ubuntu-touch/tests/api_js.test.cjs
npm run verify
```

## Review Gate

- 检查所有 QML 文件均未硬编码破坏 `SuruDark` 对比度的浅灰按钮色，无手写全屏黑遮罩假弹窗，无手敲 `YYYY-MM-DD` 日期弹窗；确认 `.github/workflows/*.yml` 未被修改。
