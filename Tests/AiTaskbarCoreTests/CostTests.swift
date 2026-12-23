import Testing
import Foundation
@testable import AiTaskbarCore

@Suite("PricingTable + CostMath")
struct CostTests {
    @Test("lookup matches an exact key")
    func lookup_exact() {
        let m = PricingTable.lookup("claude-opus-4-7", table: PricingTable.anthropic)
        #expect(m?.inputPer1M == 5)
        #expect(m?.outputPer1M == 25)
    }

    @Test("Fable 5.1 has its current lower cache-read price")
    func lookup_fable51() {
        let m = PricingTable.lookup("claude-fable-5-1", table: PricingTable.anthropic)
        #expect(m?.inputPer1M == 10)
        #expect(m?.outputPer1M == 50)
        #expect(m?.cacheReadPer1M == 0.25)
        #expect(m?.cacheCreatePer1M == 12.5)
    }

    /// Without explicit keys the `claude-fable-5` prefix prices 5.2 at the
    /// 5.0 tier ($10/$50, cache reads $1).
    @Test("Fable/Mythos 5.2 have their own $8/$40 tier with 2x fast mode")
    func lookup_fable52() {
        for id in ["claude-fable-5-2", "claude-fable-5.2", "claude-fable-5-2-20261101",
                   "claude-mythos-5-2", "claude-mythos-5.2"] {
            let m = PricingTable.lookup(id, table: PricingTable.anthropic)
            #expect(m?.inputPer1M == 8)
            #expect(m?.outputPer1M == 40)
            #expect(m?.cacheReadPer1M == 0.2)
            #expect(m?.cacheCreatePer1M == 10)
            #expect(m?.cacheCreate1hPer1M == 16)
            #expect(m?.fastModeMultiplier == 2)
            expectTrue(m?.longContextThresholdTokens == nil)
        }
        // 5.1 and 5.0 keep their own tiers and never gain fast mode.
        for id in ["claude-fable-5-1", "claude-fable-5"] {
            let m = PricingTable.lookup(id, table: PricingTable.anthropic)
            #expect(m?.inputPer1M == 10)
            expectTrue(m?.fastModeMultiplier == nil)
        }
    }

    /// Every date suffix starts with "20", so `claude-fable-5-2` is textually
    /// a prefix of a dated 5.0 id. It must not capture it.
    @Test("a dated Fable/Mythos 5.0 id stays on the 5.0 tier, not 5.2")
    func lookup_dated_fable50_not_52() {
        for id in ["claude-fable-5-20260801", "claude-mythos-5-20260801"] {
            let m = PricingTable.lookup(id, table: PricingTable.anthropic)
            #expect(m?.inputPer1M == 10)
            #expect(m?.outputPer1M == 50)
            #expect(m?.cacheReadPer1M == 1.0)
            expectTrue(m?.fastModeMultiplier == nil)
        }
    }

    @Test("a key ending in a digit never matches in the middle of a number")
    func lookup_rejects_split_number() {
        let table = ["m-1": ModelPricing(input: 1, output: 1),
                     "m-1-2": ModelPricing(input: 2, output: 2)]
        #expect(PricingTable.lookup("m-1-2-x", table: table)?.inputPer1M == 2)
        #expect(PricingTable.lookup("m-1-25", table: table)?.inputPer1M == 1)
        #expect(PricingTable.lookup("m-1.5", table: table)?.inputPer1M == 1)
        expectTrue(PricingTable.lookup("m-12", table: table) == nil)
    }

    @Test("Fable 5.2 fast mode bills $16/$80 per 1M")
    func fast_mode_fable52() throws {
        let pricing = try #require(PricingTable.lookup("claude-fable-5-2", table: PricingTable.anthropic))
        let u = ModelUsage(inputTokens: 1_000_000, outputTokens: 1_000_000,
                           fastInputTokens: 1_000_000, fastOutputTokens: 1_000_000)
        #expect(abs(CostMath.cost(usage: u, pricing: pricing) - 96) < 1e-9)
    }

    @Test("Opus 5 has explicit pricing at the $5/$25 tier")
    func lookup_opus5() {
        let m = PricingTable.lookup("claude-opus-5", table: PricingTable.anthropic)
        #expect(m?.inputPer1M == 5)
        #expect(m?.outputPer1M == 25)
        #expect(m?.cacheReadPer1M == 0.5)
        #expect(m?.cacheCreatePer1M == 6.25)
    }

    /// Session logs carry suffixed ids ("claude-opus-5-thinking"). The prefix
    /// fallback must land on Opus 5's own entry — and critically NOT on
    /// "claude-opus-4", which is a different (legacy, 3× pricier) tier.
    @Test("Opus 5 suffixed variants resolve to Opus 5, not the legacy Opus 4 tier")
    func lookup_opus5_variant() {
        let m = PricingTable.lookup("claude-opus-5-thinking", table: PricingTable.anthropic)
        #expect(m?.inputPer1M == 5)
        #expect(m?.outputPer1M == 25)
    }

