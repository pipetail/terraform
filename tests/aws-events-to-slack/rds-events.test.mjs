import { after, before, beforeEach, describe, it, mock } from "node:test";
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import https from "node:https";

await import("./secret-stub.mjs");
process.env.AWS_ACCOUNT_NAME = "example-account";
delete process.env.SLACK_CHANNEL;

const { handleSnsEvent } = await import("../../src/aws-events-to-slack/lib/handlers/sns.mjs");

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

async function colorOf(message) {
  await handleSnsEvent({
    Records: [{
      Sns: {
        TopicArn: "arn:aws:sns:eu-west-1:123456789012:example-db-monitoring",
        Message: JSON.stringify({
          "Event Source": "db-instance",
          "Event Time": "2030-01-07 09:00:00.000",
          "Source ID": "example-db",
          "Source ARN": "arn:aws:rds:eu-west-1:123456789012:db:example-db",
          "Event Message": message,
        }),
      },
    }],
  });
  return posted.at(-1).attachments[0].color;
}

// Texts of https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_Events.Messages.html
const STORAGE_TROUBLE = [
  "Allocated storage has been exhausted. Allocate additional storage to resolve.",
  "The free storage capacity for DB instance: example-db is low at 8% of the provisioned storage.",
  "DB instance has reached the storage-full threshold, and the database has been shut down.",
  "Storage autoscaling is unable to scale the storage for the reason: example.",
  "Storage autoscaling has triggered a pending scale storage task that will reach or exceed the maximum storage threshold.",
];

describe("RDS storage events", () => {
  for (const message of STORAGE_TROUBLE) {
    it(`is red for "${message.slice(0, 50)}"`, async () => {
      assert.equal(await colorOf(message), "danger");
    });
  }

  it("is not red for a finished storage change", async () => {
    assert.notEqual(await colorOf("Finished applying modification to allocated storage."), "danger");
  });
});
