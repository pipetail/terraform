import { EKSClient, ListClustersCommand, DescribeClusterCommand, DescribeClusterVersionsCommand } from "@aws-sdk/client-eks";
import { AWS_ACCOUNT_NAME } from "../config.mjs";
import { groupedFindings, statusText, supportStatus } from "../support-status.mjs";

export async function check(regions) {
  const now = new Date();
  const warnings = [];

  for (const region of regions) {
    try {
      const client = new EKSClient({ region });
      const clusters = await listClusters(client);
      if (clusters.length === 0) continue;

      const supportDates = await listSupportDates(client);

      for (const clusterName of clusters) {
        const { cluster } = await client.send(new DescribeClusterCommand({ name: clusterName }));
        if (!cluster) continue;

        const dates = supportDates.get(cluster.version);
        if (!dates?.standardEnd) {
          warnings.push({ checkError: true, region, message: `AWS returned no support dates for EKS ${cluster.version} of ${clusterName}` });
          continue;
        }

        const extendedSupport = cluster.upgradePolicy?.supportType !== "STANDARD";
        const status = supportStatus(extendedSupport ? dates : { standardEnd: dates.standardEnd }, now);
        if (!status) continue;

        warnings.push({
          name: clusterName,
          version: cluster.version,
          region,
          extendedSupport,
          ...status,
        });
      }
    } catch (error) {
      console.error(`Failed to fetch EKS EOL in ${region}:`, error);
      warnings.push({ checkError: true, region, message: error.message });
    }
  }

  return warnings;
}

async function listClusters(client) {
  const clusters = [];
  let nextToken;
  do {
    const response = await client.send(new ListClustersCommand({ nextToken }));
    clusters.push(...(response.clusters || []));
    nextToken = response.nextToken;
  } while (nextToken);
  return clusters;
}

async function listSupportDates(client) {
  const dates = new Map();
  let nextToken;
  do {
    const response = await client.send(new DescribeClusterVersionsCommand({ includeAll: true, nextToken }));
    for (const version of response.clusterVersions || []) {
      dates.set(version.clusterVersion, {
        standardEnd: version.endOfStandardSupportDate,
        extendedEnd: version.endOfExtendedSupportDate,
      });
    }
    nextToken = response.nextToken;
  } while (nextToken);
  return dates;
}

function nextStep({ phase, extendedSupport }) {
  if (phase === "standard" && extendedSupport) return "Upgrade before this date. After it AWS charges extended support for every cluster hour.";
  if (phase === "extended") return "AWS charges extended support for every cluster hour. Upgrade to stop the charge.";
  return "Upgrade the cluster, or AWS upgrades the control plane by itself.";
}

export function summarize(warnings) {
  return warnings.filter((w) => !w.checkError).map((w) => `${w.name} EKS ${w.version} (${w.region}): ${statusText(w)}`);
}

export function format(warnings) {
  const errors = warnings.filter((w) => w.checkError);
  warnings = warnings.filter((w) => !w.checkError);

  let text = `:wheel_of_dharma: EKS version support report\n\n${warnings.length} cluster(s) near or past the end of standard support:\n`;

  text += groupedFindings(warnings, (w) => `* \`${w.name}\`: EKS ${w.version} (${w.region}), ${statusText(w)}\n  ${nextStep(w)}`);

  if (errors.length > 0) {
    text += `\n\n:x: *Check errors:*\n`;
    for (const e of errors) {
      text += `\n* region \`${e.region}\`: check failed: ${e.message}`;
    }
  }

  text += `\n\nAccount: ${AWS_ACCOUNT_NAME || "Unknown"}`;

  return {
    text: `:wheel_of_dharma: EKS version support: ${warnings.length} warning(s)`,
    blocks: [
      {
        type: "section",
        text: { type: "mrkdwn", text },
      },
    ],
  };
}