    /// Codex writes deployment-suffixed ids to its rollout logs. "gpt-5.6-sol"
    /// must resolve to gpt-5.6 ($4) — a first-match scan could pick gpt-5
    /// ($1.25) and under-report by more than 3×.
    @Test("Codex's gpt-5.6-sol resolves to the gpt-5.6 tier")
    func lookup_gpt56_sol() {
        let m = PricingTable.lookup("gpt-5.6-sol", table: PricingTable.openai)
        #expect(m?.inputPer1M == 4)
        #expect(m?.outputPer1M == 20)
        #expect(m?.cacheReadPer1M == 0.4)
    }

    @Test("GPT-6 Astra has explicit current pricing")
    func lookup_gpt6_astra() {
        let m = PricingTable.lookup("gpt-6-astra", table: PricingTable.openai)
        #expect(m?.inputPer1M == 10)
        #expect(m?.outputPer1M == 50)
        #expect(m?.cacheReadPer1M == 1)
        #expect(m?.cacheCreatePer1M == 12.5)
    }

    /// Codex rollouts carried `gpt-6.1-sol` with no table entry, so the card
    /// read "price unavailable" for every Sol turn.
    @Test("GPT-6.1 Sol has explicit current pricing")
    func lookup_gpt61_sol() {
        let m = PricingTable.lookup("gpt-6.1-sol", table: PricingTable.openai)
        #expect(m?.inputPer1M == 2)
        #expect(m?.outputPer1M == 10)
        #expect(m?.cacheReadPer1M == 0.1)
        #expect(m?.cacheCreatePer1M == 2.5)
        #expect(m?.longContextThresholdTokens == 272_000)
    }

    /// GPT-6.3 shares no prefix with any older key (`gpt-6.2-astra` and
    /// `gpt-6-astra` are not prefixes of it), so a missing entry would leave
    /// every 6.3 turn unpriced.
    @Test("GPT-6.3 Astra has explicit current pricing (same as GPT-6.2 Astra)")
    func lookup_gpt63_astra() {
        let m = PricingTable.lookup("gpt-6.3-astra", table: PricingTable.openai)
        #expect(m?.inputPer1M == 8)
        #expect(m?.outputPer1M == 40)
        #expect(m?.cacheReadPer1M == 0.4)
        #expect(m?.cacheCreatePer1M == 10)
        #expect(m?.longContextThresholdTokens == 272_000)
        #expect(m?.longContextInputMultiplier == 2)
        #expect(m?.longContextOutputMultiplier == 1.5)
    }

    @Test("The healthcare configuration of GPT-6.3 Astra resolves to its rates by prefix")
    func lookup_gpt63_astra_healthcare() {
        let m = PricingTable.lookup("gpt-6.3-astra-healthcare", table: PricingTable.openai)
        #expect(m?.inputPer1M == 8)
        #expect(m?.outputPer1M == 40)
    }

    /// GPT-6.2 shares no prefix with any older key, so a missing entry would
    /// leave every 6.2 turn unpriced.
    @Test("GPT-6.2 Astra has explicit current pricing (cheaper than GPT-6 Astra)")
    func lookup_gpt62_astra() {
        let m = PricingTable.lookup("gpt-6.2-astra", table: PricingTable.openai)
        #expect(m?.inputPer1M == 8)
        #expect(m?.outputPer1M == 40)
        #expect(m?.cacheReadPer1M == 0.4)
        #expect(m?.cacheCreatePer1M == 10)
        #expect(m?.longContextThresholdTokens == 272_000)
        #expect(m?.longContextInputMultiplier == 2)
        #expect(m?.longContextOutputMultiplier == 1.5)
    }

    @Test("GPT-6.2 Sol has explicit current pricing")
    func lookup_gpt62_sol() {
        let m = PricingTable.lookup("gpt-6.2-sol", table: PricingTable.openai)
        #expect(m?.inputPer1M == 2)
        #expect(m?.outputPer1M == 10)
        #expect(m?.cacheReadPer1M == 0.1)
        #expect(m?.cacheCreatePer1M == 2.5)
        #expect(m?.longContextThresholdTokens == 272_000)
        #expect(m?.longContextInputMultiplier == 2)
        #expect(m?.longContextOutputMultiplier == 1.5)
    }

    @Test("GPT-6 Sol caches at $0.20, unlike 6.1/6.2 Sol")
    func lookup_gpt6_sol_terra_luna() {
        #expect(PricingTable.lookup("gpt-6-sol", table: PricingTable.openai)?.cacheReadPer1M == 0.2)
        #expect(PricingTable.lookup("gpt-6.1-terra", table: PricingTable.openai)?.inputPer1M == 1)
        #expect(PricingTable.lookup("gpt-6.1-terra", table: PricingTable.openai)?.outputPer1M == 5)
        #expect(PricingTable.lookup("gpt-6-luna", table: PricingTable.openai)?.inputPer1M == 0.1)
        #expect(PricingTable.lookup("gpt-6-luna", table: PricingTable.openai)?.outputPer1M == 0.5)
    }

