# iOS 6 与 Ubuntu Touch 原生客户端移植与重构

## 目标

在归档旧版第三方 Microsoft To Do 客户端后，为 MacroHard Todo 新增 **Ubuntu Touch 16.04 (`armhf`)** 与 **iOS 6 (`armv7`)** 两个原生子工程（`apps/ubuntu-touch` 与 `apps/ios6`），彻底切换至免登录本地优先与 WebDAV / `MHT1` 端到端加密同步架构，统一双臂蓝勾品牌资产与跨端个人资料/头像体验，并以两平台各自纯正的原生态视觉与高易用交互重构全部界面。

## 现状与子任务划分

| 顺序 | 子任务 | 现状依据 | 核心交付责任 |
| --- | --- | --- | --- |
| 1 | [双端图标音效资产派生与锁步版本门禁](../12-23-legacy-shared-pipeline/prd.md) | `scripts/gen-icons.mjs` 与 `scripts/bump-version.mjs` 目前仅覆盖桌面、Expo 移动端与 MCP 桥接；`ref/` 尚未忽略 | `.gitignore` 隔离 `ref/` 与构建缓存；从 `logo.svg` 与 `complete.wav` 统一派生双端图标/启动图/拟物切片与音效；扩展锁步版本校验（不改动 `.github/workflows/*.yml`） |
| 2 | [Ubuntu Touch 16.04 原生 Suru/UITK 客户端](../12-23-ubuntu-touch-client/prd.md) | `ref/MSTodo` 旧实现绑定微软 Graph 登录，QML 硬编码颜色、手敲日期与路径且无原生侧滑/双栏 | `apps/ubuntu-touch` Rust 无损 JSON/LWW/WebDAV/`MHT1` 桥接后端 + 纯正 Suru/UITK 1.3 `AdaptivePageLayout` 界面 + `armhf` `.click` 打包与无头测试 |
| 3 | [iOS 6 拟物风 UIKit/Theos 客户端](../12-23-ios6-client/prd.md) | `ref/MSTodo/ios6` 旧实现导航栈倒置、`UIDatePicker` 硬塞 `UIActionSheet`、详情丢字且无行内快添 | `apps/ios6` 零依赖 C99 `MHT1` 加密 + Obj-C 无损字典模型/LWW/WebDAV 核心 + 纯正 iOS 6 皮革/双红边信纸/亚麻分组表界面 + 宿主机单测与 ARMv7 `.deb` 打包 |

## 已确认的需求与边界

- **R1 免登录开箱即用与全量核心待办对齐**：双端启动直接进入本地可用状态（自动维护 `list_default` 默认清单），完整支持 6 类待办智能视图（我的一天、明天、重要、计划内四段分组、全部、已完成）、跨日顺延（`myDayRollover`）、可折叠文件夹分组（`TaskGroup`）与清单混排、Emoji 与标识色圆点（`ListTheme.accent`）、子步骤、备注、标签、多提醒/本地通知、重复规则（含 2025–2027 中国大陆法定工作日 `cn_workday`）、附件、快捷词法录入（`!重要`、`今天`、`明天`、`#标签`）、完成音效及中英双语切换。
- **R2 无损 WebDAV + `MHT1` 同步与老设备网络兼容**：100% 对齐 `MacroHardTodo/data.json` 实体级 LWW 合并、强 ETag `If-Match` / `412` 重试合并、`MHT1`（Argon2id v0x13 19 MiB + AES-256-GCM）端到端加密、`attachments/<uuid>.<ext>` 附件与头像按需同步、21 天本地轮转备份与 512 KB 脱敏日志；提供本地专属「允许内网 HTTP / 自签证书」开关以兼容老设备连接内网 NAS；**桌面与移动端写入的所有高阶/未知 JSON 字段（`kind: "event"`、`timeblock`、`desktopWidgets`、`reminders`、`theme` 等）在双端读写合并后必须 100% 无损保留**。
- **R3 品牌头像与像素级致敬细节**：顶栏统一呈现个人资料卡（支持相册/相机/ContentHub 设置自定义头像并通过 `db.shared["profile"]` 跨端同步，未设置或加载失败时回退至 `logo.svg` 派生的双臂蓝勾默认头像；支持昵称与副标题编辑）。
- **R4 原生态美学与高易用交互**：
  - **Ubuntu Touch**：采用原生 Suru `Theme.name`（`Ambiance` / `SuruDark`）、`AdaptivePageLayout` 单/双栏自适应、`Ubuntu.Components.Popups`、`Ubuntu.Components.Pickers` 日期时间滚轮、`PullToRefresh` 下拉刷新、任务行左右 `ListItemActions` 侧滑与行尾可点星标，以及 `ContentHub` 沙箱文件/图片导入。
  - **iOS 6**：采用正统列表根导航（iPad `UISplitViewController` 双栏）、缝线皮革顶栏与主列表、48pt 行高对齐双红竖线横线信纸、信纸首行回车连续快添、行尾直点浮雕星标、可折叠已完成分隔条、`UITableViewStyleGrouped` 亚麻圆角分组详情/设置表（带键盘收起栏与失焦自动保存）以及自适应底部滑出 `UIDatePicker` 面板。
