# iOS 6 客户端技术设计

## 1. 目录与模块划分（`apps/ios6/`）

```text
apps/ios6/
  Makefile                   # Theos application.mk: TARGET=iphone:clang:10.3:6.0, ARCHS=armv7, APPLICATION_NAME=MacroHardTodo
  control                    # Package: com.macrohardtodo.ios6, Depends: firmware (>= 6.0), firmware (<< 11.0)
  Resources/                 # Info.plist + gen-icons.mjs 生成的 Icon*.png, Default*.png, MHT*.png 1x/2x 切片, *.wav
  CoreC/                     # 零依赖标准 C99 (可在 Windows/Linux/macOS 任意 clang/gcc 直接编译单测)
    mht_crypto.h / .c        # BLAKE2b + Argon2id (v0x13, m=19456KiB, t=2, p=1) + AES-256-GCM + Base64 + MHT1 封包解包
    mht_cn_holidays.h / .c   # 2025-2027 中国法定节假日与调休补班表及工作日判定
  MacroHardTodo/             # Objective-C (ARC: -fobjc-arc)
    main.m
    MHTAppDelegate.h / .m    # 初始化目录、iPhone UINavigationController / iPad UISplitViewController 装配、前台唤醒自动同步
    MHTModels.h / .m         # 基于 NSMutableDictionary *raw 的无损透传模型族
    MHTMerge.h / .m          # 实体级 LWW mergeDatabaseLocal:remote: 与稳定 fingerprint
    MHTDomain.h / .m         # 智能视图、计划内四段分组、排序、recurrence/buildNextTask、myDayRollover、快捷输入词法
    MHTStore.h / .m          # todo-data.json 原子落盘、corrupt 备份、21天每日备份、0600 secrets.json、attachments 存取
    MHTWebDAVClient.h / .m   # NSURLConnection 封装 PROPFIND/MKCOL/GET/PUT, 强 ETag, 412 重试, 429 退避, 主机级自签证书挑战放行
    MHTSyncEngine.h / .m     # 编排 doSyncWith + 附件/头像上传懒下载 + 同步期间并发本地修改二次合并保护
    MHTLogger.h / .m         # logs/app.log 512KB 轮转与凭据脱敏
    MHTI18n.h / .m           # zh-CN / en 双语词典与 system 语言解析
    MHTTheme.h / .m          # 九宫格皮革/48pt双红边信纸/亚麻背景、浮雕阴影文字、色点与头像圆角高光框绘制
    MHTSound.h / .m          # AudioToolbox SystemSoundID 播放 complete.wav / step-complete.wav
    MHTNotificationService.h / .m # UILocalNotification 本地提醒重排与 applicationIconBadgeNumber 角标更新
    MHTListsViewController.h / .m # 深色皮革根列表：个人资料铭牌卡、皮革搜索栏、智能视图、可折叠分组与清单、底部工具栏
    MHTTasksViewController.h / .m # 48pt 双红边横线信纸：下拉刷新、首行直输回车连续快添、直点星标、已完成折叠行
    MHTDetailViewController.h / .m # UITableViewStyleGrouped 亚麻分组详情：键盘收起栏、实时自动保存、行内步骤、照片/相机附件
    MHTDatePickerSheet.h / .m # 自适应宽度底部滑出工具栏 + UIDatePicker (支持日期/日期时间模式与快捷今天/明天/下周/清除)
    MHTSettingsViewController.h / .m # Grouped 亚麻设置页
    MHTWebDAVViewController.h / .m   # WebDAV 地址/账号/密码/MHT1 加密口令/内网自签证书开关 + 测试连接
    MHTProfileViewController.h / .m  # 头像更换 (相机/相册/清除回退蓝勾) + 昵称/副标题编辑
  tests/
    test_c99_core.c          # 跨平台纯 C99 单测：直读 ../../tests/fixtures/mht1-golden-vector.json 校验 MHT1 + 法定工作日
    test_objc_core.m         # macOS Foundation 单测：未知字段无损保留、LWW 合并、模拟 WebDAV 412/加密/头像同步、日志脱敏
  scripts/
    test-ios-host.sh         # 自动跑 C99 单测；若检测到 macOS xcrun 则继续编译运行 test_objc_core.m
    build-ios-deb.sh         # Theos 打包并校验 ARMv7 Mach-O、LC_VERSION_MIN_IPHONEOS 6.0、资源完整性与 .deb 结构
```

## 2. 关键兼容性与工程细节

1. **iOS 6 API 严格兼容边界（最高部署目标 `6.0`，SDK `10.3`）**：
   - **禁止使用 iOS 7+ 专属 API**：不得调用 `NSURLSession`（必须用 `NSURLConnection`）、`UIAlertController`（必须用 `UIAlertView` / `UIActionSheet` / 自定义 `MHTDatePickerSheet`）、`UIStackView`、`UIVisualEffectView`、`tintColor` 扁平渲染或 `NSLayoutAnchor`。
   - 字符串绘制与尺寸测量兼容 iOS 6 `sizeWithFont:` / `drawInRect:withFont:`（编译开启 `-Wno-deprecated-declarations`）。
   - 字典/数组可使用 Clang 字面量（`@[]`、`@{}`，由编译器展开并适配 iOS 6 Foundation），但需注意放入字典的值判空以防 `nil` 崩溃。
2. **纯 C99 `MHT1` 内存与安全**：
   - Argon2id `m = 19456 KiB` 分配单个 `19456 * 1024` 字节堆缓冲区（约 19 MiB，远低于 iPhone 3GS 256 MB / iPhone 4 512 MB 可用阈值），在后台同步线程串行执行并在返回前使用 `volatile uint8_t *` 循环清零后 `free`，避免主线程卡顿与内存峰值叠加。
3. **无损 `NSMutableDictionary` 模型设计**：
   - 从 `NSJSONSerialization` 解析时传入 `NSJSONReadingMutableContainers`（或递归深拷贝可变容器），`MHTTask` 修改标题时仅更新 `raw[@"title"]`、`raw[@"updatedAt"]`、`raw[@"updatedBy"]`，绝不重建新字典丢弃 `timeblock`、`reminders`、`kind` 等高版本键。