    /// Codex's auto-review alias has no published rate; an explicit estimate
    /// beats `nil`, which would silently price every review turn at $0.
    @Test("codex-auto-review is priced rather than silently dropped")
    func lookup_codex_auto_review() {
        let m = PricingTable.lookup("codex-auto-review", table: PricingTable.openai)
        #expect(m?.inputPer1M == 1.75)
        #expect(m?.outputPer1M == 14)
    }

    @Test("legacy Opus 4.0/4.1 still price at the old tier via prefix")
    func lookup_legacy_opus() {
        let m = PricingTable.lookup("claude-opus-4-1", table: PricingTable.anthropic)
        #expect(m?.inputPer1M == 15)
        #expect(m?.outputPer1M == 75)
    }

    @Test("Sonnet 5 has explicit current pricing")
    func lookup_sonnet5() {
        let m = PricingTable.lookup("claude-sonnet-5", table: PricingTable.anthropic)
        #expect(m?.inputPer1M == 2)
        #expect(m?.outputPer1M == 10)
    }

    /// The general-purpose GPT-5.6 variants each have their own tier. Cyber is
    /// pinned separately below because its restricted model page carries a
    /// materially higher base rate.
    /// A single bare `gpt-5.6` key used to catch these by prefix, which
    /// over-reported terra by 2x and luna by 5x — invisible on a machine that
    /// only runs sol.
    @Test("each real GPT-5.6 variant prices at its own tier")
    func lookup_gpt56_variants() {
        let sol = PricingTable.lookup("gpt-5.6-sol", table: PricingTable.openai)
        #expect(sol?.inputPer1M == 4)
        #expect(sol?.outputPer1M == 20)
        let terra = PricingTable.lookup("gpt-5.6-terra", table: PricingTable.openai)
        #expect(terra?.inputPer1M == 2)
        #expect(terra?.outputPer1M == 12)
        let luna = PricingTable.lookup("gpt-5.6-luna", table: PricingTable.openai)
        #expect(luna?.inputPer1M == 0.2)
        #expect(luna?.outputPer1M == 1.2)
    }

    @Test("GPT-5.6 Cyber has its exact restricted-model pricing")
    func lookup_gpt56_cyber() {
        let cyber = PricingTable.lookup("gpt-5.6-cyber", table: PricingTable.openai)
        #expect(cyber?.inputPer1M == 12.5)
        #expect(cyber?.outputPer1M == 75)
        #expect(cyber?.cacheReadPer1M == 1.25)
        #expect(cyber?.cacheCreatePer1M == 15.625)
        #expect(cyber?.longContextThresholdTokens == 272_000)
        #expect(cyber?.longContextInputMultiplier == 2)
        #expect(cyber?.longContextOutputMultiplier == 1.5)
    }

    /// An unlisted 5.6 variant must land on the 5.6 catch-all, NOT fall
    /// through to `gpt-5` ($1.25) — that would under-report by 4x, and
    /// under-reporting is the failure mode nobody notices.
    @Test("unknown GPT-5.6 variant hits the 5.6 catch-all, not gpt-5")
    func lookup_gpt56_unknown_variant() {
        let m = PricingTable.lookup("gpt-5.6-nova", table: PricingTable.openai)
        #expect(m?.inputPer1M == 4)
    }

    /// `gpt-5.6-pro` and `gpt-5.6-mini` do not exist. Asserting their absence
    /// keeps a future edit from re-adding fiction the gate would then defend.
    @Test("fictional GPT-5.6 variants are not exact keys")
    func no_fictional_gpt56_keys() {
        #expect(PricingTable.openai["gpt-5.6-pro"] == nil)
        #expect(PricingTable.openai["gpt-5.6-mini"] == nil)
    }

    /// The `-pro` models have no prompt caching, so `cacheReadPer1M` is nil by
    /// design. `CostMath` falls back to the INPUT rate ($30/MTok) for cached
    /// tokens — harmless only while those models truly report none. This pins
    /// the reasoning so a stray cached count can't quietly bill 60x.
    @Test("pro tiers carry no cache rate and fall back to input")
    func pro_tier_cache_fallback_is_explicit() {
        let pro = PricingTable.lookup("gpt-5.5-pro", table: PricingTable.openai)
        #expect(pro?.cacheReadPer1M == nil)
        let usage = ModelUsage(inputTokens: 0, outputTokens: 0, cacheReadTokens: 1_000_000)
        #expect(CostMath.cost(usage: usage, pricing: pro!) == 30)
    }

    @Test("lookup falls back to prefix")
    func lookup_prefix_match() {
        // Date-suffixed model id resolves to its base entry via prefix match.
        let m = PricingTable.lookup("gpt-5.5-2026-04", table: PricingTable.openai)
        #expect(m?.inputPer1M == 5)
    }

