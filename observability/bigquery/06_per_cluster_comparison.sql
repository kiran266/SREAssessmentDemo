-- 06. Per-cluster comparison: shows traffic distribution and whether either cluster is degraded.
-- During a failover test, all traffic moves to one cluster and the other drops to zero.
SELECT
  jsonPayload.cluster AS cluster,
  jsonPayload.app AS app,
  COUNT(*) AS requests,
  COUNTIF(jsonPayload.status >= 500) AS errors,
  ROUND(SAFE_DIVIDE(COUNTIF(jsonPayload.status >= 500), COUNT(*)) * 100, 2) AS error_rate_pct,
  ROUND(APPROX_QUANTILES(jsonPayload.latency_ms, 100)[OFFSET(95)], 1) AS p95_ms,
  COUNT(DISTINCT jsonPayload.pod) AS pods_serving
FROM `PROJECT_ID.app_logs.stdout`
WHERE jsonPayload.path IS NOT NULL
  AND timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
GROUP BY cluster, app
ORDER BY cluster, app;
