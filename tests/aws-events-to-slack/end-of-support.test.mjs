import { afterEach, beforeEach, describe, it, mock } from "node:test";
import assert from "node:assert/strict";
import { registerHooks } from "node:module";

// The Lambda runtime provides the AWS SDK, so it is not installed here. Each
// @aws-sdk/client-* import resolves to a stub whose send() calls __fakeAwsSend.
const SDK_EXPORTS = {
  "@aws-sdk/client-rds": [
    "RDSClient",
    "DescribeDBClustersCommand",
    "DescribeDBInstancesCommand",
    "DescribeDBMajorEngineVersionsCommand",
  ],
  "@aws-sdk/client-elasticache": ["ElastiCacheClient", "DescribeCacheClustersCommand"],
  "@aws-sdk/client-eks": ["EKSClient", "ListClustersCommand", "DescribeClusterCommand", "DescribeClusterVersionsCommand"],
};

function stubSource(pkg) {
  return SDK_EXPORTS[pkg]
    .map((name) => name.endsWith("Client")
      ? `export class ${name} { send(command) { return globalThis.__fakeAwsSend(command.constructor.name, command.input); } }`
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

await import("./secret-stub.mjs");
process.env.AWS_ACCOUNT_NAME = "example-account";

const eks = await import("../../src/aws-events-to-slack/lib/checks/eks-eol.mjs");
const engines = await import("../../src/aws-events-to-slack/lib/checks/engine-eol.mjs");

const NOW = new Date("2030-01-07T09:00:00Z");

const lifecycles = (standardEnd, extendedEnd) => [
  { LifecycleSupportName: "open-source-rds-standard-support", LifecycleSupportEndDate: new Date(standardEnd) },
  ...(extendedEnd
    ? [{ LifecycleSupportName: "open-source-rds-extended-support", LifecycleSupportEndDate: new Date(extendedEnd) }]
    : []),
];

let responses;

globalThis.__fakeAwsSend = async (commandName, input) => {
  const response = responses[commandName];
  if (response instanceof Error) throw response;
  return (typeof response === "function" ? response(input) : response) || {};
};

beforeEach(() => {
  mock.timers.enable({ apis: ["Date"], now: NOW });
  mock.method(console, "error", () => {});
  responses = {};
});

afterEach(() => {
  mock.timers.reset();
  mock.restoreAll();
});

function withClusters(clusters) {
  responses.ListClustersCommand = { clusters: Object.keys(clusters) };
  responses.DescribeClusterCommand = ({ name }) => ({ cluster: { name, ...clusters[name] } });
  responses.DescribeClusterVersionsCommand = ({ includeAll, nextToken }) => {
    assert.equal(includeAll, true, "unsupported versions are listed only with includeAll");
    return nextToken
      ? { clusterVersions: [
        { clusterVersion: "2.3", endOfStandardSupportDate: new Date("2030-09-01"), endOfExtendedSupportDate: new Date("2031-09-01") },
        { clusterVersion: "2.4" },
      ] }
      : { nextToken: "page-2", clusterVersions: [
        { clusterVersion: "2.0", endOfStandardSupportDate: new Date("2029-02-01"), endOfExtendedSupportDate: new Date("2030-01-15") },
        { clusterVersion: "2.1", endOfStandardSupportDate: new Date("2029-12-01"), endOfExtendedSupportDate: new Date("2030-12-01") },
        { clusterVersion: "2.2", endOfStandardSupportDate: new Date("2030-05-01"), endOfExtendedSupportDate: new Date("2031-05-01") },
      ] };
  };
}

describe("EKS version support", () => {
  it("warns before standard support ends and keeps paid extended support apart", async () => {
    withClusters({ last: { version: "2.0" }, paying: { version: "2.1" }, soon: { version: "2.2" }, fine: { version: "2.3" } });

    const findings = await eks.check(["eu-west-1"]);

    assert.deepEqual(findings.map((f) => [f.name, f.severity, f.phase, f.endDate]), [
      ["last", "urgent", "extended", "2030-01-15"],
      ["paying", "extended", "extended", "2030-12-01"],
      ["soon", "warning", "standard", "2030-05-01"],
    ]);
    const text = eks.format(findings).blocks[0].text.text;
    assert.match(text, /`soon`: EKS 2\.2 \(eu-west-1\), standard support ends on 2030-05-01, 4 month\(s\) remaining\n {2}Upgrade before this date\. After it AWS charges/);
    assert.match(text, /In extended support:\*\n\n\* `paying`/);
  });

  it("names the forced upgrade for a cluster that refuses extended support", async () => {
    withClusters({ soon: { version: "2.2", upgradePolicy: { supportType: "STANDARD" } } });

    const text = eks.format(await eks.check(["eu-west-1"])).blocks[0].text.text;

    assert.match(text, /AWS upgrades the control plane by itself/);
    assert.doesNotMatch(text, /charges/);
  });

  it("reports an overdue cluster as ended when it refuses extended support", async () => {
    withClusters({ overdue: { version: "2.1", upgradePolicy: { supportType: "STANDARD" } } });

    const findings = await eks.check(["eu-west-1"]);

    assert.deepEqual(findings.map((f) => [f.severity, f.phase, f.endDate]), [["expired", "ended", "2029-12-01"]]);
    assert.doesNotMatch(eks.format(findings).blocks[0].text.text, /charges/);
  });

  it("reports a version without dates instead of passing it as supported", async () => {
    withClusters({ unknown: { version: "9.9" }, undated: { version: "2.4" } });

    const findings = await eks.check(["eu-west-1"]);

    assert.deepEqual(findings.map((f) => f.checkError), [true, true]);
    assert.match(findings[1].message, /EKS 2\.4 of undated/);
    assert.match(eks.format(findings).blocks[0].text.text, /no support dates for EKS 9\.9 of unknown/);
  });
});

describe("Engine version support", () => {
  beforeEach(() => {
    responses.DescribeDBMajorEngineVersionsCommand = {
      DBMajorEngineVersions: [
        { Engine: "postgres", MajorEngineVersion: "1", SupportedEngineLifecycles: lifecycles("2020-01-01", "2023-01-01") },
        { Engine: "postgres", MajorEngineVersion: "14", SupportedEngineLifecycles: lifecycles("2030-02-28", "2033-02-28") },
        { Engine: "postgres", MajorEngineVersion: "17", SupportedEngineLifecycles: lifecycles("2033-02-28", "2036-02-28") },
        { Engine: "aurora-mysql", MajorEngineVersion: "8.0", SupportedEngineLifecycles: lifecycles("2029-04-30", "2032-04-30") },
        { Engine: "sqlserver-se", MajorEngineVersion: "15.00" },
        { Engine: "mariadb", MajorEngineVersion: "10.5", SupportedEngineLifecycles: lifecycles("2029-08-31") },
        { Engine: "mariadb", MajorEngineVersion: "10.6", SupportedEngineLifecycles: lifecycles("2030-04-30") },
      ],
    };
  });

  it("checks instances outside a cluster and matches the major version", async () => {
    responses.DescribeDBClustersCommand = {
      DBClusters: [{ DBClusterIdentifier: "orders", Engine: "aurora-mysql", EngineVersion: "8.0.mysql_aurora.3.08.0" }],
    };
    responses.DescribeDBInstancesCommand = ({ Marker }) => Marker
      ? { DBInstances: [{ DBInstanceIdentifier: "metrics", Engine: "postgres", EngineVersion: "17.10" }] }
      : { Marker: "page-2", DBInstances: [
        { DBInstanceIdentifier: "orders-1", DBClusterIdentifier: "orders", Engine: "aurora-mysql", EngineVersion: "8.0.mysql_aurora.3.08.0" },
        { DBInstanceIdentifier: "grafana", Engine: "postgres", EngineVersion: "14.20" },
        {
          DBInstanceIdentifier: "opted-out",
          Engine: "postgres",
          EngineVersion: "14.20",
          EngineLifecycleSupport: "open-source-rds-extended-support-disabled",
        },
        { DBInstanceIdentifier: "erp", Engine: "sqlserver-se", EngineVersion: "15.00.4410.1.v1" },
      ] };

    const findings = await engines.check(["eu-west-1"]);

    assert.deepEqual(findings.map((f) => [f.name, f.severity, f.phase, f.extendedSupport]), [
      ["orders", "extended", "extended", true],
      ["grafana", "warning", "standard", true],
      ["opted-out", "warning", "standard", false],
    ]);
    const text = engines.format(findings).blocks[0].text.text;
    assert.match(text, /`grafana`: postgres 14\.20 \(eu-west-1\), standard support ends on 2030-02-28, 51 day\(s\) remaining\n {2}.*AWS charges/);
    assert.match(text, /`opted-out`.*\n {2}.*AWS upgrades it by itself/);
  });

  it("reports an overdue database as ended when it refuses extended support", async () => {
    responses.DescribeDBClustersCommand = { DBClusters: [{
      DBClusterIdentifier: "orders",
      Engine: "aurora-mysql",
      EngineVersion: "8.0.mysql_aurora.3.08.0",
      EngineLifecycleSupport: "open-source-rds-extended-support-disabled",
    }] };

    const findings = await engines.check(["eu-west-1"]);

    assert.deepEqual(findings.map((f) => [f.severity, f.phase]), [["expired", "ended"]]);
    assert.doesNotMatch(engines.format(findings).blocks[0].text.text, /charges/);
  });

  it("announces no charge for MariaDB, which has no extended support", async () => {
    responses.DescribeDBInstancesCommand = { DBInstances: [
      { DBInstanceIdentifier: "shop", Engine: "mariadb", EngineVersion: "10.6.28" },
      { DBInstanceIdentifier: "overdue", Engine: "mariadb", EngineVersion: "10.5.29" },
    ] };

    const findings = await engines.check(["eu-west-1"]);

    assert.deepEqual(findings.map((f) => [f.name, f.severity, f.phase, f.extendedSupport]), [
      ["shop", "warning", "standard", false],
      ["overdue", "expired", "ended", false],
    ]);
    assert.doesNotMatch(engines.format(findings).blocks[0].text.text, /charges/);
  });

  it("reports missing dates of an open source engine and stays quiet on a commercial one", async () => {
    responses.DescribeDBClustersCommand = {
      DBClusters: [{ DBClusterIdentifier: "orders", Engine: "aurora-postgresql", EngineVersion: "99.1" }],
    };
    responses.DescribeDBInstancesCommand = { DBInstances: [
      { DBInstanceIdentifier: "a", Engine: "mysql", EngineVersion: "9.9.1" },
      { DBInstanceIdentifier: "b", Engine: "mariadb", EngineVersion: "99.1.1" },
      { DBInstanceIdentifier: "c", Engine: "postgres", EngineVersion: "99.1" },
      { DBInstanceIdentifier: "erp", Engine: "sqlserver-se", EngineVersion: "15.00.4410.1.v1" },
    ] };

    const findings = await engines.check(["eu-west-1"]);

    assert.deepEqual(findings, [
      ["aurora-postgresql 99.1", "orders"],
      ["mysql 9.9.1", "a"],
      ["mariadb 99.1.1", "b"],
      ["postgres 99.1", "c"],
    ].map(([engine, name]) => ({ checkError: true, region: "eu-west-1", message: `AWS returned no support dates for ${engine} of ${name}` })));
  });

  it("reports Redis OSS 6 once per group, unknown majors as errors, and nothing for Redis OSS 7 and Valkey", async () => {
    responses.DescribeCacheClustersCommand = { CacheClusters: [
      { CacheClusterId: "cart-001", ReplicationGroupId: "cart", Engine: "redis", EngineVersion: "6.2.6" },
      { CacheClusterId: "cart-002", ReplicationGroupId: "cart", Engine: "redis", EngineVersion: "6.2.6" },
      { CacheClusterId: "plain-001", Engine: "redis", EngineVersion: "7.1.0" },
      { CacheClusterId: "old-001", Engine: "redis", EngineVersion: "3.2.10" },
      { CacheClusterId: "next-001", Engine: "redis", EngineVersion: "9.0.0" },
      { CacheClusterId: "valkey-001", Engine: "valkey", EngineVersion: "8.1.0" },
    ] };

    const findings = await engines.check(["eu-west-1"]);

    assert.deepEqual(findings.map((f) => f.message ?? [f.name, f.severity]), [
      ["cart", "extended"],
      "This check knows no support dates for redis 3.2.10 of old-001",
      "This check knows no support dates for redis 9.0.0 of next-001",
    ]);
  });

  it("reports a refused lookup of the dates", async () => {
    responses.DescribeDBInstancesCommand = { DBInstances: [{ DBInstanceIdentifier: "grafana", Engine: "postgres", EngineVersion: "14.20" }] };
    responses.DescribeDBMajorEngineVersionsCommand = new Error("AccessDenied");

    assert.deepEqual(await engines.check(["eu-west-1"]), [{ checkError: true, region: "eu-west-1", message: "AccessDenied" }]);
  });
});

describe("Support reports", () => {
  const error = { checkError: true, region: "eu-west-1", message: "AWS returned no support dates for postgres 99.1 of unknown-db" };
  const databases = (count) => Array.from({ length: count }, (_, i) => ({
    name: `db-${i}`,
    engine: "postgres",
    version: "14.20",
    region: "eu-west-1",
    severity: "warning",
    phase: "standard",
    endDate: "2030-02-28",
    daysRemaining: 52,
    extendedSupport: true,
  }));

  for (const [name, check] of [["EKS", eks], ["engines", engines]]) {
    it(`counts a check error of ${name} in the notification, the report and the log line`, () => {
      const report = check.format([error]);

      assert.match(report.text, /: 0 warning\(s\), 1 check error\(s\)$/);
      assert.match(report.blocks[0].text.text, /near or past the end of standard support, 1 check error\(s\)/);
      assert.deepEqual(check.summarize([error]), ["eu-west-1: check failed: AWS returned no support dates for postgres 99.1 of unknown-db"]);
    });
  }

  it("puts errors first and splits a long report without losing an entry", () => {
    const texts = engines.format([...databases(20), error]).blocks.map((b) => b.text.text);

    assert.ok(texts[0].includes("unknown-db"));
    assert.ok(texts.every((t) => t.length <= 3000));
    for (const { name } of databases(20)) assert.ok(texts.join("\n").includes(`\`${name}\``), name);
    assert.equal(texts.at(-1), "Account: example-account");
  });

  it("says how many entries do not fit", () => {
    const texts = engines.format([error, ...databases(500)]).blocks.map((b) => b.text.text);

    const listed = texts.join("\n").match(/`db-\d+`/g).length;
    assert.ok(texts.length <= 50, "Slack takes 50 blocks");
    assert.equal(texts.at(-1), `${500 - listed} more not shown\nAccount: example-account`);
  });
});
