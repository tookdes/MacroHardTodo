# 双端图标音效资产派生与锁步版本门禁

## Goal

在不修改任何 `.github/workflows/*.yml` 文件的前提下，隔离 `ref/` 参考目录，扩展 `scripts/gen-icons.mjs` 从 `packages/assets/logo.svg` 与 `apps/mobile/assets/sounds/*.wav` 一键派生 Ubuntu Touch 与 iOS 6 所需的全部图标、启动图、拟物纹理切片与音效资源，并将双端包清单纳入 `npm run bump` 与 `check-release.mjs` 锁步版本门禁。

## 范围与依据

承担[总任务](../12-23-legacy-native-ports/prd.md) R3、R4（视觉纹理与品牌图标基础）与 R5，作为 `ubuntu-touch-client` 与 `ios6-client` 的前置基础交付。

## 验收标准

- [ ] `.gitignore` 已忽略 `/ref/`、`apps/ubuntu-touch/{target,pkgroot,dist}/` 及 `apps/ios6/{.theos,packages,obj,tests/build}/`，`git status` 中不再出现未追踪的 `ref/`。
- [ ] 运行 `npm run gen:icons` 可幂等生成：
  - `apps/ubuntu-touch/assets/logo.png`（256×256）、`avatar-default.png`（128×128）及 `assets/sounds/{complete,step-complete}.wav`；
  - `apps/ios6/Resources/` 全套不透明应用图标（`Icon.png` 57、`Icon@2x.png` 114、`Icon-72.png` 72、`Icon-72@2x.png` 144、`Icon-Small.png` 29、`Icon-Small@2x.png` 58、`Icon-Small-50.png` 50、`Icon-Small-50@2x.png` 100，均无 alpha 通道）、全尺寸启动图（含 `Default.png` 320×480、`Default@2x.png` 640×960、`Default-568h@2x.png` 640×1136、iPad 竖横屏 1x/2x）、默认头像 `MHTDefaultAvatar[@2x].png`、1x/2x 拟物 UI 纹理切片（`MHTLeatherBar`、`MHTLeatherTile`、`MHTPaperRow`、`MHTLinenTile`、`MHTCheckOff`、`MHTCheckOn`、`MHTStarOff`、`MHTStarOn`）以及 `{complete,step-complete}.wav`。
- [ ] `scripts/bump-version.mjs` 与 `scripts/check-release.mjs` 已同步支持 `apps/ubuntu-touch/click/manifest.json`、`apps/ubuntu-touch/Cargo.toml`（及 `Cargo.lock` 存在时的 `macrohard-todo-ut` 版本）、`apps/ios6/control` 与 `apps/ios6/Resources/Info.plist`，初始版本号与根 `package.json` 当前版本严格一致。
- [ ] `tests/icons.test.ts` 与 `tests/release-check.test.ts` 新增对应断言且 `npm test` 全绿；`.github/workflows/` 零修改。

## 范围外

- 不在本子任务实现 Rust 或 Objective-C 业务逻辑代码（仅为双端建立受版本门禁纳管的最小初始清单文件）。
