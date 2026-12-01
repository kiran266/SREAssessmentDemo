-- 02. Errors and warnings by app, severity and HTTP status.
-- Shows which app is failing and whether failures are server errors (5xx) or client errors (4xx).
SELECT
  jsonPayload.app AS app,
  severity,
  CAST(jsonPayload.status AS INT64) AS http_status,
  COUNT(*) AS entries,
  ROUND(AVG(jsonPayload.latency_ms), 1) AS avg_latency_ms
FROM `PROJECT_ID.app_logs.stdout`
WHERE jsonPayload.status >= 400
  AND timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
GROUP BY app, severity, http_status
ORDER BY entries DESC;
