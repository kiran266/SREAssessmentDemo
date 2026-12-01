-- 04a. Slowest paths: where does time go?
SELECT
  jsonPayload.app AS app,
  jsonPayload.path AS path,
  COUNT(*) AS requests,
  ROUND(AVG(jsonPayload.latency_ms), 1) AS avg_ms,
  ROUND(APPROX_QUANTILES(jsonPayload.latency_ms, 100)[OFFSET(95)], 1) AS p95_ms,
  ROUND(MAX(jsonPayload.latency_ms), 1) AS max_ms
FROM `PROJECT_ID.app_logs.stdout`
WHERE jsonPayload.latency_ms IS NOT NULL
  AND timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
GROUP BY app, path
HAVING requests >= 10
ORDER BY p95_ms DESC
LIMIT 10;
