-- 04b. Top failing requests: which path returns the most 5xx / 4xx responses?
SELECT
  jsonPayload.app AS app,
  jsonPayload.method AS method,
  jsonPayload.path AS path,
  CAST(jsonPayload.status AS INT64) AS http_status,
  COUNT(*) AS occurrences,
  MIN(timestamp) AS first_seen,
  MAX(timestamp) AS last_seen
FROM `PROJECT_ID.app_logs.stdout`
WHERE jsonPayload.status >= 400
  AND timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
GROUP BY app, method, path, http_status
ORDER BY occurrences DESC
LIMIT 10;
