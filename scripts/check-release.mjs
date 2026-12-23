import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";

const SEMVER_RE = /^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/;

export const LOCKSTEP_JSON_FILES = [
  "package.json",
  "packages/core/package.json",
  "apps/desktop/package.json",
  "apps/desktop/src-tauri/tauri.conf.json",
  "apps/mobile/package.json",
  "apps/agent-bridge/package.json",
  "apps/ubuntu-touch/click/manifest.json",
];

export function normalizeTagVersion(raw) {
  return String(raw ?? "")
    .trim()
    .replace(/^v/, "");
}

export function isValidSemver(version) {
  return SEMVER_RE.test(version);
}

export function isPrereleaseVersion(raw) {
  const version = normalizeTagVersion(raw);
  return isValidSemver(version) && version.includes("-");
}

// Shared with bump-version: capture the prefix and only the version value.
const cargoToml = /(^[ \t]*\[package\][^\n]*\n(?:(?![ \t]*\[)[^\n]*\n)*?[ \t]*version\s*=\s*")([^"\r\n]+)(?=")/m;
const mobileConfig = /(version:\s*")([^"]+)(?=")/;

function cargoLock(packageName) {
  const escaped = packageName.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  return new RegExp(
    `(\\[\\[package\\]\\]\\r?\\nname\\s*=\\s*"${escaped}"\\r?\\nversion\\s*=\\s*")([^"\\r\\n]+)(?=")`,
  );
}

export const LOCKSTEP_TEXT_FIELDS = [
  { path: "apps/desktop/src-tauri/Cargo.toml", pattern: cargoToml },
  { path: "apps/desktop/src-tauri/Cargo.lock", pattern: cargoLock("macrohard-todo") },
  { path: "apps/mobile/app.config.ts", pattern: mobileConfig },
  { path: "apps/ubuntu-touch/Cargo.toml", pattern: cargoToml },
  { path: "apps/ubuntu-touch/Cargo.lock", pattern: cargoLock("macrohard-todo-ut"), optional: true },
  { path: "apps/ios6/control", pattern: /(^Version:[ \t]*)(\S+)(?=[ \t]*$)/m },
  ...["CFBundleVersion", "CFBundleShortVersionString"].map((key) => ({
    path: "apps/ios6/Resources/Info.plist",
    key,
    pattern: new RegExp(`(<key>${key}</key>\\s*<string>)([^<]+)(?=</string>)`),
  })),
];

export function parseCargoTomlVersion(tomlText) {
  return tomlText.match(cargoToml)?.[2] ?? null;
}

export function parseCargoLockVersion(lockText, packageName = "macrohard-todo") {
  return lockText.match(cargoLock(packageName))?.[2] ?? null;
}

export function parseMobileAppConfigVersion(tsText) {
  return tsText.match(mobileConfig)?.[2] ?? null;
}

/**
 * Extract the Markdown body for `## [X.Y.Z] - YYYY-MM-DD` from CHANGELOG.md.
 * Returns `null` if the version heading is not found.
 */
export function extractChangelogSection(changelogText, rawVersion) {
  const version = normalizeTagVersion(rawVersion);
  const escaped = version.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const headingRe = new RegExp(
    `^##\\s+\\[${escaped}\\](?:\\s+-\\s+\\d{4}-\\d{2}-\\d{2})?\\s*$`,
    "m",
  );
  const match = headingRe.exec(changelogText);
  if (!match) return null;

  const afterHeading = changelogText.slice(match.index + match[0].length);
  const nextHeading = afterHeading.search(/^##\s+\[/m);
  const body = (
    nextHeading === -1 ? afterHeading : afterHeading.slice(0, nextHeading)
  ).trim();
  return body;
}

export function checkVersionConsistency(rootDir, expectedTag) {
  const versions = new Map();
  const errors = [];

  for (const rel of LOCKSTEP_JSON_FILES) {
    try {
      const parsed = JSON.parse(readFileSync(resolve(rootDir, rel), "utf8"));
      versions.set(rel, parsed.version ?? null);
    } catch (err) {
      errors.push(`Failed to read ${rel}: ${err.message}`);
    }
  }

  for (const { path, pattern, key, optional } of LOCKSTEP_TEXT_FIELDS) {
    try {
      const raw = readFileSync(resolve(rootDir, path), "utf8");
      versions.set(key ? `${path}:${key}` : path, raw.match(pattern)?.[2] ?? null);
    } catch (err) {
      if (optional && err.code === "ENOENT") continue;
      errors.push(`Failed to read ${path}: ${err.message}`);
    }
  }

  const rootVersion = versions.get("package.json");
  if (!rootVersion || !isValidSemver(rootVersion)) {
    errors.push(`Root package.json version is invalid: "${rootVersion}"`);
  }

  for (const [file, ver] of versions.entries()) {
    if (!ver) {
      errors.push(`Missing version in ${file}`);
    } else if (rootVersion && ver !== rootVersion) {
      errors.push(
        `Version mismatch in ${file}: found "${ver}", expected "${rootVersion}"`,
      );
    }
  }

  const targetVersion = expectedTag
    ? normalizeTagVersion(expectedTag)
    : rootVersion;

  if (expectedTag) {
    if (!isValidSemver(targetVersion)) {
      errors.push(`Invalid release tag "${expectedTag}" (expected vMAJOR.MINOR.PATCH[-pre])`);
    } else if (rootVersion && targetVersion !== rootVersion) {
      errors.push(
        `Tag version "${targetVersion}" does not match workspace version "${rootVersion}". Run \`npm run bump ${targetVersion}\` first.`,
      );
    }
  }

  let changelogBody = null;
  try {
    const changelog = readFileSync(resolve(rootDir, "CHANGELOG.md"), "utf8");
    if (targetVersion) {
      changelogBody = extractChangelogSection(changelog, targetVersion);
      if (changelogBody === null) {
        errors.push(
          `CHANGELOG.md is missing a "## [${targetVersion}] - YYYY-MM-DD" section`,
        );
      } else if (changelogBody.length === 0) {
        errors.push(`CHANGELOG.md section for [${targetVersion}] is empty`);
      }
    }
  } catch (err) {
    errors.push(`Failed to read CHANGELOG.md: ${err.message}`);
  }

  return {
    ok: errors.length === 0,
    version: rootVersion,
    prerelease: targetVersion ? isPrereleaseVersion(targetVersion) : false,
    versions: Object.fromEntries(versions),
    changelogBody,
    errors,
  };
}

function main() {
  const args = process.argv.slice(2);
  const rootDir = resolve(import.meta.dirname, "..");

  const getFlagValue = (name) => {
    const idx = args.indexOf(name);
    return idx >= 0 ? args[idx + 1] : undefined;
  };

  const extractTarget = getFlagValue("--extract-notes");
  if (extractTarget) {
    const changelog = readFileSync(resolve(rootDir, "CHANGELOG.md"), "utf8");
    const section = extractChangelogSection(changelog, extractTarget);
    if (!section) {
      console.error(
        `CHANGELOG.md has no non-empty section for version ${normalizeTagVersion(extractTarget)}`,
      );
      process.exit(1);
    }
    process.stdout.write(`${section}\n`);
    return;
  }

  const preTarget = getFlagValue("--is-prerelease");
  if (preTarget) {
    process.stdout.write(`${isPrereleaseVersion(preTarget)}\n`);
    return;
  }

  const tag = getFlagValue("--tag");
  const result = checkVersionConsistency(rootDir, tag);
  if (!result.ok) {
    console.error("Release consistency check failed:");
    for (const err of result.errors) {
      console.error(`  - ${err}`);
    }
    process.exit(1);
  }

  console.log(
    `Release consistency OK: v${result.version} (${Object.keys(result.versions).length} version fields + CHANGELOG.md verified, prerelease=${result.prerelease})`,
  );
}

const isEntrypoint =
  process.argv[1] &&
  import.meta.url === pathToFileURL(resolve(process.argv[1])).href;

if (isEntrypoint) {
  main();
}