    @Test("lookup prefers the longest matching prefix")
    func lookup_longest_prefix_wins() {
        // "gpt-5.4-mini-..." also has prefixes "gpt-5" and "gpt-5.4" in the
        // table. Longest-prefix-wins must pick gpt-5.4-mini ($0.75), not the
        // shorter, pricier gpt-5 ($1.25) or gpt-5.4 ($2.50). Dictionary order
        // is undefined, so a first-match scan would be nondeterministic.
        let m = PricingTable.lookup("gpt-5.4-mini-2026-05", table: PricingTable.openai)
        #expect(m?.inputPer1M == 0.75)
    }

    /// Synthetic table with nested prefixes, so the match order is pinned
    /// independently of the real price list (PERF-FLU-003).
    static let nestedPrefixTable: [String: ModelPricing] = [
        "m":        ModelPricing(input: 1, output: 1),
        "m-1":      ModelPricing(input: 2, output: 2),
        "m-1-mini": ModelPricing(input: 3, output: 3),
        "n-1":      ModelPricing(input: 4, output: 4),
    ]

    @Test("prefix lookup picks the longest key at every nesting level",
          arguments: [("m-1-mini-x", 3.0), ("m-1-x", 2.0), ("m-x", 1.0), ("n-1-x", 4.0), ("m-1", 2.0)])
    func lookup_nested_prefix_order(model: String, expectedInput: Double) {
        let m = PricingTable.lookup(model, table: Self.nestedPrefixTable)
        #expect(m?.inputPer1M == expectedInput)
    }

    @Test("prefix lookup returns nil when no key prefixes the model")
    func lookup_no_prefix_is_nil() {
        let m = PricingTable.lookup("x-1", table: Self.nestedPrefixTable)
        expectTrue(m == nil)
    }

    @Test("lookup returns nil on miss")
    func lookup_nil_on_miss() {
        let m = PricingTable.lookup("nonexistent-model", table: PricingTable.openai)
        #expect(m == nil)
    }

    @Test("CostMath accumulates input + output + cache read/create")
    func cost_accumulates_all_buckets() {
        let usage = ModelUsage(inputTokens: 1_000_000,
                               outputTokens: 1_000_000,
                               cacheReadTokens: 1_000_000,
                               cacheCreateTokens: 1_000_000)
        let pricing = ModelPricing(input: 1, output: 2, cacheRead: 0.5, cacheCreate: 4)
        #expect(CostMath.cost(usage: usage, pricing: pricing) == 7.5)
    }

    @Test("CostMath falls back to input price for missing cache prices")
    func cost_falls_back_to_input_for_cache_when_missing() {
        let usage = ModelUsage(inputTokens: 0,
                               outputTokens: 0,
                               cacheReadTokens: 1_000_000,
                               cacheCreateTokens: 1_000_000)
        let pricing = ModelPricing(input: 3, output: 15)  // no cache prices set
        // Both cache types should bill at input price (3) — 2 * 3 = 6.
        #expect(CostMath.cost(usage: usage, pricing: pricing) == 6)
    }

    @Test("CostMath returns zero for empty usage")
    func cost_zero_for_empty_usage() {
        let pricing = ModelPricing(input: 1, output: 1, cacheRead: 1, cacheCreate: 1)
        #expect(CostMath.cost(usage: ModelUsage(), pricing: pricing) == 0)
    }

    @Test("All pricing tables are non-empty")
    func pricing_tables_non_empty() {
        #expect(!PricingTable.anthropic.isEmpty)
        #expect(!PricingTable.openai.isEmpty)
    }

    @Test("unpriced models remain in the breakdown at zero dollars")
    func unpriced_models_remain_visible() {
        let totals = ["future-model": ModelUsage(inputTokens: 1_000)]
        let (total, breakdown) = CostAggregator.price(totals: totals, table: [:])
        #expect(total == 0)
        #expect(breakdown["future-model"] == 0)
    }

    @Test("Grok 4.7 has explicit pricing at $2/$6 with $0.50 cache read")
    func lookup_grok47() {
        let m = PricingTable.lookup("grok-4.7", table: PricingTable.xai)
        #expect(m?.inputPer1M == 2.0)
        #expect(m?.outputPer1M == 6.0)
        #expect(m?.cacheReadPer1M == 0.50)
    }

    @Test("Grok 4.7 thinking and code variants resolve to the 4.7 tier")
    func lookup_grok47_variants() {
        let thinking = PricingTable.lookup("grok-4.7-thinking", table: PricingTable.xai)
        #expect(thinking?.inputPer1M == 2.0)
        #expect(thinking?.outputPer1M == 6.0)
        let code = PricingTable.lookup("grok-4.7-code", table: PricingTable.xai)
        #expect(code?.inputPer1M == 2.0)
        #expect(code?.outputPer1M == 6.0)
    }

    @Test("Gemini 2.5 Flash has explicit pricing at $0.075/$0.30")
    func lookup_gemini25_flash() {
        let m = PricingTable.lookup("gemini-2.5-flash", table: PricingTable.gemini)
        #expect(m?.inputPer1M == 0.075)
        #expect(m?.outputPer1M == 0.30)
        #expect(m?.cacheReadPer1M == 0.01875)
    }

