import { after, before, beforeEach, describe, it, mock } from "node:test";
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import https from "node:https";

await import("./secret-stub.mjs");
process.env.AWS_ACCOUNT_NAME = "example-account";
delete process.env.SLACK_CHANNEL;

const { handler } = await import("../../src/aws-events-to-slack/index.mjs");

const RESOURCE = "arn:aws:rds:eu-west-1:123456789012:db:example-db";

let posted;

before(() => {
  mock.method(https, "request", (_options, callback) => {
    const req = new EventEmitter();
    let body = "";
    req.write = (chunk) => {
      body += chunk;
    };
    req.end = () => {
      posted.push(JSON.parse(body));
      const res = new EventEmitter();
      res.statusCode = 200;
      callback(res);
      res.emit("data", "ok");
      res.emit("end");
    };
    return req;
  });
  mock.method(console, "log", () => {});
});

after(() => mock.restoreAll());

beforeEach(() => {
  posted = [];
});

function backupEvent(detailType, detail) {
  return {
    source: "aws.backup",
    "detail-type": detailType,
    account: "123456789012",
    region: "eu-west-1",
    time: "2030-01-07T09:00:00Z",
    detail: { resourceArn: RESOURCE, ...detail },
  };
}

describe("AWS Backup failures", () => {
  it("names the resource, the vault and the reason of a failed backup job", async () => {
    await handler(backupEvent("Backup Job State Change", {
      backupJobId: "job-1",
      backupVaultArn: "arn:aws:backup:eu-west-1:123456789012:backup-vault:example-vault",
      state: "FAILED",
      statusMessage: "\"Backup job failed because the instance is in a maintenance window.\"",
    }));

    assert.equal(posted.length, 1);
    const [card] = posted[0].attachments;
    assert.equal(card.color, "danger");
    assert.equal(card.fallback, `:x: AWS Backup: backup job failed for ${RESOURCE}`);
    const text = card.blocks[0].text.text;
    assert.match(text, /\*Vault:\* example-vault\n/);
    assert.match(text, /\*Job:\* job-1\n/);
    assert.match(text, /\*Reason:\* Backup job failed because the instance is in a maintenance window\.\n/);
  });

  it("names the destination vault of an expired copy job", async () => {
    await handler(backupEvent("Copy Job State Change", {
      copyJobId: "copy-1",
      sourceBackupVaultArn: "arn:aws:backup:eu-west-1:123456789012:backup-vault:source",
      destinationBackupVaultArn: "arn:aws:backup:eu-central-1:123456789012:backup-vault:destination",
      state: "EXPIRED",
    }));

    const text = posted[0].attachments[0].blocks[0].text.text;
    assert.match(text, /copy job expired\*/);
    assert.match(text, /\*Vault:\* destination\n/);
    assert.match(text, /\*Reason:\* AWS gave no reason\n/);
  });

  it("keeps the account when the reason is longer than a Slack block", async () => {
    await handler(backupEvent("Backup Job State Change", { state: "FAILED", statusMessage: "x".repeat(5000) }));

    const text = posted[0].attachments[0].blocks[0].text.text;
    assert.ok(text.length <= 3000);
    assert.ok(text.endsWith("Account: example-account"));
  });

  it("leaves CloudTrail events of AWS Backup calls to the CloudTrail handler", async () => {
    await handler(backupEvent("AWS API Call via CloudTrail", {
      eventName: "DeleteRecoveryPoint",
      userIdentity: { type: "IAMUser", userName: "example-admin" },
    }));

    assert.equal(posted.length, 1);
    assert.match(posted[0].attachments[0].fallback, /CloudTrail: DeleteRecoveryPoint by example-admin/);
  });

  it("ignores other AWS Backup events", async () => {
    await handler(backupEvent("Recovery Point State Change", { status: "COMPLETED" }));

    assert.equal(posted.length, 0);
  });
});
