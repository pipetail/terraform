import { test } from "node:test";
import assert from "node:assert/strict";
import { releaseNotes } from "../../.github/scripts/module-release.mjs";

test("patch releases retain the upgrade steps for their major and the changelog", () => {
  const notes = releaseNotes("eks", "2.0.1", "- fix(eks): update dependency");
  assert.match(notes, /^- fix\(eks\): update dependency/);
  assert.match(notes, /endpoint_public_access_cidrs/);
  assert.match(notes, /blob\/eks-v2\.0\.1\/modules\/eks\/README.md/);
  assert.doesNotMatch(notes, /lambda_version/);
});

test("dedicated releases use the same upgrade guides", () => {
  assert.match(releaseNotes("aws-events-to-slack", "2.1.0", "Lambda package"), /lambda_version/);
  assert.match(releaseNotes("pipetail-cloud-role", "2.8.1", "Role"), /alerting_log_group/);
  assert.match(releaseNotes("pipetail-cloud-health-ingest", "2.0.1", "Health"), /set_key_command/);
});

test("a different major never inherits older upgrade instructions", () => {
  const notes = releaseNotes("eks", "3.0.0", "Major release");
  assert.doesNotMatch(notes, /endpoint_public_access_cidrs|Upgrading/);
  assert.match(notes, /blob\/eks-v3\.0\.0\/modules\/eks\/README.md/);
});
