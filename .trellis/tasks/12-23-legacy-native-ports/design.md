# iOS 6 与 Ubuntu Touch 双端原生架构设计

## 1. 跨平台数据与同步一致性架构

双端放弃 `ref/MSTodo` 面向 Microsoft Graph REST 接口设计的「SQLite 多表 + Outbox 操作队列」重型结构，统一采用与桌面端（Tauri Rust）、移动端（Expo）及 MCP 桥接一致的**文档级本地优先 + 实体级 LWW 合并架构**：

- **单一数据事实源**：本地直接读写 `<data_dir>/todo-data.json`（`DB` `schemaVersion: 1`），辅以临时文件原子替换、损坏文件带时间戳隔离备份及 `backups/todo-YYYY-MM-DD.json` 21 天滚动备份。由于单用户待办库规模通常在数千条以内，内存索引 + 原子 JSON 落盘在 ARMv7 老设备上延迟低于 10ms，且能从根本上保证**未知 JSON 扩展字段的零损耗往返**。
- **未知字段无损保留机制**：
  - `apps/ubuntu-touch`（Rust）：所有模型结构体通过 `#[serde(flatten)] pub extra: serde_json::Map<String, Value>` 捕获并原样回写未知字段。
  - `apps/ios6`（Objective-C）：所有模型类封装 `NSMutableDictionary *raw`，仅对当前客户端编辑的字段做原地键值更新，未触碰字段原封不动随 `NSJSONSerialization` 回写。
- **凭据与安全边界**：WebDAV 密码、`MHT1` 口令、`webdavAllowInsecure`、`lastEtag` 与已上传附件索引独立存储于 `0600` 权限的 `secrets.json`，绝不混入 `todo-data.json` 或同步至远端；文件日志统一经正则/扫描器脱敏并限制在 `512 KB × 2`。

## 2. 平台技术栈与进程/模块边界

1. **共享工程管线（`scripts/`）**：
   - `scripts/gen-icons.mjs` 利用 `sharp` 从 `packages/assets/logo.svg` 矢量渲染 Ubuntu Touch 图标与 iOS 6 全尺寸不透明高光底板图标、启动图（含 `Default-568h@2x.png` 激活 4 英寸屏）及程序化 SVG→PNG 拟物纹理切片（皮革、48pt 双红边信纸、亚麻、凹陷勾选框、浮雕星标），同时分发 `apps/mobile/assets/sounds/{complete,step-complete}.wav`。
   - `scripts/bump-version.mjs` 与 `scripts/check-release.mjs` 统一维护全仓 12 处清单版本号锁步。
2. **Ubuntu Touch 16.04（`apps/ubuntu-touch`）**：
   - 保持独立 Cargo 根工程（不耦合 Tauri/GTK 依赖），选用同步 `ureq` + `rustls` 替代 `tokio` + `reqwest`，大幅降低 1.9 GB RAM 真机 `$HOME/Env` 编译峰值内存。
   - 进程模型：主进程启动 `--no-ui` Rust 本地 `127.0.0.1` HTTP JSON 服务（随机端口 + Bearer Token），随后 `exec` 为 `qmlscene qml/Main.qml` 让 Mir 正确关联窗口句柄。
   - UI 层：纯正 `Ubuntu.Components 1.3`（Suru `Ambiance` / `SuruDark`、`AdaptivePageLayout`、`Popups`、`Pickers`、`PullToRefresh`、`ListItemActions`、`Ubuntu.Content` `ContentHub`）。
3. **iOS 6（`apps/ios6`）**：
   - 拆分为零依赖纯 C99 核心层（`CoreC/mht_crypto.{h,c}` 实现 BLAKE2b + Argon2id v0x13 19 MiB + AES-256-GCM；`CoreC/mht_cn_holidays.{h,c}` 实现法定工作日查询，可在任意 OS 用 `clang`/`gcc` 独立编译单测）与 Objective-C ARC 层（`MacroHardTodo/MHT*.{h,m}`）。
   - UI 层：纯正 iOS 6 拟物化 UIKit（iPhone 以 `MHTListsViewController` 为导航根，iPad 采用 `UISplitViewController`；48pt 双红边信纸支持首行回车快添与行尾直点星标；详情与设置采用 `UITableViewStyleGrouped` 亚麻表 + 自动保存 + 独立底部滑出 `MHTDatePickerSheet`）。

## 3. 交付与回滚策略

- 三个子任务严格解耦、按序交付：先完成 `12-23-legacy-shared-pipeline` 固化资产与版本门禁，再独立交付 `12-23-ubuntu-touch-client` 与 `12-23-ios6-client`。
- 任一新端出现平台构建问题时，仅需在本地子目录内修复，不影响 `packages/core`、`apps/desktop`、`apps/mobile`、`apps/agent-bridge` 及现有 GitHub Actions 正常发版。
