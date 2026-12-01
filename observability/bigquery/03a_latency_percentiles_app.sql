-- 03a. Request latency percentiles (p50 / p95 / p99) per app, from the application logs.
-- latency_ms is measured inside the app, so it excludes network and load balancer time.
SELECT
  jsonPayload.app AS app,
  COUNT(*) AS requests,
  ROUND(APPROX_QUANTILES(jsonPayload.latency_ms, 100)[OFFSET(50)], 1) AS p50_ms,
  ROUND(APPROX_QUANTILES(jsonPayload.latency_ms, 100)[OFFSET(95)], 1) AS p95_ms,
  ROUND(APPROX_QUANTILES(jsonPayload.latency_ms, 100)[OFFSET(99)], 1) AS p99_ms
FROM `PROJECT_ID.app_logs.stdout`
WHERE jsonPayload.latency_ms IS NOT NULL
  AND timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
GROUP BY app
ORDER BY app;