- **R5 仓库与 CI 约束**：Monorepo 同仓新增 `apps/ubuntu-touch` 与 `apps/ios6`，不修改任何 `.github/workflows/*.yml` 文件，不提交 `ref/` 目录，保持 `npm run verify -- --coverage` 全绿。

## 联合验收标准

- [ ] **无损跨端同步验证**：以包含 `desktopWidgets`、日程 `kind: "event"`、专注时段 `timeblock`、多提醒 `reminders`、清单 `theme.accent` 与 `shared.profile.value.avatar` 的 v0.4.x `data.json` 为样本，分别经过 Ubuntu Touch 与 iOS 6 核心下载、修改另一普通待办并上传后，所有高阶字段与未知键零丢失。
- [ ] **`MHT1` 黄金向量与加密互通验证**：Ubuntu Touch（Rust）与 iOS 6（纯 C99）均直读 `tests/fixtures/mht1-golden-vector.json` 通过逐字节校验，且与 `@macrohard-todo/core` 明密文双向互通。
- [ ] **品牌资产与锁步版本门禁**：`npm run gen:icons` 一键重生成全仓及双端图标/启动图/拟物切片，`npm run check:release` 校验全仓所有版本清单锁步一致，`npm run verify -- --coverage` 零错误通过。
- [ ] **Ubuntu Touch 原生质量门禁**：`cargo test --manifest-path apps/ubuntu-touch/Cargo.toml` 与 `node --test apps/ubuntu-touch/tests/api_js.test.cjs` 全绿；在具备 `qmlscene` / `click` 的环境下 `apps/ubuntu-touch/scripts/verify.sh` 通过两轮 `QT_QPA_PLATFORM=offscreen` 渲染树、重启持久化与 `.click` 结构审查。
- [ ] **iOS 6 原生质量门禁**：`sh apps/ios6/scripts/test-ios-host.sh` 通过 C99 加密/法定工作日单测（及 macOS 下 Foundation/WebDAV 全量集成单测）；在具备 Theos + `iPhoneOS10.3.sdk` 环境下 `apps/ios6/scripts/build-ios-deb.sh` 产出合法的 ARMv7 `LC_VERSION_MIN_IPHONEOS 6.0` `.deb` 包；逐项确认原 `ref` 4 类 UI 缺陷已彻底根除。

## 范围外

- 不在 iOS 6 与 Ubuntu Touch 客户端内开发周历时间轴拖拽排块 UI 或微软账号 OAuth 设备码导入向导 UI（相关数据字段仅做无损保留与基础只读兼容）。
- 不修改现有 `.github/workflows/*.yml` CI/Release 流水线。
