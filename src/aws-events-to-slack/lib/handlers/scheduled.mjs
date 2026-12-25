import { AWS_REGIONS, ELASTICACHE_UPDATE_URGENT_DAYS } from "../config.mjs";
import { postToSlack, logSlackForward, severityFromColor } from "../slack.mjs";
import { trackErrors } from "../seen-errors.mjs";
import * as rdsMaintenance from "../checks/rds-maintenance.mjs";
import * as elasticacheUpdates from "../checks/elasticache-updates.mjs";
import * as engineEol from "../checks/engine-eol.mjs";
import * as acmCertificates from "../checks/acm-certificates.mjs";
import * as eksEol from "../checks/eks-eol.mjs";
import * as savingsPlans from "../checks/savings-plans.mjs";
import * as iamAccessKeys from "../checks/iam-access-keys.mjs";
import * as ebsResources from "../checks/ebs-resources.mjs";
import * as amiCleanup from "../checks/ami-cleanup.mjs";

const isUrgentEol = (f) => f.severity === "urgent";

const DAY_MS = 24 * 60 * 60 * 1000;
const isUrgentElastiCacheUpdate = (f) =>
  f.checkError ||
  (Boolean(f.ServiceUpdateRecommendedApplyByDate) &&
    new Date(f.ServiceUpdateRecommendedApplyByDate).getTime() - Date.now() <= ELASTICACHE_UPDATE_URGENT_DAYS * DAY_MS);

const checks = [
  { name: "RDS maintenance", module: rdsMaintenance, regional: true },
  {
    name: "ElastiCache updates",
    module: elasticacheUpdates,
    regional: true,
    frequency: "weekly",
    dailyIf: isUrgentElastiCacheUpdate,
  },
  { name: "Engine EOL", module: engineEol, regional: true, frequency: "weekly", dailyIf: isUrgentEol, errorsOnce: true },
  { name: "ACM certificates", module: acmCertificates, regional: true },
  { name: "EKS EOL", module: eksEol, regional: true, frequency: "weekly", dailyIf: isUrgentEol, errorsOnce: true },
  { name: "Savings Plans", module: savingsPlans, regional: false },
  { name: "IAM access keys", module: iamAccessKeys, regional: false, frequency: "weekly" },
  { name: "EBS resources", module: ebsResources, regional: true },
  { name: "AMI cleanup", module: amiCleanup, regional: true },
];

const MAX_BODY_FINDINGS = 10;

function findingsBody(module, findings) {
  if (typeof module.summarize !== "function") return undefined;
  const lines = module.summarize(findings);
  let body = lines.slice(0, MAX_BODY_FINDINGS).join("; ");
  if (lines.length > MAX_BODY_FINDINGS) {
    body += `; ...and ${lines.length - MAX_BODY_FINDINGS} more`;
  }
  return body;
}

export async function handleScheduledCheck() {
  const tracker = trackErrors();
  const dayOfWeek = new Date().getUTCDay();
  const isMonday = dayOfWeek === 1;
  const activeChecks = checks.filter((c) => c.frequency !== "weekly" || isMonday || c.dailyIf);

  const results = await Promise.allSettled(
    activeChecks.map((c) => c.regional ? c.module.check(AWS_REGIONS) : c.module.check()),
  );

  for (let i = 0; i < results.length; i++) {
    if (results[i].status === "rejected") {
      console.error(`Failed to fetch ${activeChecks[i].name}:`, results[i].reason);
      continue;
    }

    let findings = results[i].value;
    const { name, frequency, dailyIf, errorsOnce } = activeChecks[i];
    const errors = errorsOnce ? findings.filter((f) => f.checkError) : [];
    if (frequency === "weekly" && !isMonday) {
      findings = [...await tracker.onlyNew(name, errors), ...findings.filter(dailyIf)];
    }
    if (findings.length > 0) {
      const message = activeChecks[i].module.format(findings);
      await postToSlack(message);
      logSlackForward({
        category: "maintenance",
        severity: severityFromColor(message.attachments?.[0]?.color),
        title: `${activeChecks[i].name}: ${findings.length} finding(s)`,
        body: findingsBody(activeChecks[i].module, findings),
      });
    } else {
      console.log(`No ${name} findings to report`);
    }
    // Only after the post, so that an error whose message failed is reported by the next run.
    tracker.markSeen(name, errors);
  }

  return { statusCode: 200, body: "OK" };
}
