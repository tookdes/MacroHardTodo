#!/usr/bin/env node
/**
 * 以 packages/assets/logo.svg 为唯一事实源，统一生成全平台应用图标：
 * - 共享 Logo：packages/assets/logo.png（256×256 透明底）
 * - Windows / Linux：apps/desktop/src-tauri/icons/{*.png, icon.ico}（透明底，无底板）
 * - macOS：apps/desktop/src-tauri/icons/icon.icns（Apple HIG 白底连续圆角矩形 + 轻投影）
 * - 移动端：apps/mobile/assets/{icon,adaptive-icon,splash-icon}.png（直接从 SVG 渲染，无二次留白）
 *
 * 注意：请勿直接运行 `npm run tauri icon`，否则会用透明裸图覆盖 macOS 的 icon.icns。
 *
 * 用法：
 *   node scripts/gen-icons.mjs
 *   npm run gen:icons
 */
import { copyFile, mkdir, readFile, writeFile } from "node:fs/promises";
import { generateIosArt, iconPlate } from "./gen-ios6-art.mjs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import sharp from "sharp";

const ROOT = path.resolve(fileURLToPath(new URL("..", import.meta.url)));
const DEFAULT_SOURCE = path.join(ROOT, "packages", "assets", "logo.svg");
const SHARED_LOGO_OUT = path.join(ROOT, "packages", "assets", "logo.png");
const DESKTOP_ICONS_DIR = path.join(ROOT, "apps", "desktop", "src-tauri", "icons");
const MOBILE_ASSETS_DIR = path.join(ROOT, "apps", "mobile", "assets");

const TRANSPARENT = { r: 0, g: 0, b: 0, alpha: 0 };
const WHITE = { r: 255, g: 255, b: 255, alpha: 1 };

const DESKTOP_PNG_TARGETS = [
  ["32x32.png", 32],
  ["64x64.png", 64],
  ["128x128.png", 128],
  ["128x128@2x.png", 256],
  ["icon.png", 1024],
  ["Square30x30Logo.png", 30],
  ["Square44x44Logo.png", 44],
  ["Square71x71Logo.png", 71],
  ["Square89x89Logo.png", 89],
  ["Square107x107Logo.png", 107],
  ["Square142x142Logo.png", 142],
  ["Square150x150Logo.png", 150],
  ["Square284x284Logo.png", 284],
  ["Square310x310Logo.png", 310],
  ["StoreLogo.png", 50],
];

const ICO_SIZES = [16, 24, 32, 48, 64, 256];

const ICNS_ENTRIES = [
  ["icp4", 16],
  ["icp5", 32],
  ["ic11", 32],
  ["ic12", 64],
  ["ic07", 128],
  ["ic13", 256],
  ["ic08", 256],
  ["ic14", 512],
  ["ic09", 512],
  ["ic10", 1024],
];

/**
 * 生成 macOS 风格连续曲率超椭圆（squircle）SVG 路径。
 * n ≈ 5 非常接近 Apple HIG 的 Big Sur+ 图标圆角曲线。
 */
export function buildSquirclePath(x, y, size, n = 5, steps = 256) {
  const half = size / 2;
  const cx = x + half;
  const cy = y + half;
  const pts = [];
  for (let i = 0; i < steps; i++) {
    const t = (i / steps) * Math.PI * 2;
    const ct = Math.cos(t);
    const st = Math.sin(t);
    const px = cx + Math.sign(ct) * half * Math.pow(Math.abs(ct), 2 / n);
    const py = cy + Math.sign(st) * half * Math.pow(Math.abs(st), 2 / n);
    pts.push(`${i === 0 ? "M" : "L"}${px.toFixed(2)},${py.toFixed(2)}`);
  }
  return `${pts.join("")}Z`;
}

/**
 * 生成 1024×1024 macOS 白底圆角底板（824×824 居中 + 极淡纵向渐变 + 柔和投影）。
 */
