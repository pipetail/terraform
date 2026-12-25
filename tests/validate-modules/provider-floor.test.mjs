import { test } from "node:test";
import assert from "node:assert/strict";
import { pinProviderFloors } from "../../.github/scripts/validate-modules.mjs";

test("pin every provider without changing Terraform, aliases or upper bounds", () => {
  const versions = `terraform {
  required_version = ">= 1.0.0"
  required_providers {
    aws = {
      source = "hashicorp/aws"
      version = ">= 4.0, < 7.0.0"
      configuration_aliases = [aws.replica]
    }
    http = {
      source = "hashicorp/http"
      version = ">=3.1.2"
    }
  }
}`;
  assert.equal(pinProviderFloors(versions), versions.replace(">= 4.0", "= 4.0.0").replace(">=3.1.2", "= 3.1.2"));
});

test("fail instead of silently installing latest when a floor is missing", () => {
  for (const constraint of ["", 'version = "~> 5.0"', 'version = ">= 5.0.0-beta"']) {
    assert.throws(() => pinProviderFloors(`terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
      ${constraint}
    }
  }
}`), /lower bound/);
  }
});
