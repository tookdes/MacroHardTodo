import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import sharp from "sharp";
import { describe, expect, it } from "vitest";

const REPO_ROOT = fileURLToPath(new URL("..", import.meta.url));
const ICONS_DIR = join(REPO_ROOT, "apps", "desktop", "src-tauri", "icons");
const MOBILE_DIR = join(REPO_ROOT, "apps", "mobile", "assets");
const UBUNTU_DIR = join(REPO_ROOT, "apps", "ubuntu-touch", "assets");
const IOS6_DIR = join(REPO_ROOT, "apps", "ios6", "Resources");

async function expectPng(file: string, width: number, height: number, hasAlpha?: boolean) {
  const meta = await sharp(file).metadata();
  expect(meta, file).toMatchObject({ format: "png", width, height });
  if (hasAlpha !== undefined) expect(meta.hasAlpha, file).toBe(hasAlpha);
}

const DESKTOP_PNGS: Array<[string, number]> = [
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

async function solidBBoxWidthRatio(file: string, isWhiteBg = false): Promise<number> {
  const { data, info } = await sharp(readFileSync(file))
    .ensureAlpha()
    .raw()
    .toBuffer({ resolveWithObject: true });
  let minX = info.width;
  let maxX = -1;
  for (let y = 0; y < info.height; y++) {
    for (let x = 0; x < info.width; x++) {
      const i = (y * info.width + x) * 4;
      const hit = isWhiteBg
        ? !(data[i] > 250 && data[i + 1] > 250 && data[i + 2] > 250)
        : data[i + 3] >= 128;
      if (hit) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
      }
    }
  }
  return maxX >= minX ? (maxX - minX + 1) / info.width : 0;
}

describe("app icons", () => {
  it("keeps desktop PNGs and shared logo transparent with expected sizes", async () => {
    const sharedMeta = await sharp(join(REPO_ROOT, "packages", "assets", "logo.png")).metadata();
    expect(sharedMeta.width).toBe(256);
    expect(sharedMeta.height).toBe(256);
    expect(sharedMeta.hasAlpha).toBe(true);

    for (const [name, size] of DESKTOP_PNGS) {
      const meta = await sharp(join(ICONS_DIR, name)).metadata();
      expect(meta.width, name).toBe(size);
      expect(meta.height, name).toBe(size);
      expect(meta.hasAlpha, name).toBe(true);
    }

    expect(await solidBBoxWidthRatio(join(ICONS_DIR, "icon.png"))).toBeGreaterThanOrEqual(0.96);
    expect(existsSync(join(ICONS_DIR, "android"))).toBe(false);
    expect(existsSync(join(ICONS_DIR, "ios"))).toBe(false);
  });

  it("packs valid Windows icon.ico with standard PNG sizes", async () => {
    const ico = readFileSync(join(ICONS_DIR, "icon.ico"));
    expect(ico.readUInt16LE(0)).toBe(0);
    expect(ico.readUInt16LE(2)).toBe(1);
    const count = ico.readUInt16LE(4);
    const sizes: number[] = [];
    for (let i = 0; i < count; i++) {
      const o = 6 + i * 16;
      const w = ico[o] || 256;
      const h = ico[o + 1] || 256;
      const sz = ico.readUInt32LE(o + 8);
      const off = ico.readUInt32LE(o + 12);
      const meta = await sharp(ico.subarray(off, off + sz)).metadata();
      expect(meta.width).toBe(w);
      expect(meta.height).toBe(h);
      sizes.push(w);
    }
    expect(sizes).toEqual([16, 24, 32, 48, 64, 256]);
  });

  it("packs valid macOS icon.icns with white squircle plate and transparent corners", async () => {
    const icns = readFileSync(join(ICONS_DIR, "icon.icns"));
    expect(icns.subarray(0, 4).toString("ascii")).toBe("icns");
    expect(icns.readUInt32BE(4)).toBe(icns.length);

    let off = 8;
    const types: string[] = [];
    while (off < icns.length) {
      const type = icns.subarray(off, off + 4).toString("ascii");
      const sz = icns.readUInt32BE(off + 4);
      const payload = icns.subarray(off + 8, off + sz);
      const { data, info } = await sharp(payload).ensureAlpha().raw().toBuffer({ resolveWithObject: true });
      expect(info.width, type).toBe(info.height);
      if (type === "ic10") {
        expect(info.width).toBe(1024);
        expect(data[3]).toBe(0); // outer corner stays transparent
        const plateIdx = (180 * info.width + 512) * 4;
        expect(data[plateIdx]).toBeGreaterThanOrEqual(245);
        expect(data[plateIdx + 1]).toBeGreaterThanOrEqual(245);
        expect(data[plateIdx + 2]).toBeGreaterThanOrEqual(245);
        expect(data[plateIdx + 3]).toBe(255); // opaque white squircle background
      }
      types.push(type);
      off += sz;
    }
    expect(types).toContain("ic07");
    expect(types).toContain("ic10");
  });

  it("keeps mobile icons properly sized without double padding", async () => {
    const iosPath = join(MOBILE_DIR, "icon.png");
    const iosMeta = await sharp(iosPath).metadata();
    expect(iosMeta.width).toBe(1024);
    expect(iosMeta.height).toBe(1024);
    expect(iosMeta.hasAlpha).toBe(false);
    const iosRatio = await solidBBoxWidthRatio(iosPath, true);
    expect(iosRatio).toBeGreaterThanOrEqual(0.73);
    expect(iosRatio).toBeLessThanOrEqual(0.77);

    const androidPath = join(MOBILE_DIR, "adaptive-icon.png");
    const androidMeta = await sharp(androidPath).metadata();
    expect(androidMeta.width).toBe(1024);
    expect(androidMeta.hasAlpha).toBe(true);
    const androidRatio = await solidBBoxWidthRatio(androidPath);
    expect(androidRatio).toBeGreaterThanOrEqual(0.5);
    expect(androidRatio).toBeLessThanOrEqual(0.54);

    const splashMeta = await sharp(join(MOBILE_DIR, "splash-icon.png")).metadata();
    expect(splashMeta.width).toBe(1024);
    expect(splashMeta.hasAlpha).toBe(true);
  });
});

