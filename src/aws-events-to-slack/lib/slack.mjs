import https from "https";
import { GetSecretValueCommand, SecretsManagerClient } from "@aws-sdk/client-secrets-manager";
import { SLACK_SECRET_ARN, SLACK_WEBHOOK_SECRET_KEY, SLACK_CHANNEL } from "./config.mjs";

const secrets = new SecretsManagerClient({ region: SLACK_SECRET_ARN.split(":")[3] });
let cached;
let expiresAt = 0;

async function readCredentials() {
  const { SecretString } = await secrets.send(new GetSecretValueCommand({ SecretId: SLACK_SECRET_ARN }));
  try {
    const fields = JSON.parse(SecretString);
    if (SLACK_CHANNEL && fields.SLACK_BOT_TOKEN) {
      return { token: fields.SLACK_BOT_TOKEN };
    }
    return { url: new URL(fields[SLACK_WEBHOOK_SECRET_KEY]) };
  } catch {
    throw new Error("Invalid Slack secret. Check the webhook field and bot token.");
  }
}

function credentials() {
  if (!cached || Date.now() >= expiresAt) {
    expiresAt = Date.now() + 300_000;
    cached = readCredentials().catch((error) => {
      cached = undefined;
      throw error;
    });
  }
  return cached;
}

// Slack rejects the ENTIRE message with invalid_attachments if any single block
// text exceeds this, so one long field drops the whole notification. AWS Health
// descriptions and JSON dumps routinely run past it — truncate instead.
export const SLACK_TEXT_LIMIT = 3000;

export function truncate(text, limit = SLACK_TEXT_LIMIT) {
  if (text.length <= limit) return text;
  if (limit <= 1) return "";
  return `${text.slice(0, limit - 2)}…`;
}

function capText(node) {
  if (typeof node?.text !== "string") return node;

  const text = truncate(node.text);
  return text === node.text ? node : { ...node, text };
}

function capBlocks(blocks) {
  return blocks.map((block) => ({
    ...block,
    ...(block.text ? { text: capText(block.text) } : {}),
    ...(block.fields ? { fields: block.fields.map(capText) } : {}),
    ...(block.elements ? { elements: block.elements.map(capText) } : {}),
  }));
}

function capMessage(message) {
  return {
    ...message,
    ...(message.blocks ? { blocks: capBlocks(message.blocks) } : {}),
    ...(message.attachments
      ? {
          attachments: message.attachments.map((attachment) =>
            attachment.blocks ? { ...attachment, blocks: capBlocks(attachment.blocks) } : attachment
          ),
        }
      : {}),
  };
}

function postViaBotToken(message, token) {
  return new Promise((resolve, reject) => {
    const body = JSON.stringify({ channel: SLACK_CHANNEL, ...message });

    const options = {
      hostname: "slack.com",
      port: 443,
      path: "/api/chat.postMessage",
      method: "POST",
      headers: {
        "Content-Type": "application/json; charset=utf-8",
        Authorization: `Bearer ${token}`,
        "Content-Length": Buffer.byteLength(body),
      },
    };

    const req = https.request(options, (res) => {
      let data = "";
      res.on("data", (chunk) => (data += chunk));
      res.on("end", () => {
        console.log(`Slack API response: ${res.statusCode} - ${data}`);
        try {
          const parsed = JSON.parse(data);
          if (parsed.ok) {
            resolve(parsed);
          } else {
            reject(new Error(`Slack API error: ${parsed.error}`));
          }
        } catch (e) {
          reject(new Error(`Slack API parse error: ${data}`));
        }
      });
    });

    req.on("error", reject);
    req.write(body);
    req.end();
  });
}

function postViaWebhook(message, url) {
  return new Promise((resolve, reject) => {
    const postData = JSON.stringify(message);

    const options = {
      hostname: url.hostname,
      port: 443,
      path: url.pathname,
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Content-Length": Buffer.byteLength(postData),
      },
    };

    const req = https.request(options, (res) => {
      let body = "";
      res.on("data", (chunk) => (body += chunk));
      res.on("end", () => {
        console.log(`Slack response: ${res.statusCode} - ${body}`);
        if (res.statusCode === 200) {
          resolve(body);
        } else {
          if (res.statusCode === 403 || res.statusCode === 404) cached = undefined;
          reject(new Error(`Slack API error: ${res.statusCode} - ${body}`));
        }
      });
    });

    req.on("error", reject);
    req.write(postData);
    req.end();
  });
}

// Slack renders a message's own `text` above its attachment, so a card that
// sets both shows its title twice. Cards put the summary in the attachment's
// `fallback`, which Slack uses for the notification preview and for clients
// that cannot render blocks.
export async function postToSlack(message) {
  const capped = capMessage(message);

  const { token, url } = await credentials();
  return token ? postViaBotToken(capped, token) : postViaWebhook(capped, url);
}

const COLOR_SEVERITY = { danger: "high", warning: "medium", good: "low" };

export function severityFromColor(color) {
  return COLOR_SEVERITY[color] || "medium";
}

// Structured line parsed by the pipetail.cloud portal to build a timeline of
// forwarded events — emit exactly once after each successful postToSlack.
// body is optional plain-text detail of what was forwarded (no Slack markup).
export function logSlackForward({ category, severity, title, body }) {
  console.log(JSON.stringify({ evt: "slack_forward", ts: new Date().toISOString(), category, severity, title, ...(body ? { body } : {}) }));
}
