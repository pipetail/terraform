import { AWS_ACCOUNT_NAME, THRESHOLDS_URL } from "../config.mjs";
import { postToSlack, logSlackForward, severityFromColor, truncate, SLACK_TEXT_LIMIT } from "../slack.mjs";

function thresholdsContextBlock() {
  if (!THRESHOLDS_URL) return [];
  return [
    {
      type: "context",
      elements: [{ type: "mrkdwn", text: `<${THRESHOLDS_URL}|Modify alert thresholds>` }],
    },
  ];
}

const EVENT_CATEGORIES = {
  failover: { emoji: ":rotating_light:", color: "danger" },
  failure: { emoji: ":x:", color: "danger" },
  maintenance: { emoji: ":wrench:", color: "warning" },
  backup: { emoji: ":floppy_disk:", color: "good" },
  recovery: { emoji: ":white_check_mark:", color: "good" },
  notification: { emoji: ":bell:", color: "#439FE0" },
  default: { emoji: ":cd:", color: "#439FE0" },
};

const NEUTRAL_COLOR = "#9E9E9E";

// Slack rejects the whole message when a header's plain_text exceeds 150 chars,
// and CloudWatch alarm names can be up to 255.
const SLACK_HEADER_LIMIT = 150;
const ALARM_TEXT_LIMIT = 1500;
const CODE_FENCE = "```";

const ALARM_STATES = {
  ALARM: { emoji: ":rotating_light:", color: "danger", phrase: "in ALARM" },
  OK: { emoji: ":white_check_mark:", color: "good", phrase: "recovered (OK)" },
  INSUFFICIENT_DATA: { emoji: ":grey_question:", color: NEUTRAL_COLOR, phrase: "has INSUFFICIENT_DATA" },
};

export async function handleSnsEvent(event) {
  const snsRecord = event.Records[0].Sns;
  const snsSubject = snsRecord.Subject;
  const snsBody = snsRecord.Message;

  let snsMessage;
  let rawText;
  try {
    snsMessage = JSON.parse(snsBody);
  } catch {
    snsMessage = parseBudgetText(snsBody);
    rawText = snsBody;
  }

  if (snsMessage["Event Source"] === "db" || snsMessage["Event Message"]) {
    const message = formatRdsAlert(snsMessage);
    await postToSlack(message);
    logSlackForward({
      category: "database",
      severity: severityFromColor(message.attachments?.[0]?.color),
      title: message.attachments?.[0]?.fallback,
      body: rdsLogBody(snsMessage),
    });
    return { statusCode: 200, body: "OK" };
  }

  if (snsMessage.AlarmName && snsMessage.NewStateValue) {
    const message = formatCloudWatchAlarm(snsMessage);
    await postToSlack(message);
    logSlackForward({
      category: alarmCategory(snsRecord.TopicArn),
      severity: severityFromColor(message.attachments?.[0]?.color),
      title: message.attachments?.[0]?.fallback,
      body: alarmLogBody(snsMessage),
    });
    return { statusCode: 200, body: "OK" };
  }

  if (snsMessage.source === "aws.guardduty" && snsMessage["detail-type"] === "GuardDuty Finding") {
    const finding = snsMessage.detail || {};
    const message = formatGuardDutyFinding(finding);
    await postToSlack(message);
    logSlackForward({
      category: "security",
      severity: severityFromColor(message.attachments?.[0]?.color),
      title: message.attachments?.[0]?.fallback,
      body: guardDutyLogBody(finding),
    });
    return { statusCode: 200, body: "OK" };
  }

  if (isBudgetAlert(snsMessage, snsSubject)) {
    snsMessage = await withCurrentSpend(snsMessage);
  }

  const message = formatBudgetMessage(snsMessage, snsSubject, rawText);
  await postToSlack(message);
  logSlackForward({
    category: snsCategory(snsRecord.TopicArn),
    severity: severityFromColor(message.attachments?.[0]?.color),
    title: message.attachments?.[0]?.fallback,
    body: budgetLogBody(snsMessage, snsSubject, rawText),
  });
  return { statusCode: 200, body: "OK" };
}

// Plain-text detail for the slack_forward log line (no Slack markup).
function rdsLogBody(rdsEvent) {
  const eventMessage = rdsEvent["Event Message"] || "Unknown event";
  const sourceId = rdsEvent["Source ID"] || "Unknown";
  const region = extractRegionFromArn(rdsEvent["Source ARN"] || "");
  const eventTime = rdsEvent["Event Time"];
  let body = `${sourceId}${region ? ` (${region})` : ""}: ${eventMessage}`;
  if (eventTime) body += ` at ${eventTime}`;
  return body;
}

