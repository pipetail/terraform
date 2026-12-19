import assert from "node:assert/strict";
import { registerHooks } from "node:module";

process.env.SLACK_SECRET_ARN = "arn:aws:secretsmanager:eu-west-1:123456789012:secret:example-AbCdEf";
process.env.SLACK_WEBHOOK_SECRET_KEY = "ROTATED_URL";
export let reads = 0;

export class GetSecretValueCommand {
  constructor({ SecretId }) {
    assert.equal(SecretId, process.env.SLACK_SECRET_ARN);
  }
}

export class SecretsManagerClient {
  constructor({ region }) {
    assert.equal(region, "eu-west-1");
  }

  async send() {
    reads++;
    return {
      SecretString: JSON.stringify({
        ROTATED_URL: "https://hooks.slack.example/services/T000/B000/XXXX",
        SLACK_BOT_TOKEN: "xoxb-example",
      }),
    };
  }
}

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === "@aws-sdk/client-secrets-manager") {
      return { url: import.meta.url, shortCircuit: true };
    }
    return nextResolve(specifier, context);
  },
});
