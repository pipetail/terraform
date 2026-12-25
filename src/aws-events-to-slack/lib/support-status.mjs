import { EOL_WARNING_MONTHS, EOL_URGENT_MONTHS } from "./config.mjs";

const MONTH_MS = 1000 * 60 * 60 * 24 * 30.44;

const monthsUntil = (date, now) => (new Date(date) - now) / MONTH_MS;

const isoDate = (date) => new Date(date).toISOString().split("T")[0];

export function supportStatus({ standardEnd, extendedEnd }, now) {
  if (!standardEnd) return null;

  const standardMonths = monthsUntil(standardEnd, now);
  if (standardMonths > EOL_WARNING_MONTHS) return null;
  if (standardMonths >= 0) {
    return {
      severity: standardMonths <= EOL_URGENT_MONTHS ? "urgent" : "warning",
      phase: "standard",
      endDate: isoDate(standardEnd),
      monthsRemaining: Math.round(standardMonths),
    };
  }

  const extendedMonths = extendedEnd ? monthsUntil(extendedEnd, now) : -1;
  if (extendedMonths < 0) {
    return { severity: "expired", phase: "ended", endDate: isoDate(extendedEnd || standardEnd), monthsRemaining: 0 };
  }
  return {
    severity: extendedMonths <= EOL_URGENT_MONTHS ? "urgent" : "extended",
    phase: "extended",
    endDate: isoDate(extendedEnd),
    monthsRemaining: Math.round(extendedMonths),
  };
}

export function statusText({ phase, endDate, monthsRemaining }) {
  if (phase === "ended") return `support ended on ${endDate}`;
  return `${phase} support ends on ${endDate}, ${monthsRemaining} month(s) remaining`;
}

export function groupedFindings(findings, describe) {
  const groups = [
    { title: `:rotating_light: *Urgent* (≤${EOL_URGENT_MONTHS} months or ended)`, severities: ["expired", "urgent"] },
    { title: ":moneybag: *In extended support*", severities: ["extended"] },
    { title: `:large_yellow_circle: *Upcoming* (≤${EOL_WARNING_MONTHS} months)`, severities: ["warning"] },
  ];

  return groups
    .map(({ title, severities }) => ({ title, items: findings.filter((f) => severities.includes(f.severity)) }))
    .filter(({ items }) => items.length > 0)
    .map(({ title, items }) => `\n${title}:\n${items.map((f) => `\n${describe(f)}`).join("")}\n`)
    .join("");
}