function budgetLogBody(data, subject, rawText) {
  if (isBudgetAlert(data, subject)) {
    const budgetName = data.budgetName || "Unknown Budget";
    const limit = data.budgetLimit?.amount
      ? `${data.budgetLimit.amount} ${data.budgetLimit.unit}`
      : "N/A";
    const alertType = data.alertType ? `, ${data.alertType} alert` : "";
    return `Budget ${budgetName} (${data.budgetType || "COST"}${alertType}): actual ${formatSpend(data.actualAmount)}, forecasted ${formatSpend(data.forecastedAmount)}, limit ${limit}, threshold ${formatSpend(data.thresholdAmount)}`;
  }

  if (data.anomalyId || subject?.includes("Anomaly")) {
    const monitorName = data.monitorName || data.monitorArn?.split("/").pop() || "Unknown";
    const totalImpact = data.impact?.totalImpact
      ? `$${parseFloat(data.impact.totalImpact).toFixed(2)}`
      : "N/A";
    const totalActualSpend = data.impact?.totalActualSpend
      ? `$${parseFloat(data.impact.totalActualSpend).toFixed(2)}`
      : "N/A";
    const totalExpectedSpend = data.impact?.totalExpectedSpend
      ? `$${parseFloat(data.impact.totalExpectedSpend).toFixed(2)}`
      : "N/A";
    let body = `Monitor ${monitorName}: impact ${totalImpact} (actual ${totalActualSpend} vs expected ${totalExpectedSpend}), period ${data.anomalyStartDate || "N/A"} - ${data.anomalyEndDate || "Ongoing"}`;
    const rootCause = (data.rootCauses || [])[0];
    if (rootCause) {
      body += `; top cause ${rootCause.service || "Unknown"} (${rootCause.region || "Unknown"}) ${rootCause.usageType || "Unknown"}`;
    }
    return body;
  }

  if (rawText !== undefined) return rawText.replace(/\s+/g, " ").slice(0, 300);

  return JSON.stringify(data).slice(0, 300);
}

function alarmLogBody(alarm) {
  const region = extractRegionFromArn(alarm.AlarmArn) || alarm.Region || "Unknown";
  let body = `${alarm.AlarmName} ${alarm.OldStateValue || "Unknown"} -> ${alarm.NewStateValue} in ${region}`;
  if (alarm.StateChangeTime) body += ` at ${alarm.StateChangeTime}`;
  if (alarm.NewStateReason) body += `: ${alarm.NewStateReason.replace(/\s+/g, " ").slice(0, 300)}`;
  return body;
}

function alarmCategory(topicArn) {
  return snsCategory(topicArn) === "database" ? "database" : "ops";
}

function snsCategory(topicArn = "") {
  if (topicArn.includes("db-monitoring")) return "database";
  if (topicArn.includes("error-alerts")) return "ops";
  return "cost";
}

function isBudgetAlert(data, subject) {
  return Boolean(subject?.includes("Budget") || data.budgetName);
}

function formatSpend(spend) {
  return spend?.amount ? `${parseFloat(spend.amount).toFixed(2)} ${spend.unit}` : "N/A";
}

let budgetsClient;
// The lookup is optional, so a stalled Budgets API must not hold the alert past the Lambda timeout.
export const BUDGET_LOOKUP_TIMEOUT_MS = 10000;

// An ACTUAL notification carries no forecast and a FORECASTED one no actual
// spend, so the missing amount comes from the budget itself.
async function withCurrentSpend(data) {
  const accountId = data.accountId || process.env.AWS_ACCOUNT_ID;
  if (!data.budgetName || !accountId || (data.actualAmount && data.forecastedAmount)) return data;

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), BUDGET_LOOKUP_TIMEOUT_MS);
  try {
    // Loaded on first use so other SNS messages do not pay for the SDK client.
    const { BudgetsClient, DescribeBudgetCommand } = await import("@aws-sdk/client-budgets");
    budgetsClient ??= new BudgetsClient({ region: "us-east-1" });
    const { Budget } = await budgetsClient.send(
      new DescribeBudgetCommand({ AccountId: accountId, BudgetName: data.budgetName }),
      { abortSignal: controller.signal }
    );
    const spend = Budget?.CalculatedSpend;
    return {
      ...data,
      actualAmount: data.actualAmount ?? spendAmount(spend?.ActualSpend),
      forecastedAmount: data.forecastedAmount ?? spendAmount(spend?.ForecastedSpend),
    };
  } catch (error) {
    console.error("Could not read the budget's current spend:", error);
    return data;
  } finally {
    clearTimeout(timer);
  }
}

