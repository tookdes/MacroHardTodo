# iOS 侧载安装指南

[文档中心](README.zh-CN.md) · [English](ios-sideload.md) · **简体中文** · [AI 接入入门 →](ai-setup.zh-CN.md) · [MCP 完整配置 →](mcp-setup.zh-CN.md)

由于 MacroHard Todo 是个人独立开源项目，暂未购买苹果付费开发者账号上架 App Store，因此 iOS 正式版在 GitHub Releases 中以 **未签名 `.ipa`**（由 GitHub Actions 公开源码自动构建）的形式提供。

无论使用 Windows 还是 macOS，你都可以用任意**免费 Apple ID** 在几分钟内将它装到 iPhone 上——无需越狱，也无需付费开发者账号。

> [!IMPORTANT]
> **系统要求：iOS 16.4 及以上。** 受底层 Expo SDK 58 原生运行环境限制，iOS 16.3.1 及更低版本即使通过侧载工具强行安装，也会在启动时直接闪退。

<p align="center">
  <img src="screenshots/mobile-myday.png" alt="移动端我的一天" width="210" />
  <img src="screenshots/mobile-detail.png" alt="移动端任务详情" width="210" />
  <img src="screenshots/mobile-planned-dark.png" alt="移动端计划内深色模式" width="210" />
</p>

```mermaid
flowchart LR
    A["1. 下载 *_ios_unsigned.ipa<br/>（GitHub Releases）"] --> B["2. 签名并安装到手机<br/>（Sideloadly / AltStore）"]
    B --> C["3. 手机上信任开发者证书<br/>（系统设置）"]
    C --> D["4. 开启 WebDAV 同步<br/>（与电脑端实时互通）"]
    D -. "每 7 天覆盖重签一次<br/>（本地数据完整保留）" .-> B
```

---

## 第 1 步：下载 IPA 与准备工具

1. 前往 [**GitHub Releases**](https://github.com/tookdes/MacroHardTodo/releases) 下载最新版本的 `*_ios_unsigned.ipa`（**iOS 6.0–10.x** 越狱设备请改用 `.deb` 包，详见 [apps/ios6/README.md](../apps/ios6/README.md)；可用 `SHA256SUMS.txt` 校验文件完整性）。
2. 在电脑上安装 [**Sideloadly**](https://sideloadly.io/)（推荐，Windows / macOS 通用；也支持 AltStore / SideStore）：
   - **Windows**：先安装**非微软商店版**的 **iTunes** 和 **iCloud**（Sideloadly 官网首页直接提供了苹果官方下载链接），再安装 Sideloadly。
   - **macOS**：下载后直接把 Sideloadly 拖入「应用程序」文件夹即可。
3. 用数据线将 iPhone 连接电脑，在手机弹窗上点击 **「信任此电脑」**。

---

## 第 2 步：使用 Sideloadly 签名安装

1. 打开 **Sideloadly**，确认 **iDevice** 一栏已经识别到你的 iPhone。
2. 将下载好的 `*_ios_unsigned.ipa` 拖进左侧 **IPA** 图标区域。
3. 在 **Apple Account** 中输入你的 **Apple ID**（免费普通账号即可，也可使用备用 Apple ID）。
4. 点击 **Start**，按提示输入密码并完成双重认证。
5. 等待进度条显示 **Done**，iPhone 桌面上就会出现 **MacroHard Todo** 图标。

> [!TIP]
> **习惯用 AltStore / SideStore？**
> 也可以直接把 `*_ios_unsigned.ipa` 导入 AltStore 或 SideStore 安装，配合局域网 Wi-Fi 可在手机端更方便地完成 7 天自动续签。

---

## 第 3 步：首次打开前在 iPhone 上信任证书

首次运行侧载应用前，需要在 iOS 设置中信任自己的签名证书：

1. 打开 iPhone **设置 → 通用 → VPN 与设备管理**。
2. 在 **开发者 App** 下点击你的 Apple ID 邮箱。
3. 点击 **「信任 "你的 Apple ID"」** 并确认。
4. *（仅 iOS 16 及以上，如系统弹出提示）* 前往 **设置 → 隐私与安全性 → 开发者模式** 开启开关，按提示重启手机并确认。
5. 回到桌面，即可正常打开 **MacroHard Todo**。

---

## 第 4 步：开启 WebDAV 同步与后台同步说明

想和 Windows / macOS / Linux / Android 互通待办：

1. 打开手机端 **设置 → WebDAV 多端同步**。
2. 填入你的 **HTTPS** WebDAV 地址（例如 `https://dav.jianguoyun.com/dav/Todo`）、用户名与**应用密码**。
   - **注意**：iOS 正式版遵循苹果网络安全策略（ATS），WebDAV 地址必须使用 **`https://`**（明文 `http://` 会被系统拦截）。
3. 点击 **「测试连接」** → **「保存并同步」**。

### iOS 后台同步机制小贴士

- 配置好 WebDAV 后，后台同步会自动注册，无需额外开关。
- **前台同步**：每次回到 App（距上次同步超过 60 秒）会自动同步，也可随时手动点同步。
- **后台同步**：基于 iOS 系统 `BGTaskScheduler`，由系统根据电量与网络状况择机唤醒执行。
- **请勿强杀后台**：如果在多任务界面把 MacroHard Todo 上滑彻底划掉，iOS 会暂停它的后台任务，直到下次手动打开。

---

## 7 天续签与免费 Apple ID 限制

苹果对免费个人签名有以下固定限制：

| 项目 | 说明 |
| --- | --- |
| **7 天有效期** | 签名每 7 天过期一次，过期后 App 会暂时无法打开，需要重新签名。 |
| **重签会丢数据吗？** | **不会。** 只要**不要先卸载 App**，直接用**同一个 Apple ID** 在 Sideloadly 里把 `.ipa` 覆盖重签一次，本地所有待办数据都会完整保留；开启 WebDAV 更能随时跨端备份。 |
| **3 个应用上限** | 单个免费 Apple ID 在同一台设备上最多同时签名激活 **3 个**侧载应用（每周最多 10 个 App ID）。 |
| **Wi-Fi 自动续签** | 在 Sideloadly 中勾选 Wi-Fi 续签后，电脑与手机处于同一局域网时可免数据线自动续期。 |

---

## 常见问题排查

- **安装成功但点击图标立刻闪退**：请先在 **设置 → 通用 → 关于本机** 确认系统版本为 **iOS 16.4 及以上**（iOS 16.3.1 及更低版本不受支持，强行侧载会在启动时崩溃）。
- **点击图标提示「未受信任的开发者」**：前往 **设置 → 通用 → VPN 与设备管理** 点击信任即可。
- **安装提示超出 3 个应用限制**：说明该 Apple ID 在手机上已激活了 3 个侧载 App，卸载一个不用的侧载应用（或换一个免费 Apple ID）后重试。
- **7 天后打开提示「应用不再可用」**：证书已到期。**切勿先删除应用**，直接用同一 Apple ID 重新通过 Sideloadly 覆盖安装 `.ipa` 即可恢复使用且不丢数据。
- **iPhone 上连接 WebDAV 失败**：请确认地址是 `https://` 且证书有效，并确认填写的是网盘的**应用密码**而非登录主密码。
