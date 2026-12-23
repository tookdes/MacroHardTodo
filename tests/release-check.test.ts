import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, resolve } from "node:path";
import { describe, expect, it, onTestFinished } from "vitest";
import { checkMobileReact } from "../scripts/check-mobile-react.mjs";
import {
  checkVersionConsistency,
  extractChangelogSection,
  isPrereleaseVersion,
  LOCKSTEP_JSON_FILES,
  parseCargoLockVersion,
  parseCargoTomlVersion,
  parseMobileAppConfigVersion,
} from "../scripts/check-release.mjs";

const rootDir = resolve(__dirname, "..");
const plist = "apps/ios6/Resources/Info.plist";
const utLock = "apps/ubuntu-touch/Cargo.lock";

function releaseFixture() {
  const dir = mkdtempSync(resolve(tmpdir(), "mht-release-"));
  onTestFinished(() => rmSync(dir, { recursive: true, force: true }));
  function put(path: string, text: string) {
    const file = resolve(dir, path);
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, text);
  }
  for (const path of LOCKSTEP_JSON_FILES) put(path, '{"version":"1.2.3"}');
  for (const [base, name] of [
    ["apps/desktop/src-tauri", "macrohard-todo"],
    ["apps/ubuntu-touch", "macrohard-todo-ut"],
  ]) {
    const pkg = `name = "${name}"\r\nversion = "1.2.3"\r\n`;
    put(`${base}/Cargo.toml`, `[package]\r\n${pkg}[dependencies.foo]\r\nversion = "8.8.8"`);
    put(`${base}/Cargo.lock`, `version = 4\r\n[[package]]\r\nname = "foo"\r\nversion = "8.8.8"\r\n[[package]]\r\n${pkg}`);
  }
  put("apps/mobile/app.config.ts", 'export default { version: "1.2.3" };');
  put("apps/ios6/control", "Package: com.macrohardtodo.ios6\r\nVersion: 1.2.3\r\n");
  put(plist, "<dict><key>CFBundleVersion</key>\n<string>1.2.3</string>" +
    "<key>CFBundleShortVersionString</key><string>1.2.3</string></dict>");
  put("CHANGELOG.md", "## [2.0.0-rc.1]\nNext release\n## [1.2.3]\nCurrent release\n");
  mkdirSync(resolve(dir, "scripts"));
  for (const script of ["scripts/bump-version.mjs", "scripts/check-release.mjs"]) {
    copyFileSync(resolve(rootDir, script), resolve(dir, script));
  }
  const bump = () => execFileSync(process.execPath, ["scripts/bump-version.mjs", "v2.0.0-rc.1"], { cwd: dir, stdio: "pipe" });
  return { dir, put, bump };
}

