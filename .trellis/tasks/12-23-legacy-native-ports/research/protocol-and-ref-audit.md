# MacroHard Todo 协议契约与 `ref/MSTodo` 审计档案

> 供 `12-23-legacy-native-ports` 及其三个子任务的执行模型与验收会话共同参考的只读事实基准。

---

## 1. 仓库边界与不可违背的红线

1. **禁止提交 `ref/`**：工作区根目录下的 `ref/MSTodo` 仅为历史第三方 Microsoft To Do 客户端本地参考代码，即将归档。必须将 `/ref/` 列入根 `.gitignore`，且新代码中不得残留 `MSTodo`、`com.tooktang.mstodo`、`app.mstodo.ios6`、Microsoft 商标字样或微软 Graph OAuth 设备码登录拦截。
2. **禁止改动 `.github/workflows/*.yml`**：现有 GitHub Actions 工作流文件保持零修改。`apps/ubuntu-touch` 与 `apps/ios6` 的安装包构建由各自 `scripts/` 下的本地/真机打包脚本负责；但 `scripts/gen-icons.mjs`、`scripts/bump-version.mjs`、`scripts/check-release.mjs` 与 `scripts/verify.mjs` 需同步覆盖新增工程，且保证 `npm run verify` 在 Windows / macOS / Linux 上全绿。
3. **高版本未知 JSON 字段 100% 无损透传（最高数据安全红线）**：
   - `packages/core/src/domain/model.ts` 中的 `DB`（`schemaVersion: 1`）包含桌面端与移动端持续演进的字段，如 `Task.kind`（`"todo" | "event"`）、`startDate`、`startTime`、`dueTime`、`isAllDay`、`timeblock`、`reminders`、`seriesId`、`occurrenceKey`、`TaskList.theme`（`preset`/`image`/`emoji`/`color`/`accent`）、`sidebarOrder`、`Settings.desktopWidgets` 等。
   - iOS 6 与 Ubuntu Touch 虽不提供周历拖拽与微软导入 UI，但在读取、编辑、LWW 合并及上传 `todo-data.json` / `data.json` 时**严禁丢弃任何未识别键**：
     - **Rust (`apps/ubuntu-touch`)**：每个持久化结构体（`DB`、`Task`、`Step`、`Attachment`、`TaskList`、`TaskGroup`、`SharedValue`、`Settings`）必须附带 `#[serde(flatten)] pub extra: serde_json::Map<String, serde_json::Value>`。
     - **Objective-C (`apps/ios6`)**：每个模型对象内部以 `NSMutableDictionary *raw` 为唯一底层载荷，属性读写仅操作 `raw` 的对应键，序列化直接输出 `raw`。

---

## 2. `@macrohard-todo/core` 核心同步与存储精确规范

### 2.1 本地文件布局与凭据隔离
- **数据目录**：
  - Ubuntu Touch：`$XDG_DATA_HOME/com.macrohardtodo.ut`（支持 `--data-dir <path>` 覆盖）。
  - iOS 6：`~/Library/Application Support/MacroHardTodo`（目录权限 `0700`）。
- **文件职责**：
  - `todo-data.json`：完整 `DB` 文档。必须通过 `todo-data.json.tmp` 原子替换写入；若解析失败，先备份至 `todo-data.corrupt-YYYYMMDD-HHMMSS.json` 并写入 `ERROR` 日志、向界面提示警告，严禁静默覆盖丢数据。
  - `backups/todo-YYYY-MM-DD.json`：每日首次写入前复制旧文件快照，按文件名排序最多保留 **21** 份（`apps/desktop/src-tauri/src/storage.rs`）。
  - `secrets.json`（权限 `0600`）：独立存放 `webdavPassword`、`webdavPassphrase`、`webdavAllowInsecure`（布尔值，默认 `false`，允许内网 HTTP 或自签 HTTPS 证书）、`lastEtag`、`uploadedAttachments` 字符串集合。**严禁把密码或口令写入 `todo-data.json`**。
  - `attachments/<uuid>.<ext>`：本地附件与自定义头像缓存。**注意：`Attachment.relPath` 与 `ThemeImage.relPath` 本身即包含 `"attachments/"` 前缀**（例如 `"attachments/550e8400-e29b-41d4-a716-446655440000.png"`），安全校验规则为 `relPath.startsWith("attachments/") && !relPath.contains("..")`。
  - `logs/app.log`：单行格式 `[YYYY-MM-DD HH:mm:ss.mmm] [LEVEL] [scope] message`，超 **512 KB** 轮转为 `app.log.1`（上限 2 个文件），自动剥离换行并脱敏 URL 内嵌 `user:pass@`、`Basic <b64>`、`Bearer <tok>` 及敏感键。

