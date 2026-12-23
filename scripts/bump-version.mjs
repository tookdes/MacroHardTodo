import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import {
  isValidSemver,
  LOCKSTEP_JSON_FILES,
  LOCKSTEP_TEXT_FIELDS,
  normalizeTagVersion,
} from "./check-release.mjs";

const next = normalizeTagVersion(process.argv[2]);
if (!isValidSemver(next)) {
  console.error("Usage: npm run bump <semver>  (e.g. npm run bump 0.2.0)");
  process.exit(1);
}

const root = resolve(import.meta.dirname, "..");
// Prepare every field before writing so a missing field cannot leave a partial bump.
const updates = new Map();
for (const path of LOCKSTEP_JSON_FILES) {
  const raw = readFileSync(resolve(root, path), "utf8");
  const { version } = JSON.parse(raw);
  if (typeof version !== "string" || !version) throw new Error(`Missing version in ${path}`);
  // Preserve formatting, but never bump a nested version before the root field.
  if (version === next) {
    updates.set(path, raw);
    continue;
  }
  for (const match of raw.matchAll(/"version"\s*:\s*"([^"]+)"/g)) {
    if (match[1] !== version) continue;
    const end = match.index + match[0].length - 1;
    const updated = raw.slice(0, end - version.length) + next + raw.slice(end);
    if (JSON.parse(updated).version === next) {
      updates.set(path, updated);
      break;
    }
  }
  if (!updates.has(path)) throw new Error(`Cannot update version in ${path}`);
}
for (const { path, pattern, optional, key } of LOCKSTEP_TEXT_FIELDS) {
  let raw = updates.get(path);
  if (raw === undefined) {
    try {
      raw = readFileSync(resolve(root, path), "utf8");
    } catch (err) {
      if (optional && err.code === "ENOENT") continue;
      throw err;
    }
  }
  if (!pattern.test(raw)) {
    throw new Error(`Missing ${key ?? "version"} in ${path}`);
  }
  updates.set(path, raw.replace(pattern, (_, prefix) => prefix + next));
}

for (const [path, updated] of updates) {
  writeFileSync(resolve(root, path), updated, "utf8");
  console.log(`Updated ${path} -> ${next}`);
}

console.log(`\nNext steps:`);
console.log(`  1. Verify both Cargo.lock files with cargo check --release --locked for each manifest`);
console.log(`  2. Update CHANGELOG.md for v${next}`);
console.log(`  3. Verify lockstep & changelog: npm run check:release -- --tag v${next}`);
console.log(`  4. git add ${[...updates.keys(), "CHANGELOG.md"].join(" ")}`);
console.log(`  5. git commit -m "chore(release): v${next}"`);
console.log(`  6. git tag v${next} && git push origin master --tags`);
