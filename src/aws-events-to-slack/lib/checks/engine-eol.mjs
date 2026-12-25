import {
  RDSClient,
  DescribeDBClustersCommand,
  DescribeDBInstancesCommand,
  DescribeDBMajorEngineVersionsCommand,
} from "@aws-sdk/client-rds";
import { ElastiCacheClient, DescribeCacheClustersCommand } from "@aws-sdk/client-elasticache";
import { ELASTICACHE_SUPPORT_DATES, REDIS_MAJORS_WITHOUT_DATES } from "../config.mjs";
import { statusText, summarizeSupport, supportReport, supportStatus } from "../support-status.mjs";

const STANDARD_SUPPORT = "open-source-rds-standard-support";
const EXTENDED_SUPPORT = "open-source-rds-extended-support";
const EXTENDED_SUPPORT_DISABLED = "open-source-rds-extended-support-disabled";
const ENGINES_WITH_PUBLISHED_DATES = new Set(["mysql", "mariadb", "postgres", "aurora-mysql", "aurora-postgresql"]);

export async function check(regions) {
  const now = new Date();
  const warnings = [];

  for (const region of regions) {
    try {
      const rdsWarnings = await getRdsEolWarnings(region, now);
      warnings.push(...rdsWarnings);

      const elasticacheWarnings = await getElasticacheEolWarnings(region, now);
      warnings.push(...elasticacheWarnings);
    } catch (error) {
      console.error(`Failed to fetch Engine EOL in ${region}:`, error);
      warnings.push({ checkError: true, region, message: error.message });
    }
  }

  return warnings;
}

async function listAll(client, Command, key) {
  const items = [];
  let marker;
  do {
    const response = await client.send(new Command({ Marker: marker }));
    items.push(...(response[key] || []));
    marker = response.Marker;
  } while (marker);
  return items;
}

async function getRdsEolWarnings(region, now) {
  const client = new RDSClient({ region });

  const clusters = await listAll(client, DescribeDBClustersCommand, "DBClusters");
  const instances = await listAll(client, DescribeDBInstancesCommand, "DBInstances");

  const databases = [
    ...clusters.map((c) => ({ ...c, name: c.DBClusterIdentifier })),
    ...instances.filter((i) => !i.DBClusterIdentifier).map((i) => ({ ...i, name: i.DBInstanceIdentifier })),
  ];
  if (databases.length === 0) return [];

  const majorVersions = await listAll(client, DescribeDBMajorEngineVersionsCommand, "DBMajorEngineVersions");

  return databases.flatMap((db) => {
    const { standardEnd, extendedEnd } = rdsSupportDates(db, majorVersions);
    if (!standardEnd) {
      if (!ENGINES_WITH_PUBLISHED_DATES.has(db.Engine)) return [];
      return [{ checkError: true, region, message: `AWS returned no support dates for ${db.Engine} ${db.EngineVersion} of ${db.name}` }];
    }

    const extendedSupport = Boolean(extendedEnd) && db.EngineLifecycleSupport !== EXTENDED_SUPPORT_DISABLED;
    const status = supportStatus({ standardEnd, extendedEnd: extendedSupport ? extendedEnd : undefined }, now);
    if (!status) return [];
    return [{
      name: db.name,
      engine: db.Engine,
      version: db.EngineVersion,
      region,
      extendedSupport,
      ...status,
    }];
  });
}

function rdsSupportDates({ Engine, EngineVersion = "" }, majorVersions) {
  const lifecycles = majorVersions
    .filter((v) => v.Engine === Engine && `${EngineVersion}.`.startsWith(`${v.MajorEngineVersion}.`))
    .flatMap((v) => v.SupportedEngineLifecycles || []);
  const endOf = (name) => lifecycles.find((l) => l.LifecycleSupportName === name)?.LifecycleSupportEndDate;

  return { standardEnd: endOf(STANDARD_SUPPORT), extendedEnd: endOf(EXTENDED_SUPPORT) };
}

async function getElasticacheEolWarnings(region, now) {
  const client = new ElastiCacheClient({ region });
  const caches = await listAll(client, DescribeCacheClustersCommand, "CacheClusters");
  const seen = new Set();

  return caches.flatMap((cache) => {
    const name = cache.ReplicationGroupId || cache.CacheClusterId;
    if (seen.has(name)) return [];
    seen.add(name);

    const major = cache.EngineVersion?.split(".")[0];
    const dates = ELASTICACHE_SUPPORT_DATES[cache.Engine]?.[major];
    if (!dates && cache.Engine === "redis" && !REDIS_MAJORS_WITHOUT_DATES.has(major)) {
      return [{ checkError: true, region, message: `This check knows no support dates for redis ${cache.EngineVersion} of ${name}` }];
    }

    const status = supportStatus(dates || {}, now);
    if (!status) return [];
    return [{ name, engine: cache.Engine, version: cache.EngineVersion, region, extendedSupport: true, ...status }];
  });
}

function nextStep({ phase, extendedSupport }) {
  if (phase === "standard" && extendedSupport) return "Upgrade the major version before this date. After it AWS charges extended support.";
  if (phase === "extended" && extendedSupport) return "AWS charges extended support. Upgrade the major version to stop the charge.";
  return "Upgrade the major version, or AWS upgrades it by itself.";
}

export function summarize(findings) {
  return summarizeSupport(findings, (w) => `${w.name} ${w.engine} ${w.version} (${w.region})`);
}

export function format(findings) {
  return supportReport({
    title: ":warning: Engine version support",
    unit: "engine",
    findings,
    describe: (w) => `\`${w.name}\`: ${w.engine} ${w.version} (${w.region}), ${statusText(w)}\n  ${nextStep(w)}`,
  });
}
