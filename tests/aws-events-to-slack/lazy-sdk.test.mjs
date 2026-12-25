import { after, before, describe, it, mock } from "node:test";
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import https from "node:https";
import { registerHooks } from "node:module";

// The Lambda runtime provides the AWS SDK, so it is not installed here. Each
// @aws-sdk/client-* import resolves to a stub and is recorded, so the test can
// tell which events load the SDK.
const SDK_EXPORTS = {
  "@aws-sdk/client-rds": ["RDSClient", "DescribePendingMaintenanceActionsCommand", "DescribeDBClustersCommand", "DescribeDBInstancesCommand", "DescribeDBMajorEngineVersionsCommand"],
  "@aws-sdk/client-elasticache": [
    "ElastiCacheClient",
    "DescribeUpdateActionsCommand",
    "DescribeCacheClustersCommand",
    "DescribeReplicationGroupsCommand",
  ],
  "@aws-sdk/client-ec2": [
    "EC2Client",
    "DescribeVolumesCommand",
    "DescribeSnapshotsCommand",
    "DescribeImagesCommand",
    "DescribeInstancesCommand",
  ],
  "@aws-sdk/client-eks": ["EKSClient", "ListClustersCommand", "DescribeClusterCommand", "DescribeClusterVersionsCommand"],
  "@aws-sdk/client-acm": ["ACMClient", "ListCertificatesCommand", "DescribeCertificateCommand"],
  "@aws-sdk/client-iam": ["IAMClient", "ListUsersCommand", "ListAccessKeysCommand"],
  "@aws-sdk/client-savingsplans": ["SavingsplansClient", "DescribeSavingsPlansCommand"],
};

const loadedSdk = new Set();

function stubSource(pkg) {
  return SDK_EXPORTS[pkg]
    .map((name) => name.endsWith("Client")
      ? `export class ${name} { send() { return Promise.resolve({}); } }`
      : `export class ${name} { constructor(input) { this.input = input; } }`)
    .join("\n");
}

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier.startsWith("@aws-sdk/")) {
      loadedSdk.add(specifier);
      assert.ok(Object.hasOwn(SDK_EXPORTS, specifier), `no stub for ${specifier}`);
      return { url: `data:text/javascript,${encodeURIComponent(stubSource(specifier))}`, shortCircuit: true };
    }
    return nextResolve(specifier, context);
  },
});

const secret = await import("./secret-stub.mjs");
process.env.AWS_ACCOUNT_NAME = "example-account";
delete process.env.SLACK_CHANNEL;

const { handler } = await import("../../src/aws-events-to-slack/index.mjs");

let posted = 0;

before(() => {
  mock.method(https, "request", (_options, callback) => {
    const req = new EventEmitter();
    req.write = () => {};
    req.end = () => {
      posted += 1;
      const res = new EventEmitter();
      res.statusCode = 200;
      callback(res);
      res.emit("data", "ok");
      res.emit("end");
    };
    return req;
  });
  mock.method(console, "log", () => {});
  mock.method(console, "error", () => {});
});

after(() => mock.restoreAll());

const ALARM_EVENT = {
  Records: [{
    EventSource: "aws:sns",
    Sns: {
      TopicArn: "arn:aws:sns:eu-west-1:123456789012:example-error-alerts",
      Subject: "ALARM: example-alarm",
      Message: JSON.stringify({
        AlarmName: "example-alarm",
        NewStateValue: "ALARM",
        OldStateValue: "OK",
        NewStateReason: "Threshold Crossed",
        AlarmArn: "arn:aws:cloudwatch:eu-west-1:123456789012:alarm:example-alarm",
      }),
    },
  }],
};

const HEALTH_EVENT = {
  source: "aws.health",
  "detail-type": "AWS Health Event",
  account: "123456789012",
  region: "eu-west-1",
  detail: {
    service: "EC2",
    eventTypeCode: "AWS_EC2_OPERATIONAL_ISSUE",
    eventTypeCategory: "issue",
    startTime: "2026-09-25T10:00:00Z",
    eventDescription: [{ language: "en_US", latestDescription: "Example issue." }],
  },
};

const CLOUDTRAIL_EVENT = {
  source: "aws.iam",
  "detail-type": "AWS API Call via CloudTrail",
  account: "123456789012",
  region: "us-east-1",
  detail: {
    eventName: "CreateUser",
    eventSource: "iam.amazonaws.com",
    eventTime: "2026-09-25T10:00:00Z",
    userIdentity: { type: "IAMUser", userName: "example-admin", arn: "arn:aws:iam::123456789012:user/example-admin" },
    requestParameters: { userName: "example-user" },
  },
};

describe("AWS SDK loading", () => {
  it("caches Slack credentials and loads check clients only on schedule", async () => {
    for (const event of [ALARM_EVENT, HEALTH_EVENT, CLOUDTRAIL_EVENT]) {
      await handler(event);
    }
    assert.equal(posted, 3);
    assert.equal(secret.reads, 1);
    const now = Date.now();
    mock.method(Date, "now", () => now + 300_001);
    await handler(ALARM_EVENT);
    assert.equal(secret.reads, 2);
    assert.deepEqual([...loadedSdk], []);

    await handler({ source: "aws.events", "detail-type": "Scheduled Event" });
    assert.deepEqual([...loadedSdk].sort(), Object.keys(SDK_EXPORTS).sort());
  });
});
