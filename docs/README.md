# MacroHard Todo documentation

[Project home](../README.md) · [简体中文](README.zh-CN.md) · [Releases](https://github.com/tookdes/MacroHardTodo/releases)

## Getting started

This fork focuses on native **iOS 6** ([apps/ios6](../apps/ios6/README.md)) and **Ubuntu Touch** ([apps/ubuntu-touch](../apps/ubuntu-touch/README.md)) clients, alongside the shared desktop, mobile, and MCP tools. Add a task to **My Day**, set a due date, then open **Planned** to see it on your schedule. If you only use one device, you can skip sync and AI setup.

- **Installing on iOS 6 (ARMv7)?** Download the `.deb` from [Releases](https://github.com/tookdes/MacroHardTodo/releases) or see [apps/ios6/README.md](../apps/ios6/README.md).
- **Installing on Ubuntu Touch (armhf)?** Build and install `.click` via [apps/ubuntu-touch/README.md](../apps/ubuntu-touch/README.md).
- **Installing on modern iPhone (iOS 16.4+)?** The IPA needs a signature. Follow the [iOS sideloading guide](ios-sideload.md) to sign the app, trust the certificate and renew it.
- **Moving from Microsoft To Do?** Prepare a Microsoft Entra application client ID, then [import and check your lists](migration.md).
- **Adding another device?** Set up [WebDAV sync](webdav.md) on the device that already holds your tasks before connecting the others.

## Everyday use and data

| I want to… | Guide |
| --- | --- |
| Use the desktop app with a keyboard | [Keyboard shortcuts](shortcuts.md) |
| Find my local files | [Desktop storage locations](storage.md) |
| Share tasks between my computer and phone | [Set up and verify WebDAV sync](webdav.md) |

## AI integration and development

Start with the [AI quickstart](ai-setup.md). The bridge reads and writes data on WebDAV, so enable sync first. For remote connections, tool parameters and error codes, see the [MCP and CLI reference](mcp-setup.md).

To run, test or package the app from source, follow the [development guide](development.md).

## Common questions

**Why are tasks missing on my phone?** Check that both devices use the same WebDAV account and directory, then [verify sync](webdav.md). On iPhone, also check the [background sync notes](ios-sideload.md).

**Why does my AI client report `CONFIG_MISSING`?** Check WebDAV settings in the app, then [review the client configuration](ai-setup.md). Remove passwords, tokens and personal tasks before [reporting an issue](https://github.com/tookdes/MacroHardTodo/issues).