### 2.2 WebDAV URL、条件请求与附件同步（对齐 `packages/core/src/sync/syncClient.ts` & `store.ts`）
- `resolveDataUrl(url)`：若去空白后以 `.json`（忽略大小写）结尾则原样使用；否则补齐末尾 `/` 后拼接 `MacroHardTodo/data.json`。
- `resolveTestUrl(url)`：若以 `.json` 结尾取其父目录（含末尾 `/`），否则补齐末尾 `/`。连接测试使用 `PROPFIND`（`Depth: 0`，Body: `<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>`）。
- `remoteBase`：`resolveDataUrl(url)` 去掉末尾 `data.json`（即 `.../MacroHardTodo/`）。**远端附件/头像 URL = `remoteBase + relPath`**（切勿重复拼入 `attachments/`！）。
- `GET data.json`：带 `Accept-Encoding: identity`（防止代理 gzip 将 ETag 弱化为 `W/`）与可选 `If-None-Match`；`304` 视为无远端变更；`404` 时依次对 `baseFolderUrl`、`remoteBase`、`${remoteBase}attachments` 执行 `MKCOL`（忽略已存在错误，仅对 `429` 报错）。
- `PUT data.json`：仅在 `strongIfMatchTag(etag)` 非空（排除空串、`""` 及 `W/` 弱标签）时附带 `If-Match`；若返回 `412 Precondition Failed`，立即重新下载最新远端文档二次 `mergeDB` 并重试一次 `PUT`；收到 `429` 解析 `Retry-After`（钳制在 `2..=30` 秒）退避重试。
- **并发编辑保护**：异步同步完成拿到 `outcome.db` 后，落盘前须与当前内存最新 `latestLocal` 再执行一次 `mergeDB(latestLocal, outcome.db)`，防止同步途中的用户输入被旧快照回滚。

### 2.3 `MHT1` 端到端加密（对齐 `packages/core/src/sync/cryptoSpec.ts` & `tests/fixtures/mht1-golden-vector.json`）
- 二进制结构：`Base64( "MHT1"(4B: 0x4d 0x48 0x54 0x31) || salt(16B) || nonce(12B) || AES-256-GCM(ciphertext || tag(16B)) )`。
- Argon2 参数：`Argon2id`，`version = 0x13 (19)`，`memoryKiB = 19456`（19 MiB），`iterations = 2`，`parallelism = 1`，`hashLen = 32`。
- 解码远端：先尝试直接解析 JSON；失败时若存在口令则按 `MHT1` 解密后再解析 JSON。
- 黄金向量校验文件：`tests/fixtures/mht1-golden-vector.json`（双端单测必须直接加载该文件断言派生密钥、密文与明文逐字节一致）。

### 2.4 `mergeDB` 与 `fingerprint`（对齐 `packages/core/src/sync/merge.ts`）
- `pickNewer(a, b)`：`a.updatedAt != b.updatedAt` 取较大者；相等时按 `(a.updatedBy ?? "") > (b.updatedBy ?? "")` 字典序决胜。
- `mergeTasks`：任务主字段取 `pickNewer`，但 `steps`（合并后按 `order` 升序）与 `attachments`（合并后按 `id` 字典序）独立按实体 `id` 做 `pickNewer` 合并！
- `dedupeOccurrences`：非空 `occurrenceKey` 相同的重复实例只保留 `pickNewer` 胜出项。
- `purgeTombstones`：仅剔除 `deletedAt > 0 && now - deletedAt >= 60 * 86400000`（60 天）的过期墓碑；60 天内软删项必须保留在数组中参与同步。
- `mergeShared`：`db.shared` 各键（含 `"profile"`）按 `{ updatedAt, updatedBy }` LWW 合并。
- `fingerprint`：对按 `id` 排序后的 `lists`、`groups`、`tasks`（其中 `steps` 与 `attachments` 亦按 `id` 排序且固定键位）与 `shared` 计算稳定摘要，用于判定合并后是否需要执行 `PUT`。

