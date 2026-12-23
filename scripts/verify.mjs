import { spawnSync } from "node:child_process";
import { resolve } from "node:path";

const rootDir = resolve(import.meta.dirname, "..");
const args = new Set(process.argv.slice(2));
const skipRust = args.has("--skip-rust");
const skipMobile = args.has("--skip-mobile");
const withCoverage = args.has("--coverage");
const isWin = process.platform === "win32";

function runStep(label, cmd, cmdArgs) {
  console.log(`\n==> ${label}`);
  const result = spawnSync(cmd, cmdArgs, {
    cwd: rootDir,
    stdio: "inherit",
    shell: isWin,
  });
  if (result.status !== 0) {
    console.error(`\nFAILED: ${label} (exit code ${result.status ?? 1})`);
    process.exit(result.status ?? 1);
  }
}

runStep("Release version & CHANGELOG consistency", "node", [
  "scripts/check-release.mjs",
]);
runStep("TypeScript check (core isolation)", "npx", [
  "tsc",
  "--noEmit",
  "-p",
  "packages/core/tsconfig.json",
]);
runStep("TypeScript check (desktop / root)", "npx", ["tsc", "--noEmit"]);
runStep("TypeScript check (agent-bridge)", "npm", ["run", "agent:typecheck"]);

if (!skipMobile) {
  runStep("TypeScript check (mobile)", "npm", ["run", "mobile:typecheck"]);
}

runStep(
  withCoverage
    ? "Vitest full suite with coverage"
    : "Vitest full suite (core, desktop, assets, agent-bridge)",
  "npm",
  ["run", withCoverage ? "test:coverage" : "test"],
);

if (withCoverage) {
  runStep("Coverage summary", "node", ["scripts/coverage-summary.mjs"]);
}

runStep("Frontend build", "npm", ["run", "build"]);
runStep("Agent bridge build", "npm", ["run", "agent:build"]);

runStep("Ubuntu Touch QML bridge", "node", [
  "--test",
  "apps/ubuntu-touch/tests/api_js.test.cjs",
  "apps/ubuntu-touch/tests/forms.test.cjs",
]);

if (!skipRust) {
  const hasRustfmt =
    spawnSync("cargo", ["fmt", "--version"], {
      cwd: rootDir,
      stdio: "ignore",
      shell: isWin,
    }).status === 0;
  if (hasRustfmt) {
    runStep("Rust format check", "cargo", [
      "fmt",
      "--manifest-path",
      "apps/desktop/src-tauri/Cargo.toml",
      "--check",
    ]);
  } else {
    console.log(
      "\n==> Rust format check (skipped: rustfmt component not installed)",
    );
  }
  const ubuntuManifest = "apps/ubuntu-touch/Cargo.toml";
  if (hasRustfmt) {
    runStep("Ubuntu Touch Rust format check", "cargo", [
      "fmt", "--manifest-path", ubuntuManifest, "--check",
    ]);
  }
  for (const action of ["check", "test"]) {
    runStep(`Ubuntu Touch Rust ${action}`, "cargo", [
      action, "--release", "--locked", "--manifest-path", ubuntuManifest,
    ]);
  }
  runStep("Rust check", "cargo", [
    "check",
    "--release",
    "--manifest-path",
    "apps/desktop/src-tauri/Cargo.toml",
  ]);
  runStep("Rust unit tests", "cargo", [
    "test",
    "--release",
    "--manifest-path",
    "apps/desktop/src-tauri/Cargo.toml",
    "--lib",
  ]);
}

console.log("\nAll verification checks passed.");