function spendAmount(spend) {
  return spend?.Amount ? { amount: spend.Amount, unit: spend.Unit } : undefined;
}

function parseBudgetText(text) {
  const get = (pattern) => {
    const m = text.match(pattern);
    return m ? m[1].trim() : undefined;
  };

  const accountId = get(/AWS Account (\d+)/);
  const budgetName = get(/Budget Name:\s*(.+)/);
  const budgetType = get(/Budget Type:\s*(.+)/);
  const alertType = get(/Alert Type:\s*(.+)/);
  const limitStr = get(/Budgeted Amount:\s*\$?([\d,.]+)/);
  const actualStr = get(/ACTUAL Amount:\s*\$?([\d,.]+)/);
  const forecastedStr = get(/FORECASTED Amount:\s*\$?([\d,.]+)/);
  const thresholdStr = get(/Alert Threshold:\s*>\s*\$?([\d,.]+)/);

  return {
    accountId,
    budgetName,
    budgetType: budgetType?.toUpperCase(),
    alertType: alertType?.toUpperCase(),
    budgetLimit: limitStr ? { amount: limitStr.replace(/,/g, ""), unit: "USD" } : undefined,
    actualAmount: actualStr ? { amount: actualStr.replace(/,/g, ""), unit: "USD" } : undefined,
    forecastedAmount: forecastedStr ? { amount: forecastedStr.replace(/,/g, ""), unit: "USD" } : undefined,
    thresholdAmount: thresholdStr ? { amount: thresholdStr.replace(/,/g, ""), unit: "USD" } : undefined,
  };
}

function formatBudgetMessage(data, subject, rawText) {
  if (isBudgetAlert(data, subject)) {
    return formatBudgetAlert(data);
  }

  if (data.anomalyId || subject?.includes("Anomaly")) {
    return formatAnomalyAlert(data);
  }

  const accountId = data.accountId || process.env.AWS_ACCOUNT_ID || "Unknown";
  const accountDisplay = AWS_ACCOUNT_NAME ? `${AWS_ACCOUNT_NAME} (${accountId})` : accountId;
  const title =
    rawText !== undefined && subject
      ? truncate(`:bell: ${subject}`, SLACK_HEADER_LIMIT)
      : `:bell: AWS Notification`;
  const body =
    rawText !== undefined
      ? truncate(rawText, SLACK_TEXT_LIMIT - 2 * CODE_FENCE.length)
      : JSON.stringify(data, null, 2);

  return {
    attachments: [
      {
        color: NEUTRAL_COLOR,
        fallback: title,
        blocks: [
          {
            type: "header",
            text: {
              type: "plain_text",
              text: title,
              emoji: true,
            },
          },
          {
            type: "section",
            fields: [
              { type: "mrkdwn", text: `*Account:*\n${accountDisplay}` },
            ],
          },
          {
            type: "section",
            text: {
              type: "mrkdwn",
              text: `${CODE_FENCE}${body}${CODE_FENCE}`,
            },
          },
        ],
      },
    ],
  };
}

function getBudgetColor(data) {
  const actualAmount = parseFloat(data.actualAmount?.amount);
  const limitAmount = parseFloat(data.budgetLimit?.amount);
  const forecastedAmount = parseFloat(data.forecastedAmount?.amount);
  const thresholdAmount = parseFloat(data.thresholdAmount?.amount);

  if (!isNaN(actualAmount) && !isNaN(limitAmount) && actualAmount >= limitAmount) {
    return "#E01E5A";
  }
  if (!isNaN(actualAmount) && !isNaN(thresholdAmount) && actualAmount >= thresholdAmount) {
    return "#ECB22E";
  }
  if (data.alertType === "FORECASTED" && !isNaN(forecastedAmount) && !isNaN(thresholdAmount) && forecastedAmount >= thresholdAmount) {
    return "#ECB22E";
  }
  return "#2EB67D";
}