describe("legacy native assets", () => {
  it("ships the Ubuntu Touch plate, shared avatar and byte-identical mobile sounds", async () => {
    await expectPng(join(UBUNTU_DIR, "logo.png"), 256, 256, true);
    const avatar = join(UBUNTU_DIR, "avatar-default.png");
    await expectPng(avatar, 128, 128);
    expect(readFileSync(avatar).equals(readFileSync(join(IOS6_DIR, "MHTDefaultAvatar@2x.png")))).toBe(true);
    for (const name of ["complete.wav", "step-complete.wav"]) {
      const source = readFileSync(join(MOBILE_DIR, "sounds", name));
      for (const dir of [join(UBUNTU_DIR, "sounds"), IOS6_DIR]) {
        expect(readFileSync(join(dir, name)).equals(source), name).toBe(true);
      }
    }
  });

  for (const scale of [1, 2]) {
    const suffix = scale === 2 ? "@2x" : "";
    const file = (name: string) => join(IOS6_DIR, `${name}${suffix}.png`);
    it(`provides opaque ${scale}x SpringBoard icons and launch screens`, async () => {
      const icons = { Icon: 57, "Icon-72": 72, "Icon-Small": 29, "Icon-Small-50": 50 };
      for (const [name, size] of Object.entries(icons)) {
        await expectPng(file(name), size * scale, size * scale, false);
      }
      await expectPng(file("Default"), 320 * scale, 480 * scale, false);
      if (scale === 2) await expectPng(file("Default-568h"), 640, 1136, false);
      await expectPng(join(IOS6_DIR, `Default-Portrait${suffix}~ipad.png`), 768 * scale, 1004 * scale, false);
      await expectPng(join(IOS6_DIR, `Default-Landscape${suffix}~ipad.png`), 1024 * scale, 748 * scale, false);
    });

    it(`matches ${scale}x launch art to the leather bar and fixed 48pt paper ruling`, async () => {
      await expectPng(file("MHTLeatherBar"), 64 * scale, 44 * scale, false);
      await expectPng(file("MHTPaperRow"), 64 * scale, 48 * scale, false);
      const bar = await sharp(file("MHTLeatherBar")).raw().toBuffer();
      const row = await sharp(file("MHTPaperRow")).raw().toBuffer();
      const preview = await sharp(file("Default"))
        .extract({ left: 0, top: 0, width: 64 * scale, height: 140 * scale }).raw().toBuffer();
      expect(preview.equals(Buffer.concat([bar, row, row]))).toBe(true);
      const pixel = (x: number, y: number) => {
        const offset = (y * 64 * scale + x) * scale * 3;
        return row.toString("hex", offset, offset + 3);
      };
      expect(pixel(44, 0)).toBe("e8a09a");
      expect(pixel(45, 0)).toBe("fbf9f2");
      expect(pixel(46, 0)).toBe("e8a09a");
      expect(pixel(60, 47)).toBe("dcd9ce");
    });

    it(`provides ${scale}x textures, avatar and distinct transparent control states`, async () => {
      for (const name of ["MHTDefaultAvatar", "MHTLeatherTile", "MHTLinenTile"]) {
        await expectPng(file(name), 64 * scale, 64 * scale);
      }
      for (const name of ["MHTCheck", "MHTStar"]) {
        for (const state of ["Off", "On"]) {
          await expectPng(file(name + state), 28 * scale, 28 * scale, true);
        }
        expect(readFileSync(file(name + "On")).equals(readFileSync(file(name + "Off")))).toBe(false);
      }
    });
  }
});