describe("release consistency & changelog tooling", () => {
  it("detects mixed desktop and mobile React runtimes in a release source map", () => {
    const mobile = "apps/mobile/node_modules/react/cjs/react.production.js";
    expect(checkMobileReact([mobile, "react/cjs/react-jsx-runtime.production.js"])).toBe(mobile);
    expect(() => checkMobileReact([mobile, "node_modules\\react\\cjs\\react.production.min.js"]))
      .toThrow("found 2");
    expect(() => checkMobileReact([])).toThrow("found 0");
  });

  it("verifies all workspace manifests, Cargo.lock, and CHANGELOG.md stay in lockstep", () => {
    const result = checkVersionConsistency(rootDir);
    expect(result.errors).toEqual([]);
    expect(result.ok).toBe(true);
    expect(result.version).toMatch(/^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/);
    expect(Object.keys(result.versions)).toHaveLength(15);
    expect(result.changelogBody).toBeTruthy();
  });

  it.each([
    ["apps/ubuntu-touch/click/manifest.json", "version", 0],
    ["apps/ubuntu-touch/Cargo.toml", "version", 0],
    [utLock, "version", 0],
    ["apps/ios6/control", "Version", 0],
    [plist, "CFBundleVersion", 0],
    [plist, "CFBundleShortVersionString", 1],
  ] as const)("detects drift in %s %s", (path, key, index) => {
    const { dir, put } = releaseFixture();
    const text = readFileSync(resolve(dir, path), "utf8");
    let occurrence = 0;
    put(path, text.replace(/1\.2\.3/g, (value) => occurrence++ === index ? "9.9.9" : value));
    const { errors } = checkVersionConsistency(dir);
    expect(errors).toHaveLength(1);
    expect(errors[0]).toContain(`Version mismatch in ${path}`);
    if (path === plist) expect(errors[0]).toContain(key);
  });

  it.each([true, false])("bumps a temporary workspace (UT lock present: %s)", (withLock) => {
    const { dir, bump } = releaseFixture();
    if (!withLock) rmSync(resolve(dir, utLock));
    expect(checkVersionConsistency(dir).errors).toEqual([]);
    bump();
    const result = checkVersionConsistency(dir, "v2.0.0-rc.1");
    expect(result.errors).toEqual([]);
    expect(Object.keys(result.versions)).toHaveLength(withLock ? 15 : 14);
    expect(readFileSync(resolve(dir, "apps/ubuntu-touch/Cargo.toml"), "utf8")).toContain('version = "8.8.8"');
    if (withLock) expect(readFileSync(resolve(dir, utLock), "utf8")).toContain('version = "8.8.8"');
  });

  it("bumps only the top-level Click version even if a hook has the same version", () => {
    const { dir, put, bump } = releaseFixture();
    const path = "apps/ubuntu-touch/click/manifest.json";
    put(path, '{"hooks":{"app":{"version":"1.2.3"}},"version":"1.2.3"}');
    bump();
    expect(JSON.parse(readFileSync(resolve(dir, path), "utf8"))).toEqual({
      hooks: { app: { version: "1.2.3" } }, version: "2.0.0-rc.1",
    });
  });

  it("rejects a missing Click version before changing any manifest", () => {
    const { dir, put, bump } = releaseFixture();
    put("apps/ubuntu-touch/click/manifest.json", '{"hooks":{"app":{"version":"1.2.3"}}}');
    expect(bump).toThrow(/Missing version in apps\/ubuntu-touch\/click\/manifest.json/);
    expect(JSON.parse(readFileSync(resolve(dir, "package.json"), "utf8")).version).toBe("1.2.3");
  });

  it("rejects a mismatched release tag", () => {
    const result = checkVersionConsistency(rootDir, "v99.99.99");
    expect(result.ok).toBe(false);
    expect(result.errors.some((e) => e.includes("does not match workspace version"))).toBe(
      true,
    );
  });

  it("detects prerelease tags accurately", () => {
    expect(isPrereleaseVersion("v0.3.0-beta.1")).toBe(true);
    expect(isPrereleaseVersion("0.3.0-rc.2")).toBe(true);
    expect(isPrereleaseVersion("v0.2.2")).toBe(false);
    expect(isPrereleaseVersion("invalid")).toBe(false);
  });

  it("parses Cargo.toml, Cargo.lock, and mobile app.config.ts versions", () => {
    expect(
      parseCargoTomlVersion('[package]\nname = "macrohard-todo"\nversion = "1.2.3"\n[dependencies]\nfoo = "0.1"'),
    ).toBe("1.2.3");
    expect(
      parseCargoLockVersion('[[package]]\nname = "other"\nversion = "9.9.9"\n\n[[package]]\nname = "macrohard-todo"\nversion = "1.2.3"\n'),
    ).toBe("1.2.3");
    expect(parseMobileAppConfigVersion('export default { name: "App", version: "1.2.3" };')).toBe(
      "1.2.3",
    );
  });

  it("extracts the exact CHANGELOG section body without leaking adjacent versions", () => {
    const sample = [
      "# Changelog",
      "",
      "## [0.2.2] - 2026-12-03",
      "",
      "Hotfix summary.",
      "",
      "### Fixed",
      "- Fix crash",
      "",
      "## [0.2.1] - 2026-12-02",
      "",
      "Older release.",
    ].join("\n");

    const body = extractChangelogSection(sample, "v0.2.2");
    expect(body).toContain("Hotfix summary.");
    expect(body).toContain("- Fix crash");
    expect(body).not.toContain("Older release.");
    expect(extractChangelogSection(sample, "v0.9.9")).toBeNull();
  });
});