function formatBudgetAlert(data) {
  const budgetName = data.budgetName || "Unknown Budget";
  const budgetType = data.budgetType || "COST";
  const limit = data.budgetLimit?.amount
    ? `${data.budgetLimit.amount} ${data.budgetLimit.unit}`
    : "N/A";
  const accountId = data.accountId || process.env.AWS_ACCOUNT_ID || "Unknown";
  const accountDisplay = AWS_ACCOUNT_NAME ? `${AWS_ACCOUNT_NAME} (${accountId})` : accountId;

  const blocks = [
    {
      type: "header",
      text: {
        type: "plain_text",
        text: `:moneybag: AWS Budget Alert`,
        emoji: true,
      },
    },
    {
      type: "section",
      text: {
        type: "mrkdwn",
        text: [
          `*Account:* ${accountDisplay}`,
          `*Budget:* ${budgetName}`,
          `*Type:* ${budgetType}`,
          ...(data.alertType ? [`*Alert type:* ${data.alertType}`] : []),
          `*Limit:* ${limit}`,
          `*Actual:* ${formatSpend(data.actualAmount)}`,
          `*Forecasted:* ${formatSpend(data.forecastedAmount)}`,
          `*Threshold:* ${formatSpend(data.thresholdAmount)}`,
        ].join("\n"),
      },
    },
    ...thresholdsContextBlock(),
  ];

  return {
    username: "AWS Budget Alerts",
    icon_emoji: ":money_with_wings:",
    attachments: [
      {
        color: getBudgetColor(data),
        fallback: `:moneybag: Budget Alert: ${budgetName}`,
        blocks,
      },
    ],
  };
}

function formatAnomalyAlert(data) {
  const anomalyId = data.anomalyId || "Unknown";
  const monitorName = data.monitorName || data.monitorArn?.split("/").pop() || "Unknown";
  const totalImpact = data.impact?.totalImpact
    ? `$${parseFloat(data.impact.totalImpact).toFixed(2)}`
    : "N/A";
  const totalActualSpend = data.impact?.totalActualSpend
    ? `$${parseFloat(data.impact.totalActualSpend).toFixed(2)}`
    : "N/A";
  const totalExpectedSpend = data.impact?.totalExpectedSpend
    ? `$${parseFloat(data.impact.totalExpectedSpend).toFixed(2)}`
    : "N/A";
  const startDate = data.anomalyStartDate || "N/A";
  const endDate = data.anomalyEndDate || "Ongoing";
  const accountId = data.accountId || process.env.AWS_ACCOUNT_ID || "Unknown";
  const accountDisplay = AWS_ACCOUNT_NAME ? `${AWS_ACCOUNT_NAME} (${accountId})` : accountId;

  const rootCauses = data.rootCauses || [];
  let rootCauseText = "";
  if (rootCauses.length > 0) {
    rootCauseText = rootCauses
      .slice(0, 3)
      .map((rc) => {
        const service = rc.service || "Unknown";
        const region = rc.region || "Unknown";
        const usageType = rc.usageType || "Unknown";
        return `- ${service} (${region}): ${usageType}`;
      })
      .join("\n");
  }

  const blocks = [
    {
      type: "header",
      text: {
        type: "plain_text",
        text: `:chart_with_upwards_trend: AWS Cost Anomaly Detected`,
        emoji: true,
      },
    },
    {
      type: "section",
      text: {
        type: "mrkdwn",
        text: [
          `*Account:* ${accountDisplay}`,
          `*Monitor:* ${monitorName}`,
          `*Anomaly ID:* ${anomalyId.slice(-8)}`,
          `*Impact:* ${totalImpact}`,
          `*Actual Spend:* ${totalActualSpend}`,
          `*Expected Spend:* ${totalExpectedSpend}`,
          `*Period:* ${startDate} - ${endDate}`,
        ].join("\n"),
      },
    },
  ];

  if (rootCauseText) {
    blocks.push({
      type: "section",
      text: {
        type: "mrkdwn",
        text: `*Root Causes:*\n${rootCauseText}`,
      },
    });
  }

  return {
    username: "AWS Budget Alerts",
    icon_emoji: ":money_with_wings:",
    attachments: [
      {
        color: "#E01E5A",
        fallback: `:chart_with_upwards_trend: Cost Anomaly: ${monitorName} - Impact: ${totalImpact}`,
        blocks,
      },
    ],
  };
}

