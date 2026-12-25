import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { test } from "node:test";

// terraform-module-versions.yaml runs this directory before Terraform is installed.
test("README module calls", { skip: !process.env.VALIDATE_READMES }, async (t) => {
  const root = mkdtempSync(join(tmpdir(), "readme-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const cache = join(root, "providers");
  mkdirSync(cache);

  for (const dir of [".", ...readdirSync("modules").map((name) => join("modules", name))]) {
    const file = join(dir, "README.md");
    const blocks = readFileSync(file, "utf8").matchAll(/^```(?:hcl|terraform)\n([\s\S]*?)^```$/gm);
    let calls = 0;
    for (const [, code] of blocks) {
      if (!/^\s*module\s+"/m.test(code)) continue;
      await t.test(`${file} example ${++calls}`, () => {
        const cwd = mkdtempSync(join(root, "example-"));
        // The published tag lacks inputs introduced in the same PR as the example.
        const source = /"github\.com\/pipetail\/terraform\/\/(modules\/[\w-]+)\?ref=[^"]+"/g;
        const config = code.replace(source, (_, path) => {
          if (dir !== ".") assert.equal(path, dir);
          return JSON.stringify(resolve(path));
        });
        assert.notEqual(config, code, "Expected a pinned module source");
        if (dir === "modules/wireguard-ec2") {
          const template = "wireguard-user-data.sh.tftpl";
          copyFileSync(join("examples/04-aws-wireguard-vpn", template), join(cwd, template));
        }
        writeFileSync(join(cwd, "main.tf"), config);
        for (const args of [["init", "-backend=false", "-input=false"], ["validate"]]) {
          execFileSync("terraform", [...args, "-no-color"], {
            cwd,
            env: { ...process.env, TF_PLUGIN_CACHE_DIR: cache },
          });
        }
      });
    }
    assert.ok(calls, `No module example in ${file}`);
  }
});
