# 总任务实施编排与联合验收清单

> 本父任务负责跨子任务顺序编排与最终联合验收；执行模型请按顺序逐个启动（`task.py start`）并完成下方三个子任务，请勿直接在父任务上堆砌单端代码。

## 执行顺序

- [ ] **Step 1 — 共享管线先行**：进入并完成子任务 [12-23-legacy-shared-pipeline](../12-23-legacy-shared-pipeline/implement.md)（`.gitignore` 隔离 `ref/`、生成双端图标/启动图/拟物纹理与音效、放置双端清单骨架并打通锁步版本测试）。
- [ ] **Step 2 — Ubuntu Touch 客户端**：进入并完成子任务 [12-23-ubuntu-touch-client](../12-23-ubuntu-touch-client/implement.md)（Rust 核心/WebDAV/`MHT1`/无损透传单测 → 原生 Suru/UITK 1.3 QML 界面 → `api_js` 测试与 `scripts/verify.mjs` 集成）。
- [ ] **Step 3 — iOS 6 客户端**：进入并完成子任务 [12-23-ios6-client](../12-23-ios6-client/implement.md)（C99 `MHT1` 黄金向量与节假日单测 → Obj-C 无损字典模型/LWW/WebDAV 核心 → 纯正 iOS 6 拟物化 UIKit 界面与打包校验脚本）。
- [ ] **Step 4 — 跨端联合回归与最终门禁**：在仓库根目录执行完整验证并核对下方联合红线，等待审核会话验收。

## 最终联合验证命令

```bash
npm run gen:icons
node scripts/check-release.mjs
cargo test --manifest-path apps/ubuntu-touch/Cargo.toml
node --test apps/ubuntu-touch/tests/api_js.test.cjs
sh apps/ios6/scripts/test-ios-host.sh
npm run verify -- --coverage
git status --short
```

## 提交前自检红线（Review Gates）

- [ ] `git status --short` 确认 `ref/` 未被跟踪，`.github/workflows/` 下无任何文件改动。
- [ ] 双端均通过 `tests/fixtures/mht1-golden-vector.json` 黄金向量测试，且均有专门的「高阶未知 JSON 字段（`desktopWidgets`、`timeblock`、`kind: "event"`、`reminders`、`theme`）同步往返零丢失」自动化单测。
- [ ] `todo-data.json` 与日志输出均已验证不包含明文密码或加密口令。