    @Test("Gemini 2.5 Pro has 128k long-context threshold and multipliers")
    func lookup_gemini25_pro() {
        let m = PricingTable.lookup("gemini-2.5-pro", table: PricingTable.gemini)
        #expect(m?.inputPer1M == 1.25)
        #expect(m?.outputPer1M == 5.00)
        #expect(m?.cacheReadPer1M == 0.3125)
        #expect(m?.longContextThresholdTokens == 128_000)
        #expect(m?.longContextInputMultiplier == 2.0)
        #expect(m?.longContextOutputMultiplier == 2.0)
    }

    @Test("Opus 5.6 uses its own rates for API, dotted and suffixed IDs",
          arguments: ["claude-opus-5-6", "claude-opus-5.6", "claude-opus-5-6-high"])
    func lookup_opus56(_ id: String) throws {
        let rate = try #require(PricingTable.lookup(id, table: PricingTable.anthropic))
        #expect(rate == ModelPricing(input: 4, output: 20, cacheRead: 0.2,
                                     cacheCreate: 5, cacheCreate1h: 8, fastModeMultiplier: 2))
    }

    @Test("Sonnet 5.6 uses its own rates for API, dotted and suffixed IDs",
          arguments: ["claude-sonnet-5-6", "claude-sonnet-5.6", "claude-sonnet-5-6-20261221"])
    func lookup_sonnet56(_ id: String) throws {
        let rate = try #require(PricingTable.lookup(id, table: PricingTable.anthropic))
        #expect(rate == ModelPricing(input: 2, output: 10, cacheRead: 0.1,
                                     cacheCreate: 2.5, cacheCreate1h: 4))
    }

    @Test("Opus 5.5 has its own $4/$20 tier, not the Opus 5 prices")
    func lookup_opus55() {
        let hyphenated = PricingTable.lookup("claude-opus-5-5", table: PricingTable.anthropic)
        #expect(hyphenated?.inputPer1M == 4.0)
        #expect(hyphenated?.outputPer1M == 20.0)
        // 0.05x base, not the usual 0.1x.
        #expect(hyphenated?.cacheReadPer1M == 0.2)
        #expect(hyphenated?.cacheCreatePer1M == 5.0)
        #expect(hyphenated?.cacheCreate1hPer1M == 8.0)
        let dotted = PricingTable.lookup("claude-opus-5.5", table: PricingTable.anthropic)
        #expect(dotted?.inputPer1M == 4.0)
        #expect(dotted?.outputPer1M == 20.0)
        // A dated suffix still resolves to 5.5, never to the Opus 5 prefix.
        let suffixed = PricingTable.lookup("claude-opus-5-5-20260915", table: PricingTable.anthropic)
        #expect(suffixed?.inputPer1M == 4.0)
        #expect(PricingTable.lookup("claude-opus-5", table: PricingTable.anthropic)?.inputPer1M == 5.0)
    }

    @Test("Sonnet 5.5 has explicit pricing at the $2/$10 tier")
    func lookup_sonnet55() {
        for id in ["claude-sonnet-5-5", "claude-sonnet-5.5"] {
            let m = PricingTable.lookup(id, table: PricingTable.anthropic)
            #expect(m?.inputPer1M == 2.0)
            #expect(m?.outputPer1M == 10.0)
            // 0.05x base, like Opus 5.5 — not Sonnet 5's $0.20.
            #expect(m?.cacheReadPer1M == 0.1)
            #expect(m?.cacheCreatePer1M == 2.5)
            #expect(m?.cacheCreate1hPer1M == 4.0)
        }
        // Resolved by its own key, not by the Sonnet 5 prefix.
        #expect(PricingTable.anthropic["claude-sonnet-5-5"] != nil)
        #expect(PricingTable.lookup("claude-sonnet-5", table: PricingTable.anthropic)?.cacheReadPer1M == 0.2)
    }

    @Test("Haiku 5.5 has its own $0.10/$0.50 tier with a 5x tier over 100K prompt tokens")
    func lookup_haiku55() {
        for id in ["claude-haiku-5-5", "claude-haiku-5.5", "claude-haiku-5-5-20261001"] {
            let m = PricingTable.lookup(id, table: PricingTable.anthropic)
            #expect(m?.inputPer1M == 0.1)
            #expect(m?.outputPer1M == 0.5)
            #expect(m?.cacheReadPer1M == 0.01)
            #expect(m?.cacheCreatePer1M == 0.125)
            #expect(m?.cacheCreate1hPer1M == 0.2)
            #expect(m?.longContextThresholdTokens == 100_000)
            #expect(m?.longContextInputMultiplier == 5)
            #expect(m?.longContextOutputMultiplier == 5)
            expectTrue(m?.fastModeMultiplier == nil)
        }
        // Haiku 4.5 keeps its own tier and never gains a long-context tier.
        let h45 = PricingTable.lookup("claude-haiku-4-5", table: PricingTable.anthropic)
        #expect(h45?.inputPer1M == 1.0)
        expectTrue(h45?.longContextThresholdTokens == nil)
    }

    @Test("only Haiku 5.5 carries a Claude long-context tier")
    func only_haiku55_has_claude_long_context() {
        let withTier = Set(PricingTable.anthropic.filter { $0.value.longContextThresholdTokens != nil }.keys)
        #expect(withTier == ["claude-haiku-5-5", "claude-haiku-5.5"])
    }

    @Test("Gemini 4 Argon and Carbon price at the introductory rate; prefix covers other variants")
    func lookup_gemini4() {
        for id in ["gemini-4", "gemini-4-argon", "gemini-4-carbon", "gemini-4-carbon-preview",
                   "gemini-4-pro-preview"] {
            let m = PricingTable.lookup(id, table: PricingTable.gemini)
            #expect(m?.inputPer1M == 2.0)
            #expect(m?.outputPer1M == 10.0)
            #expect(m?.cacheReadPer1M == 0.1)
        }
        // Gemini 3 IDs are untouched by the new keys.
        #expect(PricingTable.lookup("gemini-3-pro", table: PricingTable.gemini)?.inputPer1M == 1.25)
        // The shipped model ID has an explicit key, so the Dec 1 rate flip
        // cannot leak into other Gemini 4 variants via the prefix.
        expectTrue(PricingTable.table(for: .gemini)["gemini-4-argon"] != nil)
        // Carbon's standard rate has no date yet, so it flips on its own key.
        expectTrue(PricingTable.table(for: .gemini)["gemini-4-carbon"] != nil)
        // Antigravity routes Gemini through the same table.
        #expect(PricingTable.lookup("gemini-4-carbon-high", table: PricingTable.antigravity)?.outputPer1M == 10.0)
        expectTrue(PricingTable.table(for: .gemini)["gemini-4"] != nil)
    }

    @Test("Gemini 4 Neon and Hydrogen have their own rates, not the gemini-4 catch-all")
    func lookup_gemini4_neon_hydrogen() {
        let neon = PricingTable.lookup("gemini-4-neon", table: PricingTable.gemini)
        #expect(neon?.inputPer1M == 3.0)
        #expect(neon?.outputPer1M == 15.0)
        #expect(neon?.cacheReadPer1M == 0.15)
        let hydrogen = PricingTable.lookup("gemini-4-hydrogen", table: PricingTable.gemini)
        #expect(hydrogen?.inputPer1M == 1.5)
        #expect(hydrogen?.outputPer1M == 7.5)
        #expect(hydrogen?.cacheReadPer1M == 0.075)
        // Antigravity effort suffix resolves to the base model.
        #expect(PricingTable.lookup("gemini-4-neon-high", table: PricingTable.antigravity)?.outputPer1M == 15.0)
    }

    /// `gemini-3.8-flash` was entered at $0.075 / $0.30, 10x below Google's rate.
    @Test("Gemini 3.x Flash / Pro carry the published rates")
    func lookup_gemini3x() {
        let flash = PricingTable.lookup("gemini-3.8-flash-high", table: PricingTable.antigravity)
        #expect(flash?.inputPer1M == 0.75)
        #expect(flash?.outputPer1M == 3.75)
        #expect(flash?.cacheReadPer1M == 0.075)
        #expect(PricingTable.lookup("gemini-3.6-flash", table: PricingTable.gemini)?.inputPer1M == 0.75)
        #expect(PricingTable.lookup("gemini-3.5-flash-lite", table: PricingTable.gemini)?.outputPer1M == 2.5)
        #expect(PricingTable.lookup("gemini-3.1-flash-lite", table: PricingTable.gemini)?.inputPer1M == 0.25)
        #expect(PricingTable.lookup("gemini-3-flash-preview", table: PricingTable.gemini)?.inputPer1M == 0.5)
        let pro = PricingTable.lookup("gemini-3.1-pro-preview", table: PricingTable.gemini)
        #expect(pro?.inputPer1M == 2.0)
        #expect(pro?.outputPer1M == 12.0)
        #expect(pro?.longContextThresholdTokens == 200_000)
        #expect(pro?.longContextInputMultiplier == 2.0)
        #expect(pro?.longContextOutputMultiplier == 1.5)
    }

    @Test("GLM Flash models have expected pricing tiers")
    func lookup_glm_flash() {
        let flash53 = PricingTable.lookup("glm-5.3-flash", table: PricingTable.zai)
        #expect(flash53?.inputPer1M == 0.15)
        #expect(flash53?.outputPer1M == 0.50)
        let flash4 = PricingTable.lookup("glm-4-flash", table: PricingTable.zai)
        #expect(flash4?.inputPer1M == 0.0)
        #expect(flash4?.outputPer1M == 0.0)
    }

    @Test("Kimi models have expected pricing and table resolution")
    func lookup_kimi() {
        let k15 = PricingTable.lookup("kimi-k1.5", table: PricingTable.kimi)
        #expect(k15?.inputPer1M == 1.65)
        #expect(k15?.outputPer1M == 3.30)
        let auto = PricingTable.lookup("moonshot-v1-auto", table: PricingTable.kimi)
        #expect(auto?.inputPer1M == 1.65)
        #expect(auto?.outputPer1M == 1.65)
        let table = PricingTable.table(for: .kimi)
        #expect(table["kimi-k1.5"] != nil)
    }

    @Test("Kimi K3.1 Pro and its highspeed variant price at the published rates, not the bare `kimi` prefix")
    func lookup_kimi_k31_pro() {
        let pro = PricingTable.lookup("kimi-k3.1-pro", table: PricingTable.kimi)
        #expect(pro?.inputPer1M == 2.00)
        #expect(pro?.outputPer1M == 10.00)
        #expect(pro?.cacheReadPer1M == 0.20)
        let fast = PricingTable.lookup("kimi-k3.1-pro-highspeed", table: PricingTable.kimi)
        #expect(fast?.inputPer1M == 4.00)
        #expect(fast?.outputPer1M == 20.00)
        #expect(fast?.cacheReadPer1M == 0.20)
        // A dated suffix resolves to the base model by longest prefix.
        let dated = PricingTable.lookup("kimi-k3.1-pro-20261023", table: PricingTable.kimi)
        #expect(dated?.outputPer1M == 10.00)
    }
}

