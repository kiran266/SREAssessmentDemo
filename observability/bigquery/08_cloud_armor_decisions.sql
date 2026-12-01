-- 08. Cloud Armor view: what the WAF rules decided for each request.
-- enforced_outcome = DENY means the request was blocked at the edge (403 for WAF rules, 429 for the rate limit).
-- preview_outcome is only filled for rules that are in preview (armor_enforce = false); there, DENY with
-- enforced_outcome = ACCEPT means "would have been blocked, was only logged".
-- Rule priorities: 1000 SQL injection, 1010 cross-site scripting, 1020 rate limit (600 requests/min per IP), 2147483647 default allow.
SELECT
  jsonpayload_type_loadbalancerlogentry.enforcedsecuritypolicy.priority AS enforced_rule_priority,
  jsonpayload_type_loadbalancerlogentry.enforcedsecuritypolicy.outcome AS enforced_outcome,
  ARRAY_TO_STRING(jsonpayload_type_loadbalancerlogentry.enforcedsecuritypolicy.preconfiguredexprids, ';') AS matched_waf_rules,
  jsonpayload_type_loadbalancerlogentry.previewsecuritypolicy.outcome AS preview_outcome,
  httpRequest.status AS http_status,
  COUNT(*) AS requests
FROM `PROJECT_ID.lb_logs.requests`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
  AND (jsonpayload_type_loadbalancerlogentry.enforcedsecuritypolicy.name IS NOT NULL
       OR jsonpayload_type_loadbalancerlogentry.previewsecuritypolicy.name IS NOT NULL)
GROUP BY enforced_rule_priority, enforced_outcome, matched_waf_rules, preview_outcome, http_status
ORDER BY requests DESC;
