# MacroHard Todo 文档中心

[项目首页](../README.zh-CN.md) · [English](README.md) · [下载 Release](https://github.com/tookdes/MacroHardTodo/releases)

## 第一次使用

本分支主推原生 **iOS 6**（[apps/ios6](../apps/ios6/README.md)）与 **Ubuntu Touch**（[apps/ubuntu-touch](../apps/ubuntu-touch/README.md)）客户端，同时保留共享桌面端、移动端与 MCP 能力。安装后先在「我的一天」添加一条待办，只在本机使用时可跳过同步和 AI 配置。

- **在 iOS 6（ARMv7）上安装**　前往 [Releases](https://github.com/tookdes/MacroHardTodo/releases) 下载 `.deb` 或查看 [apps/ios6/README.md](../apps/ios6/README.md)。
- **在 Ubuntu Touch（armhf）上安装**　参见 [apps/ubuntu-touch/README.md](../apps/ubuntu-touch/README.md) 构建并安装 `.click`。
- **在现代 iPhone（iOS 16.4+）上安装**　IPA 需要签名。请按 [iOS 侧载指南](ios-sideload.zh-CN.md) 完成安装、信任和续签。
- **从 Microsoft To Do 搬过来**　先准备 Microsoft Entra 应用客户端 ID，再按[迁移指南](migration.zh-CN.md)导入并核对清单。
- **在第二台设备上使用**　先在已有数据的设备上配置 [WebDAV 同步](webdav.zh-CN.md)，再连接其他设备。

## 日常使用与数据管理

| 我想做什么 | 阅读指南 |
| --- | --- |
| 用键盘操作桌面端 | [桌面快捷键](shortcuts.zh-CN.md) |
| 查找本地数据文件 | [桌面数据存储位置](storage.zh-CN.md) |
| 在电脑和手机间同步任务 | [WebDAV 配置与验证](webdav.zh-CN.md) |

## AI 接入与开发

先按 [AI 接入入门](ai-setup.zh-CN.md) 配置客户端。AI 桥接读写 WebDAV 上的数据，需先启用同步。配置远程服务、查询工具参数或排查错误码时，请查阅 [MCP 与 CLI 参考](mcp-setup.zh-CN.md)。

要从源码运行、测试或打包应用，请查看[开发与构建指南](development.zh-CN.md)。

## 常见问题

**手机看不到电脑上的任务？** 先确认两端使用同一个 WebDAV 账号和目录，再按[同步指南](webdav.zh-CN.md)验证。iPhone 用户还可以查看 [iOS 后台同步说明](ios-sideload.zh-CN.md)。

**AI 提示 `CONFIG_MISSING`？** 先检查应用中的 WebDAV 设置，再按[接入指南](ai-setup.zh-CN.md)核对 AI 客户端配置。提交[问题反馈](https://github.com/tookdes/MacroHardTodo/issues)前，请移除密码、令牌和个人任务内容。