@Suite("CostEstimate / ModelUsage")
struct CostEstimateTests {
    @Test("CostEstimate default-init carries flags through")
    func cost_estimate_default_flags() {
        let est = CostEstimate(usdToday: 1.2, usdLast7Days: 5.0)
        #expect(est.usdToday == 1.2)
        #expect(est.usdLast7Days == 5.0)
        #expect(est.isApproximate)  // default true
        #expect(est.note == nil)
        #expect(est.modelBreakdownToday.isEmpty)
    }

    @Test("CostEstimate carries note when provided")
    func cost_estimate_with_note() {
        let est = CostEstimate(usdToday: 0, usdLast7Days: 0,
                               isApproximate: false, note: "exact")
        #expect(!est.isApproximate)
        #expect(est.note == "exact")
    }

    @Test("an unpriced model breakdown still counts as displayable data")
    func unpriced_breakdown_is_displayable() {
        let est = CostEstimate(
            usdToday: 0,
            usdLast7Days: 0,
            modelBreakdownLast7Days: ["future-model": 0]
        )
        #expect(est.hasDisplayData)
    }

    @Test("ModelUsage Equatable")
    func model_usage_equatable() {
        let a = ModelUsage(inputTokens: 1, outputTokens: 2)
        let b = ModelUsage(inputTokens: 1, outputTokens: 2)
        let c = ModelUsage(inputTokens: 1, outputTokens: 3)
        #expect(a == b)
        #expect(a != c)
    }

