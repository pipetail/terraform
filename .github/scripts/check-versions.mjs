import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { SELF_RELEASED } from "./module-release.mjs";

const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;

export function checkVersions(files, readBase, readHead) {
  const errors = [];
  for (const mod of SELF_RELEASED) {
    const lambda = mod === "aws-events-to-slack";
    const changed = files.some((path) => {
      if (lambda && path.startsWith(`src/${mod}/`)) return /\.(mjs|js|json)$/.test(path);
      if (lambda && path.startsWith(`modules/${mod}/tests/`)) return false;
      return path.startsWith(`modules/${mod}/`) && path.endsWith(".tf");
    });
    if (!changed) continue;

    const file = lambda ? `src/${mod}/package.json` : `modules/${mod}/VERSION`;
    const version = (raw) => (lambda ? JSON.parse(raw).version : raw.trim());
    const previous = version(readBase(file));
    const current = version(readHead(file));
    if (typeof current !== "string" || !SEMVER.test(current) || current.localeCompare(previous, "en", { numeric: true }) <= 0) {
      errors.push(`Bump ${file} from ${previous} to a higher X.Y.Z version to release ${mod}.`);
    }
  }
  return errors;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const base = process.env.BASE;
  if (!base) throw new Error("BASE (a git revision to diff against) is required");
  const git = (...args) => execFileSync("git", args, { encoding: "utf8" }).trim();
  const files = git("diff", "--no-renames", "--name-only", base, "HEAD").split("\n");
  const readAt = (ref) => (file) => git("show", `${ref}:${file}`);
  const errors = checkVersions(files, readAt(base), readAt("HEAD"));
  for (const error of errors) console.log(`::error::${error}`);
  if (errors.length) process.exitCode = 1;
}