async function renderMacSquirclePlate() {
  const pathD = buildSquirclePath(100, 100, 824, 5, 320);
  const svg = `
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <defs>
    <linearGradient id="bg" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#FFFFFF" />
      <stop offset="68%" stop-color="#F8F9FB" />
      <stop offset="100%" stop-color="#EFF2F6" />
    </linearGradient>
    <filter id="shadow" x="-15%" y="-15%" width="130%" height="135%">
      <feDropShadow dx="0" dy="14" stdDeviation="16" flood-color="#000000" flood-opacity="0.22" />
      <feDropShadow dx="0" dy="2" stdDeviation="4" flood-color="#000000" flood-opacity="0.08" />
    </filter>
    <linearGradient id="rim" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#FFFFFF" stop-opacity="0.9" />
      <stop offset="100%" stop-color="#000000" stop-opacity="0.07" />
    </linearGradient>
  </defs>
  <path d="${pathD}" fill="url(#bg)" filter="url(#shadow)" />
  <path d="${pathD}" fill="none" stroke="url(#rim)" stroke-width="2" />
</svg>`;
  return sharp(Buffer.from(svg), { density: 72 }).png().toBuffer();
}

/**
 * 将源 SVG 高密度栅格化并裁剪掉周围全透明边，得到紧贴图形边界的高清母图。
 */
export async function rasterizeTightMark(svgBuffer, targetWidth = 2048) {
  const meta = await sharp(svgBuffer).metadata();
  const baseWidth = meta.width || 400;
  const density = Math.min(2400, Math.max(144, Math.ceil((targetWidth / baseWidth) * 72 * 2)));
  return sharp(svgBuffer, { density })
    .resize({ width: targetWidth, withoutEnlargement: false })
    .trim({ threshold: 1 })
    .png()
    .toBuffer();
}

/**
 * 将紧贴边界的对勾放到指定方形画布上。
 * @param {Buffer} tightMark
 * @param {object} opts
 * @param {number} opts.canvas 方形画布边长
 * @param {number} opts.widthRatio 对勾占画布宽度的比例（0~1）
 * @param {number} [opts.cyRatio=0.5] 视觉垂直中心比例（略小于 0.5 可补偿 V 形底角重心）
 * @param {object} [opts.background=TRANSPARENT]
 * @param {Buffer} [opts.baseImage] 可选底图（如 macOS 白底圆角底板）
 */
async function placeMark(tightMark, { canvas, widthRatio, cyRatio = 0.5, background = TRANSPARENT, baseImage }) {
  const markWidth = Math.round(canvas * widthRatio);
  const resized = await sharp(tightMark)
    .resize({ width: markWidth, kernel: sharp.kernel.lanczos3 })
    .png()
    .toBuffer({ resolveWithObject: true });
  const left = Math.round((canvas - resized.info.width) / 2);
  const top = Math.round(canvas * cyRatio - resized.info.height / 2);

  const base = baseImage
    ? sharp(baseImage)
    : sharp({ create: { width: canvas, height: canvas, channels: 4, background } });

  return base
    .composite([{ input: resized.data, left, top }])
    .png()
    .toBuffer();
}

/**
 * 打包 PNG-in-ICO（Windows Vista+ / Windows 10/11 标准格式）。
 */
export function packIco(entries) {
  const count = entries.length;
  const headerSize = 6 + count * 16;
  const totalSize = headerSize + entries.reduce((sum, e) => sum + e.png.length, 0);
  const out = Buffer.alloc(totalSize);

  out.writeUInt16LE(0, 0); // reserved
  out.writeUInt16LE(1, 2); // type: ICO
  out.writeUInt16LE(count, 4);

  let dataOffset = headerSize;
  entries.forEach(({ size, png }, idx) => {
    const dirOffset = 6 + idx * 16;
    out.writeUInt8(size >= 256 ? 0 : size, dirOffset);
    out.writeUInt8(size >= 256 ? 0 : size, dirOffset + 1);
    out.writeUInt8(0, dirOffset + 2); // color palette
    out.writeUInt8(0, dirOffset + 3); // reserved
    out.writeUInt16LE(1, dirOffset + 4); // planes
    out.writeUInt16LE(32, dirOffset + 6); // bpp
    out.writeUInt32LE(png.length, dirOffset + 8);
    out.writeUInt32LE(dataOffset, dirOffset + 12);
    png.copy(out, dataOffset);
    dataOffset += png.length;
  });

  return out;
}

