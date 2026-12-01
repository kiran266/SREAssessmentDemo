-- 12. VPC flow logs: who sends traffic to each GKE workload, and how much.
-- Source: network_logs (flow logs, 5-minute aggregation, 50% sampling, so counts are samples, not totals).
-- reporter = 'DEST' keeps one record per flow (the receiving side); without it each flow is counted twice.
-- Return traffic uses random high ports, so the port is left out of the grouping.
-- 35.191.0.0/16 and 130.211.0.0/22 are Google load balancer and health check ranges; 10.x is the VPC; anything else is external.
SELECT
  jsonPayload.dest_gke_details.cluster.cluster_name AS cluster,
  jsonPayload.dest_gke_details.pod.workload.name AS workload,
  CASE
    WHEN STARTS_WITH(jsonPayload.connection.src_ip, '35.191.') OR STARTS_WITH(jsonPayload.connection.src_ip, '130.211.') THEN 'google load balancer / health check'
    WHEN STARTS_WITH(jsonPayload.connection.src_ip, '10.') THEN 'inside the VPC'
    ELSE 'external'
  END AS source_type,
  COUNT(*) AS sampled_flows,
  SUM(CAST(jsonPayload.bytes_sent AS INT64)) AS bytes
FROM `PROJECT_ID.network_logs.compute_googleapis_com_vpc_flows`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
  AND jsonPayload.reporter = 'DEST'
  AND jsonPayload.dest_gke_details.cluster.cluster_name IS NOT NULL
GROUP BY cluster, workload, source_type
ORDER BY bytes DESC;
