import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import https from "node:https";
import { it } from "node:test";
import { SecretsManagerClient } from "./secret-stub.mjs";

delete process.env.SLACK_CHANNEL;

function mockSlack(t, statuses) {
  const paths = [];
  t.mock.method(https, "request", ({ path }, callback) => {
    paths.push(path);
    const req = new EventEmitter();
    req.write = () => {};
    req.end = () => {
      const res = new EventEmitter();
      res.statusCode = statuses.shift();
      callback(res);
      res.emit("end");
    };
    return req;
  });
  return paths;
}

function secret(path) {
  return { SecretString: JSON.stringify({ ROTATED_URL: "https://hooks.slack.example/" + path }) };
}

it("retries after Secrets Manager rejects a request", async (t) => {
  const { postToSlack } = await import("../../src/aws-events-to-slack/lib/slack.mjs?retry");
  const paths = mockSlack(t, [200]);
  const send = t.mock.method(SecretsManagerClient.prototype, "send", async () => secret("current"));
  send.mock.mockImplementationOnce(async () => { throw new Error("unavailable"); });
  await assert.rejects(postToSlack({}), /unavailable/);
  await postToSlack({});
  assert.deepEqual(paths, ["/current"]);
});

it("keeps malformed secret content out of the error", async (t) => {
  const { postToSlack } = await import("../../src/aws-events-to-slack/lib/slack.mjs?invalid");
  t.mock.method(SecretsManagerClient.prototype, "send", async () => ({ SecretString: "invalid-example" }));
  await assert.rejects(postToSlack({}), {
    message: "Invalid Slack secret. Check the webhook field and bot token.",
  });
});

for (const status of [403, 404]) {
  it("refreshes the webhook after HTTP " + status, async (t) => {
    const { postToSlack } = await import("../../src/aws-events-to-slack/lib/slack.mjs?" + status);
    const paths = mockSlack(t, [status, 200]);
    const send = t.mock.method(SecretsManagerClient.prototype, "send", async () => secret("new"));
    send.mock.mockImplementationOnce(async () => secret("old"));
    await assert.rejects(postToSlack({}), new RegExp(String(status)));
    await postToSlack({});
    assert.deepEqual(paths, ["/old", "/new"]);
  });
}
