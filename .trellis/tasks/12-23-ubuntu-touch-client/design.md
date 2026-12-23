# Ubuntu Touch 客户端技术设计

## 1. 目录与工程结构（`apps/ubuntu-touch/`）

```text
apps/ubuntu-touch/
  Cargo.toml                 # 独立 Cargo 工程 (bin = "macrohard-todo-ut")，不依赖 Tauri/GTK
  Cargo.lock
  assets/                    # 由 npm run gen:icons 生成 logo.png, avatar-default.png, sounds/*.wav
  click/
    manifest.json            # com.macrohardtodo.ut, ubuntu-sdk-16.04, armhf
    MacroHardTodo.desktop    # Exec=bin/macrohard-todo-ut, X-Ubuntu-Touch=true
    apparmor.json            # policy_version 16.04, groups: networking, audio, content_exchange
  src/
    main.rs                  # CLI 参数解析、--no-ui 本地 HTTP 守护、Unix qmlscene exec + PR_SET_PDEATHSIG
    model.rs                 # DB/Task/Step/Attachment/TaskList/TaskGroup/SharedProfile/Settings + #[serde(flatten)] extra
    merge.rs                 # 实体级 LWW merge_db、steps/attachments 子合并、occurrenceKey 去重、60天墓碑、fingerprint
    crypto.rs                # MHT1 Argon2id (v0x13, 19456KiB, t=2, p=1) + AES-256-GCM
    cn_holidays.rs           # 2025-2027 国务院法定节假日与调休补班表
    domain.rs                # 智能视图、计划内分组、排序、recurrence/build_next_task、myDayRollover、快捷输入词法、搜索
    storage.rs               # todo-data.json 原子读写、corrupt 备份、21天每日备份、0600 secrets.json、attachments 安全读写
    logging.rs               # logs/app.log 512KB 轮转与 URL/Basic/Bearer/密码脱敏
    webdav.rs                # ureq + rustls WebDAV 客户端 (PROPFIND/MKCOL/GET/PUT, 强 ETag, 412 重试, 429 退避, 可选自签证书验证器)
    mock_webdav.rs           # 进程内模拟 WebDAV 服务器 (支持 ETag/412/MKCOL/二进制附件，供单测与 --mock-webdav 冒烟使用)
    api.rs                   # 127.0.0.1 Bearer 鉴权 JSON REST 路由与并发状态锁
  qml/
    Main.qml                 # Theme.name (Ambiance/SuruDark)、AdaptivePageLayout、状态轮询、SoundEffect 完成音
    HomePage.qml             # 顶栏头像资料卡、智能视图、可折叠 TaskGroup + TaskList、PullToRefresh、新建清单/分组栏
    TasksPage.qml            # PageHeader Sections、PullToRefresh、顺延提示条、左右侧滑+可点星标任务行、底部快添栏
    DetailPage.qml           # 原生 ListItem 表单、行内步骤、备注自动保存、标签芯片、附件列表
    SettingsPage.qml         # OptionSelector + Switch 原生设置页
    WebDavPage.qml           # WebDAV 地址/账号/密码/MHT1 口令/内网自签开关 + 测试连接与立即同步
    components/              # ProfileDialog.qml, DatePickerDialog.qml, ContentHubPicker.qml, CheckCircle.qml, Badge.qml
    js/                      # api.js, Translation.js (zh-CN / en), Emoji.js
  tests/
    api_js.test.cjs          # Node 内置 test runner 校验 api.js 请求序列号、鉴权头与错误恢复
  scripts/
    build.sh                 # 真机 $HOME/Env 或交叉编译产出 dist/com.macrohardtodo.ut_<ver>_armhf.click 并执行 click verify
    install.sh               # pkcon install-local
    verify.sh                # QT_QPA_PLATFORM=offscreen 无头双次启动渲染树、持久化与模拟 WebDAV 同步端到端验收
```

## 2. 关键实现细节

1. **低内存跨平台编译保障**：
   - 使用同步 `ureq`（`tls` feature 基于 `rustls`）配合标准库多线程 `TcpListener`，完全省去 `tokio`/`hyper` 异步运行时，既满足 1.9 GB RAM Ubuntu Touch 手机本地编译不 OOM，又能让 Windows/macOS/Linux 宿主机零 C 依赖直接跑 `cargo test`。
   - `#[cfg(unix)]` 包裹 `CommandExt::exec` 与 `libc::prctl(PR_SET_PDEATHSIG)`；在非 Unix 宿主机上 `--no-ui` 守护模式与全部库/HTTP API 集成测试照常编译运行。
2. **本地 HTTP Bridge API 契约（`127.0.0.1:<port>`，`Authorization: Bearer <token>`）**：
   - 启动时通过临时文件（`0600`）或受控参数向 `qmlscene` 传递端口与随机一次性 Token，防止本机其他沙箱进程越权访问，且**不在日志中打印 Token**。
   - `GET /avatars/<filename>` 或 `GET /attachments/<id>/raw?token=...`（或返回 `file://` 本地缓存绝对路径给 QML `Image.source`）：当 `SharedProfile.avatar.relPath` 本地尚未缓存且已配 WebDAV 时，后台异步触发 `ensure_attachment` 下载并递增 `state.seq` 通知 QML 自动刷新头像。
3. **UITK 1.3 原生控件约束**：
   - `Theme.name`: `"system"` 映射 `"Ubuntu.Components.Themes.Ambiance"`，`"light"` → `"Ubuntu.Components.Themes.Ambiance"`，`"dark"` → `"Ubuntu.Components.Themes.SuruDark"`；禁止硬编码白色或浅灰背景矩形覆盖 `ListItem` 原生高亮与分割线。
   - `Ubuntu.Content 1.3` 模块在宿主机桌面 `qmlscene` 无头环境下可能不存在：使用 `Qt.createQmlObject` 或动态 `Loader` 加载 `ContentPeerPicker`，当环境不支持 `Ubuntu.Content` 时自动优雅降级为路径选择对话框，确保无头 `offscreen` 冒烟测试不报 `module "Ubuntu.Content" is not installed`。
