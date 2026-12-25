import { EOL_WARNING_MONTHS, EOL_URGENT_DAYS, AWS_ACCOUNT_NAME } from "./config.mjs";
import { SLACK_TEXT_LIMIT, truncate } from "./slack.mjs";

const DAYS_PER_MONTH = 30.44;
const MAX_BLOCKS = 10;
const MAX_ENTRY_LENGTH = 600;

const daysUntil = (date, now) => (new Date(date) - now) / (1000 * 60 * 60 * 24);

const isoDate = (date) => new Date(date).toISOString().split("T")[0];

export function supportStatus({ standardEnd, extendedEnd }, now) {
  if (!standardEnd) return null;

  const standardDays = daysUntil(standardEnd, now);
  if (standardDays > EOL_WARNING_MONTHS * DAYS_PER_MONTH) return null;
  if (standardDays >= 0) return running("standard", "warning", standardEnd, standardDays);

  const extendedDays = extendedEnd ? daysUntil(extendedEnd, now) : -1;
  if (extendedDays < 0) {
    return { severity: "expired", phase: "ended", endDate: isoDate(extendedEnd || standardEnd), daysRemaining: 0 };
  }
  return running("extended", "extended", extendedEnd, extendedDays);
}

function running(phase, severity, end, days) {
  return {
    severity: days <= EOL_URGENT_DAYS ? "urgent" : severity,
    phase,
    endDate: isoDate(end),
    daysRemaining: Math.floor(days),
  };
}

export function statusText({ phase, endDate, daysRemaining }) {
  if (phase === "ended") return `support ended on ${endDate}`;
  const remaining = daysRemaining < 60 ? `${daysRemaining} day(s)` : `${Math.round(daysRemaining / DAYS_PER_MONTH)} month(s)`;
  return `${phase} support ends on ${endDate}, ${remaining} remaining`;
}

const GROUPS = [
  { title: `:rotating_light: *Ends within ${EOL_URGENT_DAYS} days:*`, severity: "urgent" },
  { title: ":rotating_light: *Support ended:*", severity: "expired" },
  { title: ":moneybag: *In extended support:*", severity: "extended" },
  { title: `:large_yellow_circle: *Ends within ${EOL_WARNING_MONTHS} months:*`, severity: "warning" },
];

export const errorText = (e) => `region \`${e.region}\`: check failed: ${e.message}`;

export function summarizeSupport(findings, describe) {
  return [
    ...findings.filter((f) => f.checkError).map((e) => `${e.region}: check failed: ${e.message}`),
    ...findings.filter((f) => !f.checkError).map((f) => `${describe(f)}: ${statusText(f)}`),
  ];
}

export function supportReport({ title, unit, findings, describe }) {
  const errors = findings.filter((f) => f.checkError);
  const versions = findings.filter((f) => !f.checkError);

  const entries = [
    ...errors.map((e, i) => (i === 0 ? ":x: *Check errors:*\n\n" : "") + `* ${errorText(e)}`),
    ...GROUPS.flatMap(({ title: groupTitle, severity }) =>
      versions
        .filter((f) => f.severity === severity)
        .map((f, i) => (i === 0 ? `\n${groupTitle}\n\n` : "") + `* ${describe(f)}`)),
  ].map((entry) => truncate(entry, MAX_ENTRY_LENGTH));

  const errorCount = errors.length > 0 ? `, ${errors.length} check error(s)` : "";
  const counts = `${versions.length} ${unit}(s) near or past the end of standard support${errorCount}`;
  const texts = [`${title}\n\n${counts}\n`];
  let shown = 0;
  for (const entry of entries) {
    if (texts.at(-1).length + entry.length + 1 > SLACK_TEXT_LIMIT) {
      if (texts.length === MAX_BLOCKS) break;
      texts.push(entry.trimStart());
    } else {
      texts[texts.length - 1] += `\n${entry}`;
    }
    shown += 1;
  }

  const left = entries.length - shown;
  const footer = `${left > 0 ? `${left} more not shown\n` : ""}Account: ${AWS_ACCOUNT_NAME || "Unknown"}`;

  return {
    text: `${title}: ${versions.length} warning(s)${errorCount}`,
    blocks: [...texts, footer].map((text) => ({ type: "section", text: { type: "mrkdwn", text } })),
  };
}
