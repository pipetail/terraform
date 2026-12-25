import { AWS_ACCOUNT_NAME } from "../config.mjs";
import { postToSlack, logSlackForward, severityFromColor, truncate, SLACK_TEXT_LIMIT } from "../slack.mjs";

const JOBS = {
  "Backup Job State Change": { name: "backup", id: "backupJobId", vaultArn: "backupVaultArn" },
  "Copy Job State Change": { name: "copy", id: "copyJobId", vaultArn: "destinationBackupVaultArn" },
};

export async function handleBackupEvent(event) {
  const job = JOBS[event["detail-type"]];
  if (!job) {
    console.log(`Unhandled AWS Backup event ${event["detail-type"]}, skipping`);
    return { statusCode: 200, body: "Unhandled event" };
  }

  const detail = event.detail || {};
  const state = (detail.state || "Unknown").toLowerCase();
  const resource = detail.resourceArn || "Unknown";
  const vault = detail[job.vaultArn]?.split(":backup-vault:")[1] || "Unknown";
  const region = event.region || "Unknown";
  const time = detail.completionDate || event.time || new Date().toISOString();
  // AWS wraps the message of a backup job in a second pair of quotes.
  const reason = (detail.statusMessage || "AWS gave no reason").replace(/^"|"$/g, "");

  const summary = `:x: AWS Backup: ${job.name} job ${state} for ${resource}`;

  let header = `:x: *AWS Backup: ${job.name} job ${state}*\n\n`;
  header += `*Resource:* \`${resource}\`\n`;
  header += `*Vault:* ${vault}\n`;
  header += `*Region:* ${region}\n`;
  header += `*Time:* ${time}\n`;
  header += `*Job:* ${detail[job.id] || "Unknown"}\n`;
  header += `*Reason:* `;

  const footer = `\n\nThis recovery point is missing. Fix the cause and start the job again.\n\nAccount: ${AWS_ACCOUNT_NAME || event.account || "Unknown"}`;
  const text = header + truncate(reason, SLACK_TEXT_LIMIT - header.length - footer.length) + footer;
  const color = "danger";

  await postToSlack({
    attachments: [
      {
        color,
        fallback: summary,
        blocks: [
          {
            type: "section",
            text: { type: "mrkdwn", text },
          },
        ],
      },
    ],
  });

  logSlackForward({
    category: "maintenance",
    severity: severityFromColor(color),
    title: summary,
    body: `${job.name} job ${state} for ${resource} in ${region}, vault ${vault}: ${reason.replace(/\s+/g, " ").slice(0, 300)}`,
  });

  return { statusCode: 200, body: "OK" };
}
