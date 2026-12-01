-- 03b. Request latency percentiles as seen by the load balancer (customer view), per backend.
-- httpRequest.latency is in seconds, so it is converted to milliseconds. It includes network time.
SELECT
  resource.labels.backend_service_name AS backend,
  COUNT(*) AS requests,
  ROUND(APPROX_QUANTILES(httpRequest.latency, 100)[OFFSET(50)] * 1000, 1) AS p50_ms,
  ROUND(APPROX_QUANTILES(httpRequest.latency, 100)[OFFSET(95)] * 1000, 1) AS p95_ms,
  ROUND(APPROX_QUANTILES(httpRequest.latency, 100)[OFFSET(99)] * 1000, 1) AS p99_ms
FROM `PROJECT_ID.lb_logs.requests`
WHERE httpRequest.latency IS NOT NULL
  AND timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
GROUP BY backend
ORDER BY backend;
