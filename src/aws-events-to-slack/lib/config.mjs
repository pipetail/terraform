export const SLACK_SECRET_ARN = process.env.SLACK_SECRET_ARN;
export const SLACK_WEBHOOK_SECRET_KEY = process.env.SLACK_WEBHOOK_SECRET_KEY;
export const SLACK_CHANNEL = process.env.SLACK_CHANNEL;
export const AWS_ACCOUNT_NAME = process.env.AWS_ACCOUNT_NAME;
// Optional link shown in budget alerts pointing to where thresholds are configured.
// When unset, the link is omitted.
export const THRESHOLDS_URL = process.env.THRESHOLDS_URL;
export const AWS_REGIONS = process.env.AWS_REGIONS
  ? process.env.AWS_REGIONS.split(",").map((r) => r.trim())
  : [process.env.AWS_REGION || "eu-west-1"];
export const RDS_MAINTENANCE_IGNORED_ACTIONS = (process.env.RDS_MAINTENANCE_IGNORED_ACTIONS || "")
  .split(",")
  .map((a) => a.trim())
  .filter(Boolean);

// ElastiCache has no API for support dates. This follows the published schedule, which lists
// no date for Redis OSS 7 or Valkey:
// https://docs.aws.amazon.com/AmazonElastiCache/latest/dg/extended-support-versions.html
export const ELASTICACHE_SUPPORT_DATES = {
  redis: {
    "4": { standardEnd: "2026-01-31", extendedEnd: "2029-01-31" },
    "5": { standardEnd: "2026-01-31", extendedEnd: "2029-01-31" },
    "6": { standardEnd: "2027-01-31", extendedEnd: "2030-01-31" },
  },
};

export const REDIS_MAJORS_WITHOUT_DATES = new Set(["7"]);

export const EOL_WARNING_MONTHS = parseInt(process.env.EOL_WARNING_MONTHS) || 6;
export const EOL_URGENT_DAYS = parseInt(process.env.EOL_URGENT_DAYS) || 14;
export const CERT_EXPIRY_WARNING_DAYS = parseInt(process.env.CERT_EXPIRY_WARNING_DAYS) || 30;
export const CERT_EXPIRY_URGENT_DAYS = parseInt(process.env.CERT_EXPIRY_URGENT_DAYS) || 7;
export const ELASTICACHE_UPDATE_URGENT_DAYS = parseInt(process.env.ELASTICACHE_UPDATE_URGENT_DAYS) || 14;
export const SAVINGS_PLAN_WARNING_DAYS = parseInt(process.env.SAVINGS_PLAN_WARNING_DAYS) || 60;
export const ACCESS_KEY_WARNING_DAYS = parseInt(process.env.ACCESS_KEY_WARNING_DAYS) || 90;
export const EBS_SNAPSHOT_AGE_DAYS = parseInt(process.env.EBS_SNAPSHOT_AGE_DAYS) || 180;
export const AMI_STALE_AGE_DAYS = parseInt(process.env.AMI_STALE_AGE_DAYS) || 365;
