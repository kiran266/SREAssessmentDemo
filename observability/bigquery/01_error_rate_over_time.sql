-- 01. Application error count and error rate over time (1-minute buckets), per app.
-- The rate needs a denominator, so it is errors divided by all requests in the same bucket.
-- Source: app_logs.stdout. Health probes are not logged by the apps, so they do not dilute the rate.
SELECT
  TIMESTAMP_TRUNC(timestamp, MINUTE) AS minute,
  jsonPayload.app AS app,
  COUNT(*) AS requests,
  COUNTIF(jsonPayload.status >= 500) AS errors,
  ROUND(SAFE_DIVIDE(COUNTIF(jsonPayload.status >= 500), COUNT(*)) * 100, 2) AS error_rate_pct
FROM `PROJECT_ID.app_logs.stdout`
WHERE jsonPayload.path IS NOT NULL
  AND timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
GROUP BY minute, app
ORDER BY minute DESC, app
LIMIT 20;
