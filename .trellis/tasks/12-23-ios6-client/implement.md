# iOS 6 子任务实施清单

## 实施步骤

- [ ] **1. 纯 C99 `MHT1` 加密与法定工作日核心（`CoreC/`, `tests/test_c99_core.c`）**：
  - 实现零外部依赖的 `mht_crypto.{h,c}`（BLAKE2b + Argon2id v0x13 19456 KiB t=2 p=1 + AES-256-GCM + Base64）与 `mht_cn_holidays.{h,c}`（2025–2027 节假日与调休表）。
  - 编写 `tests/test_c99_core.c` 直读 `tests/fixtures/mht1-golden-vector.json`，用宿主机 `clang` 或 `gcc` 编译运行，确保派生密钥、固定 salt/nonce 密文、解密明文、防篡改校验及节假日边界用例 100% 通过。
- [ ] **2. Objective-C 无损字典模型、LWW 合并、存储与脱敏日志（`MHTModels`, `MHTMerge`, `MHTDomain`, `MHTStore`, `MHTLogger`）**：
  - 实现 `NSMutableDictionary` 承载的全套模型、LWW 合并（含步骤/附件子合并、`occurrenceKey` 去重、60 天墓碑、`shared["profile"]` LWW）、`todo-data.json` 原子写入/损坏备份/21 天备份、`0600` `secrets.json`、附件路径校验及 512 KB 脱敏日志。
- [ ] **3. WebDAV 客户端与同步编排引擎（`MHTWebDAVClient`, `MHTSyncEngine`）**：
  - 基于 `NSURLConnection` 实现 `PROPFIND`、`MKCOL`、强 ETag `If-Match` / `If-None-Match`、`412` 重拉合并重试、`429` 退避、主机级 `webdavAllowInsecure` 自签证书挑战放行、附件与自定义头像上传懒下载及并发编辑二次合并保护。
- [ ] **4. 纯正 iOS 6 拟物化 UIKit 界面与系统服务（`MHTTheme`, `MHTI18n`, `MHTSound`, `MHTNotificationService`, `*ViewController`, `MHTDatePickerSheet`）**：
  - 实现 `MHTAppDelegate`（iPhone 以 `MHTListsViewController` 为导航根 + 可选无动画恢复上次视图/我的一天；iPad `UISplitViewController` 双栏 + 竖屏 Popover）。
  - 实现 `MHTListsViewController`（深色缝线皮革、顶部圆角头像铭牌卡、凹陷搜索栏、智能视图、可折叠文件夹分组与自定义清单、底部工具栏）。
  - 实现 `MHTTasksViewController`（48pt 双红边横线信纸、无 40pt 死区、下拉同步、首行直输回车连续快添、行尾直点浮雕星标、可折叠已完成分隔行）。
  - 实现 `MHTDetailViewController`、`MHTDatePickerSheet`、`MHTSettingsViewController`、`MHTWebDAVViewController`、`MHTProfileViewController`（全部使用 `UITableViewStyleGrouped` 亚麻圆角分组表 + `Value1` 具体右值 + 键盘收起栏 + 失焦/返回实时自动保存 + 自适应宽度底部滑出日期滚轮）。
- [ ] **5. 构建配置、测试脚本与仓库接入（`Makefile`, `scripts/test-ios-host.sh`, `scripts/build-ios-deb.sh`, `tests/test_objc_core.m`）**：
  - 完善 Theos `Makefile`、`scripts/test-ios-host.sh`（任意平台跑 C99 单测，macOS 额外跑 `test_objc_core.m`）与 `scripts/build-ios-deb.sh`；在根 `package.json` 添加 `"ios6:test": "sh apps/ios6/scripts/test-ios-host.sh"`。

## 验证命令

```bash
sh apps/ios6/scripts/test-ios-host.sh
node scripts/check-release.mjs
npm run verify
```

## Review Gate

- 静态扫描 `apps/ios6/MacroHardTodo/*.m`：确认零 iOS 7+ 专属 API（无 `NSURLSession`、`UIAlertController`、`UIStackView`、`NSLayoutAnchor`）；确认不存在 `[actionSheet addSubview:datePicker]` 或硬编码 `320` 宽度弹窗；确认 `MHTListsViewController` 绝不被子页面反向 `pushViewController:`。
