import Foundation
import AiTaskbarCore
import AiTaskbarProviders
import AiTaskbarTesting

// MARK: - Runtime validation suite
//
// Runs without XCTest (Xcode-only) by using plain Swift + a small assert
// helper. Covers the same surface the XCTest suite covers, plus a few
// integration checks. Exits non-zero on any failure.
//
// Run via `make validate` or `swift run ai-taskbar-validate`.

// Swift 6: top-level `var` in an executable's main.swift is implicitly
// `@MainActor`-isolated, but `expect`/`section` are free functions callable
// from any context. Wrapping the counters in a nonisolated container keeps
// them mutable from the top-level synchronous entry point without forcing
// every helper onto the main actor.
nonisolated(unsafe) var failures: [String] = []
nonisolated(unsafe) var passed = 0

func expect(_ condition: @autoclosure () -> Bool,
            _ message: String,
            file: StaticString = #file, line: UInt = #line) {
    if condition() {
        passed += 1
        print("  ✓ \(message)")
    } else {
        let loc = "\(("\(file)" as NSString).lastPathComponent):\(line)"
        let msg = "  ✗ \(message)  [\(loc)]"
        failures.append(msg)
        print(msg)
    }
}

func section(_ name: String, _ body: () throws -> Void) {
    print("\n[\(name)]")
    do { try body() }
    catch { failures.append("  ✗ \(name) threw: \(error)"); print("  ✗ \(name) threw: \(error)") }
}

// MARK: - Tests

section("AppError") {
    let a = AppError.disabled("test")
    let b = AppError.disabled("test")
    let c = AppError.disabled("different")
    expect(a == b, "Equatable: same payload equal")
    expect(a != c, "Equatable: different payload not equal")
    expect(a.isDisabled, "isDisabled true for .disabled")
    expect(!AppError.http(status: 500, body: "x").isDisabled, "isDisabled false for non-disabled")
    expect(AppError.http(status: 500, body: "x").isTransient, "5xx is transient")
    expect(AppError.http(status: 429, body: "x").isTransient, "429 is transient")
    expect(!AppError.http(status: 401, body: "x").isTransient, "401 is not transient")
    expect(AppError.http(status: 401, body: "x").isUnauthorized, "401 is unauthorized")
    expect(!AppError.http(status: 403, body: "x").isUnauthorized, "403 is not unauthorized")
    expect(!AppError.credentials("x").isUnauthorized, "credentials is not unauthorized")
    expect(a.localizedDescription == "disabled: test",
           "LocalizedError surfaces description")
    let wrapped = AppError.wrapping(a)
    expect(wrapped == a, "wrapping AppError returns same instance")
}

section("Keychain ACL fast-fail mapping") {
    // Both suppressed-prompt codes must drive the Authorize-banner UX:
    // -25308 (trusted-app confirmation, UIFail) and -25293 (partition-list
    // password dialog blocked by KeychainPromptSuppressor).
    expect(AppError.credentials("denied (errSecInteractionNotAllowed)").isKeychainACLBlocked,
           "errSecInteractionNotAllowed message is ACL-blocked")
    expect(AppError.credentials("denied (errSecAuthFailed)").isKeychainACLBlocked,
           "errSecAuthFailed message is ACL-blocked")
    expect(!AppError.credentials("no credentials available").isKeychainACLBlocked,
           "unrelated credentials error is not ACL-blocked")
    expect(!AppError.http(status: 401, body: "errSecAuthFailed").isKeychainACLBlocked,
           "non-credentials error is not ACL-blocked")
}

section("SecurityToolCredentialReader codec") {
    // Exact-match arguments: the tool must never be handed a fuzzy query.
    expect(SecurityToolCredentialReader.arguments(service: "Claude Code-credentials", account: "u",
                                                  keychainPaths: ["/k"])
           == ["find-generic-password", "-s", "Claude Code-credentials", "-a", "u", "-w", "/k"],
           "arguments: service, account, -w, keychain path")
    expect(SecurityToolCredentialReader.arguments(service: "S", account: nil, keychainPaths: [])
           == ["find-generic-password", "-s", "S", "-a", "", "-w"],
           "arguments: nil account becomes -a \"\" (legacy account-less item, still exact)")
    expect(SecurityToolCredentialReader.decodeOutput(Data("{\"a\":1}\n".utf8)) == Data("{\"a\":1}".utf8),
           "decodeOutput: JSON keeps bytes, drops newline")
    expect(SecurityToolCredentialReader.decodeOutput(Data("7b7d\n".utf8)) == Data("{}".utf8),
           "decodeOutput: hex is decoded")
    expect(SecurityToolCredentialReader.decodeOutput(Data("\n".utf8)) == nil,
           "decodeOutput: empty answer is nil")
}

section("JSONValue round-trip") {
    let payload: JSONValue = .object([
        "tokens": .object([
            "access_token": .string("a"),
            "refresh_token": .string("r"),
            "id_token": .string("i"),
        ]),
        "account_id": .string("acc"),
        "last_refresh": .int(1764000000),
        "metrics": .array([.int(1), .double(2.5), .bool(true)]),
    ])
    let encoded = try SharedCoders.encoder.encode(payload)
    let decoded = try SharedCoders.decoder.decode(JSONValue.self, from: encoded)
    expect(decoded == payload, "JSONValue Codable round-trip preserves shape")
}

section("GeminiConfig.validate") {
    expect(GeminiConfig.validate("https://generativelanguage.googleapis.com/v1beta") != nil,
           "accepts https://generativelanguage.googleapis.com/v1beta")
    expect(GeminiConfig.validate("http://generativelanguage.googleapis.com/v1beta") == nil,
           "rejects http://")
    expect(GeminiConfig.validate("https://attacker.com/v1beta") == nil,
           "rejects unknown host")
    expect(GeminiConfig.validate("https://GENERATIVELANGUAGE.GOOGLEAPIS.COM/v1beta") != nil,
           "scheme/host case-insensitive")
    expect(GeminiConfig.validate("not a url") == nil,
           "rejects garbage")
    expect(GeminiConfig.validate("https://aiplatform.googleapis.com/v1") == nil,
           "rejects Vertex host (not in allowlist; needs OAuth)")
}

section("Wire types: Gemini fixture") {
    let parsed = try SharedCoders.decoder.decode(
        GeminiModelsResponse.self,
        from: Fixtures.data(Fixtures.geminiModels200))
    let s = parsed.toSnapshot()
    expect(s.planLabel == "Google AI Studio", "Gemini plan label")
    expect(s.modelCount == 3, "Gemini model count = 3")
    expect(s.status?.label == "API Key", "Gemini status row labeled 'API Key'")
    expect(s.status?.utilizationPercent == 0,
           "Gemini status is 0% (no quota signal)")
    expect(s.status?.detail == "3 models available",
           "Gemini detail line carries model count")

    // Empty list branch.
    let empty = try SharedCoders.decoder.decode(
        GeminiModelsResponse.self,
        from: Fixtures.data(Fixtures.geminiModelsEmpty200))
    let es = empty.toSnapshot()
    expect(es.modelCount == 0, "Gemini empty list → modelCount 0")
    expect(es.status?.detail == "API key valid (no models visible)",
           "Gemini empty list uses validity hint")
}

