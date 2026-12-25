import { handleSnsEvent } from "./lib/handlers/sns.mjs";
import { handleHealthEvent } from "./lib/handlers/health.mjs";
import { handleCloudTrailEvent } from "./lib/handlers/cloudtrail.mjs";
import { handleBackupEvent } from "./lib/handlers/backup.mjs";

export const handler = async (event) => {
  console.log("Received event:", JSON.stringify(event, null, 2));

  try {
    if (event.source === "aws.events" || event["detail-type"] === "Scheduled Event") {
      // The checks pull in the AWS SDK clients; load them only for the daily run, not for every alert.
      const { handleScheduledCheck } = await import("./lib/handlers/scheduled.mjs");
      return await handleScheduledCheck();
    }

    if (event.source === "aws.health") {
      return await handleHealthEvent(event);
    }

    const detailType = event["detail-type"];
    if (
      detailType === "AWS API Call via CloudTrail" ||
      detailType === "AWS Console Sign In via CloudTrail"
    ) {
      return await handleCloudTrailEvent(event);
    }

    // CloudTrail events of AWS Backup calls carry the same source, so this comes after them.
    if (event.source === "aws.backup") {
      return await handleBackupEvent(event);
    }

    if (event.Records && event.Records[0]?.Sns) {
      return await handleSnsEvent(event);
    }

    console.log("Unrecognized event type");
    return { statusCode: 200, body: "No message to send" };
  } catch (error) {
    console.error("Error processing event:", error);
    throw error;
  }
};
