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
  "@aws-sdk/client-cloudwatch-logs": ["CloudWatchLogsClient", "FilterLogEventsCommand"],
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
delete process.env.EOL_URGENT_DAYS;
process.env.AWS_LAMBDA_LOG_GROUP_NAME = "/aws/lambda/example";

const { handleScheduledCheck } = await import("../../src/aws-events-to-slack/lib/handlers/scheduled.mjs");

const MONDAY = new Date("2030-01-07T09:00:00Z");
const TUESDAY = new Date("2030-01-08T09:00:00Z");
const WEDNESDAY = new Date("2030-01-09T09:00:00Z");

const PG = (name, version) => ({ DBInstanceIdentifier: name, Engine: "postgres", EngineVersion: version });

const major = (version, standardEnd, extendedEnd) => ({
  Engine: "postgres",
  MajorEngineVersion: version,
  SupportedEngineLifecycles: [
    { LifecycleSupportName: "open-source-rds-standard-support", LifecycleSupportEndDate: new Date(standardEnd) },
    { LifecycleSupportName: "open-source-rds-extended-support", LifecycleSupportEndDate: new Date(extendedEnd) },
  ],
});

let clusterVersion;
let instances;
let log;
let logReadable;
let slackStatus;
let posted;

globalThis.__fakeAwsSend = async (_region, commandName, input) => {
  switch (commandName) {
    case "ListClustersCommand":
      return { clusters: clusterVersion ? ["app"] : [] };
    case "DescribeClusterCommand":
      return { cluster: { name: "app", version: clusterVersion } };
    case "DescribeDBInstancesCommand":
      return { DBInstances: instances };
    case "DescribeDBMajorEngineVersionsCommand":
      return { DBMajorEngineVersions: [
        major("13", "2029-02-28", "2032-02-28"),
        major("14", "2030-01-18", "2033-01-18"),
        major("15", "2030-03-01", "2033-03-01"),
      ] };
    case "FilterLogEventsCommand": {
      assert.equal(input.logGroupName, "/aws/lambda/example");
      const phrase = input.filterPattern.replaceAll('"', "");
      const events = log.filter((e) => e.timestamp >= input.startTime && e.message.includes(phrase));
      if (!input.nextToken) return { events: logReadable ? [] : events, nextToken: "page-2" };
      if (!logReadable) throw new Error("ThrottlingException");
      return { events };
    }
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
      if (slackStatus === 200) posted.push(JSON.parse(body));
      const res = new EventEmitter();
      res.statusCode = slackStatus;
      callback(res);
      res.emit("data", "ok");
      res.emit("end");
    };
    return req;
  });
  mock.method(console, "log", (message) => {
    log.push({ timestamp: Date.now(), message: `prefix\tINFO\t${message}` });
  });
  mock.method(console, "error", () => {});
});

after(() => mock.restoreAll());

beforeEach(() => {
  clusterVersion = undefined;
  instances = [];
  log = [];
  logReadable = true;
  slackStatus = 200;
});

async function runOn(day) {
  posted = [];
  mock.timers.enable({ apis: ["Date"], now: day });
  try {
    await handleScheduledCheck();
  } finally {
    mock.timers.reset();
  }
  return posted.map((m) => m.blocks.map((b) => b.text.text).join("\n"));
}

describe("version support cadence", () => {
  it("reports a running version daily only in the last 14 days, and paid support on Mondays", async () => {
    instances = [PG("paying", "13.9"), PG("last-days", "14.20"), PG("later", "15.1")];

    const [tuesday] = await runOn(TUESDAY);
    assert.ok(tuesday.includes("last-days"));
    assert.ok(!tuesday.includes("later") && !tuesday.includes("paying"));

    const [monday] = await runOn(MONDAY);
    for (const name of ["paying", "last-days", "later"]) assert.ok(monday.includes(name), name);
  });

  it("reports unknown versions on the first weekday run, then only on Mondays", async () => {
    clusterVersion = "9.9";
    instances = [PG("unknown-db", "99.1")];

    const first = await runOn(TUESDAY);
    assert.equal(first.length, 2);
    assert.ok(first.some((t) => t.includes("EKS 9.9 of app")) && first.some((t) => t.includes("postgres 99.1 of unknown-db")));

    assert.deepEqual(await runOn(WEDNESDAY), []);
    assert.equal((await runOn(new Date("2030-01-14T09:00:00Z"))).length, 2);
  });

  it("reports only the new error of a later run", async () => {
    instances = [PG("old-error", "99.1")];
    await runOn(TUESDAY);
    instances.push(PG("new-error", "99.1"));

    const [report] = await runOn(WEDNESDAY);

    assert.ok(report.includes("new-error") && !report.includes("old-error"));
  });

  it("reports the error again when its message did not reach Slack", async () => {
    instances = [PG("unknown-db", "99.1")];
    slackStatus = 500;
    await assert.rejects(runOn(TUESDAY));
    slackStatus = 200;

    assert.equal((await runOn(WEDNESDAY)).length, 1);
  });

  it("reports the error when the log can be read only in part", async () => {
    instances = [PG("unknown-db", "99.1")];
    await runOn(TUESDAY);
    logReadable = false;

    assert.equal((await runOn(WEDNESDAY)).length, 1);
  });
});
