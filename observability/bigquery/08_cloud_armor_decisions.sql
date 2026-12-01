-- 08. Cloud Armor view: what the WAF rules decided for each request, in preview and enforced mode.
-- preview_outcome = DENY with enforced_outcome = ACCEPT means "this rule would have blocked the request but is only logging".
-- Rule priorities: 1000 SQL injection, 1010 cross-site scripting, 1020 rate limit (600 requests/min per IP), 2147483647 default allow.
SELECT
  jsonpayload_type_loadbalancerlogentry.previewsecuritypolicy.priority AS preview_rule_priority,
  jsonpayload_type_loadbalancerlogentry.previewsecuritypolicy.outcome AS preview_outcome,
  ARRAY_TO_STRING(jsonpayload_type_loadbalancerlogentry.previewsecuritypolicy.preconfiguredexprids, ';') AS matched_waf_rules,
  jsonpayload_type_loadbalancerlogentry.enforcedsecuritypolicy.outcome AS enforced_outcome,
  COUNT(*) AS requests,
  COUNTIF(httpRequest.status >= 400) AS client_or_server_errors
FROM `PROJECT_ID.lb_logs.requests`
WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR)
  AND jsonpayload_type_loadbalancerlogentry.previewsecuritypolicy.name IS NOT NULL
GROUP BY preview_rule_priority, preview_outcome, matched_waf_rules, enforced_outcome
ORDER BY requests DESC;