function formatCloudWatchAlarm(alarm) {
  const state = ALARM_STATES[alarm.NewStateValue] || {
    emoji: ":bell:",
    color: NEUTRAL_COLOR,
    phrase: alarm.NewStateValue,
  };
  const alarmName = alarm.AlarmName;
  const region = extractRegionFromArn(alarm.AlarmArn) || alarm.Region || "Unknown";
  const accountId = alarm.AWSAccountId || extractAccountIdFromArn(alarm.AlarmArn) || "Unknown";
  const accountDisplay = AWS_ACCOUNT_NAME ? `${AWS_ACCOUNT_NAME} (${accountId})` : accountId;

  const blocks = [
    {
      type: "header",
      text: {
        type: "plain_text",
        text: truncate(`${state.emoji} ${alarmName} ${state.phrase}`, SLACK_HEADER_LIMIT),
        emoji: true,
      },
    },
  ];

  if (alarm.AlarmDescription) {
    blocks.push({
      type: "section",
      text: { type: "mrkdwn", text: `*Description:*\n${truncate(alarm.AlarmDescription, ALARM_TEXT_LIMIT)}` },
    });
  }

  if (alarm.NewStateReason) {
    blocks.push({
      type: "section",
      text: { type: "mrkdwn", text: `*Reason:*\n${truncate(alarm.NewStateReason, ALARM_TEXT_LIMIT)}` },
    });
  }

  blocks.push(
    {
      type: "section",
      fields: [
        { type: "mrkdwn", text: `*State:*\n${alarm.OldStateValue || "Unknown"} → ${alarm.NewStateValue}` },
        { type: "mrkdwn", text: `*Region:*\n${region}` },
        { type: "mrkdwn", text: `*Time:*\n${alarm.StateChangeTime || "Unknown"}` },
      ],
    },
    {
      type: "context",
      elements: [{ type: "mrkdwn", text: `Account: ${accountDisplay}` }],
    }
  );

  return {
    attachments: [
      {
        color: state.color,
        fallback: `${state.emoji} CloudWatch Alarm: ${alarmName} ${state.phrase}`,
        blocks,
      },
    ],
  };
}

function guardDutySeverity(value) {
  if (value >= 9) return { label: "Critical", emoji: ":rotating_light:", color: "danger" };
  if (value >= 7) return { label: "High", emoji: ":rotating_light:", color: "danger" };
  if (value >= 4) return { label: "Medium", emoji: ":warning:", color: "warning" };
  return { label: "Low", emoji: ":information_source:", color: NEUTRAL_COLOR };
}

function guardDutyResource(resource = {}) {
  const id =
    resource.instanceDetails?.instanceId ||
    resource.accessKeyDetails?.userName ||
    resource.s3BucketDetails?.[0]?.name ||
    resource.rdsDbInstanceDetails?.dbInstanceIdentifier ||
    resource.lambdaDetails?.functionName ||
    resource.eksClusterDetails?.name ||
    resource.ecsClusterDetails?.name;
  const type = resource.resourceType || "Unknown";
  return id ? `${type} ${id}` : type;
}

function isSampleFinding(finding) {
  return finding.service?.additionalInfo?.sample === true;
}

function guardDutyLogBody(finding) {
  const severity = guardDutySeverity(Number(finding.severity) || 0);
  let body = `${finding.type || "Unknown type"} (${severity.label} ${finding.severity ?? "?"}) on ${guardDutyResource(finding.resource)} in ${finding.region || "Unknown"}`;
  if (isSampleFinding(finding)) body += " [sample]";
  if (finding.title) body += `: ${finding.title.replace(/\s+/g, " ").slice(0, 300)}`;
  return body;
}

function formatGuardDutyFinding(finding) {
  const severity = guardDutySeverity(Number(finding.severity) || 0);
  const region = finding.region || "Unknown";
  const accountId = finding.accountId || "Unknown";
  const accountDisplay = AWS_ACCOUNT_NAME ? `${AWS_ACCOUNT_NAME} (${accountId})` : accountId;
  const sample = isSampleFinding(finding) ? "[sample] " : "";
  const title = finding.title || finding.type || "GuardDuty finding";

  const fields = [
    { type: "mrkdwn", text: `*Type:*\n\`${finding.type || "Unknown"}\`` },
    { type: "mrkdwn", text: `*Severity:*\n${severity.label} (${finding.severity ?? "?"})` },
    { type: "mrkdwn", text: `*Resource:*\n${guardDutyResource(finding.resource)}` },
    { type: "mrkdwn", text: `*Region:*\n${region}` },
  ];

  if (finding.service?.count > 1) {
    fields.push({ type: "mrkdwn", text: `*Occurrences:*\n${finding.service.count}` });
  }

  if (finding.id && finding.region) {
    const url = `https://${region}.console.aws.amazon.com/guardduty/home?region=${region}#/findings?macros=current&fId=${finding.id}`;
    fields.push({ type: "mrkdwn", text: `*Console:*\n<${url}|View in GuardDuty>` });
  }

  const blocks = [
    {
      type: "header",
      text: {
        type: "plain_text",
        text: truncate(`${severity.emoji} ${sample}GuardDuty: ${title}`, SLACK_HEADER_LIMIT),
        emoji: true,
      },
    },
  ];

  if (finding.description) {
    blocks.push({
      type: "section",
      text: { type: "mrkdwn", text: truncate(finding.description, ALARM_TEXT_LIMIT) },
    });
  }

  blocks.push(
    { type: "section", fields },
    {
      type: "context",
      elements: [{ type: "mrkdwn", text: `Account: ${accountDisplay}` }],
    }
  );

  return {
    attachments: [
      {
        color: severity.color,
        fallback: `${severity.emoji} ${sample}GuardDuty ${severity.label}: ${finding.type || title}`,
        blocks,
      },
    ],
  };
}

