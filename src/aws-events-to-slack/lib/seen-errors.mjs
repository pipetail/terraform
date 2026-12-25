import { createHash } from "node:crypto";

const MARKER = "CHECK_ERROR_SEEN";
const WINDOW_DAYS = 6;

const errorId = (check, { region, message }) =>
  createHash("sha256").update(`${check}|${region}|${message}`).digest("hex").slice(0, 16);

// The function keeps no state, so its own log group tells which errors an earlier run has seen.
async function readSeenIds() {
  const seen = new Set();
  try {
    const { CloudWatchLogsClient, FilterLogEventsCommand } = await import("@aws-sdk/client-cloudwatch-logs");
    const client = new CloudWatchLogsClient({});
    let nextToken;
    do {
      const response = await client.send(new FilterLogEventsCommand({
        logGroupName: process.env.AWS_LAMBDA_LOG_GROUP_NAME,
        filterPattern: `"${MARKER}"`,
        startTime: Date.now() - WINDOW_DAYS * 24 * 60 * 60 * 1000,
        nextToken,
      }));
      for (const { message } of response.events || []) {
        const id = message.match(new RegExp(`${MARKER} ([0-9a-f]{16})`))?.[1];
        if (id) seen.add(id);
      }
      nextToken = response.nextToken;
    } while (nextToken);
  } catch (error) {
    console.error("Could not read earlier check errors:", error);
    return new Set();
  }
  return seen;
}

export function trackErrors() {
  let seenIds;
  return {
    async onlyNew(check, errors) {
      if (errors.length === 0) return [];
      seenIds ??= await readSeenIds();
      return errors.filter((e) => !seenIds.has(errorId(check, e)));
    },
    markSeen(check, errors) {
      for (const id of new Set(errors.map((e) => errorId(check, e)))) console.log(`${MARKER} ${id}`);
    },
  };
}
