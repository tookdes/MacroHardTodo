# iOS 6 拟物风 UIKit/Theos 客户端与 C99/Obj-C WebDAV 核心

## Goal

在 `apps/ios6` 构建面向 iOS 6.0+ ARMv7 经典设备（Universal 支持 iPhone 3.5"/4" 与 iPad）的原生 MacroHard Todo 客户端：底层由零依赖 C99 `MHT1` 加密/节假日模块与基于 `NSMutableDictionary` 无损透传的 Objective-C 本地优先/LWW/WebDAV 同步引擎驱动；界面采用纯正 iOS 6 拟物风（缝线皮革顶栏、48pt 行对齐双红边横线信纸、亚麻圆角蚀刻分组表），彻底修复原 `ref/MSTodo/ios6` 的导航倒置、日期滚轮遮挡、未保存丢字与弹窗繁琐问题。

## 范围与依据

前置依赖 [12-23-legacy-shared-pipeline](../12-23-legacy-shared-pipeline/prd.md) 生成的 `apps/ios6/Resources/` 全套不透明图标、启动图、1x/2x 拟物切片与音效；协议规范与原 `ref` 缺陷清单见[协议与审计档案](../12-23-legacy-native-ports/research/protocol-and-ref-audit.md)。

## 验收标准

- [ ] **零依赖 C99 `MHT1` 加密与法定工作日校验**：`apps/ios6/CoreC/mht_crypto.{h,c}` 纯 C99 实现 Argon2id（v0x13, 19456 KiB, t=2, p=1）+ AES-256-GCM，在宿主机通过 `clang`/`gcc` 编译直读 `tests/fixtures/mht1-golden-vector.json` 逐字节断言通过，且篡改密文/tag 必然拒绝；`mht_cn_holidays.{h,c}` 2025–2027 法定节假日与调休补班判定与 `cnHolidays.ts` 完全一致。
- [ ] **免登录本地优先与无损 WebDAV 同步**：启动直接进入可用状态（自动维护 `list_default`）；`MHTModels` 以 `NSMutableDictionary` 为底层存储，实测包含 `desktopWidgets`、`kind: "event"`、`timeblock`、`reminders`、`theme` 的 `data.json` 往返合并后未知字段 100% 保留；完整支持 `PROPFIND`、`MKCOL`、强 ETag `If-Match` / `412` 重试合并、`429` 退避、并发本地修改保护、`attachments/<uuid>.<ext>` 附件与 `db.shared["profile"]` 头像同步、21 天备份、`0600` `secrets.json`、512 KB 脱敏日志，以及针对老旧 iOS 6 TLS 环境的「允许内网 HTTP / 自签证书」主机级开关。
- [ ] **纯正 iOS 6 拟物化美学与交互根治**：
  - **正统导航层级**：iPhone 以 `MHTListsViewController`（深色缝线皮革）为 `UINavigationController` 根控制器（支持冷启动无动画直达上次视图或「我的一天」，左上角原生 `< 列表` 返回键正常 `pop`，绝不反向 `push` 列表页）；iPad 采用 `UISplitViewController` 左皮革右信纸双栏并支持竖屏 Popover 按钮；
  - **主列表皮革与铭牌卡**：顶部缝线个人资料铭牌卡展示圆角高光头像（自定义同步头像或 `MHTDefaultAvatar` 双臂蓝勾回退，点击可编辑资料与从相册/相机换头像）、昵称与副标题/同步状态；下方支持凹陷皮革搜索栏、智能视图、可折叠 `TaskGroup` 文件夹与带 Emoji/`accent` 色点/胶囊计数的自定义列表；
  - **48pt 双红边横线信纸任务页**：消除原版顶部 40pt 死区与信纸拉伸变形；支持 `UIRefreshControl` 下拉同步、**信纸首行直输快添**（按键盘 `Return` 立即创建并保持焦点连续添加，支持 `!重要 / 今天 / 明天 / #标签` 词法）、左侧凹陷圆形勾选框、**行尾独立可点浮雕星标**、左滑删除、长按 `UIActionSheet` 快捷操作及底部可点击折叠/展开的 `▾ 已完成 (N)` 分隔行；
  - **亚麻底 `UITableViewStyleGrouped` 详情与设置页**：使用正统圆角蚀刻分组表与 `UITableViewCellStyleValue1` 具体右值展示（显示具体日期/重复规则/清单名）；标题 `UITextField` 与备注 `UITextView` 配备键盘收起 `UIToolbar` 且失焦/切换子选择器/返回时**自动保存绝不丢字**；步骤支持详情表内直接勾选与行内回车新增；
  - **自适应底部滑出 `MHTDatePickerSheet`**：彻底废除 `UIActionSheet addSubview:UIDatePicker` 硬编码 `320×300` 做法，改为底部自适应宽度滑出面板（黑色高光 `UIToolbar` 含 `清除`、`今天/明天/下周` 快捷段、`完成` + 下方 `UIDatePicker` 区分日期模式与日期时间模式），完美适配 3.5 寸、4 寸、横屏与 iPad；
  - **系统集成**：`AudioServicesPlaySystemSound` 播放 `complete.wav` / `step-complete.wav`（遵循静音键与设置开关），`UILocalNotification` 调度本地提醒并按 `appBadgeMode` 更新桌面角标。
- [ ] **宿主机单测与 Theos 打包脚本**：`sh apps/ios6/scripts/test-ios-host.sh` 在任意带 `clang`/`gcc` 的宿主机跑通 C99 核心单测（在 macOS 上额外跑通完整 Foundation + 本地模拟 WebDAV 集成单测）；`apps/ios6/scripts/build-ios-deb.sh` 可在 Theos + `iPhoneOS10.3.sdk` 下构建并校验 ARMv7 `LC_VERSION_MIN_IPHONEOS 6.0` `.deb` 包。

## 范围外

- 不提供周历时间轴拖拽 UI 与微软 Graph OAuth 导入向导 UI。