    @Test("fast mode doubles every category on Opus 5.5 and 5.6, cache included",
          arguments: ["claude-opus-5-5", "claude-opus-5-6"])
    func fast_mode_opus_doubles_all_categories(_ id: String) throws {
        let pricing = try #require(PricingTable.lookup(id, table: PricingTable.anthropic))
        let standard = ModelUsage(inputTokens: 1_000_000, outputTokens: 1_000_000,
                                  cacheReadTokens: 1_000_000, cacheCreateTokens: 1_000_000,
                                  cacheCreate1hTokens: 1_000_000)
        var fast = standard
        fast.fastInputTokens = 1_000_000
        fast.fastOutputTokens = 1_000_000
        fast.fastCacheReadTokens = 1_000_000
        fast.fastCacheCreateTokens = 1_000_000
        fast.fastCacheCreate1hTokens = 1_000_000
        // Standard: 4 + 20 + 0.2 + 5 + 8 = 37.2. Compared with a tolerance so
        // a harmless reordering of the sum inside CostMath cannot fail it.
        #expect(abs(CostMath.cost(usage: standard, pricing: pricing) - 37.2) < 1e-9)
        // Fast: $8/$40 published, and caching multipliers stack on top.
        #expect(abs(CostMath.cost(usage: fast, pricing: pricing) - 74.4) < 1e-9)
    }

    @Test("fast mode is $10/$50 on Opus 5 and Opus 4.8")
    func fast_mode_opus5_and_48() throws {
        for id in ["claude-opus-5", "claude-opus-4-8"] {
            let pricing = try #require(PricingTable.lookup(id, table: PricingTable.anthropic))
            let u = ModelUsage(inputTokens: 1_000_000, outputTokens: 1_000_000,
                               fastInputTokens: 1_000_000, fastOutputTokens: 1_000_000)
            #expect(abs(CostMath.cost(usage: u, pricing: pricing) - 60) < 1e-9)
        }
    }

