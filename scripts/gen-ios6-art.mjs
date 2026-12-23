import path from "node:path";
import sharp from "sharp";

function svg(width, height, scale, body) {
  return Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="${width * scale}" height="${height * scale}" viewBox="0 0 ${width} ${height}">${body}</svg>`);
}

function gradient(id, ...colors) {
  return `<linearGradient id="${id}" x2="0" y2="1">${colors.map((color, i) =>
    `<stop offset="${i / (colors.length - 1)}" stop-color="${color}"/>`).join("")}</linearGradient>`;
}

export const iconPlate = svg(512, 512, 1, `
  ${gradient("ivory", "#ffffff", "#e9eef6")}
  <rect width="512" height="512" fill="url(#ivory)"/>`);

// Wrap each noise lattice independently so both the relief and its lighting tile at 64pt.
function grain(x, y, period) {
  const index = (x + period) % period + period * ((y + period) % period);
  const hash = Math.imul(index + 1, 0x9e3779b1);
  return Math.imul(hash ^ (hash >>> 16), 0x85ebca6b) / 2147483648;
}

function relief(x, y, pitch) {
  const i = Math.floor(x / pitch);
  const j = Math.floor(y / pitch);
  const u = x / pitch - i;
  const v = y / pitch - j;
  const row = (k) => grain(i, k, 64 / pitch) * (1 - u) + grain(i + 1, k, 64 / pitch) * u;
  return row(j) * (1 - v) + row(j + 1) * v;
}

function texture(name, scale) {
  const bar = name === "LeatherBar";
  const linen = name === "LinenTile";
  const width = 64 * scale;
  const height = (bar ? 44 : 64) * scale;
  const pixels = Buffer.alloc(width * height * 3);
  const base = linen ? [81, 85, 91] : [53, 42, 36];
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const u = x / scale;
      const v = y / scale;
      const fuzz = grain(x, y, width);
      let light;
      if (linen) {
        // Alternating warp and weft, with uneven individual thread weights.
        const warp = Math.cos(Math.PI * u) * (6 + 3 * grain(Math.floor(u / 2), 0, 32));
        const weft = Math.cos(Math.PI * v) * (6 + 3 * grain(0, Math.floor(v / 2), 32));
        light = ((Math.floor(u / 2) + Math.floor(v / 2)) % 2 ? warp : weft) + 6 * fuzz;
      } else {
        const bevel = relief(u, v, 2) - relief(u - 0.5, v - 1, 2);
        light = 15 * bevel + 5 * relief(u, v, 4) + 6 * fuzz;
        if (bar) light += 19 * (1 - v / 44) ** 2 - 12 * v / 44;
      }
      const offset = (y * width + x) * 3;
      for (let c = 0; c < 3; c++) pixels[offset + c] = Math.max(0, Math.round(base[c] + light));
    }
  }
  const image = sharp(pixels, { raw: { width, height, channels: 3 } });
  if (bar) image.composite([{ input: svg(64, 44, scale, `
    <path d="M0 .5H64 M0 42.5H64" stroke="#ffecd1" opacity=".27"/>
    <path d="M0 43.5H64" stroke="#140e0a"/>
    <g stroke-dasharray="4 4" stroke-linecap="round">
      <path d="M2 41H64" stroke="#170f09" stroke-width="2"/>
      <path d="M2 40.5H64" stroke="#dac3a2"/>
    </g>`)}]);
  return image;
}

function paper(width, scale) {
  return svg(width, 48, scale, `
    <rect width="100%" height="48" fill="#fbf9f2"/>
    <path d="M0 47.5H${width}" stroke="#dcd9ce"/>
    <path d="M44.5 0V48 M46.5 0V48" stroke="#e8a09a"/>`);
}

function check(on) {
  return `
    ${gradient("rim", "#55585a", "#999b99", "#d7d6cf")}
    ${gradient("face", ...(on ? ["#89ceff", "#318ae3", "#1555ad"] : ["#c4c3bc", "#f5f3ec", "#fffef9"]))}
    <circle cx="14" cy="15" r="12" fill="#fff"/>
    <circle cx="14" cy="14" r="12" fill="url(#rim)"/>
    <circle cx="14" cy="14" r="10.5" fill="url(#face)" stroke="${on ? "#154f90" : "#959692"}"/>
    ${on ? `<path d="M5 12a9.3 9.3 0 0 1 18 0Q14 16 5 12" fill="#fff" opacity=".21"/>
      <g fill="none" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">
        <path d="M8 14l4 4 8-9" stroke="#124c94"/>
        <path d="M8 15l4 4 8-9" stroke="white"/>
      </g>` : ""}`;
}

function star(on) {
  const outline = "M14 2l3.7 7.6 8.3 1.2-6 5.9 1.4 8.3-7.4-4-7.4 4L8 16.7l-6-5.9 8.3-1.2Z";
  return `
    ${gradient("edge", ...(on ? ["#e8a82a", "#a35907"] : ["#838380", "#c9c7bf"]))}
    ${gradient("gold", "#fff4a4", "#ffc431", "#ed8509")}
    <g stroke-linejoin="round" stroke-width="1.5" fill="none">
      <path d="${outline}" transform="translate(0 1)" stroke="#fff"/>
      <path d="${outline}" stroke="url(#edge)" fill="${on ? "url(#gold)" : "none"}"/>
    </g>
    ${on ? `<path d="M14 5l3 6 6 1Q14 16 5 12l6-1Z" fill="#fff" opacity=".4"/>
      <path d="M14 14L8 22l6-3 6 3Z" fill="#d16e00" opacity=".32"/>` : ""}`;
}

// Repeat only the bar horizontally. Each full-width sheet has a single fixed left margin.
async function launch(file, width, height, scale, bar) {
  const top = await sharp(bar).removeAlpha().raw().toBuffer();
  const row = await sharp(paper(width, scale)).removeAlpha().raw().toBuffer();
  const raw = { width: width * scale, height: height * scale, channels: 3 };
  const stride = raw.width * 3;
  const pixels = Buffer.alloc(raw.height * stride);
  const tileStride = 64 * scale * 3;
  for (let y = 0; y < 44 * scale; y++) {
    pixels.fill(top.subarray(y * tileStride, (y + 1) * tileStride), y * stride, (y + 1) * stride);
  }
  pixels.fill(row, 44 * scale * stride);
  await sharp(pixels, { raw }).png().toFile(file);
}

export async function generateIosArt(dir) {
  for (const scale of [1, 2]) {
    const suffix = scale === 2 ? "@2x" : "";
    const slice = (name) => path.join(dir, `MHT${name}${suffix}.png`);
    const bar = await texture("LeatherBar", scale).png().toBuffer();
    await sharp(bar).removeAlpha().png().toFile(slice("LeatherBar"));
    for (const name of ["LeatherTile", "LinenTile"]) {
      await texture(name, scale).png().toFile(slice(name));
    }
    await sharp(paper(64, scale)).removeAlpha().png().toFile(slice("PaperRow"));
    for (const [name, draw] of [["Check", check], ["Star", star]]) {
      for (const on of [false, true]) {
        await sharp(svg(28, 28, scale, draw(on))).png().toFile(slice(name + (on ? "On" : "Off")));
      }
    }
    await launch(path.join(dir, `Default${suffix}.png`), 320, 480, scale, bar);
    if (scale === 2) await launch(path.join(dir, "Default-568h@2x.png"), 320, 568, scale, bar);
    await launch(path.join(dir, `Default-Portrait${suffix}~ipad.png`), 768, 1004, scale, bar);
    await launch(path.join(dir, `Default-Landscape${suffix}~ipad.png`), 1024, 748, scale, bar);
  }
}
