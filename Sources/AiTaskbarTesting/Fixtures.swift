import Foundation

public enum Fixtures {
    public static let anthropicUsage200 = #"""
    {
      "five_hour": { "utilization": 47.2, "resets_at": "2026-05-27T22:00:00Z",
                     "used": 471, "limit": 1000 },
      "seven_day": { "utilization": 12.0, "resets_at": "2026-06-02T11:00:00Z" },
      "seven_day_opus": { "utilization": 0.0 },
      "limits": [
        { "kind": "session", "group": "session", "percent": 47, "severity": "normal",
          "resets_at": "2026-05-27T22:00:00Z", "scope": null, "is_active": false },
        { "kind": "weekly_all", "group": "weekly", "percent": 12, "severity": "normal",
          "resets_at": "2026-06-02T11:00:00Z", "scope": null, "is_active": false },
        { "kind": "weekly_scoped", "group": "weekly", "percent": 88, "severity": "warning",
          "resets_at": "2026-06-02T11:00:00Z",
          "scope": { "model": { "id": null, "display_name": "Fable" }, "surface": null },
          "is_active": true }
      ],
      "extra_usage": { "is_enabled": true, "monthly_limit": 2000, "used_credits": 245,
                       "utilization": 12.25, "currency": "USD", "decimal_places": 2 }
    }
    """#

    /// `GET /api/oauth/usage?cedar_ember=1` as the Claude Code CLI surface,
    /// shape copied from a real Max account on 2026-11-12 (weekly raised to
    /// 95% so the reset rule fires; `event_props` kept to prove it is never
    /// decoded). Grant 3 is malformed and grant 4 paused: both are dropped.
    public static let anthropicUsageWithResets200 = #"""
    {
      "five_hour": null,
      "seven_day": { "utilization": 95.0, "resets_at": "2026-11-19T06:59:59.638773+00:00" },
      "seven_day_opus": null,
      "limits": [
        { "kind": "weekly_all", "group": "weekly", "percent": 95, "resets_at": "2026-11-19T06:59:59.638773+00:00",
          "scope": null, "is_active": true },
        { "kind": "weekly_scoped", "group": "weekly", "percent": 40, "resets_at": "2026-11-19T07:00:00+00:00",
          "scope": { "model": { "id": null, "display_name": "Fable" } }, "is_active": false }
      ],
      "extra_usage": null,
      "cedar_ember": {
        "eligible": true, "ineligible_reason": null, "at_limit": false, "exhausted": [],
        "grants": [
          { "id": "launch-2610-fable", "label": "New model launch: one Fable reset",
            "resets_total": 1, "resets_left": 1, "starts_at": "2026-11-09T18:00:00+00:00",
            "ends_at": "2027-03-09T07:59:00+00:00", "clears": ["seven_day_overage_included"],
            "paused": false, "usable_now": true, "use_requires_limit": false,
            "percent_used": { "seven_day_overage_included": 40 }, "blocking": [], "arm": null,
            "type": "full", "unavailable_reason": null, "gives_back_weekly": true },
          { "id": "full-reset-2611", "label": "One full limit reset (November 2026)",
            "resets_total": 1, "resets_left": 1, "starts_at": "2026-11-10T21:30:00+00:00",
            "ends_at": "2026-12-10T22:00:00+00:00", "clears": ["seven_day", "seven_day_overage_included"],
            "paused": false, "usable_now": true, "use_requires_limit": false,
            "percent_used": { "seven_day": 95 }, "blocking": [], "arm": null,
            "type": "weekly", "unavailable_reason": null, "gives_back_weekly": false },
          { "id": "Bad Id!", "resets_left": 1, "clears": ["five_hour"] },
          { "id": "paused-grant", "resets_left": 2, "clears": ["five_hour"], "paused": true, "type": "session" }
        ],
        "next_grant_id": "full-reset-2611",
        "weekly_resets_at": "2026-11-19T07:00:00+00:00",
        "cooldown_until": null,
        "event_props": { "surface": "claude_code_cli", "tier": "claude_max_20x", "tenure_bucket": "14-29",
                         "billing_path": "stripe", "billing_period": "unknown", "extra_usage_state": "not_configured" },
        "paused_held": false
      }
    }
    """#

    public static let openaiUsage200 = #"""
    {
      "user_id": "u_abc",
      "account_id": "acc_xyz",
      "email": "test@example.com",
      "plan_type": "plus",
      "rate_limit": {
        "primary_window": {
          "used_percent": 33.0,
          "limit_window_seconds": 18000,
          "reset_after_seconds": 10800
        },
        "secondary_window": {
          "used_percent": 4.5,
          "limit_window_seconds": 604800
        }
      },
      "credits": {
        "balance": "$4.20",
        "has_credits": true,
        "unlimited": false,
        "approx_local_messages": [5, 10]
      }
    }
    """#

    /// Earned reset summary is separate from the paid-credit balance.
    public static let openaiUsageWithReset200 = #"""
    {
      "plan_type": "pro",
      "rate_limit": {
        "primary_window": { "used_percent": 91, "limit_window_seconds": 18000 },
        "secondary_window": { "used_percent": 25, "limit_window_seconds": 604800 }
      },
      "rate_limit_reset_credits": { "available_count": 2 }
    }
    """#

    public static let openrouterCredits200 = #"""
    { "data": { "total_credits": 10.00, "total_usage": 2.50 } }
    """#

    public static let openrouterKey200 = #"""
    { "data": { "label": "primary", "usage": 2.50, "limit": 10.00,
                "is_free_tier": false } }
    """#

    /// Free-tier: no `limit` field → branch that emits "balance unknown".
    public static let openrouterKeyFreeTier200 = #"""
    { "data": { "label": "free", "usage": 0.10, "is_free_tier": true } }
    """#

    public static let openrouterActivity200 = #"""
    { "data": [
      { "model": "openai/gpt-4.1",   "usage": 3.20, "requests": 12,
        "prompt_tokens": 8000,  "completion_tokens": 2000,  "reasoning_tokens": 0 },
      { "model": "anthropic/claude-sonnet-4.6", "usage": 2.10, "requests": 8,
        "prompt_tokens": 6000,  "completion_tokens": 1500,  "reasoning_tokens": 0 },
      { "model": "google/gemini-2.5-flash", "usage": 1.50, "requests": 5,
        "prompt_tokens": 4000,  "completion_tokens": 1000,  "reasoning_tokens": 0 }
    ] }
    """#

    public static let openrouterKeyWithPeriods200 = #"""
    { "data": { "label": "primary", "usage": 12.00, "limit": 50.00,
                "usage_daily": 2.50, "usage_weekly": 18.00, "usage_monthly": 45.00,
                "limit_remaining": 38.00, "limit_reset": "monthly",
                "is_free_tier": false } }
    """#

    /// The REAL shape of a credit-funded Codex account, captured verbatim from
    /// `GET /backend-api/wham/usage` on a Pro plan whose weekly window is
    /// spent. Note `balance`: a bare decimal string, ten decimal places, and
    /// **no currency symbol** — credits are a quantity. Both message ranges
    /// are present, and `allowed: false` is what makes the credits the only
    /// reason requests still go through.
    public static let openaiCreditsFunding200 = #"""
    {
      "plan_type": "pro",
      "rate_limit": {
        "allowed": false,
        "limit_reached": true,
        "secondary_window": null,
        "primary_window": {
          "reset_at": 1789817618,
          "used_percent": 100,
          "reset_after_seconds": 425600,
          "limit_window_seconds": 604800
        }
      },
      "credits": {
        "balance": "4890.3162520000",
        "approx_cloud_messages": [196, 1223],
        "approx_local_messages": [1223, 6357],
        "has_credits": true,
        "unlimited": false,
        "overage_limit_reached": false
      }
    }
    """#

    /// Same account while a promotional grant is still active. Only the
    /// PRESENCE of `promo` is consumed — its inner shape has never been
    /// observed populated, so this fixture keeps it deliberately opaque.
    public static let openaiCreditsWithPromo200 = #"""
    {
      "plan_type": "pro",
      "promo": { "kind": "opaque-unverified-shape" },
      "rate_limit": { "allowed": true, "limit_reached": false,
                      "primary_window": { "used_percent": 10.0,
                                          "limit_window_seconds": 18000 } },
      "credits": {
        "balance": "50000.0",
        "has_credits": true,
        "unlimited": false,
        "overage_limit_reached": false
      }
    }
    """#

    /// Unmetered credits: no bar is meaningful, so none is drawn.
    public static let openaiCreditsUnlimited200 = #"""
    {
      "plan_type": "enterprise",
      "rate_limit": { "allowed": true, "limit_reached": false,
                      "primary_window": { "used_percent": 10.0,
                                          "limit_window_seconds": 18000 } },
      "credits": { "balance": "0", "has_credits": true, "unlimited": true }
    }
    """#

    /// OpenAI balance encoded as an Int (older format) — exercises the
    /// Int64 branch of OpenAICredits.balance decoding.
    public static let openaiUsageBalanceAsInt200 = #"""
    {
      "user_id": "u_int",
      "rate_limit": {
        "primary_window": { "used_percent": 20.0, "limit_window_seconds": 18000 }
      },
      "credits": { "balance": 7, "has_credits": true,
                   "approx_cloud_messages": [50, 75] }
    }
    """#

    public static let zaiUsage200 = #"""
    {
      "code": 200, "msg": "Operation successful", "success": true,
      "data": {
        "level": "lite",
        "limits": [
          { "type": "TIME_LIMIT", "unit": 5, "number": 1, "usage": 1000,
            "currentValue": 40, "remaining": 960, "percentage": 4,
            "nextResetTime": 1784333321994,
            "usageDetails": [
              { "modelCode": "search-prime", "usage": 20 },
              { "modelCode": "web-reader", "usage": 15 },
              { "modelCode": "zread", "usage": 5 }
            ] },
          { "type": "TOKENS_LIMIT", "unit": 3, "number": 5, "percentage": 24,
            "nextResetTime": 1781759602799 },
          { "type": "TOKENS_LIMIT", "unit": 6, "number": 1, "percentage": 16,
            "nextResetTime": 1782346121993 }
        ]
      }
    }
    """#

    /// `GET /api/monitor/usage/quota/limit` with the 5-hour window spent and
    /// the weekly at 21% (the measured state of 2026-11-21, resets moved to
    /// fixed instants after the tests' clock).
    public static let zaiUsageNearLimit200 = #"""
    {
      "code": 200, "msg": "Operation successful", "success": true,
      "data": {
        "level": "max",
        "limits": [
          { "type": "TOKENS_LIMIT", "unit": 3, "number": 5, "percentage": 100,
            "nextResetTime": 1795300000000 },
          { "type": "TOKENS_LIMIT", "unit": 6, "number": 1, "percentage": 21,
            "nextResetTime": 1795900000000 }
        ]
      }
    }
    """#

    /// `GET /api/biz/customer-package-reset/list?targetType=PERSONAL`, shape
    /// verbatim from 2026-11-21 (customer id replaced by a fictitious one).
    public static let zaiResetList200 = #"""
    {"code":200,"msg":"Operation successful","data":{"customerId":12345678901234567,"targetType":"PERSONAL","organizationId":null,"projectId":null,"lastFiveHourResetTime":null,"lastWeekResetTime":null,"fiveHourResets":[],"weekResets":[{"recordId":9,"grantType":"GLOBAL","expireTime":"2026-12-22 23:59:59","available":true},{"recordId":10,"grantType":"GLOBAL","expireTime":"2026-12-22 23:59:59","available":true},{"recordId":11,"grantType":"GLOBAL","expireTime":"2026-12-22 23:59:59","available":true}]},"success":true}
    """#

    public static let kimiBalance200 = #"""
    {
      "code": 0,
      "status": true,
      "scode": "0x0",
      "data": {
        "available_balance": 87.65,
        "voucher_balance": 30.00,
        "cash_balance": 57.65
      }
    }
    """#

    /// Older shape — only `balance` exposed, no available/voucher/cash split.
    public static let kimiBalanceLegacy200 = #"""
    { "code": 0, "status": true, "data": { "balance": 42.00 } }
    """#

    /// Wild shape: balance fields encoded as strings (observed in early
    /// Moonshot rollouts).
    public static let kimiBalanceStringNumbers200 = #"""
    {
      "code": 0,
      "data": {
        "available_balance": "21.50",
        "voucher_balance": "0.00",
        "cash_balance": "21.50"
      }
    }
    """#

    /// DeepSeek `/user/balance` — canonical shape. DeepSeek returns balance
    /// values as JSON **strings**. An account may carry both CNY and USD; we
    /// pick USD. Here both are present so the USD-preference branch is
    /// exercised (USD total 110 must win over the CNY 770 entry).
    public static let deepseekBalance200 = #"""
    {
      "is_available": true,
      "balance_infos": [
        { "currency": "CNY", "total_balance": "770.00", "granted_balance": "70.00", "topped_up_balance": "700.00" },
        { "currency": "USD", "total_balance": "110.00", "granted_balance": "10.00", "topped_up_balance": "100.00" }
      ]
    }
    """#

    /// DeepSeek with only a CNY entry — exercises the CNY fallback (no USD).
    public static let deepseekBalanceCNYOnly200 = #"""
    {
      "is_available": true,
      "balance_infos": [
        { "currency": "CNY", "total_balance": "500.00", "granted_balance": "0", "topped_up_balance": "500.00" }
      ]
    }
    """#

    /// DeepSeek with numeric (non-string) balance values — exercises the
    /// `flexibleDouble` int/float path of the decoder (real API sends strings,
    /// but we tolerate numbers defensively, matching the Kimi wire type).
    public static let deepseekBalanceNumbers200 = #"""
    {
      "is_available": true,
      "balance_infos": [
        { "currency": "USD", "total_balance": 42.5, "granted_balance": 2.5, "topped_up_balance": 40 }
      ]
    }
    """#

    /// DeepSeek when balance is insufficient (`is_available: false`) and no
    /// balance_infos at all — degenerate but must not crash.
    public static let deepseekBalanceInsufficient200 = #"""
    { "is_available": false }
    """#

    /// xAI prepaid balance — `total.val` is USD cents as a signed string
    /// (purchases are negative; spend is positive). $-45.00 remaining.
    public static let xaiPrepaidBalance200 = #"""
    {
      "changes": [],
      "total": { "val": "-4500" }
    }
    """#

    /// xAI invoice preview for the current billing cycle: $12.50 spent against
    /// a $200 soft limit, with $45 prepaid on file and $5 prepaid already used.
    public static let xaiInvoicePreview200 = #"""
    {
      "coreInvoice": {
        "lines": [],
        "amountAfterVat": "1250",
        "autoCreditsIssued": "0",
        "defaultCreditsIssued": "0",
        "prepaidCredits": { "val": "-4500" },
        "prepaidCreditsUsed": { "val": "500" }
      },
      "effectiveSpendingLimit": "20000",
      "defaultCredits": "0",
      "billingCycle": { "year": 2026, "month": 7 }
    }
    """#

    /// xAI invoice preview with zero spending limit (prepaid-only mode).
    public static let xaiInvoicePreviewPrepaidOnly200 = #"""
    {
      "coreInvoice": {
        "amountAfterVat": "0",
        "prepaidCredits": { "val": "-1000" },
        "prepaidCreditsUsed": { "val": "0" }
      },
      "effectiveSpendingLimit": "0",
      "billingCycle": { "year": 2026, "month": 7 }
    }
    """#

    /// Grok CLI billing credits response — `cli-chat-proxy.grok.com/v1/billing?format=credits`
    public static let grokBillingCredits200 = #"""
    {
      "config": {
        "currentPeriod": {
          "type": "USAGE_PERIOD_TYPE_WEEKLY",
          "start": "2026-09-18T18:50:18.983876+00:00",
          "end": "2026-09-25T18:50:18.983876+00:00"
        },
        "creditUsagePercent": 3.0,
        "onDemandCap": {
          "val": 0
        },
        "onDemandUsed": {
          "val": 0
        },
        "productUsage": [
          {
            "product": "GrokBuild",
            "usagePercent": 3.0
          }
        ],
        "isUnifiedBillingUser": true,
        "prepaidBalance": {
          "val": 4000
        },
        "topUpMethod": "TOP_UP_METHOD_SAVED_PAYMENT_METHOD",
        "billingPeriodStart": "2026-09-18T18:50:18.983876+00:00",
        "billingPeriodEnd": "2026-09-25T18:50:18.983876+00:00"
      }
    }
    """#

    /// Grok CLI settings response — `cli-chat-proxy.grok.com/v1/settings`
    public static let grokSettings200 = #"""
    {
      "subscription_tier_display": "SuperGrok Heavy"
    }
    """#

    /// Grok CLI auth.json fixture — `~/.grok/auth.json`
    public static let grokAuthJSON = #"""
    {
      "https://auth.x.ai::b1a00492-073a-47ea-816f-4c329264a828": {
        "key": "test-grok-token-12345",
        "auth_mode": "oidc",
        "create_time": "2026-09-18T22:41:03.836710Z",
        "user_id": "b1a00492-073a-47ea-816f-4c329264a828",
        "email": "user@example.com",
        "first_name": "Test",
        "last_name": "User",
        "principal_type": "user",
        "principal_id": "test-principal",
        "team_id": "test-team",
        "refresh_token": "test-refresh-token",
        "expires_at": "2029-09-25T07:41:03.836710Z",
        "oidc_issuer": "https://auth.x.ai",
        "oidc_client_id": "test-client-id"
      }
    }
    """#

    /// Gemini `models.list` payload — heartbeat used as a stand-in for a
    /// quota signal (Google AI doesn't expose one publicly). Three sample
    /// models so the snapshot's modelCount has something to count.
    public static let geminiModels200 = #"""
    {
      "models": [
        {
          "name": "models/gemini-2.5-pro",
          "displayName": "Gemini 2.5 Pro",
          "supportedGenerationMethods": ["generateContent", "countTokens"]
        },
        {
          "name": "models/gemini-2.5-flash",
          "displayName": "Gemini 2.5 Flash",
          "supportedGenerationMethods": ["generateContent", "countTokens"]
        },
        {
          "name": "models/gemini-2.0-flash",
          "displayName": "Gemini 2.0 Flash",
          "supportedGenerationMethods": ["generateContent"]
        }
      ]
    }
    """#

    /// Empty model list — exercises the "no models visible" branch (still a
    /// valid 200, just an API key without access).
    public static let geminiModelsEmpty200 = #"""
    { "models": [] }
    """#

    /// Antigravity CLI `/usage` JSON fixture reporting dynamic 5-hour and
    /// weekly limits for Gemini Models and third-party models.
    public static let antigravityUsage200 = #"""
    {
      "status": "SUCCESS",
      "command": {
        "name": "usage",
        "data": {
          "description": "Within each group, models share a weekly limit and a 5-hour limit.",
          "groups": [
            {
              "name": "Gemini Models",
              "description": "Models within this group: Gemini Flash, Gemini Pro",
              "buckets": [
                {
                  "id": "gemini-5h",
                  "name": "Five Hour Limit Remaining",
                  "window": "5h",
                  "remaining_fraction": 0.8365595936775208,
                  "reset_time": "2026-09-19T01:49:06Z"
                },
                {
                  "id": "gemini-weekly",
                  "name": "Weekly Limit Remaining",
                  "window": "weekly",
                  "remaining_fraction": 0.9807265996932983,
                  "reset_time": "2026-09-25T15:49:06Z"
                }
              ]
            },
            {
              "name": "Claude and GPT models",
              "description": "Models within this group: Claude Opus, Claude Sonnet, GPT-OSS",
              "buckets": [
                {
                  "id": "3p-5h",
                  "name": "Five Hour Limit Remaining",
                  "window": "5h",
                  "remaining_fraction": 1.0,
                  "reset_time": "2026-09-19T04:52:55Z"
                },
                {
                  "id": "3p-weekly",
                  "name": "Weekly Limit Remaining",
                  "window": "weekly",
                  "remaining_fraction": 1.0,
                  "reset_time": "2026-09-25T23:52:55Z"
                }
              ]
            }
          ]
        }
      }
    }
    """#

    /// Synthetic OAuth refresh response.
    public static let oauthRefresh200 = #"""
    { "access_token": "new.acc.tk", "refresh_token": "new.ref.tk", "expires_in": 28800 }
    """#

    // MARK: - Statuspage v2 service status

    /// Canonical Statuspage summary. The unrelated component is deliberately
    /// down while the page indicator is green so descriptor scoping is pinned.
    public static let statuspageSummaryOperational200 = #"""
    {
      "page": {
        "id": "page-claude",
        "name": "Claude",
        "url": "https://status.claude.com",
        "time_zone": "Etc/UTC",
        "updated_at": "2026-09-03T11:59:00.000Z"
      },
      "status": { "indicator": "none", "description": "All Systems Operational" },
      "components": [
        {
          "id": "k8w3r06qmzrp",
          "name": "Claude API (api.anthropic.com)",
          "status": "operational",
          "created_at": "2023-07-11T17:53:10.880Z",
          "updated_at": "2026-09-03T11:58:00.000Z",
          "position": 3,
          "description": null,
          "group_id": null
        },
        {
          "id": "yyzkbfz2thpt",
          "name": "Claude Code",
          "status": "operational",
          "created_at": "2025-05-22T21:35:29.822Z",
          "updated_at": "2026-09-03T11:57:00.000Z",
          "position": 4,
          "description": "Command-line and IDE clients",
          "group_id": null
        },
        {
          "id": "unrelated-component",
          "name": "Unrelated product",
          "status": "major_outage",
          "created_at": "2025-01-01T00:00:00Z",
          "updated_at": "2026-09-03T11:56:00Z",
          "position": 99,
          "description": null,
          "group_id": null
        }
      ],
      "incidents": [],
      "scheduled_maintenances": []
    }
    """#

    public static let statuspageSummaryDegraded200 = #"""
    {
      "page": { "id": "page-claude", "name": "Claude", "url": "https://status.claude.com",
                "updated_at": "2026-09-03T11:59:00Z" },
      "status": { "indicator": "minor", "description": "Minor Service Outage" },
      "components": [
        { "id": "k8w3r06qmzrp", "name": "Claude API", "status": "degraded_performance",
          "updated_at": "2026-09-03T11:58:00Z" }
      ]
    }
    """#

    public static let statuspageSummaryPartialOutage200 = #"""
    {
      "page": { "id": "page-claude", "name": "Claude", "url": "https://status.claude.com",
                "updated_at": "2026-09-03T11:59:00Z" },
      "status": { "indicator": "major", "description": "Partial System Outage" },
      "components": [
        { "id": "k8w3r06qmzrp", "name": "Claude API", "status": "partial_outage",
          "updated_at": "2026-09-03T11:58:00Z" }
      ]
    }
    """#

    public static let statuspageSummaryMajorOutage200 = #"""
    {
      "page": { "id": "page-claude", "name": "Claude", "url": "https://status.claude.com",
                "updated_at": "2026-09-03T11:59:00Z" },
      "status": { "indicator": "critical", "description": "Major System Outage" },
      "components": [
        { "id": "k8w3r06qmzrp", "name": "Claude API", "status": "major_outage",
          "updated_at": "2026-09-03T11:58:00Z" }
      ]
    }
    """#

    public static let statuspageSummaryMaintenance200 = #"""
    {
      "page": { "id": "page-claude", "name": "Claude", "url": "https://status.claude.com",
                "updated_at": "2026-09-03T11:59:00Z" },
      "status": { "indicator": "maintenance", "description": "Service Under Maintenance" },
      "components": [
        { "id": "k8w3r06qmzrp", "name": "Claude API", "status": "under_maintenance",
          "updated_at": "2026-09-03T11:58:00Z" }
      ]
    }
    """#

    /// Unknown indicator and component tokens must decode successfully and
    /// map to the honest domain-level `unknown` state.
    public static let statuspageSummaryUnknown200 = #"""
    {
      "page": { "id": "page-claude", "name": "Claude", "url": "https://status.claude.com",
                "updated_at": "2026-09-03T11:59:00Z" },
      "status": { "indicator": "new_upstream_state", "description": "New state" },
      "components": [
        { "id": "k8w3r06qmzrp", "name": "Claude API", "status": "brand_new_state",
          "updated_at": "2026-09-03T11:58:00Z" }
      ]
    }
    """#

    /// At `2026-09-03T12:00:00Z`: active/global/long incidents intersect the
    /// six-hour window; `inc-old` ends one minute before it and `inc-future`
    /// starts one hour after now. `inc-other` is explicitly scoped away.
    public static let statuspageIncidentsWindow200 = #"""
    {
      "page": {
        "id": "page-claude",
        "name": "Claude",
        "url": "https://status.claude.com",
        "time_zone": "Etc/UTC",
        "updated_at": "2026-09-03T11:59:30Z"
      },
      "incidents": [
        {
          "id": "inc-active",
          "name": "Elevated API errors",
          "status": "monitoring",
          "impact": "minor",
          "created_at": "2026-09-03T10:00:00Z",
          "updated_at": "2026-09-03T11:50:00Z",
          "started_at": "2026-09-03T10:00:00Z",
          "resolved_at": null,
          "shortlink": "https://status.claude.com/incidents/inc-active",
          "components": [
            { "id": "k8w3r06qmzrp", "name": "Claude API", "status": "degraded_performance",
              "updated_at": "2026-09-03T11:50:00Z" },
            { "id": "yyzkbfz2thpt", "name": "Claude Code", "status": "degraded_performance",
              "updated_at": "2026-09-03T11:50:00Z" }
          ],
          "incident_updates": [
            {
              "id": "update-active",
              "status": "monitoring",
              "body": "A fix is deployed and recovery is being monitored.",
              "incident_id": "inc-active",
              "created_at": "2026-09-03T11:50:00Z",
              "updated_at": "2026-09-03T11:50:00Z",
              "display_at": "2026-09-03T11:50:00Z",
              "affected_components": [
                { "code": "k8w3r06qmzrp", "name": "Claude API",
                  "old_status": "partial_outage", "new_status": "degraded_performance" },
                { "code": "yyzkbfz2thpt", "name": "Claude Code",
                  "old_status": "partial_outage", "new_status": "degraded_performance" }
              ]
            }
          ]
        },
        {
          "id": "inc-long",
          "name": "Long-running issue",
          "status": "resolved",
          "impact": "major",
          "created_at": "2026-09-03T02:00:00Z",
          "updated_at": "2026-09-03T10:05:00Z",
          "started_at": "2026-09-03T02:00:00Z",
          "resolved_at": "2026-09-03T10:00:00Z",
          "shortlink": "https://status.claude.com/incidents/inc-long",
          "components": [
            { "id": "k8w3r06qmzrp", "name": "Claude API", "status": "operational",
              "updated_at": "2026-09-03T10:00:00Z" }
          ],
          "incident_updates": []
        },
        {
          "id": "inc-global",
          "name": "Page-wide incident without component IDs",
          "status": "resolved",
          "impact": "critical",
          "created_at": "2026-09-03T10:30:00Z",
          "updated_at": "2026-09-03T11:20:00Z",
          "started_at": "2026-09-03T10:30:00Z",
          "resolved_at": "2026-09-03T11:00:00Z",
          "shortlink": "https://status.claude.com/incidents/inc-global",
          "incident_updates": []
        },
        {
          "id": "inc-old",
          "name": "Old incident",
          "status": "resolved",
          "impact": "minor",
          "created_at": "2026-09-02T23:00:00Z",
          "updated_at": "2026-09-03T05:59:00Z",
          "started_at": "2026-09-02T23:00:00Z",
          "resolved_at": "2026-09-03T05:59:00Z",
          "incident_updates": []
        },
        {
          "id": "inc-future",
          "name": "Future incident",
          "status": "scheduled",
          "impact": "maintenance",
          "created_at": "2026-09-03T11:00:00Z",
          "updated_at": "2026-09-03T11:10:00Z",
          "started_at": "2026-09-03T13:00:00Z",
          "resolved_at": null,
          "incident_updates": []
        },
        {
          "id": "inc-other",
          "name": "Unrelated component incident",
          "status": "investigating",
          "impact": "critical",
          "created_at": "2026-09-03T11:00:00Z",
          "updated_at": "2026-09-03T11:55:00Z",
          "started_at": "2026-09-03T11:00:00Z",
          "resolved_at": null,
          "components": [
            { "id": "unrelated-component", "name": "Unrelated product", "status": "major_outage",
              "updated_at": "2026-09-03T11:55:00Z" }
          ],
          "incident_updates": []
        }
      ]
    }
    """#

    public static let statuspageMaintenancesWindow200 = #"""
    {
      "page": {
        "id": "page-claude",
        "name": "Claude",
        "url": "https://status.claude.com",
        "updated_at": "2026-09-03T11:59:40Z"
      },
      "scheduled_maintenances": [
        {
          "id": "maint-active",
          "name": "API database maintenance",
          "status": "in_progress",
          "impact": "maintenance",
          "created_at": "2026-09-03T08:30:00Z",
          "updated_at": "2026-09-03T11:40:00Z",
          "started_at": "2026-09-03T09:00:00Z",
          "resolved_at": null,
          "shortlink": "https://attacker.example/redirect",
          "scheduled_for": "2026-09-03T09:00:00Z",
          "scheduled_until": "2026-09-03T13:00:00Z",
          "components": [
            { "id": "k8w3r06qmzrp", "name": "Claude API", "status": "under_maintenance",
              "updated_at": "2026-09-03T11:40:00Z" }
          ],
          "incident_updates": [
            {
              "id": "update-maint",
              "status": "in_progress",
              "body": "Maintenance is in progress.",
              "incident_id": "maint-active",
              "created_at": "2026-09-03T11:40:00Z",
              "updated_at": "2026-09-03T11:40:00Z",
              "display_at": "2026-09-03T11:40:00Z",
              "affected_components": [
                { "code": "k8w3r06qmzrp", "name": "Claude API",
                  "old_status": "operational", "new_status": "under_maintenance" }
              ]
            }
          ]
        }
      ]
    }
    """#

    public static let statuspageIncidentUnknownTokens200 = #"""
    {
      "incidents": [
        {
          "id": "inc-unknown",
          "name": "New upstream states",
          "status": "new_phase",
          "impact": "novel_impact",
          "created_at": "2026-09-03T11:00:00Z",
          "updated_at": "2026-09-03T11:30:00Z",
          "started_at": "2026-09-03T11:00:00Z",
          "resolved_at": null,
          "incident_updates": []
        }
      ]
    }
    """#

    // MARK: - DeepSeek FlashDuty service status

    /// Canonical active-summary payload from DeepSeek's official FlashDuty
    /// status page. The active change pins explicit partial-outage state.
    public static let deepseekStatusActive200 = #"""
    {
      "request_id": "request-active",
      "data": {
        "page": {
          "page_id": 6410630422455,
          "name": "DeepSeek",
          "url_name": "deepseek",
          "type": "public",
          "custom_domain": "status.deepseek.com",
          "logo": "https://static.flashcat.cloud/deepseek-logo.png",
          "logo_url": "https://www.deepseek.com/",
          "date_view": "calendar",
          "display_uptime_mode": "chart_and_percentage",
          "components": [
            {
              "component_id": "api-service",
              "name": "API Service",
              "description": "DeepSeek API availability",
              "available_since_seconds": 1706745600,
              "order_id": 1
            },
            {
              "component_id": "chat-service",
              "section_id": "chat-section",
              "name": "Chat Service",
              "available_since_seconds": 1706745600,
              "order_id": 2
            }
          ],
          "sections": [
            {
              "section_id": "chat-section",
              "name": "Chat",
              "description": "DeepSeek chat availability",
              "order_id": 1,
              "hide_uptime": false,
              "hide_all": false
            }
          ]
        },
        "active_changes": [
          {
            "change_id": 7001,
            "page_id": 6410630422455,
            "type": "incident",
            "title": "API partially unavailable",
            "description": "We are monitoring recovery.",
            "status": "monitoring",
            "affected_components": [
              {
                "component_id": "api-service",
                "name": "API Service",
                "description": "DeepSeek API availability",
                "available_since_seconds": 1706745600,
                "order_id": 1,
                "status": "partial_outage"
              }
            ],
            "start_at_seconds": 1788433200,
            "updates": [
              {
                "update_id": "update-identified",
                "at_seconds": 1788433200,
                "status": "identified",
                "description": "The cause has been identified.",
                "component_changes": [
                  {
                    "component_id": "api-service",
                    "component_name": "API Service",
                    "status": "partial_outage"
                  }
                ]
              },
              {
                "update_id": "update-monitoring",
                "at_seconds": 1788436200,
                "status": "monitoring",
                "description": "A fix is deployed; monitoring recovery.",
                "component_changes": [
                  {
                    "component_id": "api-service",
                    "component_name": "API Service",
                    "status": "partial_outage"
                  }
                ]
              }
            ],
            "notify_subscribers": true
          }
        ]
      }
    }
    """#

    /// Canonical six-hour structure response, including impact, uptime, and
    /// linked-change records from every new structure wire type.
    public static let deepseekStatusStructure200 = #"""
    {
      "request_id": "request-structure",
      "data": {
        "section_impacts": [
          {
            "section_id": "chat-section",
            "change_id": 7001,
            "start_at_seconds": 1788433200,
            "end_at_seconds": 1788436800,
            "status": "partial_outage"
          }
        ],
        "section_uptimes": [
          {
            "section_id": "chat-section",
            "uptime": 95.5,
            "available_since_seconds": 1788415200
          }
        ],
        "component_impacts": [
          {
            "component_id": "api-service",
            "section_id": "",
            "change_id": 7001,
            "start_at_seconds": 1788433200,
            "end_at_seconds": 1788436800,
            "status": "partial_outage"
          }
        ],
        "component_uptimes": [
          {
            "component_id": "api-service",
            "section_id": "",
            "uptime": 94.25,
            "available_since_seconds": 1706745600
          }
        ],
        "linked_changes": [
          { "id": 7001, "type": "incident", "title": "API partially unavailable" }
        ]
      }
    }
    """#

    /// Canonical change-list response. At 2026-09-03T12:00:00Z the active
    /// and long-running incidents intersect the window; old/future do not.
    public static let deepseekStatusChanges200 = #"""
    {
      "request_id": "request-changes",
      "data": {
        "items": [
          {
            "change_id": 7001,
            "page_id": 6410630422455,
            "type": "incident",
            "title": "API partially unavailable",
            "description": "We are monitoring recovery.",
            "status": "monitoring",
            "affected_components": [
              {
                "component_id": "api-service",
                "name": "API Service",
                "available_since_seconds": 1706745600,
                "order_id": 1,
                "status": "partial_outage"
              }
            ],
            "start_at_seconds": 1788433200,
            "updates": [
              {
                "update_id": "update-monitoring-newer",
                "at_seconds": 1788435900,
                "status": "monitoring",
                "description": "Recovery continues.",
                "component_changes": [
                  {
                    "component_id": "api-service",
                    "component_name": "API Service",
                    "status": "partial_outage"
                  }
                ]
              }
            ],
            "notify_subscribers": true
          },
          {
            "change_id": 7002,
            "page_id": 6410630422455,
            "type": "incident",
            "title": "Long-running API outage",
            "description": "Service restored.",
            "status": "resolved",
            "affected_components": [
              {
                "component_id": "api-service",
                "name": "API Service",
                "available_since_seconds": 1706745600,
                "order_id": 1,
                "status": "operational"
              }
            ],
            "start_at_seconds": 1788400800,
            "close_at_seconds": 1788429600,
            "updates": [
              {
                "update_id": "update-outage",
                "at_seconds": 1788400800,
                "status": "investigating",
                "description": "API requests are failing.",
                "component_changes": [
                  {
                    "component_id": "api-service",
                    "component_name": "API Service",
                    "status": "full_outage"
                  }
                ]
              },
              {
                "update_id": "update-resolved",
                "at_seconds": 1788429600,
                "status": "resolved",
                "description": "Service restored.",
                "component_changes": [
                  {
                    "component_id": "api-service",
                    "component_name": "API Service",
                    "status": "operational"
                  }
                ]
              }
            ],
            "notify_subscribers": true
          },
          {
            "change_id": 7003,
            "page_id": 6410630422455,
            "type": "maintenance",
            "title": "Old maintenance",
            "description": "Completed before the window.",
            "status": "completed",
            "affected_components": [],
            "start_at_seconds": 1788400800,
            "close_at_seconds": 1788415140,
            "updates": [],
            "notify_subscribers": false
          },
          {
            "change_id": 7004,
            "page_id": 6410630422455,
            "type": "incident",
            "title": "Future incident",
            "description": "Not started.",
            "status": "scheduled",
            "affected_components": [],
            "start_at_seconds": 1788440400,
            "updates": [],
            "notify_subscribers": false
          }
        ]
      }
    }
    """#

    // MARK: - RSS service status

    /// Canonical OpenRouter incident feed with HTML, a duplicate title/start
    /// pair, long/old/future incidents, and a hostile incident URL.
    public static let openRouterStatusRSS200 = #"""
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0">
      <channel>
        <title>OpenRouter Status - Incident History</title>
        <link>status.openrouter.ai</link>
        <description>Statuspage</description>
        <lastBuildDate>Thu, 03 Sep 2026 11:55:00 GMT</lastBuildDate>
        <item>
          <title>API &amp; routing degraded</title>
          <description><![CDATA[<p><small>Sep 3, 11:30 AM UTC</small><br/><strong>MONITORING</strong> - <p>A fix &amp;amp; recovery are being monitored.</p></p>]]></description>
          <pubDate>Thu, 03 Sep 2026 11:00:00 GMT</pubDate>
          <link>status.openrouter.ai/incidents/incident-active</link>
          <guid isPermaLink="true">status.openrouter.ai/incidents/incident-active</guid>
          <category>degraded_performance</category>
          <category>monitoring</category>
        </item>
        <item>
          <title>API &amp; routing degraded</title>
          <description><![CDATA[<p><small>Sep 3, 11:45 AM UTC</small><br/><strong>MONITORING</strong> - <p>Newer duplicate update.</p></p>]]></description>
          <pubDate>Thu, 03 Sep 2026 11:00:00 GMT</pubDate>
          <link>https://status.openrouter.ai/incidents/incident-active-duplicate</link>
          <guid isPermaLink="true">duplicate-guid</guid>
          <category>degraded_performance</category>
          <category>monitoring</category>
        </item>
        <item>
          <title>Long outage</title>
          <description><![CDATA[<p><small>Sep 3, 10:00 AM UTC</small><br/><strong>RESOLVED</strong> - Service restored.</p>]]></description>
          <pubDate>Thu, 03 Sep 2026 02:00:00 GMT</pubDate>
          <link>https://status.openrouter.ai/incidents/incident-long</link>
          <guid isPermaLink="true">incident-long</guid>
          <category>major_outage</category>
          <category>resolved</category>
        </item>
        <item>
          <title>Old incident</title>
          <description><![CDATA[<p><small>Sep 3, 5:59 AM UTC</small><br/><strong>RESOLVED</strong> - Old.</p>]]></description>
          <pubDate>Thu, 03 Sep 2026 00:00:00 GMT</pubDate>
          <guid isPermaLink="false">incident-old</guid>
          <category>minor</category>
          <category>resolved</category>
        </item>
        <item>
          <title>Future incident</title>
          <description><![CDATA[<strong>INVESTIGATING</strong> - Future.]]></description>
          <pubDate>Thu, 03 Sep 2026 13:00:00 GMT</pubDate>
          <guid isPermaLink="false">incident-future</guid>
          <category>minor</category>
          <category>investigating</category>
        </item>
        <item>
          <title>Hostile link outage</title>
          <description><![CDATA[<strong>IDENTIFIED</strong> - Link must be removed.]]></description>
          <pubDate>Thu, 03 Sep 2026 11:20:00 GMT</pubDate>
          <link>https://attacker.example/steal</link>
          <guid isPermaLink="false">incident-hostile</guid>
          <category>partial_outage</category>
          <category>identified</category>
        </item>
      </channel>
    </rss>
    """#

    /// Canonical xAI RSS feed pins explicit resolved timestamps and categories.
    public static let xaiStatusRSS200 = #"""
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom">
      <channel>
        <title>xAI System Status</title>
        <link>https://status.x.ai</link>
        <description>Current status and incident history</description>
        <atom:link href="https://status.x.ai/feed.xml" rel="self" type="application/rss+xml" />
        <lastBuildDate>Thu, 03 Sep 2026 11:58:00 GMT</lastBuildDate>
        <item>
          <title>[API] Models outage</title>
          <link>https://status.x.ai/api-us-east-1/INCactive</link>
          <guid isPermaLink="false">INCactive</guid>
          <description><![CDATA[
            <h3>Status: INVESTIGATING</h3>
            <p>Severity: major_outage</p>
            <p><strong>Thu, 03 Sep 2026 11:40:00 GMT</strong></p>
            <p>We are investigating elevated errors.</p>
          ]]></description>
          <pubDate>Thu, 03 Sep 2026 11:00:00 GMT</pubDate>
          <category>major_outage</category>
          <category>investigating</category>
        </item>
        <item>
          <title>[API] Elevated latency</title>
          <link>https://status.x.ai/api-us-west-2/INCresolved</link>
          <guid isPermaLink="false">INCresolved</guid>
          <description><![CDATA[
            <h3>Status: RESOLVED</h3>
            <p>Severity: available</p>
            <p>Resolved: Thu, 03 Sep 2026 10:30:00 GMT</p>
            <p>Traffic is healthy again.</p>
          ]]></description>
          <pubDate>Thu, 03 Sep 2026 09:30:00 GMT</pubDate>
          <category>available</category>
          <category>resolved</category>
        </item>
      </channel>
    </rss>
    """#

    // MARK: - TypeSafe (Jev) — all verbatim, captured 2026-09-29

    /// `GET https://api.typesafe.ai/v1/models` with a valid key. Aliases only;
    /// microsecond `release_date`.
    public static let typesafeModels200 = #"""
    {"models":[{"name":"jev-latest","description":"The latest iteration of TypeSafe's System One Model: Jev","release_date":"2026-09-10T18:38:01.391457+00:00"},{"name":"jev-preview","description":"A preview version of `jev-latest`: should be better in most ways","release_date":"2026-09-10T18:39:06.057655+00:00"}]}
    """#

    /// Invalid key → HTTP 401.
    public static let typesafeInvalidKey401 = #"""
    {"detail":{"error_type":"authentication_error","message":"Cannot authenticate with the server. Please check your API key and try again."}}
    """#

    /// Missing key → HTTP 403.
    public static let typesafeMissingKey403 = #"""
    {"detail":{"error_type":"authentication_error","message":"Must supply an API key! Check your request and try again."}}
    """#

    /// Unknown route → HTTP 404 (routed before authentication).
    public static let typesafeNotFound404 = #"""
    {"detail":"Not Found"}
    """#

    /// TypeSafe console, billing server action (`POST /settings/billing`,
    /// `text/x-component`). Captured 2026-09-29 and anonymized: the e-mail,
    /// billing name, card and ids are placeholders, kept so tests prove the
    /// personal fields are never decoded. The `0:` record precedes the result.
    public static let typesafeBillingRSC200 = #"""
0:{"a":"$@1","f":"","b":"build-0000"}
1:{"ok":true,"data":{"billing":{"plan":"pay_as_you_go","spent":0,"freeCreditsRemaining":0,"balance":30,"purchased":30,"resetsInDays":2,"cycleLabel":"September 2026","paymentMethod":{"brand":"Visa","expMonth":1,"expYear":2030,"last4":"0000"},"autoPay":null,"credits":[{"id":"cred_00000000","amount":30,"remaining":30,"createdAt":"2026-09-29T20:03:11.935000Z","expiresAt":"2027-09-29T00:00:00Z","reason":"purchased_credits","payment":{"id":"redacted","invoiceUrl":"redacted","createdAt":"redacted","reason":"redacted","description":"redacted","amount":30,"status":"redacted"}}],"invoiceEmail":"user@example.com","billingAddress":{"name":"Example Org","line1":null,"line2":null,"city":null,"state":null,"postal_code":null,"country":"BR"},"billingAddressValid":true},"payments":[],"hasMore":false,"credits":"$1:data:billing:credits"}}
"""#

    /// `GET console.typesafe.ai/api/billing/overview` (plain JSON; replaced the
    /// server action, captured 2026-11-01, anonymized: e-mail, card, ids and
    /// invoice URL are placeholders). Same `billing` object as the action.
    public static let typesafeBillingOverviewJSON200 = #"""
    {"billing":{"plan":"pay_as_you_go","spent":0.03,"freeCreditsRemaining":0,"balance":29.96,"purchased":29.96,"resetsInDays":29,"cycleLabel":"November 2026","paymentMethod":{"kind":"card","createdAt":"2026-09-29T00:00:00Z","brand":"Visa","last4":"0000","expMonth":4,"expYear":2034},"autoPay":null,"credits":[{"id":"cred-0000","amount":30,"remaining":29.96,"createdAt":"2026-09-29T00:00:00Z","expiresAt":"2027-09-29T00:00:00Z","reason":"purchased_credits","metronomeInvoiceId":"inv-0000","payment":{"id":"pay-0000","invoiceUrl":"https://example.invalid/invoice","createdAt":"2026-09-29T00:00:00Z","reason":"x","description":"x","amount":30,"status":"paid","metronomeInvoiceId":"inv-0000"}}],"invoiceEmail":"someone@example.invalid","billingAddress":{"name":"Someone","line1":null,"line2":null,"city":null,"state":null,"postal_code":null,"country":"BR"},"billingAddressValid":true,"taxId":null},"payments":[],"hasMore":false,"credits":[]}
    """#

    /// `GET console.typesafe.ai/api/usage?granularity=hour`, anonymized
    /// (key id and name are placeholders; `userEmail`/`userId` never decoded).
    public static let typesafeUsageHour200 = #"""
{"buckets":[{"day":"2026-09-29T22:00:00+00:00","apiKeyId":"key_00000000000000000000000000000000000","apiKeyName":"example-key","userId":null,"userEmail":"","requests":4,"inputTokens":1521,"outputTokens":163}]}
"""#

    /// `GET console.typesafe.ai/api/usage?granularity=day`, anonymized.
    public static let typesafeUsageDay200 = #"""
{"buckets":[{"day":"2026-09-29","apiKeyId":"key_00000000000000000000000000000000000","apiKeyName":"example-key","userId":null,"userEmail":"","requests":4,"inputTokens":1521,"outputTokens":163}]}
"""#

    /// Shape of `GET console.typesafe.ai/settings/billing` (synthetic, the
    /// real page is ~100 KB): same-origin chunks, one off-host script.
    public static let typesafeBillingPageHTML = #"""
<!DOCTYPE html><html><head>
<script src="/_next/static/chunks/webpack-0000.js" async=""></script>
<script src="https://cdn.example.com/analytics.js"></script>
<script src="/_next/static/chunks/app/(dashboard)/settings/billing/page-1111.js" async=""></script>
<script src="/_next/static/chunks/webpack-0000.js" async=""></script>
</head><body>self.__next_f.push([1,"[\"(dashboard)\",{\"children\":[\"settings\"]}]"])</body></html>
"""#

    /// A chunk that registers the billing server action (synthetic, same
    /// pattern as the real bundle: id, then the export name within 150 chars).
    public static let typesafeBillingChunkJS = #"""
(self.webpackChunk_N_E=self.webpackChunk_N_E||[]).push([[1],{9:(e,t,r)=>{"use strict";let n=r(8),a=(0,r(7).createServerReference)("7f3a9c0e1b2d4f60718293a4b5c6d7e8f9012345ab",n.callServer,void 0,n.findSourceMapURL,"getBillingOverviewResult")}}]);
"""#

    /// What the console serves a signed-out session: the login route's RSC tree.
    public static let typesafeLoginLandingHTML = #"""
<!DOCTYPE html><html><body>self.__next_f.push([1,"2:[\"$\",\"$L3\",null,{\"tree\":[\"\",{\"children\":[\"(auth)\",{\"children\":[\"login\",{}]}]}]}]"])</body></html>
"""#

    /// `https://status.typesafe.ai/feed.rss`.
    public static let typesafeStatusRSS200 = #"""
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom">
      <channel>
        <title>Status updates | Typesafe AI</title>
        <description>Incidents and maintenance reported on status page for Typesafe AI</description>
        <link>https://status.typesafe.ai/</link>
        <language>en</language>
        <atom:link rel="self" type="application/rss+xml" href="https://status.typesafe.ai/feed"/>
        <item>
          <title>Console is unavailable.</title>
          <link>https://status.typesafe.ai/incident/1070098</link>
          <pubDate>Tue, 29 Sep 2026 22:05:00 -0000</pubDate>
          <guid isPermaLink="false">https://status.typesafe.ai/incident/1070098#550e18e738675a21321e027a4f8933195874f124031b281fab1a706539a6a76c</guid>
          <category>Incident</category>
          <description>The console may experience issues due to regularly applied maintenance.</description>
        </item>
        <item>
          <title>Maintenance: Routine operational maintenance</title>
          <link>https://status.typesafe.ai/maintenance/1077524</link>
          <pubDate>Tue, 29 Sep 2026 15:32:44 -0000</pubDate>
          <guid isPermaLink="false">https://status.typesafe.ai/incident/1077524#9f40b09b7a54ae645dd420b88c437543db8cbcfb434a4a2c65dc48b219c0dba3</guid>
          <category>Maintenance</category>
          <description>Maintenance completed</description>
        </item>
        <item>
          <title>Maintenance: Routine operational maintenance</title>
          <link>https://status.typesafe.ai/maintenance/1077524</link>
          <pubDate>Tue, 29 Sep 2026 15:02:44 -0000</pubDate>
          <guid isPermaLink="false">https://status.typesafe.ai/incident/1077524#30fcc5205c461218c5198f7e861db05b930afd441b52cacd9587907e08cad60a</guid>
          <category>Maintenance</category>
          <description>The console may experience issues due to regularly applied maintenance.</description>
        </item>
        <item>
          <title>Degradation in API Traffic</title>
          <link>https://status.typesafe.ai/incident/1076478</link>
          <pubDate>Mon, 28 Sep 2026 16:07:00 -0000</pubDate>
          <guid isPermaLink="false">https://status.typesafe.ai/incident/1076478#e8aaf1ab2e79fdff3f2f031a28ed251793a76bfd1aa531ba5a3c32b6c8fd53a7</guid>
          <category>Incident</category>
          <description>Elevated latency and error rates are resolved.</description>
        </item>
        <item>
          <title>Elevated API latency</title>
          <link>https://status.typesafe.ai/incident/1072768</link>
          <pubDate>Thu, 24 Sep 2026 07:18:00 -0000</pubDate>
          <guid isPermaLink="false">https://status.typesafe.ai/incident/1072768#1ff3dd2c5f955f4f8b43e6a1e4f28d4c1dece4a1224894c0f92d792a9553af08</guid>
          <category>Incident</category>
          <description>API latency issues are resolved.</description>
        </item>
        <item>
          <title>Elevated API latency and connection issues</title>
          <link>https://status.typesafe.ai/incident/1072436</link>
          <pubDate>Wed, 23 Sep 2026 20:56:00 -0000</pubDate>
          <guid isPermaLink="false">https://status.typesafe.ai/incident/1072436#462bbacf911ac38c16700836707f2171aa033fbd99c9cbc2d968caee9fcd11bd</guid>
          <category>Incident</category>
          <description>API latency degredation resolved.</description>
        </item>
        <item>
          <title>API issues</title>
          <link>https://status.typesafe.ai/incident/1070670</link>
          <pubDate>Mon, 21 Sep 2026 23:40:00 -0000</pubDate>
          <guid isPermaLink="false">https://status.typesafe.ai/incident/1070670#ccca3965b40d74cf2ca1e4d9b0724d6e67a0aab2d3eaf4482f72b06f13af5604</guid>
          <category>Incident</category>
          <description>We are seeing intermittent downtime and system instability. We are actively investigating.</description>
        </item>
        <item>
          <title>Console is unavailable.</title>
          <link>https://status.typesafe.ai/incident/1070098</link>
          <pubDate>Mon, 21 Sep 2026 08:16:00 -0000</pubDate>
          <guid isPermaLink="false">https://status.typesafe.ai/incident/1070098#0ffd6d4129087f5d7a63fa39081451e61c587fbfe70c158a719593a4d5a20274</guid>
          <category>Incident</category>
          <description>Issues with TypeSafe console and API are fully resolved.</description>
        </item>
      </channel>
    </rss>
    """#

    // MARK: - Meta (Muse) — SYNTHETIC, built from the field contract in
    // docs/SDD-meta-muse.md §2.2 (2026-10-12). Not verbatim captures:
    // minting a real one spends the user's login. Field names/shapes are
    // the contract; values are invented. Replace with redacted verbatim
    // captures if that trade ever becomes worth it (SDD §14).

    /// `POST https://api.meta.ai/muse-code/key`, active subscription with
    /// both windows. Carries a minted key and payment block on purpose:
    /// the decoder must ignore them and they must never reach the cache.
    public static let metaMintActive200 = #"""
    {"api_key":"LLM|synthetic-minted-key-do-not-persist","email":"user@example.com","payment_method":{"brand":"visa","last4":"4242"},"is_subs_active":true,"require_payment":false,"subs_tier_name":"Muse Code Power Usage","subs_usage":{"window":{"used_percent":37.5,"resets_at":1791900000,"window_duration_mins":300},"weekly":{"used_percent":12.0,"resets_at":1792400000}}}
    """#

    /// Active subscription, 5-hour window idle: `subs_usage` omitted.
    public static let metaMintIdle200 = #"""
    {"api_key":"LLM|synthetic-minted-key-do-not-persist","is_subs_active":true,"subs_tier_name":"Muse Code Power Usage","subs_usage":null}
    """#

    /// Pay-as-you-go account: no active subscription.
    public static let metaMintPayg200 = #"""
    {"api_key":"LLM|synthetic-minted-key-do-not-persist","is_subs_active":false}
    """#

    /// Subscription present but a payment method is still required.
    public static let metaMintBilling200 = #"""
    {"api_key":"LLM|synthetic-minted-key-do-not-persist","is_subs_active":true,"require_payment":true,"subs_tier_name":"Muse Code Power Usage"}
    """#

    // MARK: - CLI release feeds (shapes measured 2026-12-10)

    /// `registry.npmjs.org/-/package/@anthropic-ai/claude-code/dist-tags`.
    public static let npmClaudeCodeDistTags = #"""
    {"stable":"2.1.332","latest":"2.1.341","next":"2.1.345"}
    """#

    /// `registry.npmjs.org/-/package/@openai/codex/dist-tags`, trimmed: the
    /// real one carries ~250 per-platform alpha tags of the same shape.
    public static let npmCodexDistTags = #"""
    {"beta":"0.1.2505172116","alpha":"0.178.0-alpha.2","alpha-darwin-arm64":"0.178.0-alpha.2-darwin-arm64","latest":"0.177.0","darwin-arm64":"0.177.0-darwin-arm64"}
    """#

    /// `formulae.brew.sh/api/cask/codex.json`, trimmed (the real one also
    /// lists artifacts, URLs and analytics).
    public static let homebrewCodexCask = #"""
    {"token":"codex","full_token":"codex","name":["Codex"],"desc":"OpenAI's coding agent that runs in your terminal","homepage":"https://github.com/openai/codex","version":"0.176.0","sha256":"0000","deprecated":false,"disabled":false}
    """#

    /// `formulae.brew.sh/api/formula/gemini-cli.json`, trimmed.
    public static let homebrewGeminiFormula = #"""
    {"name":"gemini-cli","full_name":"gemini-cli","desc":"Interact with Google Gemini AI models from the command-line","versions":{"stable":"0.73.0","head":"HEAD","bottle":true},"revision":0,"deprecated":false}
    """#

    /// `api.github.com/repos/anomalyco/opencode/releases/latest`, trimmed to
    /// the fields around the three that are read.
    public static let githubOpencodeRelease = #"""
    {"url":"https://api.github.com/repos/anomalyco/opencode/releases/1","tag_name":"v2.5.1","name":"v2.5.1","draft":false,"prerelease":false,"published_at":"2026-12-09T20:00:00Z","body":"notes","assets":[]}
    """#

    /// `api.meta.ai/muse-code/channels/muse-stable` (public, no auth).
    public static let museStableChannel = #"""
    {"channel":"muse-stable","version":"1.4.28-R10562.1","manifest_url":"https://lookaside.facebook.com/lookaside/muse/download/?channel=muse&version=1.4.28-R10562.1&file=manifest.json","urgency":"none","notification_text":"","state":"public","min_version":null}
    """#

    public static func data(_ s: String) -> Data { Data(s.utf8) }
}
