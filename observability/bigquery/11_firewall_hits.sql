-- 11. Firewall rule hits: which rule allowed or denied traffic to the nodes, from where, and how often.
-- Source: network_logs (firewall rule logging on sre-allow-lb-health-checks, sre-allow-internal, sre-allow-iap-ssh).
-- Only rules with logging turned on are listed. Traffic that no rule allows is dropped by the implied deny and is NOT logged.
SELECT
  jsonPayload.rule_details.reference AS firewall_rule,
  jsonPayload.disposition AS disposition,
  jsonPayload.connection.dest_port AS dest_port,
  jsonPayload.instance.region AS region,
  COUNT(*) AS hits,
  COUNT(DISTINCT jsonPayload.connection.src_ip) AS distinct_sources
FROM `PROJECT_ID.network_logs.compute_googleapis_com_firewall`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
GROUP BY firewall_rule, disposition, dest_port, region
ORDER BY hits DESC;