/**
 * 打包 macOS ICNS（纯 PNG chunk，macOS 10.7+ 支持，不依赖 iconutil）。
 */
export function packIcns(entries) {
  const bodySize = entries.reduce((sum, e) => sum + 8 + e.png.length, 0);
  const out = Buffer.alloc(8 + bodySize);
  out.write("icns", 0, 4, "ascii");
  out.writeUInt32BE(8 + bodySize, 4);

  let offset = 8;
  for (const { type, png } of entries) {
    out.write(type, offset, 4, "ascii");
    out.writeUInt32BE(8 + png.length, offset + 4);
    png.copy(out, offset + 8);
    offset += 8 + png.length;
  }
  return out;
}

/**
 * 从任意 SVG Buffer 生成各平台核心母图（供主流程与预览脚本共用，保证 100% 一致）。
 */
export async function renderMastersFromSvg(svgBuffer) {
  const tightMark = await rasterizeTightMark(svgBuffer, 2048);
  const macPlate = await renderMacSquirclePlate();

  const [desktopMaster, sharedLogo, macMaster, iosIcon, androidForeground, splashIcon] =
    await Promise.all([
      // Windows / Linux 透明母图：尽量铺满（97.5%），保留极小抗锯齿余量
      placeMark(tightMark, { canvas: 1024, widthRatio: 0.975, cyRatio: 0.49 }),
      // 共享 Logo：应用内 / 官网 / README
      placeMark(tightMark, { canvas: 256, widthRatio: 0.96, cyRatio: 0.49 }),
      // macOS 白底 Squircle（824×824 内占比 74% ≈ 610px）
      placeMark(tightMark, {
        canvas: 1024,
        widthRatio: (824 * 0.74) / 1024,
        cyRatio: 0.488,
        baseImage: macPlate,
      }),
      // iOS：不透明白底（Apple 不接受 alpha），对勾实宽 75%
      placeMark(tightMark, { canvas: 1024, widthRatio: 0.75, cyRatio: 0.488, background: WHITE }).then(
        (buf) => sharp(buf).flatten({ background: WHITE }).removeAlpha().png().toBuffer(),
      ),
      // Android 自适应前景：实宽 52%（约占 72dp 可见框 78%，在圆形启动器下四周保留与 iOS 一致的呼吸留白）
      placeMark(tightMark, { canvas: 1024, widthRatio: 0.52, cyRatio: 0.492 }),
      // 启动图：透明底，由 expo-splash-screen 叠加在白底上
      placeMark(tightMark, { canvas: 1024, widthRatio: 0.62, cyRatio: 0.49 }),
    ]);

  return { tightMark, desktopMaster, sharedLogo, macMaster, iosIcon, androidForeground, splashIcon };
}

async function resizePng(buffer, size) {
  return sharp(buffer)
    .resize(size, size, { kernel: sharp.kernel.lanczos3 })
    .png()
    .toBuffer();
}

async function generateLegacyAssets({ tightMark, macMaster }) {
  const ubuntu = path.join(ROOT, "apps", "ubuntu-touch", "assets");
  const ios = path.join(ROOT, "apps", "ios6", "Resources");
  const sounds = path.join(ubuntu, "sounds");
  await mkdir(sounds, { recursive: true });
  await mkdir(ios, { recursive: true });
  for (const name of ["complete.wav", "step-complete.wav"]) {
    const source = path.join(MOBILE_ASSETS_DIR, "sounds", name);
    await copyFile(source, path.join(sounds, name));
    await copyFile(source, path.join(ios, name));
  }

  await writeFile(path.join(ubuntu, "logo.png"), await resizePng(macMaster, 256));
  const avatar = await placeMark(tightMark, { canvas: 128, widthRatio: 0.72, background: "#f4f6fa" });
  await writeFile(path.join(ubuntu, "avatar-default.png"), avatar);
  await writeFile(path.join(ios, "MHTDefaultAvatar@2x.png"), avatar);
  await writeFile(path.join(ios, "MHTDefaultAvatar.png"), await resizePng(avatar, 64));

  const icon = await placeMark(tightMark, { canvas: 512, widthRatio: 0.74, baseImage: iconPlate });
  for (const [name, size] of [["Icon", 57], ["Icon-72", 72], ["Icon-Small", 29], ["Icon-Small-50", 50]]) {
    for (const scale of [1, 2]) {
      const file = path.join(ios, `${name}${scale === 2 ? "@2x" : ""}.png`);
      await sharp(icon).resize(size * scale).removeAlpha().png().toFile(file);
    }
  }
  await generateIosArt(ios);
}