    @Test("models without fast mode bill a fast-tagged request at standard rates")
    func fast_mode_absent_is_standard() throws {
        for id in ["claude-opus-4-7", "claude-opus-4-6", "claude-sonnet-5-6", "claude-sonnet-5-5",
                   "claude-sonnet-5", "claude-haiku-4-5"] {
            let pricing = try #require(PricingTable.lookup(id, table: PricingTable.anthropic))
            expectTrue(pricing.fastModeMultiplier == nil)
            let plain = ModelUsage(inputTokens: 1_000, outputTokens: 1_000)
            var tagged = plain
            tagged.fastInputTokens = 1_000
            tagged.fastOutputTokens = 1_000
            #expect(CostMath.cost(usage: tagged, pricing: pricing) == CostMath.cost(usage: plain, pricing: pricing))
        }
    }

    @Test("Haiku 5.5 bills every category at 5x when the request is long-context")
    func haiku55_long_context_cost() throws {
        let pricing = try #require(PricingTable.lookup("claude-haiku-5-5", table: PricingTable.anthropic))
        let short = ModelUsage(inputTokens: 1_000_000, outputTokens: 1_000_000,
                               cacheReadTokens: 1_000_000, cacheCreateTokens: 1_000_000,
                               cacheCreate1hTokens: 1_000_000)
        // Standard: 0.10 + 0.50 + 0.01 + 0.125 + 0.20 = 0.935.
        #expect(abs(CostMath.cost(usage: short, pricing: pricing) - 0.935) < 1e-9)
        var long = short
        long.longContextInputTokens = 1_000_000
        long.longContextOutputTokens = 1_000_000
        long.longContextCacheReadTokens = 1_000_000
        long.longContextCacheCreateTokens = 1_000_000
        long.longContextCacheCreate1hTokens = 1_000_000
        // Published >100K row: 0.50 + 2.50 + 0.05 + 0.625 + 1.00 = 4.675.
        #expect(abs(CostMath.cost(usage: long, pricing: pricing) - 4.675) < 1e-9)
    }

    @Test("fast subsets add up across samples")
    func fast_subsets_aggregate() {
        var bucket: [String: ModelUsage] = [:]
        let u = ModelUsage(inputTokens: 5, fastInputTokens: 5, fastCacheCreate1hTokens: 2)
        CostAggregator.add(u, into: &bucket, model: "claude-opus-5-5")
        CostAggregator.add(u, into: &bucket, model: "claude-opus-5-5")
        #expect(bucket["claude-opus-5-5"]?.fastInputTokens == 10)
        #expect(bucket["claude-opus-5-5"]?.fastCacheCreate1hTokens == 4)
    }

    @Test("ModelUsage.totalTokens sums across all categories")
    func model_usage_total_tokens() {
        let u = ModelUsage(inputTokens: 100, outputTokens: 50,
                           cacheReadTokens: 25, cacheCreateTokens: 10,
                           cacheCreate1hTokens: 5)
        #expect(u.totalTokens == 190)
    }

    @Test("DailyModelUsage sums tokens and cost correctly")
    func daily_model_usage_aggregation() {
        let d = Date(timeIntervalSince1970: 1_700_000_000)
        let u1 = ModelUsage(inputTokens: 100, outputTokens: 50)
        let u2 = ModelUsage(inputTokens: 200, outputTokens: 100)
        let daily = DailyModelUsage(
            date: d,
            usageByModel: ["model-a": u1, "model-b": u2],
            costByModel: ["model-a": 1.25, "model-b": 2.50]
        )
        #expect(daily.id == d)
        #expect(daily.totalTokens == 450)
        #expect(abs(daily.totalCostUSD - 3.75) < 1e-9)
    }

    @Test("CostWindow calendarDays, dayOffset, and slotIndex")
    func cost_window_calendar_methods() {
        let cal = Calendar.current
        let now = Date(timeIntervalSince1970: 1_784_000_000)
        let window = CostWindow(now: now, calendar: cal)
        let days = window.calendarDays(calendar: cal)
        #expect(days.count == 7)
        #expect(days.last == window.startOfToday)
        #expect(days.first == window.startOfLast7Days)

        #expect(window.dayOffset(for: window.startOfToday, calendar: cal) == 0)
        #expect(window.slotIndex(for: window.startOfToday, calendar: cal) == 6)

        #expect(window.dayOffset(for: window.startOfLast7Days, calendar: cal) == 6)
        #expect(window.slotIndex(for: window.startOfLast7Days, calendar: cal) == 0)

        let yesterday = cal.date(byAdding: .day, value: -1, to: window.startOfToday)!
        #expect(window.dayOffset(for: yesterday, calendar: cal) == 1)
        #expect(window.slotIndex(for: yesterday, calendar: cal) == 5)

        let eightDaysAgo = cal.date(byAdding: .day, value: -8, to: window.startOfToday)!
        expectTrue(window.dayOffset(for: eightDaysAgo, calendar: cal) == nil)
        expectTrue(window.slotIndex(for: eightDaysAgo, calendar: cal) == nil)
    }
}
