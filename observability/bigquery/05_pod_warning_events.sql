-- 05. Pod / cluster investigation from Kubernetes event logs.
-- Restart and crash problems show up as Warning events (BackOff, Unhealthy, Failed, OOMKilling,
-- FailedScheduling). This lists warnings by cluster and namespace so you can see where to look.
SELECT
  resource.labels.cluster_name AS cluster,
  COALESCE(jsonPayload.metadata.namespace, resource.labels.namespace_name) AS namespace,
  jsonPayload.reason AS reason,
  COUNT(*) AS events,
  MIN(timestamp) AS first_seen,
  MAX(timestamp) AS last_seen,
  ANY_VALUE(SUBSTR(jsonPayload.message, 1, 120)) AS sample_message
FROM `PROJECT_ID.gke_system_logs.events`
WHERE jsonPayload.type = 'Warning'
  AND timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
GROUP BY cluster, namespace, reason
ORDER BY events DESC
LIMIT 15;
