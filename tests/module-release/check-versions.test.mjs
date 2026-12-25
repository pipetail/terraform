import { test } from "node:test";
import assert from "node:assert/strict";
import { checkVersions } from "../../.github/scripts/check-versions.mjs";

test("packaged Lambda changes need a new version even when the lock agrees", () => {
  const pkg = "src/aws-events-to-slack/package.json";
  const unchanged = () => '{"version":"1.0.0"}';
  for (const file of [
    "src/aws-events-to-slack/lib/handler.mjs",
    "src/aws-events-to-slack/index.js",
    "src/aws-events-to-slack/package-lock.json",
    "modules/aws-events-to-slack/main.tf",
  ]) {
    const errors = checkVersions([file], unchanged, unchanged);
    assert.equal(errors.length, 1);
    assert.ok(errors[0].includes(pkg));
    assert.deepEqual(checkVersions([file], unchanged, () => '{"version":"1.0.1"}'), []);
  }
});

test("each cloud module needs its own version bump", () => {
  const paths = ["modules/pipetail-cloud-role/main.tf", "modules/pipetail-cloud-health-ingest/main.tf"];
  const base = () => "2.0.0\n";
  const head = (file) => file === "modules/pipetail-cloud-role/VERSION" ? "2.1.0" : "2.0.0";
  const errors = checkVersions(paths, base, head);
  assert.equal(errors.length, 1);
  assert.match(errors[0], /pipetail-cloud-health-ingest\/VERSION/);
  assert.deepEqual(checkVersions(paths, base, () => "2.0.1\n"), []);
  assert.equal(checkVersions(paths, base, () => "invalid").length, 2);
  assert.equal(checkVersions(paths, base, () => "1.9.9").length, 2);
  assert.deepEqual(checkVersions(paths, () => "2.9.0", () => "2.10.0"), []);
});

test("unreleased files and automatic releases do not need a manual bump", () => {
  const files = [
    "modules/eks/main.tf",
    "modules/pipetail-cloud-role/README.md",
    "modules/pipetail-cloud-health-ingest/tests/module.tftest.hcl",
    "modules/aws-events-to-slack/tests/setup.tf",
    "src/aws-events-to-slack/README.md",
  ];
  assert.deepEqual(checkVersions(files, assert.fail, assert.fail), []);
});
