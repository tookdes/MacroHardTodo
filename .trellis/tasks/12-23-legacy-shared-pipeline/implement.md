# 共享管线子任务实施步骤

## 实施清单

- [ ] **1. 更新 `.gitignore`**：在根 `.gitignore` 追加 `/ref/`、`apps/ubuntu-touch/target/`、`apps/ubuntu-touch/pkgroot/`、`apps/ubuntu-touch/dist/`、`apps/ios6/.theos/`、`apps/ios6/packages/`、`apps/ios6/obj/`、`apps/ios6/tests/build/`。
- [ ] **2. 建立双端初始版本清单骨架**（版本号与根 `package.json` 当前值保持一致）：
  - `apps/ubuntu-touch/click/manifest.json`（`com.macrohardtodo.ut`、`ubuntu-sdk-16.04`、`armhf`）
  - `apps/ubuntu-touch/Cargo.toml`（最小可编译 `macrohard-todo-ut` 入口与 `Cargo.lock`）
  - `apps/ios6/control`（`Package: com.macrohardtodo.ios6`）
  - `apps/ios6/Resources/Info.plist`（`CFBundleIdentifier: com.macrohardtodo.ios6`、`UIPrerenderedIcon: false`、Universal `UIDeviceFamily: [1, 2]`）
- [ ] **3. 扩展 `scripts/gen-icons.mjs` 并执行 `npm run gen:icons`**：生成 Ubuntu Touch 图标/默认头像/音效与 iOS 6 全尺寸不透明图标、启动图（含 `Default-568h@2x.png`）、默认头像、1x/2x 拟物切片及音效。
- [ ] **4. 扩展 `scripts/bump-version.mjs` 与 `scripts/check-release.mjs`**：支持 JSON、`Cargo.toml`/`Cargo.lock`、Debian `control` 与 Apple `Info.plist` 四类清单锁步更新与校验。
- [ ] **5. 补充并运行单测**：在 `tests/icons.test.ts` 与 `tests/release-check.test.ts` 中覆盖新增资产（尺寸、无透明通道、48pt 信纸切片存在性）及版本漂移报错用例。

## 验证命令

```bash
npm run gen:icons
node scripts/check-release.mjs
npx vitest run tests/icons.test.ts tests/release-check.test.ts
git status --short
```

## Review Gate

- 确认 `.github/workflows/` 下无任何改动；`ref/` 不出现在 `git status` 未追踪列表中。
