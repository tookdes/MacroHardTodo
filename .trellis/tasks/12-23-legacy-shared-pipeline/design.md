# 双端资产派生与锁步版本门禁技术设计

## 1. 图标、启动图与 iOS 6 拟物切片程序化生成（`scripts/gen-icons.mjs`）

全部图像均在 Node.js 中通过 `sharp` + 内联 SVG 模板确定性渲染，避免手绘二进制散落、拉伸模糊或版权风险：

1. **Ubuntu Touch 资产（`apps/ubuntu-touch/assets/`）**：
   - `logo.png`（256×256）：复用 `macMaster` 或 Suru 圆角白底板叠加双臂蓝勾（与桌面/移动端品牌视觉统一）。
   - `avatar-default.png`（128×128）：暖白浅灰底（`#f4f6fa`）居中放置 72% 宽度的双臂蓝勾，供圆形头像框裁剪展示。
   - `sounds/complete.wav` 与 `sounds/step-complete.wav`：从 `apps/mobile/assets/sounds/` 字节级复制。
2. **iOS 6 图标与启动图（`apps/ios6/Resources/`）**：
   - iOS 6 应用图标要求**不透明（无 alpha）**，且 `Info.plist` 设置 `UIPrerenderedIcon = false`，由 iOS 6 SpringBoard 自动裁切圆角并叠加经典玻璃弧面高光。底板采用微暖象牙白渐变（顶部 `#ffffff` → 底部 `#e9eef6`），居中放置 74% 宽度的双臂蓝勾，导出 `57/114/72/144/29/58/50/100` 八张 PNG 并调用 `.removeAlpha()`。
   - 启动图采用顶部 44pt（Retina 88pt）深色皮革导航条 + 下方暖白横线信纸骨架背景（无文字，符合 Apple HIG 启动占位图规范），精确输出：
     - `Default.png`（320×480）、`Default@2x.png`（640×960）、`Default-568h@2x.png`（640×1136，激活 iPhone 5 4 英寸全屏的关键文件）
     - `Default-Portrait~ipad.png`（768×1004）、`Default-Portrait@2x~ipad.png`（1536×2008）、`Default-Landscape~ipad.png`（1024×748）、`Default-Landscape@2x~ipad.png`（2048×1496）
3. **iOS 6 拟物纹理与控件切片（`apps/ios6/Resources/`，全部同时生成 `1x` 与 `@2x`）**：
   - `MHTLeatherBar`（`64×44` / `128×88` 可水平平铺）：深棕黑小牛皮纹理渐变 + 距底边 `3pt` 暖米色虚线缝线 + 底边 `1pt` 高光/暗影压边。
   - `MHTLeatherTile`（`64×64` / `128×128` 可平铺）：主列表深色皮革噪点微纹理。
   - `MHTPaperRow`（`64×48` / `128×96` 九宫格可水平拉伸，高度严格锁定 `48pt`）：暖米白信纸底（`#fbf9f2`），在 `x = 44pt` 与 `x = 46pt` 处绘制经典 iOS 6 备忘录/提醒事项**双竖红线**（`#e8a09a`），在 `y = 47pt` 处绘制 `1pt` 浅蓝灰书写横线（`#dcd9ce`）。
   - `MHTLinenTile`（`64×64` / `128×128` 可平铺）：iOS 6 经典深灰亚麻编织纹理，供 `UITableViewStyleGrouped` 设置/详情页背景或抽屉底衬使用（辅以浅色信纸分组背景可选）。
   - `MHTCheckOff` / `MHTCheckOn`（`28×28` / `56×56`）：未完成为带内凹阴影的金属灰圆环；已完成为立体蓝渐变圆底 + 白色浮雕对勾。
   - `MHTStarOff` / `MHTStarOn`（`28×28` / `56×56`）：未标星为浅凹灰描边五角星；已标星为琥珀金高光渐变立体五角星。

## 2. 锁步版本号扩展（`scripts/bump-version.mjs` & `scripts/check-release.mjs`）

在不破坏 `tests/release-check.test.ts` 既有临时目录夹具兼容性的前提下扩展锁步检查：
- 新增必检/同步目标：
  1. `apps/ubuntu-touch/click/manifest.json`（JSON `"version"` 字段）
  2. `apps/ubuntu-touch/Cargo.toml`（`[package]` `version = "..."`）及 `apps/ubuntu-touch/Cargo.lock`（包名 `macrohard-todo-ut`）
  3. `apps/ios6/control`（Debian 控制文件 `^Version:\s*(.+)$`）
  4. `apps/ios6/Resources/Info.plist`（`<key>CFBundleVersion</key>` 与 `<key>CFBundleShortVersionString</key>` 紧邻的 `<string>...</string>`）
- 注意：更新 `tests/release-check.test.ts` 中的测试夹具构造函数以包含上述新增清单文件，并增加针对 `control` 与 `Info.plist` 版本漂移检测的专项单测。