section("Wire types: Antigravity Gemini fixture") {
    let parsed = try SharedCoders.decoder.decode(
        AntigravityUsageResponse.self,
        from: Fixtures.data(Fixtures.antigravityUsage200))
    let s = parsed.toSnapshot()
    expect(s.planLabel == "Antigravity", "Antigravity plan label")
    expect(s.isAntigravityActive, "isAntigravityActive is true")
    // Structure, not prose (CQ-AUR-001): the App localizes it.
    expect(s.disclaimer == .antigravityRequired,
           "Antigravity disclaimer is the structured antigravityRequired notice")
    expect(s.fiveHour?.label == "Gemini (5h)", "Gemini 5h label")
    expect(abs((s.fiveHour?.utilizationPercent ?? 0) - 16.344) < 0.01,
           "Gemini 5h utilization matches fixture")
    expect(s.fiveHour?.detail == "84% remaining", "Gemini 5h detail")
    expect(s.weekly?.label == "Gemini (Weekly)", "Gemini weekly label")
    expect(abs((s.weekly?.utilizationPercent ?? 0) - 1.927) < 0.01,
           "Gemini weekly utilization matches fixture")
    expect(s.weekly?.detail == "98% remaining", "Gemini weekly detail")
    expect(s.thirdParty5Hour?.label == "Claude & GPT (5h)", "Claude & GPT 5h label")
    expect(s.thirdParty5Hour?.utilizationPercent == 0, "Claude & GPT 5h utilization 0%")
    expect(s.thirdPartyWeekly?.label == "Claude & GPT (Weekly)", "Claude & GPT weekly label")
    expect(s.thirdPartyWeekly?.utilizationPercent == 0, "Claude & GPT weekly utilization 0%")

    let snap = VendorSnapshot.gemini(s)
    expect(snap.windows.count == 4, "Antigravity exposes 4 quota windows")
    expect(abs(snap.maxUtilization - 16.344) < 0.01, "Antigravity maxUtilization matches peak")

    let errParsed = try SharedCoders.decoder.decode(
        AntigravityUsageResponse.self,
        from: Data(#"{"conversation_id":"","status":"ERROR","response":"","error":"context canceled"}"#.utf8)
    )
    expect(errParsed.status == "ERROR", "Antigravity error status decoded")
    expect(errParsed.error == "context canceled", "Antigravity error message decoded")
}

section("Wire types: DeepSeek fixture") {
    let parsed = try SharedCoders.decoder.decode(
        DeepSeekBalanceResponse.self,
        from: Fixtures.data(Fixtures.deepseekBalance200))
    let s = parsed.toSnapshot()
    expect(s.planLabel == "DeepSeek", "DeepSeek plan label")
    expect(s.currency == "USD", "DeepSeek prefers USD over CNY")
    expect(s.totalBalance == 110.00, "DeepSeek USD total balance")
    expect(s.grantedBalance == 10.00, "DeepSeek granted (promo) balance")
    expect(s.toppedUpBalance == 100.00, "DeepSeek topped-up (paid) balance")
    expect(s.isAvailable == true, "DeepSeek is_available flag")
    expect(s.balance?.label == "Balance", "DeepSeek balance window label")
    expect(s.balance?.utilizationPercent == 0, "DeepSeek balance is 0% (no quota)")
    expect(s.balance?.detail == "$110.00 available", "DeepSeek balance detail")

    // CNY fallback branch.
    let cny = try SharedCoders.decoder.decode(
        DeepSeekBalanceResponse.self,
        from: Fixtures.data(Fixtures.deepseekBalanceCNYOnly200))
    let cs = cny.toSnapshot()
    expect(cs.currency == "CNY", "DeepSeek CNY fallback currency")
    expect(cs.totalBalance == 500.00, "DeepSeek CNY total balance")
    expect(cs.balance?.detail == "¥500.00 available", "DeepSeek CNY uses ¥ symbol")

    // Numeric (non-string) balance values branch.
    let num = try SharedCoders.decoder.decode(
        DeepSeekBalanceResponse.self,
        from: Fixtures.data(Fixtures.deepseekBalanceNumbers200))
    let ns = num.toSnapshot()
    expect(ns.totalBalance == 42.5, "DeepSeek numeric total balance")

    // Insufficient / no balance_infos branch.
    let ins = try SharedCoders.decoder.decode(
        DeepSeekBalanceResponse.self,
        from: Fixtures.data(Fixtures.deepseekBalanceInsufficient200))
    let is_ = ins.toSnapshot()
    expect(is_.isAvailable == false, "DeepSeek insufficient flag")
    expect(is_.totalBalance == 0, "DeepSeek no infos → 0 balance")
}

section("Wire types: xAI fixtures") {
    let prepaid = try SharedCoders.decoder.decode(
        XAIPrepaidBalanceResponse.self,
        from: Fixtures.data(Fixtures.xaiPrepaidBalance200))
    expect(prepaid.total?.val == -4500, "xAI prepaid total cents")
    expect(prepaid.total?.usd == 45.0, "xAI prepaid absolute USD")

    let preview = try SharedCoders.decoder.decode(
        XAIInvoicePreviewResponse.self,
        from: Fixtures.data(Fixtures.xaiInvoicePreview200))
    expect(preview.coreInvoice?.amountAfterVat == 1250, "xAI spent cents")
    expect(preview.effectiveSpendingLimit == 20000, "xAI soft limit cents")
    expect(preview.billingCycle?.year == 2026, "xAI billing year")
    expect(preview.billingCycle?.month == 7, "xAI billing month")

    let payload = XAICachedPayload(prepaid: prepaid, preview: preview)
    let s = payload.toSnapshot()
    expect(s.planLabel == "xAI", "xAI plan label")
    expect(s.prepaidUSD == 45.0, "xAI prepaid USD")
    expect(s.spentUSD == 12.5, "xAI spent USD")
    expect(s.spendingLimitUSD == 200.0, "xAI limit USD")
    expect(s.prepaidUsedUSD == 5.0, "xAI prepaid used USD")
    expect(s.billingCycleLabel == "2026-07", "xAI cycle label")
    expect(s.balance?.label == "Balance", "xAI balance window")
    expect(s.balance?.utilizationPercent == 0, "xAI balance util 0")
    expect(s.balance?.detail == "$45.00 available", "xAI balance detail")
    expect(s.monthly?.label == "Monthly (2026-07)", "xAI monthly label")
    expect(abs((s.monthly?.utilizationPercent ?? 0) - 6.25) < 0.01, "xAI monthly util 6.25%")
    expect(s.monthly?.detail == "$12.50 / $200.00", "xAI monthly detail")

    let prepaidOnly = try SharedCoders.decoder.decode(
        XAIInvoicePreviewResponse.self,
        from: Fixtures.data(Fixtures.xaiInvoicePreviewPrepaidOnly200))
    let po = XAICachedPayload(prepaid: nil, preview: prepaidOnly).toSnapshot()
    expect(po.prepaidUSD == 10.0, "xAI prepaid-only falls back to invoice credits")
    expect(po.monthly?.utilizationPercent == 0, "xAI prepaid-only monthly util 0")
    expect(po.monthly?.detail == "$0.00 spent", "xAI prepaid-only detail")
}

section("Wire types: Grok CLI fixtures") {
    let billing = try SharedCoders.decoder.decode(
        GrokBillingResponse.self,
        from: Fixtures.data(Fixtures.grokBillingCredits200))
    expect(billing.config?.creditUsagePercent == 3.0, "grok credit usage percent")
    expect(billing.config?.prepaidBalance?.usd == 40.0, "grok prepaid balance USD")
    expect(billing.config?.currentPeriod?.type == "USAGE_PERIOD_TYPE_WEEKLY", "grok period type")

    let settings = try SharedCoders.decoder.decode(
        GrokSettingsResponse.self,
        from: Fixtures.data(Fixtures.grokSettings200))
    expect(settings.subscriptionTierDisplay == "SuperGrok Heavy", "grok subscription tier")

    let snap = billing.toSnapshot(planLabel: settings.subscriptionTierDisplay)
    expect(snap.planLabel == "SuperGrok Heavy", "grok snapshot plan label")
    expect(snap.weekly?.label == "Weekly", "grok weekly window label")
    expect(snap.weekly?.utilizationPercent == 3.0, "grok weekly util")
    expect(snap.weekly?.resetsAt != nil, "grok weekly resetsAt")
    expect(snap.balance?.detail == "$40.00 available", "grok balance detail")
    expect(snap.prepaidUSD == 40.0, "grok prepaid USD")
    expect(snap.prepaidUsedUSD == nil, "grok prepaid used is not balance x weekly %")
    expect(snap.disclaimer == .grokCLIRequired,
           "grok disclaimer is the structured grokCLIRequired notice")

    let cached = XAICachedPayload(grokBilling: billing, grokSettings: settings)
    let cs = cached.toSnapshot()
    expect(cs.planLabel == "SuperGrok Heavy", "grok cached payload snapshot plan label")
    expect(cs.weekly?.utilizationPercent == 3.0, "grok cached payload weekly util")
    expect(cs.disclaimer == .grokCLIRequired,
           "grok cached payload has disclaimer")

    let authEntries = try SharedCoders.decoder.decode(
        [String: GrokAuthEntry].self,
        from: Fixtures.data(Fixtures.grokAuthJSON))
    let entry = authEntries.values.first
    expect(entry?.key == "test-grok-token-12345", "grok auth entry key")
    expect(entry?.isExpired == false, "grok auth not expired")
}

section("XAIConfig.validate") {
    expect(XAIConfig.validate("https://management-api.x.ai") != nil,
           "accepts https://management-api.x.ai")
    expect(XAIConfig.validate("http://management-api.x.ai") == nil,
           "rejects http://")
    expect(XAIConfig.validate("https://attacker.com") == nil,
           "rejects unknown host")
    expect(XAIConfig.validate("https://api.x.ai") == nil,
           "rejects inference host (management only)")
    expect(XAIConfig.validate("https://MANAGEMENT-API.X.AI") != nil,
           "scheme/host case-insensitive")
    expect(XAIConfig.validate("not a url") == nil,
           "rejects garbage")
}

section("KimiConfig.validate") {
    expect(KimiConfig.validate("https://api.moonshot.ai/v1") != nil,
           "accepts https://api.moonshot.ai/v1")
    expect(KimiConfig.validate("https://api.moonshot.cn/v1") != nil,
           "accepts https://api.moonshot.cn/v1")
    expect(KimiConfig.validate("http://api.moonshot.ai/v1") == nil,
           "rejects http://")
    expect(KimiConfig.validate("https://attacker.com/v1") == nil,
           "rejects unknown host")
    expect(KimiConfig.validate("https://API.MOONSHOT.AI/v1") != nil,
           "scheme/host case-insensitive")
    expect(KimiConfig.validate("not a url") == nil,
           "rejects garbage")
}

section("Wire types: TypeSafe (Jev) fixture") {
    let parsed = try SharedCoders.decoder.decode(
        TypeSafeModelsResponse.self,
        from: Fixtures.data(Fixtures.typesafeModels200))
    let s = parsed.toSnapshot()
    expect(s.models.map(\.name) == ["jev-latest", "jev-preview"], "TypeSafe lists the two aliases")
    expect(s.models.allSatisfy { $0.releaseDate != nil }, "TypeSafe microsecond release_date parses")
    expect(s.billing == nil, "TypeSafe API key alone carries no billing")
    let snap = VendorSnapshot.typesafe(s)
    expect(snap.windows.isEmpty, "TypeSafe has no quota windows")
    expect(snap.maxUtilization == 0, "TypeSafe never feeds the menu-bar percentage")
    expect(!VendorId.typesafe.reportsUtilization, "TypeSafe cannot be pinned")
    let err = try SharedCoders.decoder.decode(
        TypeSafeErrorResponse.self,
        from: Fixtures.data(Fixtures.typesafeMissingKey403))
    expect(err.errorType == "authentication_error", "TypeSafe 403 error type decoded")
}

section("TypeSafeConfig.validate + default") {
    expect(!TypeSafeConfig().enabled, "TypeSafe is disabled by default")
    expect(TypeSafeConfig.validate("https://api.typesafe.ai") != nil, "accepts https://api.typesafe.ai")
    expect(TypeSafeConfig.validate("http://api.typesafe.ai") == nil, "rejects http://")
    expect(TypeSafeConfig.validate("https://evil.example.com") == nil, "rejects unknown host")
    expect(TypeSafeConfig.validate("https://u:p@api.typesafe.ai") == nil, "rejects userinfo")
    expect(TypeSafeConfig.validate("https://api.typesafe.ai:8443") == nil, "rejects non-443 port")
}

section("TypeSafe console (phase 2) fixtures") {
    let billing = try TypeSafeConsoleParsing.billing(fromRSC: Fixtures.typesafeBillingRSC200)
    expect(billing.balanceUSD == 30 && billing.spentUSD == 0, "TypeSafe billing balance/spent decoded")
    expect(billing.credits.count == 1, "TypeSafe live credit kept")
    let encoded = String(decoding: try SharedCoders.encoder.encode(billing), as: UTF8.self)
    expect(!encoded.contains("user@example.com") && !encoded.contains("Visa"),
           "TypeSafe billing keeps no personal data")
    let hour = try SharedCoders.decoder.decode(TypeSafeUsageResponse.self, from: Fixtures.data(Fixtures.typesafeUsageHour200))
    expect(hour.buckets.first?.inputTokens == 1521, "TypeSafe usage bucket tokens decoded")
    expect(TypeSafeConsoleParsing.actionID(inChunk: Fixtures.typesafeBillingChunkJS) != nil,
           "TypeSafe billing action id found in chunk")
    expect(TypeSafeConsoleParsing.isLoginLanding(Fixtures.typesafeLoginLandingHTML),
           "TypeSafe login landing recognized")
    expect(TypeSafeConsoleParsing.chunkURLs(inPage: Fixtures.typesafeBillingPageHTML)
        .allSatisfy { $0.host == "console.typesafe.ai" }, "TypeSafe chunks stay on the console host")
    let session = TypeSafeConsoleSession.capture([
        (name: "session", value: "a", expiresAt: nil), (name: "session_id", value: "b", expiresAt: nil),
        (name: "organization_id", value: "c", expiresAt: nil), (name: "cf_clearance", value: "x", expiresAt: nil),
    ])
    expect(session?.cookieHeader == "session=a; session_id=b; organization_id=c",
           "TypeSafe session keeps only the three login cookies")
}

section("Wire types: Meta (Muse) fixtures — synthetic (SDD §14)") {
    let active = try SharedCoders.decoder.decode(MetaMintResponse.self, from: Fixtures.data(Fixtures.metaMintActive200)).toSnapshot()
    expect(active.subscription == .active, "Meta subscription active")
    expect(active.planLabel == "Muse Code Power Usage", "Meta plan label from subs_tier_name")
    expect(active.session?.label == "Session (5h)", "Meta session label from window_duration_mins")
    expect(active.session?.utilizationPercent == 37.5, "Meta session utilization")
    expect(active.weekly?.utilizationPercent == 12.0, "Meta weekly utilization")
    let encoded = String(decoding: try SharedCoders.encoder.encode(active), as: UTF8.self)
    expect(!encoded.contains("LLM|") && !encoded.contains("4242") && !encoded.contains("user@example.com"),
           "Meta snapshot keeps no minted key, payment or email")
    let idle = try SharedCoders.decoder.decode(MetaMintResponse.self, from: Fixtures.data(Fixtures.metaMintIdle200)).toSnapshot()
    expect(idle.subscription == .active && idle.session == nil && idle.weekly == nil,
           "Meta idle subscription invents no windows")
    let payg = try SharedCoders.decoder.decode(MetaMintResponse.self, from: Fixtures.data(Fixtures.metaMintPayg200)).toSnapshot()
    expect(payg.subscription == .payAsYouGo, "Meta pay-as-you-go state")
    expect(MetaConfig().enabled == false, "Meta is disabled by default")
    expect(VendorId.meta.dashboardURL?.absoluteString == "https://dev.meta.ai", "Meta dashboard URL")

    // Scanner: one measured-shape line in a temp sessions tree.
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("muse-validate-\(UUID().uuidString)")
    let dayDir = root.appendingPathComponent("2026/10/12/session-a")
    try fm.createDirectory(at: dayDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let now = Date()
    let us = Int64(now.timeIntervalSince1970 * 1_000_000)
    let line = "{\"recorded_at\":\(us),\"payload\":{\"event\":{\"kind\":\"model_completed\",\"model\":\"muse-wonder-1.0\",\"usage\":{\"input_tokens\":1000,\"output_tokens\":100,\"cached_tokens\":250,\"cache_read_tokens\":250,\"cache_write_tokens\":0,\"reasoning_tokens\":10}}}}"
    try (line + "\n").write(to: dayDir.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)
    let est = MuseSessionScanner.estimate(now: now, sessionsDir: root)
    expect(est.totalsByModel["muse-wonder-1.0"]?.inputTokens == 750, "Muse scanner subtracts cache read from input")
    expect(est.totalsByModel["muse-wonder-1.0"]?.outputTokens == 100, "Muse scanner keeps reasoning inside output")
    expect(est.hasDisplayData && abs(est.usdToday - 0.00505) < 1e-9,
           "Muse scanner prices at published Wonder rates ($4/$0.20/$20)")
}

section("DeepSeekConfig.validate") {
    expect(DeepSeekConfig.validate("https://api.deepseek.com") != nil,
           "accepts https://api.deepseek.com")
    expect(DeepSeekConfig.validate("http://api.deepseek.com") == nil,
           "rejects http://")
    expect(DeepSeekConfig.validate("https://attacker.com") == nil,
           "rejects unknown host")
    expect(DeepSeekConfig.validate("https://API.DEEPSEEK.COM") != nil,
           "scheme/host case-insensitive")
    expect(DeepSeekConfig.validate("https://staging.api.deepseek.com") == nil,
           "rejects subdomain of allowed host")
    expect(DeepSeekConfig.validate("not a url") == nil,
           "rejects garbage")
}

section("UsageWindow / VendorSnapshot helpers") {
    let session = UsageWindow(label: "Session", utilizationPercent: 47, resetsAt: nil)
    let weekly = UsageWindow(label: "Weekly", utilizationPercent: 16, resetsAt: nil)
    let snap = VendorSnapshot.anthropic(
        AnthropicSnapshot(planLabel: "Claude Max 5x", session: session, weekly: weekly,
                          opus: nil))
    expect(snap.vendorId == .anthropic, "vendorId discriminator")
    expect(snap.windows.count == 2, "windows omits nil opus/scoped/credits")
    expect(snap.maxUtilization == 47, "maxUtilization picks max across windows")
    expect(snap.planLabel == "Claude Max 5x", "planLabel propagates")
    expect(snap.menuBarResetWindows.dailyOrSession == session, "menuBarResetWindows dailyOrSession")
    expect(snap.menuBarResetWindows.weekly == weekly, "menuBarResetWindows weekly")
}

section("Service status domain") {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let cutoff = ServiceStatusWindow.cutoff(for: now)
    let longIncident = ServiceIncident(
        id: "long",
        title: "Long incident",
        level: .degradedPerformance,
        phase: .monitoring,
        startedAt: cutoff.addingTimeInterval(-3_600),
        updatedAt: now.addingTimeInterval(-60),
        resolvedAt: nil,
        affectedComponents: ["API"],
        message: "Monitoring",
        sourceURL: URL(string: "https://status.claude.com/incidents/long")
    )
    let oldIncident = ServiceIncident(
        id: "old",
        title: "Old incident",
        level: .maintenance,
        phase: .completed,
        startedAt: cutoff.addingTimeInterval(-7_200),
        updatedAt: cutoff.addingTimeInterval(-1),
        resolvedAt: cutoff.addingTimeInterval(-1),
        affectedComponents: [],
        message: nil,
        sourceURL: nil
    )
    expect(ServiceStatusWindow.intersects(longIncident, now: now),
           "long-running incident intersects six-hour window")
    expect(!ServiceStatusWindow.intersects(oldIncident, now: now),
           "incident resolved before cutoff is excluded")
    expect(ServiceStatusWindow.clippedRange(for: longIncident, now: now)?.lowerBound == cutoff,
           "display range clips at six-hour cutoff")
    expect(ServiceStatusWindow.recentIncidents([oldIncident, longIncident], now: now).map(\.id) == ["long"],
           "recent incidents filter and order deterministically")
    expect(ServiceStatusWindow.worstLevel(in: [.unknown, .maintenance]) == .maintenance,
           "known non-operational level outranks unknown")
    expect(ServiceStatusWindow.worstLevel(in: [.operational, .unknown]) == .unknown,
           "unknown prevents an all-green aggregate")

    let status = VendorServiceStatus(
        vendorId: .anthropic,
        level: .degradedPerformance,
        coverage: .full,
        summary: "Degraded",
        sourceURL: VendorId.anthropic.statusPageURL,
        sourceUpdatedAt: now,
        incidents: [longIncident]
    )
    let data = try SharedCoders.encoder.encode(status)
    let decoded = try SharedCoders.decoder.decode(VendorServiceStatus.self, from: data)
    expect(decoded == status, "service status Codable round-trip")
    let outcome: ServiceStatusOutcome = CachedOutcome(snapshot: status)
    expect(outcome.snapshot == status && !outcome.isStale,
           "generic cached outcome preserves service-status alias")
}

section("Wire types: Statuspage v2 fixtures") {
    let summary = try SharedCoders.decoder.decode(
        StatuspageSummary.self,
        from: Fixtures.data(Fixtures.statuspageSummaryDegraded200))
    let incidents = try SharedCoders.decoder.decode(
        StatuspageIncidentList.self,
        from: Fixtures.data(Fixtures.statuspageIncidentsWindow200))
    let maintenances = try SharedCoders.decoder.decode(
        StatuspageMaintenanceList.self,
        from: Fixtures.data(Fixtures.statuspageMaintenancesWindow200))
    let payload = StatuspageCachedPayload(
        summary: summary,
        incidents: incidents,
        scheduledMaintenances: maintenances)
    let encoded = try SharedCoders.encoder.encode(payload)
    let decoded = try SharedCoders.decoder.decode(StatuspageCachedPayload.self, from: encoded)

    expect(decoded == payload, "Statuspage combined cache payload Codable round-trip")
    expect(summary.status.indicator == "minor", "Statuspage summary indicator parsed")
    expect(incidents.incidents.count == 6, "Statuspage incident list parsed")
    expect(maintenances.scheduledMaintenances.count == 1,
           "Statuspage maintenance list parsed")
    expect(incidents.incidents.first?.incidentUpdates.first?.affectedComponents?.count == 2,
           "Statuspage affected-component metadata parsed")

    let now = ISO8601Parsing.parse("2026-09-03T12:00:00Z")!
    let source = StatuspageSource(descriptor: .anthropic)
    let status = try source.makeStatus(from: payload, now: now)
    expect(status.vendorId == .anthropic, "Statuspage descriptor carries vendor ID")
    expect(status.level == .degradedPerformance, "Statuspage minor maps to degraded")
    expect(status.coverage == .full, "Statuspage coverage is full")
    expect(status.incidents.map(\.id) == ["inc-active", "maint-active", "inc-global", "inc-long"],
           "Statuspage uses component scope plus six-hour intersection")
    expect(status.incidents.first?.affectedComponents == ["Claude API", "Claude Code"],
           "Statuspage component IDs map to stable labels")
    expect(status.incidents.first?.message == "A fix is deployed and recovery is being monitored.",
           "Statuspage latest update becomes the incident message")
    expect(status.incidents.first(where: { $0.id == "maint-active" })?.sourceURL == nil,
           "Statuspage rejects incident links outside the exact host")

    let unknownSummary = try SharedCoders.decoder.decode(
        StatuspageSummary.self,
        from: Fixtures.data(Fixtures.statuspageSummaryUnknown200))
    let unknownIncidentList = try SharedCoders.decoder.decode(
        StatuspageIncidentList.self,
        from: Fixtures.data(Fixtures.statuspageIncidentUnknownTokens200))
    let unknownPayload = StatuspageCachedPayload(
        summary: unknownSummary,
        incidents: unknownIncidentList,
        scheduledMaintenances: StatuspageMaintenanceList(scheduledMaintenances: []))
    let unknown = try source.makeStatus(from: unknownPayload, now: now)
    expect(unknown.level == .unknown, "Statuspage unknown indicator stays unknown")
    expect(unknown.incidents.first?.level == .unknown,
           "Statuspage unknown impact stays unknown")
    expect(unknown.incidents.first?.phase == .unknown,
           "Statuspage unknown phase stays unknown")
    expect(ServiceStatusProviderFactory.descriptor(for: .kimi) == .kimi,
           "Statuspage factory exposes Kimi descriptor")
    expect(ServiceStatusProviderFactory.descriptor(for: .openrouter) == nil,
           "Statuspage factory leaves unsupported sources untouched")
}

section("Wire types: DeepSeek FlashDuty service status") {
    let active = try SharedCoders.decoder.decode(
        DeepSeekStatusEnvelope<DeepSeekActiveStatus>.self,
        from: Fixtures.data(Fixtures.deepseekStatusActive200))
    let structure = try SharedCoders.decoder.decode(
        DeepSeekStatusEnvelope<DeepSeekStatusStructure>.self,
        from: Fixtures.data(Fixtures.deepseekStatusStructure200))
    let changes = try SharedCoders.decoder.decode(
        DeepSeekStatusEnvelope<DeepSeekChangeList>.self,
        from: Fixtures.data(Fixtures.deepseekStatusChanges200))
    let payload = DeepSeekStatusPayload(
        active: active,
        structure: structure,
        changes: changes)
    let decoded = try SharedCoders.decoder.decode(
        DeepSeekStatusPayload.self,
        from: SharedCoders.encoder.encode(payload))

    expect(decoded == payload, "DeepSeek status cache payload Codable round-trip")
    expect(active.data.page.pageID == 6_410_630_422_455,
           "DeepSeek status page identity parsed")
    expect(active.data.activeChanges.first?.updates.count == 2,
           "DeepSeek active change updates parsed")
    expect(structure.data.componentImpacts.first?.status == "partial_outage",
           "DeepSeek structure impact parsed")
    expect(structure.data.componentUptimes.first?.uptime == 94.25,
           "DeepSeek structure uptime parsed")
    expect(structure.data.linkedChanges.first?.id == 7001,
           "DeepSeek linked change parsed")
    expect(changes.data.items.count == 4, "DeepSeek change list parsed")

    let now = ISO8601Parsing.parse("2026-09-03T12:00:00Z")!
    let status = try DeepSeekStatusSource()
        .makeStatus(from: payload, now: now)
    expect(status.vendorId == .deepseek, "DeepSeek status carries vendor ID")
    expect(status.coverage == .full, "DeepSeek status coverage is full")
    expect(status.level == .partialOutage, "DeepSeek explicit partial outage maps")
    expect(status.incidents.map(\.id) == ["7001", "7002"],
           "DeepSeek deduplicates and applies six-hour intersection")
    expect(status.incidents.first?.affectedComponents == ["API Service"],
           "DeepSeek affected components map to bounded names")
    expect(status.incidents.last?.resolvedAt
           == ISO8601Parsing.parse("2026-09-03T10:00:00Z"),
           "DeepSeek resolved incident preserves close timestamp")
}

section("Wire types: RSS service status") {
    let openRouterFeed = try RSSStatusSource.parse(
        Fixtures.data(Fixtures.openRouterStatusRSS200))
    let xaiFeed = try RSSStatusSource.parse(
        Fixtures.data(Fixtures.xaiStatusRSS200))
    let decoded = try SharedCoders.decoder.decode(
        RSSStatusFeed.self,
        from: SharedCoders.encoder.encode(openRouterFeed))

    expect(decoded == openRouterFeed, "RSS cache payload Codable round-trip")
    expect(openRouterFeed.title == "OpenRouter Status - Incident History",
           "RSS channel title parsed")
    expect(openRouterFeed.items.count == 6, "RSS item count parsed")
    expect(openRouterFeed.items.first?.guidIsPermaLink == true,
           "RSS GUID attribute parsed")
    expect(openRouterFeed.items.first?.categories
           == ["degraded_performance", "monitoring"],
           "RSS categories parsed")

    let now = ISO8601Parsing.parse("2026-09-03T12:00:00Z")!
    let openRouter = try RSSStatusSource(descriptor: .openRouter)
        .makeStatus(from: openRouterFeed, now: now)
    expect(openRouter.coverage == .incidentsOnly,
           "OpenRouter RSS coverage is incidents-only")
    expect(openRouter.level == .partialOutage,
           "OpenRouter active incident elevates status")
    expect(openRouter.incidents.map(\.id)
           == ["duplicate-guid", "incident-hostile", "incident-long"],
           "RSS deduplicates and applies six-hour intersection")
    expect(openRouter.incidents.first?.title == "API & routing degraded",
           "RSS strips HTML and decodes entities")
    expect(openRouter.incidents.first(where: { $0.id == "incident-hostile" })?.sourceURL == nil,
           "RSS rejects incident links outside the exact host")

    let xai = try RSSStatusSource(descriptor: .xAI)
        .makeStatus(from: xaiFeed, now: now)
    expect(xai.vendorId == .xai, "xAI RSS carries vendor ID")
    expect(xai.coverage == .incidentsOnly, "xAI RSS coverage is incidents-only")
    expect(xai.level == .majorOutage, "xAI major outage category maps")
    expect(xai.incidents.last?.resolvedAt
           == ISO8601Parsing.parse("2026-09-03T10:30:00Z"),
           "xAI RSS explicit resolution timestamp maps")
    expect(ServiceStatusProviderFactory.rssDescriptor(for: .openrouter) == .openRouter,
           "RSS factory exposes OpenRouter descriptor")
    expect(ServiceStatusProviderFactory.rssDescriptor(for: .xai) == .xAI,
           "RSS factory exposes xAI descriptor")
}

section("Wire types: Anthropic fixture") {
    let parsed = try SharedCoders.decoder.decode(
        AnthropicUsageResponse.self,
        from: Fixtures.data(Fixtures.anthropicUsage200))
    let s = parsed.toSnapshot(planLabel: "Claude Max 5x")
    expect(s.planLabel == "Claude Max 5x", "Anthropic plan label")
    expect(s.session?.label == "Session (5h)", "Anthropic session label")
    expect(Int((s.session?.utilizationPercent ?? 0).rounded()) == 47,
           "Anthropic session utilization 47%")
    expect(s.weekly?.label == "Weekly (7d)", "Anthropic weekly label")
    expect(s.opus?.label == "Opus (7d)", "Anthropic opus field labeled correctly (not 'sonnet')")
    // Model-scoped window (Fable) parsed generically from `limits[]`.
    expect(s.scoped.count == 1, "Anthropic one scoped model window")
    expect(s.scoped.first?.label == "Fable (7d)", "Anthropic scoped label from display_name")
    expect(Int((s.scoped.first?.utilizationPercent ?? 0).rounded()) == 88, "Anthropic Fable 88%")
    // Usage credits: percent from utilization, money in detail (USD fixture).
    expect(Int((s.credits?.utilizationPercent ?? 0).rounded()) == 12, "Anthropic credits utilization 12%")
    expect(s.credits?.detail == "$2.45 / $20.00", "Anthropic credits money detail")
}

section("Wire types: OpenAI earned reset summary") {
    let wire = try SharedCoders.decoder.decode(OpenAIUsageResponse.self,
        from: Fixtures.data(Fixtures.openaiUsageWithReset200))
    let snapshot = wire.toSnapshot(planLabel: nil)
    expect(snapshot.availableResetCount == 2, "two earned resets, independent of paid credits")
    expect(snapshot.canOfferRateLimitReset, "91 percent plus positive availability offers reset")
    expect(!OpenAISnapshot(primary: UsageWindow(label: "Session", utilizationPercent: 90),
                           availableResetCount: 1).canOfferRateLimitReset, "90 percent exactly does not offer reset")
}

section("Wire types: Claude limit resets (cedar_ember)") {
    let s = try SharedCoders.decoder.decode(AnthropicUsageResponse.self,
        from: Fixtures.data(Fixtures.anthropicUsageWithResets200)).toSnapshot(planLabel: nil)
    expect(s.resetGrants.map(\.id) == ["full-reset-2611", "launch-2610-fable"], "next grant first; bad id and paused dropped")
    expect(s.resetGrants.map(\.kind) == [.weekly, .fable], "weekly + Fable kinds")
    let now = ISO8601Parsing.parse("2026-11-12T12:00:00Z")!
    expect(s.limitResetOffers(now: now).map(\.kind) == [.weekly, .fable], "weekly at 95% offers both")
    let at90 = AnthropicSnapshot(weekly: UsageWindow(label: "Weekly (7d)", utilizationPercent: 90),
                                 resetGrants: s.resetGrants)
    expect(at90.limitResetOffers(now: now).isEmpty, "90 percent exactly does not offer a Claude reset")
    expect(ClaudeCLIVersion.userAgent(version: "2.1.322") == "claude-cli/2.1.322 (external, cli)", "CLI user agent")
    expect(ClaudeCLIVersion.userAgent(version: "2.1.3\r\n") == nil, "header-unsafe version refused")
}

section("Wire types: OpenAI fixture") {
    let parsed = try SharedCoders.decoder.decode(
        OpenAIUsageResponse.self,
        from: Fixtures.data(Fixtures.openaiUsage200))
    let s = parsed.toSnapshot(planLabel: "ChatGPT Plus",
                              fallbackNow: Date(timeIntervalSince1970: 1_764_000_000))
    expect(parsed.plan_type == "plus", "OpenAI plan_type parsed")
    expect(s.primary?.label == "Session (5h)", "OpenAI primary labeled by limit_window_seconds")
    expect(Int((s.primary?.utilizationPercent ?? 0).rounded()) == 33,
           "OpenAI primary 33%")
    expect(s.secondary?.label == "Weekly (7d)", "OpenAI secondary labeled")
    // A stray "$" is tolerated on input and NEVER re-emitted: credits are a
    // quantity, so nothing downstream may format them as currency.
    expect(s.credits?.balance == 4.20, "OpenAI credits balance parsed from \"$4.20\" string")
    expect(s.credits?.localMessages == CreditMessageRange(low: 5, high: 10),
           "OpenAI local message range kept structured, not pre-rendered")
    expect(s.credits?.cloudMessages == nil, "absent cloud range stays nil, never borrows local")
}

section("Wire types: OpenAI credits are a quantity, not money") {
    let parsed = try SharedCoders.decoder.decode(
        OpenAIUsageResponse.self,
        from: Fixtures.data(Fixtures.openaiCreditsFunding200))
    let s = parsed.toSnapshot(planLabel: nil)
    let credits = s.credits
    // The real wire: bare decimal string, ten places, no currency symbol.
    expect(parsed.credits?.balance_raw == "4890.3162520000", "raw balance preserved verbatim")
    expect(credits?.balance == 4890.316252, "balance parsed with full precision")
    expect(!(parsed.credits?.balance_raw?.contains("$") ?? true),
           "the wire carries no currency symbol")
    // Both ranges survive; neither substitutes for the other.
    expect(credits?.localMessages == CreditMessageRange(low: 1223, high: 6357),
           "local (Codex CLI) message range")
    expect(credits?.cloudMessages == CreditMessageRange(low: 196, high: 1223),
           "cloud task message range kept separately")
    // Plan spent + credits available => credits are funding every request.
    expect(credits?.isFundingRequests == true,
           "allowed:false plus has_credits means requests run on credits")
    expect(credits?.overageLimitReached == false, "overage ceiling not reached")
    expect(s.primary?.utilizationPercent == 100, "plan window reported as spent")
    // No baseline yet => no bar, rather than a fabricated 0%.
    expect(credits?.consumedPercent == nil, "no denominator yet means no bar")
    // A baseline equal to the balance is the FIRST sighting: still no bar,
    // because a green 0% would tell someone who already burned 90% of their
    // credits that they had spent nothing.
    expect(s.withCreditsPeak(4890.316252).credits?.consumedPercent == nil,
           "a peak equal to the balance carries no information, so no bar")
    expect(s.withCreditsPeak(5000).credits?.consumedPercent.map { Int($0.rounded()) } == 2,
           "with a 5000 baseline, 4890.32 remaining reads as 2% consumed")
    expect(credits?.requestsBlocked == false, "a spent plan without an overage ceiling is not blocked")
}

section("Wire types: OpenAI unlimited credits draw no bar") {
    let parsed = try SharedCoders.decoder.decode(
        OpenAIUsageResponse.self,
        from: Fixtures.data(Fixtures.openaiCreditsUnlimited200))
    let credits = parsed.toSnapshot(planLabel: nil).credits
    expect(credits?.isUnlimited == true, "unlimited flag parsed")
    expect(credits?.isFundingRequests == false, "an allowed plan is not credit-funded")
    expect(credits?.consumedPercent == nil, "unlimited credits have no consumption bar")
    expect(credits?.isExhausted == false, "an unmetered account is never exhausted")
}

section("CreditBaselineMath.decide — expiry vs spending") {
    func stored(_ peak: Double, credits: Bool = true, promo: Bool = false) -> CreditBaseline {
        CreditBaseline(peak: peak, updatedAt: 0, hadCredits: credits, hadPromo: promo)
    }
    func obs(_ b: Double, credits: Bool = true, promo: Bool = false) -> CreditObservation {
        CreditObservation(balance: b, hasCredits: credits, hasPromo: promo)
    }
    expect(CreditBaselineMath.decide(stored: nil, observation: obs(500)) == .seed,
           "no baseline seeds")
    // A drop alone is never treated as an expiry: from the number it is
    // identical to a heavy usage day.
    expect(CreditBaselineMath.decide(stored: stored(50_000), observation: obs(5)) == .keep,
           "even a savage drop is consumption without an epoch signal")
    expect(CreditBaselineMath.decide(stored: stored(500), observation: obs(900)) == .raise,
           "a rise above the peak is a top-up")
    expect(CreditBaselineMath.decide(stored: stored(50_000, promo: true),
                                     observation: obs(5_000, promo: false)) == .rebaseline,
           "a promo that ends re-seeds the denominator")
    expect(CreditBaselineMath.decide(stored: stored(900, credits: false),
                                     observation: obs(100, credits: true)) == .rebaseline,
           "credits returning after zero re-seed")
    expect(!BaselineDecision.keep.adoptsObservedBalance,
           "only keep preserves the stored denominator")
}

section("CreditBaselineMath") {
    // First sighting seeds the denominator; consumed reads 0 because nothing
    // tells us what was spent before the app started watching.
    expect(CreditBaselineMath.updatedPeak(stored: nil, balance: 500) == 500, "first sighting seeds the peak")
    expect(CreditBaselineMath.consumedPercent(peak: 500, balance: 500) == 0, "seeded baseline is 0% consumed")
    // Draining keeps the denominator fixed.
    expect(CreditBaselineMath.updatedPeak(stored: 500, balance: 400) == 500, "draining does not lower the peak")
    expect(CreditBaselineMath.consumedPercent(peak: 500, balance: 400) == 20, "400 of 500 left is 20% consumed")
    // A balance above the peak can only be a top-up: re-baseline.
    expect(CreditBaselineMath.updatedPeak(stored: 500, balance: 900) == 900, "a top-up raises the peak")
    expect(CreditBaselineMath.consumedPercent(peak: 900, balance: 900) == 0, "post top-up reads 0% consumed")
    // Degenerate inputs must not produce NaN in a progress bar.
    expect(CreditBaselineMath.consumedPercent(peak: 0, balance: 0) == nil, "zero peak yields no percentage")
    expect(CreditBaselineMath.consumedPercent(peak: 100, balance: -5) == 100, "negative balance reads fully consumed")
    expect(CreditBaselineMath.consumedPercent(peak: 100, balance: .nan) == nil,
           "a garbled balance yields no bar, not a confident 0% or a red 100%")
    expect(CreditBaselineMath.updatedPeak(stored: 500, balance: .nan) == 500, "NaN balance never corrupts the peak")
    expect(CreditBaselineMath.consumedPercent(peak: 100, balance: 250) == 0, "balance above peak clamps to 0%")
}

section("Wire types: OpenRouter fixture (combined)") {
    let credits = try SharedCoders.decoder.decode(
        OpenRouterCreditsResponse.self,
        from: Fixtures.data(Fixtures.openrouterCredits200))
    let key = try SharedCoders.decoder.decode(
        OpenRouterKeyResponse.self,
        from: Fixtures.data(Fixtures.openrouterKey200))
    let activity = try SharedCoders.decoder.decode(
        OpenRouterActivityResponse.self,
        from: Fixtures.data(Fixtures.openrouterActivity200))
    let combined = OpenRouterCachedPayload(credits: credits, key: key, activity: activity)
    let s = combined.toSnapshot()
    expect(s.planLabel == "OpenRouter: primary", "OpenRouter plan label")
    expect(s.balance?.utilizationPercent == 0,
           "OpenRouter balance utilization 0% for prepaid balance")
    expect(s.topModels?.map(\.model) == ["openai/gpt-4.1", "anthropic/claude-sonnet-4.6", "google/gemini-2.5-flash"],
           "OpenRouter topModels from activity data")
    // Round-trip through OpenRouterCachedPayload (P3)
    let payload = OpenRouterCachedPayload(credits: credits, key: key, activity: activity)
    let bytes = try SharedCoders.encoder.encode(payload)
    let decoded = try SharedCoders.decoder.decode(OpenRouterCachedPayload.self, from: bytes)
    expect(decoded.credits.data.total_credits == 10.0,
           "OpenRouterCachedPayload Codable preserves total_credits")
    expect(decoded.activity?.data.count == 3,
           "OpenRouterCachedPayload Codable preserves activity data")
}

section("Wire types: Z.AI fixture") {
    let env = try SharedCoders.decoder.decode(
        ZAIEnvelope.self,
        from: Fixtures.data(Fixtures.zaiUsage200))
    let s = env.toSnapshot(configTier: nil)
    expect(s.planLabel == "GLM Lite", "Z.AI plan label from data.level")
    expect(s.session?.label == "Session (5h)", "Z.AI session classification (TOKENS_LIMIT 5h)")
    expect(Int((s.session?.utilizationPercent ?? 0).rounded()) == 24, "Z.AI session percentage")
    expect(s.weekly?.label == "Weekly", "Z.AI weekly classification (TOKENS_LIMIT weekly)")
    expect(s.mcp?.label == "Web tools", "Z.AI TIME_LIMIT (web-tool) classification")
    expect(s.mcp?.detail == "40 / 1000", "Z.AI web-tool used/cap detail")
    // topModels aggregated from usageDetails across all entries.
    expect(s.topModels?.map(\.model) == ["search-prime", "web-reader", "zread"],
           "Z.AI top models sorted desc by usage")
    expect(Int((s.topModels?[0].percent ?? 0).rounded()) == 50, "Z.AI top model share (20/40)")
    expect(s.topModels?[0].rawUsage == 20, "Z.AI top model raw usage")

    let errEnv = try SharedCoders.decoder.decode(
        ZAIEnvelope.self,
        from: Data(#"{"code":500,"msg":"当前用户不存在coding plan","success":false}"#.utf8)
    )
    expect(errEnv.code == 500, "Z.AI error code decoded")
    expect(errEnv.msg == "当前用户不存在coding plan", "Z.AI error msg decoded")
    expect(errEnv.success == false, "Z.AI success flag decoded")
    expect(errEnv.data == nil, "Z.AI data is nil in error response")
    let errSnap = errEnv.toSnapshot(configTier: "lite")
    expect(errSnap.planLabel == "GLM Lite", "Z.AI fallback plan label preserved")
    expect(errSnap.session == nil, "Z.AI session nil when data is nil")
}

section("Wire types: Z.AI quota resets (customer-package-reset)") {
    let list = try ZAIResetList.decodeResponse(Fixtures.data(Fixtures.zaiResetList200))
    expect(list?.grants.map(\.recordID) == [9, 10, 11], "Z.AI reset list: three weekly records")
    expect(list?.grants.allSatisfy { $0.kind == .weekly } ?? false, "Z.AI reset list: WEEK group is weekly")
    let merged = try list.map { try $0.merging(into: Fixtures.data(Fixtures.zaiUsageNearLimit200)) }
    expect(!(merged.map { String(decoding: $0, as: UTF8.self).contains("customerId") } ?? true),
           "Z.AI reset list: customerId never cached")
    let snapshot = try merged.map {
        try SharedCoders.decoder.decode(ZAIEnvelope.self, from: $0).toSnapshot(configTier: nil)
    }
    let now = Date(timeIntervalSince1970: 1_795_200_000)
    expect(snapshot?.limitResetOffers(now: now).map(\.kind) == [.weekly],
           "Z.AI: a weekly reset is offered for a spent 5-hour window")
    expect(snapshot?.limitResetOffers(now: now).first?.resetsLeft == 3, "Z.AI: offer counts every weekly record")
    let quiet = try SharedCoders.decoder.decode(ZAIEnvelope.self, from: Fixtures.data(Fixtures.zaiUsage200))
        .toSnapshot(configTier: nil)
    expect(!quiet.hasWindowAboveResetThreshold, "Z.AI: below 90% the list is not read")
}

section("DiskCache TTL semantics") {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-validate-\(UUID().uuidString)")
    try Paths.ensureDir(tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let fresh = DiskCache(vendor: .anthropic, baseDir: tmp, ttl: 60, maxStale: 86_400)
    try fresh.writePayload(Data("hello".utf8))
    expect(fresh.freshPayload() == Data("hello".utf8), "within TTL returns fresh")
    expect(!fresh.isStale(), "no stale marker after success")

    let expired = DiskCache(vendor: .anthropic, baseDir: tmp, ttl: 0.001, maxStale: 86_400)
    try expired.writePayload(Data("hi".utf8))
    Thread.sleep(forTimeInterval: 0.05)
    expect(expired.freshPayload() == nil, "expired TTL returns nil")
    expect(expired.anyPayload() == Data("hi".utf8), "anyPayload still returns within maxStale")

    expired.markFailed(FetchError(status: 500, body: "boom"))
    expect(expired.isStale(), "stale marker present")
    let err = expired.lastError()
    expect(err?.status == 500 && err?.body.hasPrefix("boom") == true,
           "lastError round-trips status+body")
}

section("AtomicFileWrite permissions") {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-validate-perms-\(UUID().uuidString)")
    try Paths.ensureDir(tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let secretFile = tmp.appendingPathComponent("secret.json")
    try AtomicFileWrite.write(Data("token=xyz".utf8), to: secretFile, permissions: 0o600)
    let attrs = try FileManager.default.attributesOfItem(atPath: secretFile.path)
    let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
    expect(perms == 0o600, "AtomicFileWrite locks tempfile to 0o600 before rename")

    // An existing looser file must not keep its old mode (TEST-ARG-001).
    try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o644)],
                                          ofItemAtPath: secretFile.path)
    try AtomicFileWrite.write(Data("token=abc".utf8), to: secretFile, permissions: 0o600)
    let over = try FileManager.default.attributesOfItem(atPath: secretFile.path)
    let overPerms = (over[.posixPermissions] as? NSNumber)?.intValue ?? 0
    expect(overPerms == 0o600, "AtomicFileWrite tightens an existing 0o644 file to 0o600")
}

section("JWT decode") {
    // Hand-crafted JWT with payload {"exp": 1764201600, "plan": "pro"}
    let header = Data("{\"alg\":\"none\"}".utf8).base64URL()
    let payload = Data(#"{"exp":1764201600,"plan":"pro"}"#.utf8).base64URL()
    let token = "\(header).\(payload)."
    expect(JWT.expiry(token)?.timeIntervalSince1970 == 1_764_201_600,
           "JWT.expiry parses exp claim")
    expect(JWT.claim(token, key: "plan", as: String.self) == "pro",
           "JWT.claim extracts string claim")
    expect(JWT.expiry("malformed") == nil, "JWT.expiry returns nil for garbage")
    expect(JWT.expiry("") == nil, "JWT.expiry doesn't crash on empty string")
}

section("Config: full round-trip via TOMLKit") {
    let toml = #"""
    [ui]
    primary = "zai"
    refresh_interval_seconds = 120

    [thresholds]
    warning = 75
    critical = 95

    [notifications]
    enabled = true
    notify_at = [80, 100]

    [anthropic]
    enabled = false
    manage_oauth_refresh = true

    [openai]
    enabled = true
    manage_oauth_refresh = true

    [kimi]
    enabled = true
    api_key = "sk-xyz"
    base_url = "https://api.moonshot.cn/v1"

    [deepseek]
    enabled = true
    api_key_env = "DEEPSEEK_API_KEY"
    api_key = "sk-ds"
    base_url = "https://api.deepseek.com"

    [xai]
    enabled = true
    api_key_env = "XAI_MANAGEMENT_KEY"
    api_key = "xai-mgmt"
    team_id = "65c1e471-205f-4566-9c5a-07198bcdf4ce"
    base_url = "https://management-api.x.ai"
    """#
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-validate-cfg-\(UUID().uuidString).toml")
    try Data(toml.utf8).write(to: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let loader = ConfigLoader(path: tmp)
    let cfg = try loader.load()

    expect(cfg.ui.primary == .zai, "UI primary parsed")
    expect(cfg.ui.refreshIntervalSeconds == 120, "refresh_interval_seconds parsed")
    expect(cfg.thresholds.warning == 75, "thresholds.warning (int → double)")
    expect(cfg.thresholds.critical == 95, "thresholds.critical")
    expect(cfg.notifications.notifyAt == [80, 100], "notify_at array (ints → doubles)")
    expect(cfg.anthropic.enabled == false, "anthropic disabled")
    expect(cfg.anthropic.manageOAuthRefresh == true, "anthropic manage_oauth_refresh parsed")
    expect(cfg.openai.manageOAuthRefresh == true, "openai manage_oauth_refresh parsed")
    expect(cfg.kimi.apiKey == "sk-xyz", "kimi inline api_key")
    expect(cfg.kimi.baseURL == "https://api.moonshot.cn/v1", ".cn base URL accepted")
    expect(cfg.deepseek.enabled == true, "deepseek enabled")
    expect(cfg.deepseek.apiKeyEnv == "DEEPSEEK_API_KEY", "deepseek api_key_env")
    expect(cfg.deepseek.apiKey == "sk-ds", "deepseek inline api_key")
    expect(cfg.deepseek.baseURL == "https://api.deepseek.com", "deepseek base_url accepted")
    expect(cfg.xai.enabled == true, "xai enabled")
    expect(cfg.xai.apiKeyEnv == "XAI_MANAGEMENT_KEY", "xai api_key_env")
    expect(cfg.xai.apiKey == "xai-mgmt", "xai inline api_key")
    expect(cfg.xai.teamId == "65c1e471-205f-4566-9c5a-07198bcdf4ce", "xai team_id")
    expect(cfg.xai.baseURL == "https://management-api.x.ai", "xai base_url accepted")
}

section("Config: rejected Kimi base_url falls back") {
    let toml = #"""
    [kimi]
    enabled = true
    base_url = "http://attacker.com/v1"
    """#
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-validate-bad-\(UUID().uuidString).toml")
    try Data(toml.utf8).write(to: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let cfg = try ConfigLoader(path: tmp).load()
    expect(cfg.kimi.baseURL == "https://api.moonshot.ai/v1",
           "malicious base_url rejected → fallback to default")
}

section("Config: rejected DeepSeek base_url falls back") {
    let toml = #"""
    [deepseek]
    enabled = true
    base_url = "http://attacker.com"
    """#
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-validate-badds-\(UUID().uuidString).toml")
    try Data(toml.utf8).write(to: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let cfg = try ConfigLoader(path: tmp).load()
    expect(cfg.deepseek.baseURL == "https://api.deepseek.com",
           "malicious deepseek base_url rejected → fallback to default")
}

section("Config: rejected xAI base_url falls back") {
    let toml = #"""
    [xai]
    enabled = true
    base_url = "http://attacker.com"
    """#
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-validate-badxai-\(UUID().uuidString).toml")
    try Data(toml.utf8).write(to: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let cfg = try ConfigLoader(path: tmp).load()
    expect(cfg.xai.baseURL == "https://management-api.x.ai",
           "malicious xai base_url rejected → fallback to default")
}

section("UsageHistoryStore: append + load + compact") {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-validate-history-\(UUID().uuidString)")
    try Paths.ensureDir(tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let store = UsageHistoryStore(vendor: .anthropic, baseDir: tmp, retention: 86_400)
    let now = Date()
    store.append(maxUtilization: 10, at: now.addingTimeInterval(-100))
    store.append(maxUtilization: 50, at: now.addingTimeInterval(-50))
    store.append(maxUtilization: 80, at: now)
    let samples = store.load(since: now.addingTimeInterval(-200))
    expect(samples.count == 3, "load returns 3 samples")
    expect(samples.map(\.max) == [10, 50, 80], "samples sorted by timestamp ascending")

    // Compact with very short retention should drop older entries.
    let shortStore = UsageHistoryStore(vendor: .openai, baseDir: tmp, retention: 0.01)
    shortStore.append(maxUtilization: 1, at: now.addingTimeInterval(-3600))
    shortStore.append(maxUtilization: 2, at: now)
    Thread.sleep(forTimeInterval: 0.05)
    shortStore.compact()
    let remaining = shortStore.load(since: now.addingTimeInterval(-10_000))
    expect(remaining.allSatisfy { $0.max == 2 } || remaining.isEmpty,
           "compact removed pre-cutoff entries")
}

section("PricingTable lookup") {
    let opus = PricingTable.lookup("claude-opus-4-7", table: PricingTable.anthropic)
    expect(opus?.inputPer1M == 5, "exact match (Opus 4.7 repriced to $5/MTok)")
    let fable = PricingTable.lookup("claude-fable-5-1", table: PricingTable.anthropic)
    expect(fable?.inputPer1M == 10, "Fable 5.1 input price ($10/MTok)")
    expect(fable?.cacheReadPer1M == 0.25, "Fable 5.1 cache-read price ($0.25/MTok)")
    let fable52 = PricingTable.lookup("claude-fable-5-2", table: PricingTable.anthropic)
    expect(fable52?.inputPer1M == 8, "Fable 5.2 input price ($8/MTok)")
    expect(fable52?.outputPer1M == 40, "Fable 5.2 output price ($40/MTok)")
    expect(fable52?.cacheReadPer1M == 0.2, "Fable 5.2 cache-read price ($0.20/MTok, 0.025x)")
    expect(fable52?.fastModeMultiplier == 2, "Fable 5.2 fast mode is 2x ($16/$80)")
    expect(fable?.fastModeMultiplier == nil, "Fable 5.1 has no fast mode")
    let opus5 = PricingTable.lookup("claude-opus-5", table: PricingTable.anthropic)
    expect(opus5?.inputPer1M == 5, "Opus 5 input price ($5/MTok)")
    expect(opus5?.outputPer1M == 25, "Opus 5 output price ($25/MTok)")
    let opus5Thinking = PricingTable.lookup("claude-opus-5-thinking", table: PricingTable.anthropic)
    expect(opus5Thinking?.inputPer1M == 5, "Opus 5 suffixed variant resolves via prefix")
    let unknown56 = PricingTable.lookup("gpt-5.6-nova", table: PricingTable.openai)
    expect(unknown56?.inputPer1M == 4, "unlisted 5.6 variant hits the 5.6 catch-all, not gpt-5")
    let autoReview = PricingTable.lookup("codex-auto-review", table: PricingTable.openai)
    expect(autoReview?.inputPer1M == 1.75, "codex-auto-review is priced, not silently $0")
    let sonnet5 = PricingTable.lookup("claude-sonnet-5", table: PricingTable.anthropic)
    expect(sonnet5?.inputPer1M == 2, "Sonnet 5 current input pricing ($2/MTok)")
    let legacyOpus = PricingTable.lookup("claude-opus-4-1", table: PricingTable.anthropic)
    expect(legacyOpus?.inputPer1M == 15, "legacy Opus 4.0/4.1 prefix fallback ($15/MTok)")
    let gpt55 = PricingTable.lookup("gpt-5.5", table: PricingTable.openai)
    expect(gpt55?.inputPer1M == 5, "GPT-5.5 input price ($5/MTok, verified 2026-06-14)")
    let gpt56Sol = PricingTable.lookup("gpt-5.6-sol", table: PricingTable.openai)
    expect(gpt56Sol?.inputPer1M == 4, "GPT-5.6 Sol input price ($4/MTok)")
    let gpt56Terra = PricingTable.lookup("gpt-5.6-terra", table: PricingTable.openai)
    expect(gpt56Terra?.inputPer1M == 2, "GPT-5.6 Terra has its own tier (not sol's)")
    let gpt56Luna = PricingTable.lookup("gpt-5.6-luna", table: PricingTable.openai)
    expect(gpt56Luna?.inputPer1M == 0.2, "GPT-5.6 Luna has its own tier (not sol's)")
    let gpt56Cyber = PricingTable.lookup("gpt-5.6-cyber", table: PricingTable.openai)
    expect(gpt56Cyber?.inputPer1M == 12.5, "GPT-5.6 Cyber input price ($12.50/MTok)")
    expect(gpt56Cyber?.outputPer1M == 75, "GPT-5.6 Cyber output price ($75/MTok)")
    expect(gpt56Cyber?.longContextThresholdTokens == 272_000,
           "GPT-5.6 Cyber long-context tier starts above 272K input tokens")
    let astra = PricingTable.lookup("gpt-6-astra", table: PricingTable.openai)
    expect(astra?.inputPer1M == 10, "GPT-6 Astra input price ($10/MTok)")
    expect(astra?.outputPer1M == 50, "GPT-6 Astra output price ($50/MTok)")
    let astra62 = PricingTable.lookup("gpt-6.2-astra", table: PricingTable.openai)
    expect(astra62?.inputPer1M == 8, "GPT-6.2 Astra input price ($8/MTok)")
    expect(astra62?.outputPer1M == 40, "GPT-6.2 Astra output price ($40/MTok)")
    expect(astra62?.cacheReadPer1M == 0.4, "GPT-6.2 Astra cache-read price ($0.40/MTok)")
    let astra63 = PricingTable.lookup("gpt-6.3-astra", table: PricingTable.openai)
    expect(astra63?.inputPer1M == 8, "GPT-6.3 Astra input price ($8/MTok)")
    expect(astra63?.outputPer1M == 40, "GPT-6.3 Astra output price ($40/MTok)")
    expect(astra63?.cacheReadPer1M == 0.4, "GPT-6.3 Astra cache-read price ($0.40/MTok)")
    let sol62 = PricingTable.lookup("gpt-6.2-sol", table: PricingTable.openai)
    expect(sol62?.inputPer1M == 2, "GPT-6.2 Sol input price ($2/MTok)")
    expect(sol62?.outputPer1M == 10, "GPT-6.2 Sol output price ($10/MTok)")
    expect(sol62?.cacheReadPer1M == 0.1, "GPT-6.2 Sol cache-read price ($0.10/MTok)")
    expect(PricingTable.openai["gpt-5.6-pro"] == nil, "gpt-5.6-pro does not exist upstream")
    expect(PricingTable.openai["gpt-5.6-mini"] == nil, "gpt-5.6-mini does not exist upstream")
    let prefix = PricingTable.lookup("gpt-5-codex-2026-02", table: PricingTable.openai)
    expect(prefix != nil, "prefix match finds gpt-5-codex")
    let longest = PricingTable.lookup("gpt-5.4-mini-2026-05", table: PricingTable.openai)
    expect(longest?.inputPer1M == 0.75, "longest-prefix wins (gpt-5.4-mini, not gpt-5/gpt-5.4)")
    let grok47 = PricingTable.lookup("grok-4.7", table: PricingTable.xai)
    expect(grok47?.inputPer1M == 2.0, "Grok 4.7 input price ($2/MTok)")
    expect(grok47?.outputPer1M == 6.0, "Grok 4.7 output price ($6/MTok)")
    expect(grok47?.cacheReadPer1M == 0.50, "Grok 4.7 cache-read price ($0.50/MTok)")
    let grok47Thinking = PricingTable.lookup("grok-4.7-thinking", table: PricingTable.xai)
    expect(grok47Thinking?.inputPer1M == 2.0, "Grok 4.7 thinking resolves via prefix/exact")
    let geminiFlash = PricingTable.lookup("gemini-2.5-flash", table: PricingTable.gemini)
    expect(geminiFlash?.inputPer1M == 0.075, "Gemini 2.5 Flash input price ($0.075/MTok)")
    expect(geminiFlash?.outputPer1M == 0.30, "Gemini 2.5 Flash output price ($0.30/MTok)")
    let geminiPro = PricingTable.lookup("gemini-2.5-pro", table: PricingTable.gemini)
    expect(geminiPro?.inputPer1M == 1.25, "Gemini 2.5 Pro input price ($1.25/MTok)")
    expect(geminiPro?.longContextThresholdTokens == 128_000, "Gemini 2.5 Pro long-context threshold 128k")
    let glm53 = PricingTable.lookup("glm-5.3", table: PricingTable.zai)
    expect(glm53?.inputPer1M == 1.40, "GLM-5.3 input price ($1.40/MTok)")
    expect(glm53?.outputPer1M == 4.40, "GLM-5.3 output price ($4.40/MTok)")
    expect(glm53?.cacheReadPer1M == 0.26, "GLM-5.3 cache-read price ($0.26/MTok)")
    let glmFlash = PricingTable.lookup("glm-5.3-flash", table: PricingTable.zai)
    expect(glmFlash?.inputPer1M == 0.15, "GLM-5.3 Flash input price ($0.15/MTok)")
    let glm4Flash = PricingTable.lookup("glm-4-flash", table: PricingTable.zai)
    expect(glm4Flash?.inputPer1M == 0.0, "GLM-4 Flash free tier ($0/MTok)")
    let opus56 = PricingTable.lookup("claude-opus-5-6", table: PricingTable.anthropic)
    expect(opus56?.inputPer1M == 4, "Opus 5.6 input price ($4/MTok)")
    expect(opus56?.outputPer1M == 20, "Opus 5.6 output price ($20/MTok)")
    expect(opus56?.cacheReadPer1M == 0.2, "Opus 5.6 cache-read price ($0.20/MTok)")
    let sonnet56 = PricingTable.lookup("claude-sonnet-5-6", table: PricingTable.anthropic)
    expect(sonnet56?.inputPer1M == 2, "Sonnet 5.6 input price ($2/MTok)")
    expect(sonnet56?.outputPer1M == 10, "Sonnet 5.6 output price ($10/MTok)")
    expect(sonnet56?.cacheReadPer1M == 0.1, "Sonnet 5.6 cache-read price ($0.10/MTok)")
    let opus55 = PricingTable.lookup("claude-opus-5-5", table: PricingTable.anthropic)
    expect(opus55?.inputPer1M == 4, "Opus 5.5 input price ($4/MTok)")
    expect(opus55?.outputPer1M == 20, "Opus 5.5 output price ($20/MTok)")
    expect(opus55?.cacheReadPer1M == 0.2, "Opus 5.5 cache-read price ($0.20/MTok, 0.05x)")
    let opus55Dot = PricingTable.lookup("claude-opus-5.5", table: PricingTable.anthropic)
    expect(opus55Dot?.inputPer1M == 4, "Opus 5.5 dotted format input price ($4/MTok)")
    let sonnet55 = PricingTable.lookup("claude-sonnet-5-5", table: PricingTable.anthropic)
    expect(sonnet55?.inputPer1M == 2, "Sonnet 5.5 input price ($2/MTok)")
    expect(sonnet55?.outputPer1M == 10, "Sonnet 5.5 output price ($10/MTok)")
    expect(opus55?.fastModeMultiplier == 2, "Opus 5.5 fast mode is 2x ($8/$40)")
    expect(sonnet55?.fastModeMultiplier == nil, "Sonnet 5.5 has no fast mode")
    expect(sonnet55?.cacheReadPer1M == 0.1, "Sonnet 5.5 cache-read price ($0.10/MTok, 0.05x)")
    let haiku55 = PricingTable.lookup("claude-haiku-5-5", table: PricingTable.anthropic)
    expect(haiku55?.inputPer1M == 0.1, "Haiku 5.5 input price ($0.10/MTok)")
    expect(haiku55?.outputPer1M == 0.5, "Haiku 5.5 output price ($0.50/MTok)")
    expect(haiku55?.cacheReadPer1M == 0.01, "Haiku 5.5 cache-read price ($0.01/MTok)")
    expect(haiku55?.longContextThresholdTokens == 100_000, "Haiku 5.5 prompt-length tier at 100K")
    expect(haiku55?.longContextOutputMultiplier == 5, "Haiku 5.5 long tier is 5x, output included")
    let haiku55Dot = PricingTable.lookup("claude-haiku-5.5", table: PricingTable.anthropic)
    expect(haiku55Dot?.inputPer1M == 0.1, "Haiku 5.5 dotted format input price ($0.10/MTok)")
    let gemini4 = PricingTable.lookup("gemini-4-argon", table: PricingTable.gemini)
    expect(gemini4?.inputPer1M == 2, "Gemini 4 Argon introductory input price ($2/MTok)")
    expect(gemini4?.outputPer1M == 10, "Gemini 4 Argon introductory output price ($10/MTok)")
    expect(gemini4?.cacheReadPer1M == 0.1, "Gemini 4 Argon cached input 95% off ($0.10/MTok)")
    let carbon = PricingTable.lookup("gemini-4-carbon", table: PricingTable.gemini)
    expect(carbon?.inputPer1M == 2, "Gemini 4 Carbon introductory input price ($2/MTok)")
    expect(carbon?.outputPer1M == 10, "Gemini 4 Carbon introductory output price ($10/MTok)")
    expect(carbon?.cacheReadPer1M == 0.1, "Gemini 4 Carbon cached input 95% off ($0.10/MTok)")
    let neon = PricingTable.lookup("gemini-4-neon", table: PricingTable.gemini)
    expect(neon?.inputPer1M == 3, "Gemini 4 Neon input price ($3/MTok)")
    expect(neon?.outputPer1M == 15, "Gemini 4 Neon output price ($15/MTok)")
    let hydrogen = PricingTable.lookup("gemini-4-hydrogen", table: PricingTable.gemini)
    expect(hydrogen?.inputPer1M == 1.5, "Gemini 4 Hydrogen input price ($1.50/MTok)")
    expect(hydrogen?.outputPer1M == 7.5, "Gemini 4 Hydrogen output price ($7.50/MTok)")
    let flash38 = PricingTable.lookup("gemini-3.8-flash", table: PricingTable.gemini)
    expect(flash38?.inputPer1M == 0.75, "Gemini 3.8 Flash input price ($0.75/MTok, was 10x low)")
    expect(flash38?.outputPer1M == 3.75, "Gemini 3.8 Flash output price ($3.75/MTok)")
    var fastOpus = ModelUsage(inputTokens: 1_000_000, outputTokens: 1_000_000)
    fastOpus.fastInputTokens = 1_000_000
    fastOpus.fastOutputTokens = 1_000_000
    if let opus55 {
        expect(abs(CostMath.cost(usage: fastOpus, pricing: opus55) - 48) < 1e-9, "Opus 5.5 fast 1M in + 1M out = $48")
    }
    let kimiK15 = PricingTable.lookup("kimi-k1.5", table: PricingTable.kimi)
    expect(kimiK15?.inputPer1M == 1.65, "Kimi k1.5 input price ($1.65/MTok)")
    let kimiK31Pro = PricingTable.lookup("kimi-k3.1-pro", table: PricingTable.kimi)
    expect(kimiK31Pro?.outputPer1M == 10.00, "Kimi K3.1 Pro output price ($10/MTok)")
    let kimiK31Fast = PricingTable.lookup("kimi-k3.1-pro-highspeed", table: PricingTable.kimi)
    expect(kimiK31Fast?.outputPer1M == 20.00, "Kimi K3.1 Pro highspeed output price ($20/MTok)")
    let moonshotAuto = PricingTable.lookup("moonshot-v1-auto", table: PricingTable.kimi)
    expect(moonshotAuto?.inputPer1M == 1.65, "Moonshot v1 auto input price ($1.65/MTok)")
    let kimiTable = PricingTable.table(for: .kimi)
    expect(kimiTable["kimi-k1.5"] != nil, "table(for: .kimi) resolves Kimi pricing table")
    let glmTable = PricingTable.table(for: .zai)
    expect(glmTable["glm-5.3"] != nil, "table(for: .zai) resolves GLM pricing table")
    let unknown = PricingTable.lookup("totally-made-up-model", table: PricingTable.anthropic)
    expect(unknown == nil, "unknown model returns nil")
}

section("VendorId SF Symbols") {
    expect(VendorId.anthropic.symbolName == "asterisk", "Anthropic Claude uses asterisk")
    expect(VendorId.gemini.symbolName == "sparkle", "Gemini Antigravity uses sparkle")
    expect(VendorId.openai.symbolName == "chevron.left.forwardslash.chevron.right", "OpenAI Codex uses code symbol")
    expect(VendorId.zai.symbolName == "z.square", "Z.ai uses z.square")
    expect(VendorId.kimi.symbolName == "k.square", "Kimi uses k.square")
    expect(VendorId.openrouter.symbolName == "arrow.triangle.branch", "OpenRouter uses branch")
    expect(VendorId.deepseek.symbolName == "fish.fill", "DeepSeek uses fish.fill (whale)")
    expect(VendorId.xai.symbolName == "xmark", "xAI Grok uses xmark")
}

section("S5: OpenAI cache strips PII") {
    let raw = #"""
    {
      "user_id": "u_secret",
      "account_id": "acc_secret",
      "email": "alice@example.com",
      "plan_type": "plus",
      "rate_limit": { "primary_window": { "used_percent": 50.0 } }
    }
    """#
    let sanitized = try OpenAIProvider.stripPII(from: Data(raw.utf8))
    let blob = try SharedCoders.decoder.decode([String: JSONValue].self, from: sanitized)
    expect(blob["user_id"] == nil, "user_id stripped from cache payload")
    expect(blob["account_id"] == nil, "account_id stripped from cache payload")
    expect(blob["email"] == nil, "email stripped from cache payload")
    expect(blob["plan_type"] != nil, "plan_type preserved")
    expect(blob["rate_limit"] != nil, "rate_limit preserved")
}

section("S8: TOCTOU — refuse symlinked dir") {
    let parent = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-symlink-\(UUID().uuidString)")
    let target = parent.appendingPathComponent("real")
    let link = parent.appendingPathComponent("link")
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    defer { try? FileManager.default.removeItem(at: parent) }
    do {
        try Paths.ensureDir(link)
        failures.append("  ✗ ensureDir should have refused symlink"); print("  ✗ ensureDir should have refused symlink")
    } catch {
        passed += 1
        print("  ✓ ensureDir refuses symlinked path (\(error))")
    }
    // Sanity: non-symlinked dir still works.
    try Paths.ensureDir(target)
    expect(true, "ensureDir accepts real directory")
    expect(Paths.isSymbolicLink(at: link), "isSymbolicLink detects link")
    expect(!Paths.isSymbolicLink(at: target), "isSymbolicLink false for regular dir")
}

section("S6: cache files locked to 0o600") {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-cache-perm-\(UUID().uuidString)")
    try Paths.ensureDir(tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let cache = DiskCache(vendor: .openai, baseDir: tmp)
    try cache.writePayload(Data(#"{"x":1}"#.utf8))
    let cacheFile = tmp.appendingPathComponent("usage.json")
    let attrs = try FileManager.default.attributesOfItem(atPath: cacheFile.path)
    let perm = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
    expect(perm == 0o600, "DiskCache.writePayload yields 0o600 file")
}

section("S7: notifications discreet mode config") {
    let toml = #"""
    [notifications]
    enabled = true
    notify_at = [90]
    discreet = true
    """#
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-discreet-\(UUID().uuidString).toml")
    try Data(toml.utf8).write(to: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let cfg = try ConfigLoader(path: tmp).load()
    expect(cfg.notifications.discreet, "discreet flag decoded from TOML")
    expect(cfg.notifications.notifyAt == [90], "single-threshold notify_at preserved")
}

section("S4: AnthropicConfig keychain_account knob") {
    let toml = #"""
    [anthropic]
    enabled = true
    keychain_account = "my.work.account"
    """#
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-keyacc-\(UUID().uuidString).toml")
    try Data(toml.utf8).write(to: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let cfg = try ConfigLoader(path: tmp).load()
    expect(cfg.anthropic.keychainAccount == "my.work.account",
           "keychain_account parsed for multi-account pinning")
}

section("P6: HTTPClient uses ephemeral URLSession by default") {
    let client = HTTPClient()
    let cfg = client.sessionConfiguration
    expect(cfg.urlCache == nil, "no URLCache (no 20 MB disk cache)")
    expect(cfg.httpCookieStorage == nil, "no persistent cookie storage")
    expect(cfg.urlCredentialStorage == nil, "no credential storage")
    expect(cfg.httpMaximumConnectionsPerHost == 4, "connections capped at 4")
}

section("B3: CodexLogScanner regex parser") {
    // Whitespace-tolerant: handles spaces, tabs, leading whitespace.
    let spaceBody = "session_loop: turn complete model=gpt-5.5 total_usage_tokens=20252"
    expect(CodexLogScanner.parse(body: spaceBody)?.model == "gpt-5.5",
           "parses model= with spaces")
    expect(CodexLogScanner.parse(body: spaceBody)?.tokens == 20252,
           "parses total_usage_tokens=N")
    let tabBody = "session_loop:\tmodel=gpt-5-codex\ttotal_usage_tokens=42"
    expect(CodexLogScanner.parse(body: tabBody)?.model == "gpt-5-codex",
           "parses model= after tab")
    expect(CodexLogScanner.parse(body: tabBody)?.tokens == 42,
           "parses tokens after tab")
    // Anchor: don't match `xmodel=foo` (substring of unrelated word).
    let stickyBody = "xmodel=junk model=gpt-5 total_usage_tokens=10"
    expect(CodexLogScanner.parse(body: stickyBody)?.model == "gpt-5",
           "anchored at whitespace, ignores 'xmodel=junk'")
    // Missing fields → nil
    expect(CodexLogScanner.parse(body: "no relevant fields") == nil,
           "returns nil when both fields absent")
    expect(CodexLogScanner.parse(body: "model=gpt-5 only") == nil,
           "returns nil when only model present")
}

section("B7: ConfigLoader(path:) is non-throwing") {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-validate-init-\(UUID().uuidString).toml")
    // The whole point: this constructor is statically non-throwing.
    // The fact that this line compiles without `try` IS the test.
    let loader = ConfigLoader(path: tmp)
    expect(loader.path == tmp, "explicit-path init sets path")
}

section("SecretBox v2: machine-bound, v1 still readable") {
    let a = "11111111-2222-3333-4444-555555555555"
    let b = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
    let v2 = try SecretBox.encrypt("sk-bound", field: "zai.api_key", machineID: a)
    expect(v2.hasPrefix(SecretBox.prefixV2), "machine id present → enc:v2:")
    expect((try? SecretBox.decryptIfPresent(v2, field: "zai.api_key", machineID: a)) == "sk-bound", "same Mac reads v2")
    expect((try? SecretBox.decryptIfPresent(v2, field: "zai.api_key", machineID: b)) == nil, "another Mac cannot read v2")
    let v1 = try SecretBox.encrypt("sk-legacy", field: "zai.api_key", machineID: nil)
    expect(v1.hasPrefix(SecretBox.prefix), "no machine id → enc:v1: fallback")
    expect((try? SecretBox.decryptIfPresent(v1, field: "zai.api_key", machineID: a)) == "sk-legacy", "v1 still decrypts")
    expect(MachineIdentity.current != nil, "hardware UUID readable on this Mac")
}

section("B1: OpenAIProvider memoizes plan label") {
    let header = Data("{\"alg\":\"none\"}".utf8).base64URL()
    let payload = Data(#"{"https://api.openai.com/auth.chatgpt_plan_type":"pro"}"#.utf8).base64URL()
    let token = "\(header).\(payload)."
    expect(OpenAIProvider.computePlanLabel(from: token) == "ChatGPT Pro",
           "computes label from JWT claim")
    let token2 = "\(header).\(Data(#"{"https://api.openai.com/auth.chatgpt_plan_type":"team"}"#.utf8).base64URL())."
    expect(OpenAIProvider.computePlanLabel(from: token2) == "ChatGPT Team",
           "different claim yields different label")
    expect(OpenAIProvider.computePlanLabel(from: "not.a.jwt") == nil,
           "returns nil for garbage token")
}

section("B3: Claude multi-account naming") {
    expect(ClaudeAccountDiscovery.keychainService(forConfigDir: "/Users/example/.claude-work")
           == "Claude Code-credentials-dd1118a7", "CLI service name for a config folder (golden, fictitious path)")
    expect(ProviderInstanceKey(vendor: .anthropic).storageKey == "anthropic",
           "single instance keeps the legacy storage key")
    expect(ProviderInstanceKey(storageKey: "anthropic.1a2b3c4d")?.account == "1a2b3c4d",
           "account storage key round-trips")
}

section("B2: AnthropicProvider plan label mapping") {
    expect(AnthropicProvider.credLabel(subscriptionType: "max",
                                       rateLimit: "default_claude_max_5x") == "Claude Max",
           "max_5x tier is now sold as Max")
    expect(AnthropicProvider.credLabel(subscriptionType: "max",
                                       rateLimit: "default_claude_max_20x") == "Claude Ultra",
           "max_20x tier is now sold as Ultra")
    expect(AnthropicProvider.credLabel(subscriptionType: "max",
                                       rateLimit: nil) == "Claude Max",
           "Max without tier suffix falls back")
    expect(AnthropicProvider.credLabel(subscriptionType: "pro",
                                       rateLimit: nil) == "Claude Pro",
           "Pro tier")
    expect(AnthropicProvider.credLabel(subscriptionType: nil,
                                       rateLimit: nil) == nil,
           "nil subscriptionType → nil label")
}

section("A3: flexibleDoubleIfPresent decoder helper") {
    // JSON value can arrive as int OR float; decoder must accept both.
    struct Probe: Decodable {
        let a: Double?
        let b: Double?
        let c: Double?
        init(from decoder: Decoder) throws {
            let cc = try decoder.container(keyedBy: CodingKeys.self)
            a = cc.flexibleDoubleIfPresent(forKey: .a)
            b = cc.flexibleDoubleIfPresent(forKey: .b)
            c = cc.flexibleDoubleIfPresent(forKey: .c)
        }
        enum CodingKeys: String, CodingKey { case a, b, c }
    }
    let p = try SharedCoders.decoder.decode(Probe.self,
        from: Data(#"{"a": 70, "b": 70.5, "c": null}"#.utf8))
    expect(p.a == 70.0, "int → double")
    expect(p.b == 70.5, "double passthrough")
    expect(p.c == nil, "null → nil")
    let q = try SharedCoders.decoder.decode(Probe.self, from: Data(#"{"a": 42}"#.utf8))
    expect(q.b == nil, "missing key → nil")
}

section("A4: OAuthErrorBody parses three known shapes") {
    expect(OAuthErrorBody.parse(Data(#"{"error_description":"bad rt"}"#.utf8)) == "bad rt",
           "OAuth standard shape")
    expect(OAuthErrorBody.parse(Data(#"{"error":{"message":"nope"}}"#.utf8)) == "nope",
           "Anthropic nested shape")
    expect(OAuthErrorBody.parse(Data(#"{"error":"plain"}"#.utf8)) == "plain",
           "Bare string shape")
    expect(OAuthErrorBody.parse(Data(#"{"unrelated":"x"}"#.utf8)) == nil,
           "Unknown shape returns nil")
    // Back-compat: AnthropicOAuth.parseErrorBody delegates to OAuthErrorBody.
    expect(AnthropicOAuth.parseErrorBody(Data(#"{"error":"foo"}"#.utf8)) == "foo",
           "AnthropicOAuth.parseErrorBody back-compat works")
}

section("A4: OAuth refresh response decodes flexible expires_in") {
    let intJSON  = Data(#"{"access_token":"a","expires_in":3600}"#.utf8)
    let floatJSON = Data(#"{"access_token":"a","expires_in":3600.5}"#.utf8)
    let anth1 = try SharedCoders.decoder.decode(AnthropicOAuth.RefreshResponse.self, from: intJSON)
    let anth2 = try SharedCoders.decoder.decode(AnthropicOAuth.RefreshResponse.self, from: floatJSON)
    expect(anth1.expires_in == 3600, "Anthropic expires_in int → Double")
    expect(anth2.expires_in == 3600.5, "Anthropic expires_in float passthrough")
    let oai1 = try SharedCoders.decoder.decode(OpenAIOAuth.RefreshResponse.self, from: intJSON)
    expect(oai1.expires_in == 3600, "OpenAI expires_in int → Double")
}

section("DEF-1: SecurityConfig parses pinning knobs") {
    let toml = #"""
    [security]
    pin_hosts = ["api.anthropic.com", "chatgpt.com"]
    pin_audit_only = true
    """#
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-sec-\(UUID().uuidString).toml")
    try Data(toml.utf8).write(to: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let cfg = try ConfigLoader(path: tmp).load()
    expect(cfg.security.pinHosts == ["api.anthropic.com", "chatgpt.com"],
           "pin_hosts parsed")
    expect(cfg.security.pinAuditOnly == true, "pin_audit_only parsed")
    let empty = AppConfig()
    expect(empty.security.pinHosts.isEmpty, "default pinHosts is empty (no pinning)")
    expect(empty.security.pinAuditOnly == false, "default audit mode is strict")
}

section("DEF-1: PinStore TOFU semantics") {
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-pins-\(UUID().uuidString)")
    try Paths.ensureDir(tmpDir)
    defer { try? FileManager.default.removeItem(at: tmpDir) }
    let store = PinStore(baseDir: tmpDir)
    expect(store.get(host: "api.anthropic.com") == nil,
           "fresh store has no pin")
    store.set(host: "api.anthropic.com", hash: "abc123==")
    expect(store.get(host: "api.anthropic.com") == "abc123==",
           "pin persists in memory")
    // Drop the in-memory cache by creating a new store on the same dir.
    let reopened = PinStore(baseDir: tmpDir)
    expect(reopened.get(host: "api.anthropic.com") == "abc123==",
           "pin persists on disk")
    expect(reopened.get(host: "API.ANTHROPIC.COM") == "abc123==",
           "host lookup case-insensitive")
    reopened.clear(host: "api.anthropic.com")
    let third = PinStore(baseDir: tmpDir)
    expect(third.get(host: "api.anthropic.com") == nil,
           "clear() removes pin from disk")
    // Verify the file was created with 0o600 perms.
    store.set(host: "another.host", hash: "deadbeef==")
    let pinFile = tmpDir.appendingPathComponent("another.host.txt")
    let attrs = try FileManager.default.attributesOfItem(atPath: pinFile.path)
    let perm = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
    expect(perm == 0o600, "PinStore writes pin files with 0o600")
}

section("DEF-1: PinningDelegate is constructable + idempotent") {
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-delegate-\(UUID().uuidString)")
    try Paths.ensureDir(tmpDir)
    defer { try? FileManager.default.removeItem(at: tmpDir) }
    let store = PinStore(baseDir: tmpDir)
    let delegate = PinningDelegate(
        pinnedHosts: ["api.anthropic.com", "CHATGPT.COM"],
        store: store,
        auditOnly: false
    )
    // Hosts list normalized to lowercase.
    expect(delegate.pinnedHosts.contains("api.anthropic.com"), "pin includes lowercase")
    expect(delegate.pinnedHosts.contains("chatgpt.com"), "pin normalizes to lowercase")
    expect(!delegate.pinnedHosts.contains("CHATGPT.COM"),
           "stored value is lowercase, not the original case")
}

section("DEF-1: HTTPClient.pinned falls back gracefully") {
    // Empty pinHosts → default ephemeral client (no pinning).
    let nothing = try! HTTPClient.pinned(pinnedHosts: [])
    expect(nothing.sessionConfiguration.urlCache == nil,
           "empty pin list still returns ephemeral session")
    // Non-empty list → constructable (throws if PinStore cannot open).
    let pinned = try! HTTPClient.pinned(pinnedHosts: ["api.anthropic.com"])
    expect(pinned.sessionConfiguration.urlCache == nil,
           "pinned client is also ephemeral")
}

section("DEF-2: entitlements.plist exists for Developer ID workflow") {
    let candidates = [
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/entitlements.plist"),
        URL(fileURLWithPath: NSString(string: "Resources/entitlements.plist")
            .expandingTildeInPath),
    ]
    let found = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) })
    expect(found != nil, "Resources/entitlements.plist present for sign-developer target")
}

section("L10n: language config override") {
    let toml = #"""
    [ui]
    language = "pt-BR"
    """#
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-l10n-\(UUID().uuidString).toml")
    try Data(toml.utf8).write(to: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let cfg = try ConfigLoader(path: tmp).load()
    expect(cfg.ui.language == "pt-BR", "language parsed from [ui] section")

    let defaultCfg = AppConfig()
    expect(defaultCfg.ui.language == nil, "default language is nil (follow system)")
}

section("Updates: semver comparison") {
    expect(Semver.isNewer("v0.2.0", than: "v0.1.0"), "0.2.0 > 0.1.0")
    expect(Semver.isNewer("0.1.1", than: "0.1.0"), "patch bump")
    expect(!Semver.isNewer("v0.1.0", than: "v0.1.0"), "equal not newer")
    expect(!Semver.isNewer("v0.0.9", than: "v0.1.0"), "older not newer")
    expect(Semver.isNewer("v1.0.0", than: "v0.99.99"), "major bump")
    expect(Semver.isNewer("v0.1.0", than: "v0.1.0-beta1"),
           "stable > prerelease of same base")
    expect(!Semver.isNewer("v0.1.0-beta1", than: "v0.1.0"),
           "prerelease < stable")
    expect(Semver.isNewer("v0.1.0-beta2", than: "v0.1.0-beta1"),
           "later prerelease tag wins")
    expect(Semver.isNewer("v0.1", than: "v0.0.5"),
           "missing patch defaults to 0")
}

section("Updates: config parse") {
    let toml = #"""
    [updates]
    enabled = true
    owner_repo = "alice/ai-taskbar"
    include_prereleases = true
    """#
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("ai-taskbar-updates-\(UUID().uuidString).toml")
    try Data(toml.utf8).write(to: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let cfg = try ConfigLoader(path: tmp).load()
    expect(cfg.updates.enabled, "enabled parsed")
    expect(cfg.updates.ownerRepo == "alice/ai-taskbar", "owner_repo parsed")
    expect(cfg.updates.includePrereleases, "include_prereleases parsed")

    let empty = AppConfig()
    expect(empty.updates.ownerRepo == "justoeu/ai-taskbar",
           "default owner_repo points at upstream")
    expect(empty.updates.enabled, "default enabled = true")
    expect(!empty.updates.includePrereleases, "default include_prereleases = false")
    expect(empty.updates.checkCLIVersions, "default check_cli_versions = true")
    expect(cfg.updates.checkCLIVersions, "check_cli_versions defaults true when absent")
}

section("CLI versions: feeds + comparison") {
    let claude = CLILatestSource.npm(package: "@anthropic-ai/claude-code", distTag: "latest")
    let npm = try CLILatestVersionFetcher.parse(Fixtures.data(Fixtures.npmClaudeCodeDistTags), for: claude)
    expect(npm == "2.1.341", "npm dist-tags latest")
    let github = try CLILatestVersionFetcher.parse(Fixtures.data(Fixtures.githubOpencodeRelease),
                                                   for: .githubRelease(repo: "anomalyco/opencode"))
    expect(github == "2.5.1", "GitHub tag without v")
    let muse = try CLILatestVersionFetcher.parse(Fixtures.data(Fixtures.museStableChannel),
                                                 for: .museChannel("muse-stable"))
    expect(muse == "1.4.28-R10562.1", "Muse channel version")
    let codex = CLIInstallation(tool: .codex, version: "0.174.0", source: .npm)
    expect(CLIVersionStatus(installation: codex, latest: "0.177.0").isUpdateAvailable, "older install flagged")
    let ahead = CLIInstallation(tool: .claudeCode, version: "2.1.345", source: .vendorInstaller)
    expect(!CLIVersionStatus(installation: ahead, latest: "2.1.341").isUpdateAvailable, "newer-than-channel not flagged")
    expect(CLIVersionText.normalized("1.0; rm -rf ~") == nil, "non-version refused")
    expect(CLIInstallation(tool: .claudeCode, version: "2.1.0", source: .vendorInstaller, channel: "stable")
        .latestSource == .npm(package: "@anthropic-ai/claude-code", distTag: "stable"), "Claude stable channel")
}

section("CostMath") {
    let usage = ModelUsage(inputTokens: 1_000_000, outputTokens: 500_000,
                            cacheReadTokens: 2_000_000, cacheCreateTokens: 0)
    let pricing = ModelPricing(input: 3, output: 15, cacheRead: 0.3)
    let cost = CostMath.cost(usage: usage, pricing: pricing)
    // 1M*3 + 0.5M*15 + 2M*0.3 = 3 + 7.5 + 0.6 = 11.1
    expect(abs(cost - 11.1) < 0.001, "cost math accumulates input + output + cacheRead")
}

section("DailyModelUsage & ModelUsage.totalTokens") {
    let usage = ModelUsage(inputTokens: 100, outputTokens: 50,
                           cacheReadTokens: 25, cacheCreateTokens: 10,
                           cacheCreate1hTokens: 5)
    expect(usage.totalTokens == 190, "totalTokens sums across all categories")

    let d = Date(timeIntervalSince1970: 1_700_000_000)
    let daily = DailyModelUsage(date: d,
                               usageByModel: ["model-x": usage],
                               costByModel: ["model-x": 0.45])
    expect(daily.totalTokens == 190, "daily totalTokens")
    expect(abs(daily.totalCostUSD - 0.45) < 0.001, "daily totalCostUSD")

    let cal = Calendar.current
    let window = CostWindow(now: d, calendar: cal)
    let days = window.calendarDays(calendar: cal)
    expect(days.count == 7, "CostWindow produces 7 calendar days")
    expect(window.dayOffset(for: window.startOfToday, calendar: cal) == 0, "dayOffset today == 0")
    expect(window.slotIndex(for: window.startOfToday, calendar: cal) == 6, "slotIndex today == 6")
    expect(window.dayOffset(for: window.startOfLast7Days, calendar: cal) == 6, "dayOffset 6d ago == 6")
    expect(window.slotIndex(for: window.startOfLast7Days, calendar: cal) == 0, "slotIndex 6d ago == 0")
}

// MARK: - Summary

print("\n" + String(repeating: "=", count: 60))
print("Passed: \(passed)")
print("Failed: \(failures.count)")
if !failures.isEmpty {
    print("\nFailures:")
    for f in failures { print(f) }
    exit(1)
}
print("All validations OK.")

// MARK: - Helpers

extension Data {
    func base64URL() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