function extractRegionFromArn(arn) {
  if (!arn) return null;
  const parts = arn.split(":");
  return parts.length >= 4 ? parts[3] : null;
}

function extractAccountIdFromArn(arn) {
  if (!arn) return null;
  const parts = arn.split(":");
  return parts.length >= 5 ? parts[4] : null;
}

function getEventCategory(eventMessage) {
  // RDS appends "See the database error log for details." to many non-failure
  // messages (e.g. successful upgrades); strip it before keyword matching so
  // the literal "error" doesn't trigger the failure category.
  const message = (eventMessage || "")
    .toLowerCase()
    .replace(/see the database error log for details\.?/g, "");

  if (message.includes("failover") || message.includes("failed over")) {
    return EVENT_CATEGORIES.failover;
  }
  if (message.includes("failure") || message.includes("failed") || message.includes("error")) {
    return EVENT_CATEGORIES.failure;
  }
  if (/storage-full|maximum storage threshold|storage.*(exhausted|\blow\b|unable to scale)/.test(message)) {
    return EVENT_CATEGORIES.failure;
  }
  if (message.includes("maintenance") || message.includes("patching") || message.includes("upgrade")) {
    return EVENT_CATEGORIES.maintenance;
  }
  if (message.includes("backup") || message.includes("snapshot")) {
    return EVENT_CATEGORIES.backup;
  }
  if (message.includes("recovery") || message.includes("recovered") || message.includes("restored")) {
    return EVENT_CATEGORIES.recovery;
  }
  if (message.includes("notification") || message.includes("started") || message.includes("completed")) {
    return EVENT_CATEGORIES.notification;
  }

  return EVENT_CATEGORIES.default;
}

function formatRdsAlert(rdsEvent) {
  const eventMessage = rdsEvent["Event Message"] || "Unknown event";
  const sourceId = rdsEvent["Source ID"] || "Unknown";
  const sourceArn = rdsEvent["Source ARN"] || "";
  const eventTime = rdsEvent["Event Time"] || new Date().toISOString();
  const identifierLink = rdsEvent["Identifier Link"] || "";

  const region = extractRegionFromArn(sourceArn);
  const accountId = extractAccountIdFromArn(sourceArn) || "Unknown";
  const category = getEventCategory(eventMessage);

  const fields = [
    { type: "mrkdwn", text: `*Database:*\n\`${sourceId}\`` },
  ];

  if (region) {
    fields.push({ type: "mrkdwn", text: `*Region:*\n${region}` });
  }

  fields.push({ type: "mrkdwn", text: `*Time:*\n${eventTime}` });

  if (identifierLink) {
    fields.push({ type: "mrkdwn", text: `*Console:*\n<${identifierLink}|View in AWS>` });
  }

  const blocks = [
    {
      type: "header",
      text: {
        type: "plain_text",
        text: `${category.emoji} RDS Event`,
        emoji: true,
      },
    },
    {
      type: "section",
      text: {
        type: "mrkdwn",
        text: `*${eventMessage}*`,
      },
    },
    {
      type: "section",
      fields,
    },
    {
      type: "context",
      elements: [
        {
          type: "mrkdwn",
          text: `Account: ${AWS_ACCOUNT_NAME ? `${AWS_ACCOUNT_NAME} (${accountId})` : accountId}`,
        },
      ],
    },
  ];

  return {
    attachments: [
      {
        color: category.color,
        fallback: `${category.emoji} RDS Event: ${eventMessage}`,
        blocks,
      },
    ],
  };
}