### 2.5 个人资料、法定工作日与默认清单规则
- **个人资料与头像**（`resolveProfile` / `profileDisplay`）：`db.shared["profile"].value` 结构为 `{ name?: string, subtitle?: string, avatar?: ThemeImage }`。显示名称回退 `"MacroHard Todo"`，副标题回退 `settings.webdavUser`。未配置头像或加载失败时显示 MacroHard Todo 双臂蓝勾默认头像。
- **默认清单**：固定 `id = "list_default"`（`ensureDefaultList` 确保存在且未软删）；当 `name` 为 `"任务"`、`"Tasks"` 或空串时，根据当前激活语言动态展示 `"任务"` / `"Tasks"`。
- **中国法定工作日 `cn_workday`**：内置 `packages/core/src/domain/cnHolidays.ts` 中 2025、2026、2027 三年国务院法定休假日 `holidays` 与调休补班日 `makeupWorkdays`，未覆盖年份回退周一至周五。

---

## 3. 原 `ref/MSTodo` 双端界面反模式审计（严禁照搬）

### 3.1 `ref/MSTodo/ios6` 发现的硬伤
1. **导航栈倒置**：冷启动以 `MSTodoHomeViewController` 为根，点击左上角「列表」竟然 `pushViewController:MSTodoListsViewController`，破坏原生层级与返回语义。必须改为以 `MHTListsViewController` 为 `UINavigationController` 真正根视图（支持启动无动画推入上次视图/我的一天，原生 `< 列表` 返回键自然 `pop`）。
2. **`UIDatePicker` 硬塞进 `UIActionSheet`**：原 `MSTodoDetailViewController.m:304-306` 执行 `[sheet addSubview:self.datePicker]; sheet.bounds = CGRectMake(0,0,320,300);`，直接遮挡按钮并在 4 英寸 iPhone 5 / 横屏 / iPad 上错位。必须改为独立底部滑出容器 `MHTDatePickerSheet`（顶部黑色高光 `UIToolbar` 含清除/快捷今天明天/完成 + 自适应宽度 `UIDatePicker`）。
3. **无分割线白块详情页 + 丢字 Bug + 无法收键盘**：原详情与设置用 `UITableViewStylePlain` 关闭分割线贴白块，且修改标题/备注后未点右上角「保存」就点日期行刷新会丢失输入，`UITextView` 也无收起键盘入口。必须改为 `UITableViewStyleGrouped` 亚麻圆角蚀刻分组表 + `UITableViewCellStyleValue1` 灰蓝右值展示 + 键盘 `inputAccessoryView` 完成栏 + 失焦/返回自动保存。
4. **信纸拉伸变形 + `40pt` 顶部空白 + 弹窗式加任务**：原列表 `contentInset.top = 40` 且 `MSTodoPaper` 用 `ScaleToFill` 拉伸。必须改为 48pt 行对齐双红竖线横线信纸、首行直输回车连续快添、行尾直点星标按钮与可折叠「已完成 (N)」分隔行。

### 3.2 `ref/MSTodo/crates/ut/qml` 发现的硬伤
1. **非原生硬编码配色与假弹窗**：未使用 UITK `Theme.name`（`Ambiance` / `SuruDark`），硬编码 `#d9d9de` 按钮在深色模式下几乎不可读，手写半透明黑 `Rectangle` 充当弹窗。必须改用 `Theme.name` + `theme.palette.normal.*` 与 `Ubuntu.Components.Popups 1.3`（`PopupUtils.open`）。
2. **手敲日期字符串与手敲沙箱外文件路径**：自定义日期弹文本框让用户手敲 `YYYY-MM-DD HH:MM`，附件让用户手敲 `/home/phablet/...`（AppArmor 隔离下无权访问）。必须改用 `Ubuntu.Components.Pickers 1.3` `DatePicker` 滚轮与 `Ubuntu.Content 1.3` `ContentPeerPicker`（`ContentHub` + `content_exchange` 策略组）。
3. **单栏 `PageStack` + 按钮墙 + 缺侧滑与下拉刷新**：必须改用 `AdaptivePageLayout` 响应式单/双栏收敛布局，详情与设置改用紧凑 `ListItem` + `Switch` + `OptionSelector` / `ActionSelectionPopover`，任务行补齐左右 `ListItemActions` 侧滑（删除 / 标星 / 我的一天 / 移动）、行尾可点星标与 `PullToRefresh` 下拉同步。
