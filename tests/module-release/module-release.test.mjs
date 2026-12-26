import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import {
  bumpFor,
  checkTitle,
  maxBump,
  nextVersion,
  parseTitle,
  touchedModules,
} from "../../.github/scripts/module-release.mjs";

const MODULES = new Set(["eks", "kms", "github-oidc"]);

test("parseTitle reads type, scope and the breaking marker", () => {
  assert.deepEqual(parseTitle("feat(eks)!: drop aws-auth"), { type: "feat", scope: "eks", breaking: true });
  assert.deepEqual(parseTitle("fix: typo"), { type: "fix", scope: undefined, breaking: false });
  assert.equal(parseTitle("Update eks"), null);
  assert.equal(parseTitle("feat(eks):missing space"), null);
});

test("bumpFor maps commit types to semver bumps", () => {
  assert.equal(bumpFor("fix(eks): x (#1)"), "patch");
  assert.equal(bumpFor("chore(deps): x"), "patch");
  assert.equal(bumpFor("feat(eks): x"), "minor");
  assert.equal(bumpFor("feat(eks)!: x"), "major");
  assert.equal(bumpFor("fix(eks): x", "details\n\nBREAKING CHANGE: input renamed"), "major");
  assert.equal(bumpFor("not conventional"), "patch");
});

test("maxBump takes the largest bump across a push", () => {
  assert.equal(maxBump(["patch", "minor", "patch"]), "minor");
  assert.equal(maxBump(["minor", "major"]), "major");
  assert.equal(maxBump([]), "patch");
});

test("nextVersion seeds at 1.0.0 and bumps semver", () => {
  assert.equal(nextVersion(null), "1.0.0");
  assert.equal(nextVersion("1.4.2", "patch"), "1.4.3");
  assert.equal(nextVersion("1.4.2", "minor"), "1.5.0");
  assert.equal(nextVersion("1.4.2", "major"), "2.0.0");
  assert.throws(() => nextVersion("1.4", "patch"));
});

test("touchedModules ignores docs and files outside modules/", () => {
  const mods = touchedModules([
    "modules/eks/main.tf",
    "modules/eks/templates/user-data.toml.tftpl",
    "modules/kms/README.md",
    "modules/github-oidc/tests/github_oidc.tftest.hcl",
    "examples/05-aws-complete/eks.tf",
  ]);
  assert.deepEqual([...mods], ["eks"]);
});

test("checkTitle does not require a module scope for test-only changes", () => {
  assert.deepEqual(checkTitle("test(ci): add suite", ["modules/eks/tests/eks.tftest.hcl"], MODULES), []);
});

test("checkTitle accepts a single-module PR scoped to that module", () => {
  assert.deepEqual(checkTitle("fix(eks): pin addons", ["modules/eks/main.tf"], MODULES), []);
});

test("checkTitle rejects a single-module PR with another scope", () => {
  assert.equal(checkTitle("fix: pin addons", ["modules/eks/main.tf"], MODULES).length, 1);
  assert.equal(checkTitle("fix(ci): pin addons", ["modules/eks/main.tf"], MODULES).length, 1);
});

test("checkTitle rejects a module scope that does not match the changed module", () => {
  assert.equal(checkTitle("fix(kms): x", ["modules/eks/main.tf"], MODULES).length, 1);
});

test("checkTitle allows a module scope when only non-module code changes", () => {
  assert.deepEqual(checkTitle("fix(eks): x", ["src/eks/index.mjs", "tests/eks/a.test.mjs"], MODULES), []);
});

test("checkTitle allows deps updates across modules", () => {
  const files = ["modules/eks/eks.tf", "modules/kms/main.tf"];
  assert.deepEqual(checkTitle("chore(deps): update terraform modules", files, MODULES), []);
  assert.deepEqual(checkTitle("chore(deps): update eks module", ["modules/eks/eks.tf"], MODULES), []);
});

test("checkTitle rejects a module scope on a multi-module PR", () => {
  const files = ["modules/eks/eks.tf", "modules/kms/main.tf"];
  assert.equal(checkTitle("feat(eks): x", files, MODULES).length, 1);
  assert.deepEqual(checkTitle("fix(policy): x", files, MODULES), []);
});

test("checkTitle ignores PRs that change no module", () => {
  assert.deepEqual(checkTitle("chore(ci): x", [".github/workflows/a.yaml"], MODULES), []);
  assert.deepEqual(checkTitle("docs: x", ["modules/eks/README.md"], MODULES), []);
});

test("checkTitle rejects a title that is not a conventional commit", () => {
  assert.equal(checkTitle("Update README", ["README.md"], MODULES).length, 1);
});

test("release covers every commit since the module's own tag, not only the last push", (t) => {
  const repo = mkdtempSync(join(tmpdir(), "module-release-"));
  t.after(() => rmSync(repo, { recursive: true, force: true }));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1" };
  const git = (...args) =>
    execFileSync("git", ["-c", "user.name=test", "-c", "user.email=test@example.com", ...args], { cwd: repo, env, encoding: "utf8" }).trim();
  const commit = (subject, file) => {
    mkdirSync(dirname(join(repo, file)), { recursive: true });
    writeFileSync(join(repo, file), subject);
    git("add", ".");
    git("commit", "-q", "-m", subject);
  };

  git("init", "-q");
  commit("feat(eks): add module", "modules/eks/main.tf");
  commit("feat(kms): add module", "modules/kms/main.tf");
  git("tag", "eks-v1.0.0");
  git("tag", "kms-v1.0.0");
  commit("feat(eks): add an input", "modules/eks/variables.tf");
  commit("docs(kms): describe the key", "modules/kms/README.md");
  const before = git("rev-parse", "HEAD");
  commit("chore(ci): change the release", "release.txt");

  const script = fileURLToPath(new URL("../../.github/scripts/module-release.mjs", import.meta.url));
  const out = execFileSync(process.execPath, [script, "release"], {
    cwd: repo,
    env: { ...env, BEFORE: before, DRY_RUN: "1" },
    encoding: "utf8",
  });
  assert.equal(out, "eks-v1.1.0 (was 1.0.0)\n");
});

test("release skips a deleted module and still tags a changed sibling", (t) => {
  const cwd = mkdtempSync(join(tmpdir(), "module-release-"));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const git = (...args) => execFileSync("git", args, { cwd, encoding: "utf8" }).trim();
  const commit = (title) => {
    git("add", "modules");
    git("-c", "user.name=Test", "-c", "user.email=test@example.org", "commit", "-qm", title);
  };
  git("init", "-q");
  for (const name of ["retired", "active"]) {
    mkdirSync(join(cwd, "modules", name), { recursive: true });
    writeFileSync(join(cwd, "modules", name, "main.tf"), "");
  }
  commit("feat: add modules");
  git("tag", "retired-v1.0.0");
  git("tag", "active-v1.0.0");
  const script = fileURLToPath(new URL("../../.github/scripts/module-release.mjs", import.meta.url));
  const release = () => execFileSync(process.execPath, [script, "release"], {
    cwd, encoding: "utf8", env: { ...process.env, BEFORE: "active-v1.0.0", DRY_RUN: "1" },
  });

  rmSync(join(cwd, "modules", "retired"), { recursive: true });
  commit("chore: retire module");
  assert.equal(release(), "");

  writeFileSync(join(cwd, "modules", "active", "main.tf"), "locals {}\n");
  commit("fix(active): update module");
  assert.equal(release(), "active-v1.0.1 (was 1.0.0)\n");
});
