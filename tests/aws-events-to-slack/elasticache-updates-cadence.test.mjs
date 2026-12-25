import { after, before, beforeEach, describe, it, mock } from "node:test";
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import https from "node:https";
import { registerHooks } from "node:module";

// The Lambda runtime provides the AWS SDK, so it is not installed here. Each
// @aws-sdk/client-* import resolves to a stub whose send() calls __fakeAwsSend.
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

function stubSource(pkg) {
  return SDK_EXPORTS[pkg]
    .map((name) => name.endsWith("Client")
      ? `export class ${name} { constructor(config) { this.region = config?.region; } ` +
        `send(command) { return globalThis.__fakeAwsSend(this.region, command.constructor.name, command.input); } }`
      : `export class ${name} { constructor(input) { this.input = input; } }`)
    .join("\n");
}

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (Object.hasOwn(SDK_EXPORTS, specifier)) {
      return { url: `data:text/javascript,${encodeURIComponent(stubSource(specifier))}`, shortCircuit: true };
    }
    return nextResolve(specifier, context);
  },
});

// config.mjs reads the environment once at import time, so it has to be set
// before the handler is loaded.
await import("./secret-stub.mjs");
process.env.AWS_ACCOUNT_NAME = "example-account";
process.env.AWS_REGIONS = "eu-west-1";
delete process.env.SLACK_CHANNEL;
delete process.env.ELASTICACHE_UPDATE_URGENT_DAYS;

const { handleScheduledCheck } = await import("../../src/aws-events-to-slack/lib/handlers/scheduled.mjs");

const MONDAY = new Date("2030-01-07T09:00:00Z");
const TUESDAY = new Date("2030-01-08T09:00:00Z");

const CACHES = ["later-cache", "soon-cache", "overdue-cache", "undated-cache"];

function updateAction(groupId, applyBy) {
  return {
    ReplicationGroupId: groupId,
    Engine: "valkey",
    UpdateActionStatus: "not-applied",
    ServiceUpdateName: "elasticache-20291201-001",
    ServiceUpdateSeverity: "important",
    ...(applyBy ? { ServiceUpdateRecommendedApplyByDate: new Date(applyBy) } : {}),
  };
}

// Relative to TUESDAY: 30 days out, 10 days out, 3 days past, no date.
const LATER = updateAction("later-cache", "2030-02-07T00:00:00Z");
const SOON = updateAction("soon-cache", "2030-01-18T00:00:00Z");
const OVERDUE = updateAction("overdue-cache", "2030-01-05T00:00:00Z");
const UNDATED = updateAction("undated-cache");

let updateActions;
let posted;

globalThis.__fakeAwsSend = async (_region, commandName) => {
  switch (commandName) {
    case "DescribeCacheClustersCommand":
      return { CacheClusters: CACHES.map((id) => ({ CacheClusterId: `${id}-001`, ReplicationGroupId: id, Engine: "valkey" })) };
    case "DescribeReplicationGroupsCommand":
      return { ReplicationGroups: CACHES.map((id) => ({ ReplicationGroupId: id, MemberClusters: [`${id}-001`] })) };
    case "DescribeUpdateActionsCommand":
      return { UpdateActions: updateActions };
    default:
      return {};
  }
};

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
  mock.method(console, "error", () => {});
});

after(() => mock.restoreAll());

beforeEach(() => {
  posted = [];
});

async function runOn(day) {
  mock.timers.enable({ apis: ["Date"], now: day });
  try {
    return await handleScheduledCheck();
  } finally {
    mock.timers.reset();
  }
}

function elasticacheReports() {
  return posted.filter((m) => m.text.startsWith(":calendar: ElastiCache Pending Updates"));
}

describe("ElastiCache updates cadence", () => {
  it("posts no report on a weekday when no update is due within 14 days", async () => {
    updateActions = [LATER, UNDATED];
    const result = await runOn(TUESDAY);

    assert.deepEqual(result, { statusCode: 200, body: "OK" });
    assert.deepEqual(elasticacheReports(), []);
  });

  it("posts only the updates due within 14 days or overdue on a weekday", async () => {
    updateActions = [LATER, SOON, OVERDUE, UNDATED];
    await runOn(TUESDAY);

    const reports = elasticacheReports();
    assert.equal(reports.length, 1);
    assert.equal(reports[0].text, ":calendar: ElastiCache Pending Updates - 2 action(s)");
    const text = reports[0].blocks[0].text.text;
    assert.ok(text.includes("soon-cache"));
    assert.ok(text.includes("overdue-cache"));
    assert.ok(!text.includes("later-cache"));
    assert.ok(!text.includes("undated-cache"));
  });

  it("posts a failed region's error on a weekday", async () => {
    updateActions = [LATER];
    const original = globalThis.__fakeAwsSend;
    globalThis.__fakeAwsSend = async () => {
      throw new Error("simulated regional outage");
    };
    try {
      await runOn(TUESDAY);
    } finally {
      globalThis.__fakeAwsSend = original;
    }

    const reports = elasticacheReports();
    assert.equal(reports.length, 1);
    assert.ok(reports[0].blocks[0].text.text.includes("check failed: simulated regional outage"));
  });

  it("posts every pending update on Monday", async () => {
    updateActions = [LATER, SOON, OVERDUE, UNDATED];
    await runOn(MONDAY);

    const reports = elasticacheReports();
    assert.equal(reports.length, 1);
    assert.equal(reports[0].text, ":calendar: ElastiCache Pending Updates - 4 action(s)");
  });
});
