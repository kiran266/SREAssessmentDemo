-- 07. Load balancer view: requests and error share by backend service and HTTP status class.
-- A rise in 502/503 here with healthy app logs points at the load balancer or backends, not the app.
SELECT
  resource.labels.backend_service_name AS backend,
  CASE
    WHEN httpRequest.status BETWEEN 200 AND 299 THEN '2xx'
    WHEN httpRequest.status BETWEEN 300 AND 399 THEN '3xx'
    WHEN httpRequest.status BETWEEN 400 AND 499 THEN '4xx'
    WHEN httpRequest.status >= 500 THEN '5xx'
    ELSE 'other'
  END AS status_class,
  COUNT(*) AS requests,
  ROUND(COUNT(*) * 100 / SUM(COUNT(*)) OVER (PARTITION BY resource.labels.backend_service_name), 2) AS pct_of_backend
FROM `PROJECT_ID.lb_logs.requests`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
GROUP BY backend, status_class
ORDER BY backend, status_class;