export async function generateAllIcons(sourcePath = DEFAULT_SOURCE) {
  const svgBuffer = await readFile(sourcePath);
  const masters = await renderMastersFromSvg(svgBuffer);
  const { desktopMaster, sharedLogo, macMaster, iosIcon, androidForeground, splashIcon } = masters;

  await Promise.all([
    mkdir(path.dirname(SHARED_LOGO_OUT), { recursive: true }),
    mkdir(DESKTOP_ICONS_DIR, { recursive: true }),
    mkdir(MOBILE_ASSETS_DIR, { recursive: true }),
  ]);

  // 1. 共享 Logo
  await writeFile(SHARED_LOGO_OUT, sharedLogo);

  // 2. 桌面端各尺寸 PNG
  const desktopSizeCache = new Map([[1024, desktopMaster]]);
  for (const [filename, size] of DESKTOP_PNG_TARGETS) {
    let buf = desktopSizeCache.get(size);
    if (!buf) {
      buf = await resizePng(desktopMaster, size);
      desktopSizeCache.set(size, buf);
    }
    await writeFile(path.join(DESKTOP_ICONS_DIR, filename), buf);
  }

  // 3. Windows ICO
  const icoEntries = [];
  for (const size of ICO_SIZES) {
    let buf = desktopSizeCache.get(size);
    if (!buf) {
      buf = await resizePng(desktopMaster, size);
      desktopSizeCache.set(size, buf);
    }
    icoEntries.push({ size, png: buf });
  }
  await writeFile(path.join(DESKTOP_ICONS_DIR, "icon.ico"), packIco(icoEntries));

  // 4. macOS ICNS
  const macSizeCache = new Map([[1024, macMaster]]);
  const icnsEntries = [];
  for (const [type, size] of ICNS_ENTRIES) {
    let buf = macSizeCache.get(size);
    if (!buf) {
      buf = await resizePng(macMaster, size);
      macSizeCache.set(size, buf);
    }
    icnsEntries.push({ type, png: buf });
  }
  await writeFile(path.join(DESKTOP_ICONS_DIR, "icon.icns"), packIcns(icnsEntries));

  // 5. 移动端图标与启动图
  await Promise.all([
    writeFile(path.join(MOBILE_ASSETS_DIR, "icon.png"), iosIcon),
    writeFile(path.join(MOBILE_ASSETS_DIR, "adaptive-icon.png"), androidForeground),
    writeFile(path.join(MOBILE_ASSETS_DIR, "splash-icon.png"), splashIcon),
  ]);

  await generateLegacyAssets(masters);

  console.log("Generated icons from", path.relative(ROOT, sourcePath));
  console.log("  shared :", path.relative(ROOT, SHARED_LOGO_OUT));
  console.log(
    "  desktop:",
    `${DESKTOP_PNG_TARGETS.length} PNGs + icon.ico (${ICO_SIZES.join(",")}) + icon.icns (${ICNS_ENTRIES.length} entries)`,
  );
  console.log("  mobile : icon.png, adaptive-icon.png, splash-icon.png");
  console.log("  legacy : Ubuntu Touch and iOS 6 icons, avatars, sounds, launch images and UI slices");
}

const isMain = process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href;
if (isMain) {
  const srcArgIdx = process.argv.indexOf("--source");
  const sourcePath = srcArgIdx >= 0 ? path.resolve(process.argv[srcArgIdx + 1]) : DEFAULT_SOURCE;
  await generateAllIcons(sourcePath);
}
