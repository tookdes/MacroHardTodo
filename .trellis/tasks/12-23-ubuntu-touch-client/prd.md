# Ubuntu Touch 16.04 原生 Suru/UITK 客户端与 Rust WebDAV 桥接

## Goal

在 `apps/ubuntu-touch` 构建面向 Ubuntu Touch 16.04 (`armhf`, `ubuntu-sdk-16.04`) 的原生 MacroHard Todo 客户端：底层以轻量纯 Rust 守护进程负责免登录本地优先 JSON 存储、21 天备份、脱敏日志、无损未知字段透传的实体级 LWW 合并与 WebDAV + `MHT1` 端到端加密同步；前端以纯正 Canonical Suru / `Ubuntu.Components 1.3` 重构为响应式双栏、支持原生侧滑手势、滚轮选日期、下拉刷新与 `ContentHub` 导图的流畅移动体验。

## 范围与依据

前置依赖 [12-23-legacy-shared-pipeline](../12-23-legacy-shared-pipeline/prd.md) 生成的 `apps/ubuntu-touch/assets/` 图标与音效资源；详细协议与原 `ref` 反模式审计见[协议与审计档案](../12-23-legacy-native-ports/research/protocol-and-ref-audit.md)。

## 验收标准

- [ ] **免登录本地优先与无损存储**：首次启动无需任何登录直接进入主界面，自动创建/维护 `list_default` 默认清单；读写 `todo-data.json` 采用临时文件原子替换、损坏文件带时间戳备份与 21 天滚动备份；包含 `desktopWidgets`、`kind: "event"`、`timeblock`、`reminders`、`theme` 等高阶字段的 `data.json` 经本地编辑与合并后未知字段 100% 原样保留。
- [ ] **WebDAV + `MHT1` 完整互通**：支持 `PROPFIND` 测试连接、`MKCOL` 建目录、强 ETag `If-Match` / `412` 重试合并、`429` 退避、同步期间本地并发修改二次合并保护、`attachments/<uuid>.<ext>` 附件与 `db.shared["profile"]` 头像按需同步，以及可选「允许内网 HTTP / 自签证书」；Rust `MHT1` 模块直读 `tests/fixtures/mht1-golden-vector.json` 单测通过；密码与加密口令仅存 `0600` `secrets.json`，`logs/app.log`（512 KB 轮转）零明文凭据泄漏。
- [ ] **全量核心待办业务语义**：支持 6 类智能视图（我的一天含跨日顺延提示、明天、重要、计划内四段分组、全部、已完成）、`TaskGroup` 文件夹折叠与清单混排、清单 Emoji 与 `accent` 标识色圆点、子步骤、备注、标签、提醒、重复规则（含 2025–2027 中国法定工作日 `cn_workday`）、快捷词法录入（`!重要`、`今天`、`明天`、`#标签`）、完成音效与中英双语切换。
- [ ] **纯正 Suru/UITK 1.3 界面与交互**：
  - 使用 `Theme.name`（`Ambiance` / `SuruDark`）与 `theme.palette.normal.*` 语义色，彻底消除深色模式灰底白字不可读问题；全部弹窗使用 `Ubuntu.Components.Popups 1.3`；
  - 使用 `AdaptivePageLayout` 实现手机竖屏单栏、横屏/大屏双栏收敛布局；
  - 顶栏展示个人资料卡（圆形头像框支持自定义头像与 `avatar-default.png` 蓝勾回退、昵称与同步状态副标题）；
  - 任务列表支持 `PullToRefresh` 下拉同步、`PageHeader` `Sections` 分段过滤、任务行左滑删除（`leadingActions`）与右滑标星/我的一天/移动（`trailingActions`），以及行尾独立可点击星标按钮；
  - 详情页与设置页采用紧凑 `ListItem` + `Switch` + `OptionSelector` / `Popover`（废除原按钮墙），日期与提醒采用 `Ubuntu.Components.Pickers 1.3` `DatePicker` 滚轮（废除手敲日期字符串），头像与附件接入 `Ubuntu.Content 1.3` `ContentPeerPicker`（无头测试保留路径参数回退）。
- [ ] **自动化与打包门禁**：`cargo test --manifest-path apps/ubuntu-touch/Cargo.toml`（Windows/macOS/Linux 均可原生运行）与 `node --test apps/ubuntu-touch/tests/api_js.test.cjs` 全绿，并接入 `scripts/verify.mjs`；提供完整的 `apps/ubuntu-touch/scripts/{build.sh,install.sh,verify.sh}` 支持 `$HOME/Env` 真机/交叉编译 `.click` 与 `QT_QPA_PLATFORM=offscreen` 无头验收。

## 范围外

- 不提供日历周视图时间轴拖拽 UI 与微软 Graph OAuth 导入向导 UI。
