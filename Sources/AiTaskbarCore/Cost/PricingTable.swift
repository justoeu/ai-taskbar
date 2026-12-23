import Foundation

/// USD price per 1 million tokens. Values reflect the public price lists as of
/// 2026-09-05, with later checks documented alongside individual entries. Update as
/// new models ship.
///
/// The runtime-consulted tables are the ones a local log scanner prices
/// against (`ClaudeSessionScanner`, `CodexSessionScanner`, the legacy
/// `CodexLogScanner`, and `MuseSessionScanner`). Gemini, Kimi, OpenRouter,
/// and Z.AI all surface usage/cost/balance straight from each vendor's own
/// API, so they never touch this table. Don't add a vendor table here unless
/// a local log scanner actually prices against it — otherwise it's dead code
/// that rots out of date and misleads (see git history: stale `gemini`/`kimi`
/// tables).
public struct ModelPricing: Sendable, Equatable {
    public let inputPer1M: Double
    public let outputPer1M: Double
    /// Cache read tokens are normally discounted from the input price. Falls
    /// back to input price when a vendor has not published a separate rate.
    public let cacheReadPer1M: Double?
    /// Cache creation is ~125% of input (Anthropic). Falls back to input.
    /// Some newer OpenAI models also publish a cache-write rate.
    public let cacheCreatePer1M: Double?
    /// Anthropic's one-hour prompt-cache write tier. Falls back to the regular
    /// cache-write rate when the source cannot distinguish TTLs.
    public let cacheCreate1hPer1M: Double?
    /// Requests above this input-token count use the long-context rates for
    /// the full request. Nil means the model has no published long tier.
    public let longContextThresholdTokens: Int?
    public let longContextInputMultiplier: Double?
    public let longContextOutputMultiplier: Double?
    /// Premium applied to EVERY token category of a fast-mode request
    /// (`usage.speed == "fast"`), prompt-cache reads and writes included —
    /// Anthropic stacks the caching multipliers on top of the fast price.
    /// Nil means the model has no fast mode: the API either rejects the
    /// request or runs it at standard speed and bills it at standard rates.
    public let fastModeMultiplier: Double?

    public init(input: Double, output: Double,
                cacheRead: Double? = nil, cacheCreate: Double? = nil,
                cacheCreate1h: Double? = nil,
                longContextThreshold: Int? = nil,
                longContextInputMultiplier: Double? = nil,
                longContextOutputMultiplier: Double? = nil,
                fastModeMultiplier: Double? = nil) {
        self.inputPer1M = input
        self.outputPer1M = output
        self.cacheReadPer1M = cacheRead
        self.cacheCreatePer1M = cacheCreate
        self.cacheCreate1hPer1M = cacheCreate1h
        self.longContextThresholdTokens = longContextThreshold
        self.longContextInputMultiplier = longContextInputMultiplier
        self.longContextOutputMultiplier = longContextOutputMultiplier
        self.fastModeMultiplier = fastModeMultiplier
    }
}

public enum PricingTable {
    // Claude 5.6 — platform.claude.com/docs/en/about-claude/pricing, 2026-12-22.
    // The bare 5 prefixes would overprice Opus and double Sonnet cache reads.
    private static let opus56 = ModelPricing(input: 4, output: 20, cacheRead: 0.2,
                                            cacheCreate: 5, cacheCreate1h: 8, fastModeMultiplier: 2)
    private static let sonnet56 = ModelPricing(input: 2, output: 10, cacheRead: 0.1,
                                              cacheCreate: 2.5, cacheCreate1h: 4)

    /// Anthropic — Claude family. Consumed by `ClaudeSessionScanner`.
    public static let anthropic: [String: ModelPricing] = [
        // Fable/Mythos 5.2 — CHEAPER than 5.1: $8 in / $40 out, cache writes
        // $10 (5m) / $16 (1h), cache hits at 0.025x base ($0.20). The first
        // Fable with fast mode: $16/$80, exactly 2x. Verified against
        // platform.claude.com/docs/en/about-claude/pricing on 2026-11-09.
        // Explicit keys are essential: the `claude-fable-5` prefix below
        // otherwise matches and bills every 5.2 turn at $10/$50 with cache
        // reads at $1 (5x too high).
        "claude-fable-5-2":      ModelPricing(input: 8,  output: 40, cacheRead: 0.2, cacheCreate: 10, cacheCreate1h: 16,
                                              fastModeMultiplier: 2),
        "claude-fable-5.2":      ModelPricing(input: 8,  output: 40, cacheRead: 0.2, cacheCreate: 10, cacheCreate1h: 16,
                                              fastModeMultiplier: 2),
        "claude-mythos-5-2":     ModelPricing(input: 8,  output: 40, cacheRead: 0.2, cacheCreate: 10, cacheCreate1h: 16,
                                              fastModeMultiplier: 2),
        "claude-mythos-5.2":     ModelPricing(input: 8,  output: 40, cacheRead: 0.2, cacheCreate: 10, cacheCreate1h: 16,
                                              fastModeMultiplier: 2),
        // Fable/Mythos 5.1 retain the $10/$50 token prices from 5.0 but cut
        // cache reads from $1 to $0.25/MTok. Explicit keys are essential: the
        // older `claude-fable-5` prefix below otherwise matches first and
        // overstates cache-read spend by 4x.
        "claude-fable-5-1":      ModelPricing(input: 10, output: 50, cacheRead: 0.25, cacheCreate: 12.5, cacheCreate1h: 20),
        "claude-mythos-5-1":     ModelPricing(input: 10, output: 50, cacheRead: 0.25, cacheCreate: 12.5, cacheCreate1h: 20),
        // Fable/Mythos 5.0 legacy logs.
        "claude-fable-5":        ModelPricing(input: 10, output: 50, cacheRead: 1.0, cacheCreate: 12.5, cacheCreate1h: 20),
        "claude-mythos-5":       ModelPricing(input: 10, output: 50, cacheRead: 1.0, cacheCreate: 12.5, cacheCreate1h: 20),
        "claude-opus-5-6":       opus56,
        "claude-opus-5.6":       opus56,
        // Opus 5.5 — CHEAPER than Opus 5: $4 in / $20 out, and cache hits at
        // 0.05x base ($0.20) instead of the usual 0.1x. Verified against
        // platform.claude.com/docs/en/about-claude/pricing on 2026-09-28; it
        // had been entered at the Opus 5 tier, overstating every Opus 5.5 turn
        // by 25% (and cache reads by 2.5x). Explicit keys are essential: the
        // `claude-opus-5` prefix would otherwise match and apply the 5.0 tier.
        "claude-opus-5-5":       ModelPricing(input: 4,  output: 20, cacheRead: 0.2, cacheCreate: 5,    cacheCreate1h: 8,
                                              fastModeMultiplier: 2),
        "claude-opus-5.5":       ModelPricing(input: 4,  output: 20, cacheRead: 0.2, cacheCreate: 5,    cacheCreate1h: 8,
                                              fastModeMultiplier: 2),
        // Opus 5 — same $5 in / $25 out tier as Opus 4.8 (verified against the
        // claude-api skill's cached model table, 2026-07-24). Listed before the
        // 4.x block because it shares no prefix with them: "claude-opus-5" can
        // never be shadowed by "claude-opus-4", so ordering here is cosmetic.
        "claude-opus-5":         ModelPricing(input: 5,  output: 25, cacheRead: 0.5, cacheCreate: 6.25, cacheCreate1h: 10,
                                              fastModeMultiplier: 2),
        // Opus 4.5–4.8 — repriced to $5 in / $25 out (down from the 4.0/4.1 tier).
        // Each version is listed explicitly so the `claude-opus-4` prefix below
        // (which still serves the legacy 4.0/4.1 at $15/$75) doesn't shadow them.
        // Opus 4.8 fast mode costs $10/$50, twice the standard rates.
        // Opus 4.7 rejects `speed: "fast"`; Opus 4.6 runs it at standard
        // speed and standard price, so neither carries a multiplier.
        "claude-opus-4-8":       ModelPricing(input: 5,  output: 25, cacheRead: 0.5, cacheCreate: 6.25, cacheCreate1h: 10,
                                              fastModeMultiplier: 2),
        "claude-opus-4-7":       ModelPricing(input: 5,  output: 25, cacheRead: 0.5, cacheCreate: 6.25, cacheCreate1h: 10),
        "claude-opus-4-6":       ModelPricing(input: 5,  output: 25, cacheRead: 0.5, cacheCreate: 6.25, cacheCreate1h: 10),
        "claude-opus-4-5":       ModelPricing(input: 5,  output: 25, cacheRead: 0.5, cacheCreate: 6.25, cacheCreate1h: 10),
        // Legacy Opus 4.0 / 4.1 — prefix fallback for any unlisted claude-opus-4*.
        "claude-opus-4":         ModelPricing(input: 15, output: 75, cacheRead: 1.5, cacheCreate: 18.75, cacheCreate1h: 30),
        "claude-sonnet-5-6":     sonnet56,
        "claude-sonnet-5.6":     sonnet56,
        // Sonnet 5 — the live Anthropic catalog still lists $2/$10 as of
        // 2026-09-05. Prefer the current source of truth over the earlier
        // announcement that described this tier as introductory.
        "claude-sonnet-5":       ModelPricing(input: 2,  output: 10, cacheRead: 0.2, cacheCreate: 2.5, cacheCreate1h: 4),
        // Sonnet 5.5 — same $2/$10 tier as Sonnet 5 (same source, same date).
        // Listed explicitly rather than left to the `claude-sonnet-5` prefix,
        // so a future Sonnet 5 repricing cannot silently reprice 5.5 too.
        // Cache hits are 0.05x base ($0.10), like Opus 5.5 — NOT Sonnet 5's
        // $0.20. Verified against platform.claude.com/docs/en/about-claude/pricing
        // on 2026-10-10; it had been entered at $0.20, overstating every
        // Sonnet 5.5 cache read by 2x.
        "claude-sonnet-5-5":     ModelPricing(input: 2,  output: 10, cacheRead: 0.1, cacheCreate: 2.5, cacheCreate1h: 4),
        "claude-sonnet-5.5":     ModelPricing(input: 2,  output: 10, cacheRead: 0.1, cacheCreate: 2.5, cacheCreate1h: 4),
        // Sonnet 4.x
        "claude-sonnet-4-6":     ModelPricing(input: 3,  output: 15, cacheRead: 0.3, cacheCreate: 3.75, cacheCreate1h: 6),
        "claude-sonnet-4":       ModelPricing(input: 3,  output: 15, cacheRead: 0.3, cacheCreate: 3.75, cacheCreate1h: 6),
        // Haiku 5.5 — $0.10 in / $0.50 out, cache hits at the usual 0.1x
        // ($0.01). Unlike every other current Claude model it is priced by
        // prompt length: a request whose prompt (input + cache reads + cache
        // writes) is OVER 100,000 tokens pays 5x on every category, output
        // included ($0.50 / $2.50 / $0.05 / $0.625 / $1). Verified against
        // platform.claude.com/docs/en/about-claude/pricing on 2026-10-10.
        // `ClaudeSessionScanner` tags such requests per line. It shares no
        // prefix with `claude-haiku-4-5`, so without these keys every
        // Haiku 5.5 turn would surface as unpriced.
        "claude-haiku-5-5":      ModelPricing(input: 0.1, output: 0.5, cacheRead: 0.01, cacheCreate: 0.125, cacheCreate1h: 0.2,
                                              longContextThreshold: 100_000,
                                              longContextInputMultiplier: 5,
                                              longContextOutputMultiplier: 5),
        "claude-haiku-5.5":      ModelPricing(input: 0.1, output: 0.5, cacheRead: 0.01, cacheCreate: 0.125, cacheCreate1h: 0.2,
                                              longContextThreshold: 100_000,
                                              longContextInputMultiplier: 5,
                                              longContextOutputMultiplier: 5),
        // Haiku 4.5
        "claude-haiku-4-5":      ModelPricing(input: 1,  output: 5,  cacheRead: 0.1, cacheCreate: 1.25, cacheCreate1h: 2),
    ]

    /// OpenAI — GPT-5 family. Consumed by `CodexSessionScanner` (and the legacy
    /// `CodexLogScanner`); Codex reports rolled-up model strings, sometimes
    /// date- or deployment-suffixed → prefix match.
    /// Verified against developers.openai.com/api/docs/models on 2026-09-05.
    /// OpenAI bills cached input at 10% of input on the models below; current
    /// model pages also document cache writes at 125% of input.
    public static let openai: [String: ModelPricing] = [
        // GPT-6.3 Astra (released 2026-12-11) — verified against
        // developers.openai.com/api/docs/pricing and the model page on
        // 2026-12-12 (standard tier): same rates as 6.2 Astra — $8 / $40,
        // cache read $0.40, cache write $10 (30 min); prompts over 272K bill
        // $16 / $0.80 / $60 (2x input/cache, 1.5x output) for the whole
        // request. `gpt-6.3-astra` is the only id listed (no bare `gpt-6.3`,
        // no Sol/Terra/Luna yet); `gpt-6.3-astra-healthcare` has the same
        // rates and resolves here by prefix. No older key is a prefix of
        // this id, so without it every 6.3 turn is unpriced.
        "gpt-6.3-astra":   ModelPricing(input: 8, output: 40, cacheRead: 0.4, cacheCreate: 10, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        // GPT-6.2 Astra / Sol — verified against
        // developers.openai.com/api/docs/pricing on 2026-11-18 (standard tier):
        // Astra $8 / $40, cache read $0.40, cache write $10 (30 min); CHEAPER
        // than GPT-6 Astra. Sol $2 / $10, cache read $0.10, cache write $2.50.
        // Prompts over 272K bill 2x input/cache and 1.5x output for the whole
        // request (Astra $16/$60, Sol $4/$15). Explicit keys: no shorter key is
        // a prefix of these ids, so without them every 6.2 turn is unpriced.
        "gpt-6.2-astra":   ModelPricing(input: 8, output: 40, cacheRead: 0.4, cacheCreate: 10, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        "gpt-6.2-sol":     ModelPricing(input: 2, output: 10, cacheRead: 0.1, cacheCreate: 2.5, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        // GPT-6.1 Terra / GPT-6 Sol / GPT-6 Luna — same page, same date.
        // GPT-6 Sol caches at $0.20, unlike 6.1/6.2 Sol ($0.10).
        "gpt-6.1-terra":   ModelPricing(input: 1, output: 5, cacheRead: 0.05, cacheCreate: 1.25, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        "gpt-6-sol":       ModelPricing(input: 2, output: 10, cacheRead: 0.2, cacheCreate: 2.5, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        "gpt-6-luna":      ModelPricing(input: 0.1, output: 0.5, cacheRead: 0.01, cacheCreate: 0.125, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        // GPT-6 Astra — previous flagship (same page, 2026-11-18).
        "gpt-6-astra":     ModelPricing(input: 10, output: 50, cacheRead: 1, cacheCreate: 12.5, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        // GPT-6.1 Sol — verified against developers.openai.com/api/docs/pricing
        // and the model page on 2026-11-12: $2 / $10, cache read $0.10, cache
        // write $2.50 (30 min tier); prompts over 272K bill 2x input/cache and
        // 1.5x output for the whole request. Codex writes this id verbatim.
        "gpt-6.1-sol":     ModelPricing(input: 2, output: 10, cacheRead: 0.1, cacheCreate: 2.5, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        // GPT-5.6 — Sol/Terra/Luna plus the restricted Cyber model.
        // Verified against developers.openai.com/api/docs/pricing on
        // 2026-09-05. The bare `gpt-5.6` alias routes to Sol; there is no
        // `gpt-5.6-pro` or `gpt-5.6-mini`. Codex normally writes the explicit
        // variant to rollout logs.
        "gpt-5.6-sol":     ModelPricing(input: 4,    output: 20,   cacheRead: 0.4,  cacheCreate: 5,    longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        "gpt-5.6-terra":   ModelPricing(input: 2,    output: 12,   cacheRead: 0.2,  cacheCreate: 2.5,  longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        "gpt-5.6-luna":    ModelPricing(input: 0.20, output: 1.20, cacheRead: 0.02, cacheCreate: 0.25, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        // Cyber's model page applies the higher tier to the full request above
        // 272K input tokens, despite the summary pricing grid showing dashes
        // in its long-context columns.
        "gpt-5.6-cyber":   ModelPricing(input: 12.5, output: 75,   cacheRead: 1.25, cacheCreate: 15.625, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        // Conservative catch-all for a 5.6 variant OpenAI ships later: without
        // it an unknown `gpt-5.6-*` falls all the way back to `gpt-5` ($1.25)
        // and under-reports by more than 3x. Priced at the most expensive
        // general-purpose variant; restricted Cyber has its explicit key.
        // This makes an unknown general-purpose model err toward visible
        // over-reporting. The four keys above win by
        // longest-prefix, so this never shadows a known variant.
        "gpt-5.6":         ModelPricing(input: 4,    output: 20,   cacheRead: 0.4, cacheCreate: 5, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        // GPT-5.5 (shipped 2026-04-23).
        "gpt-5.5":         ModelPricing(input: 5,    output: 30,   cacheRead: 0.5, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        // GPT-5.4 line.
        "gpt-5.4-mini":    ModelPricing(input: 0.75, output: 4.5,  cacheRead: 0.075),
        "gpt-5.4-nano":    ModelPricing(input: 0.20, output: 1.25, cacheRead: 0.02),
        "gpt-5.4":         ModelPricing(input: 2.5,  output: 15,   cacheRead: 0.25, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        // The `-pro` models have NO prompt caching (confirmed on the pricing
        // page). `cacheRead` is therefore deliberately absent, not an
        // oversight: these models can never report cached tokens, so the
        // `cacheReadPer1M ?? inputPer1M` fallback in `CostMath` is unreachable
        // for them. Don't "fix" it by inventing a cached rate.
        "gpt-5.5-pro":     ModelPricing(input: 30,   output: 180, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        "gpt-5.4-pro":     ModelPricing(input: 30,   output: 180, longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        // Codex flagship.
        "gpt-5.3-codex":   ModelPricing(input: 1.75, output: 14,   cacheRead: 0.175),
        // `codex-auto-review` is the model alias Codex writes to its rollout
        // logs for the automatic review pass (observed in
        // ~/.codex/sessions/**/rollout-*.jsonl and in state_5.sqlite's
        // `threads.model`). OpenAI publishes no separate rate for it, so we
        // price it at the Codex flagship tier — an ESTIMATE. Without an entry
        // here `lookup` returns nil and every review turn silently costs $0,
        // which under-reports far worse than a wrong-but-close rate. Replace
        // once OpenAI documents the alias.
        "codex-auto-review": ModelPricing(input: 1.75, output: 14, cacheRead: 0.175),
        // Legacy GPT-5.0 line — delisted from the public page but kept as a
        // prefix fallback for older Codex logs.
        "gpt-5-codex":     ModelPricing(input: 1.25, output: 10,   cacheRead: 0.125),
        "gpt-5-mini":      ModelPricing(input: 0.25, output: 2,    cacheRead: 0.025),
        "gpt-5":           ModelPricing(input: 1.25, output: 10,   cacheRead: 0.125),
    ]

    /// xAI — Grok family. Consumed by local scanners and Opencode attribution.
    /// Prices in USD per 1M tokens as of 2026-09-21.
    public static let xai: [String: ModelPricing] = [
        // Grok 4.7 — Flagship frontier model with reasoning effort levels.
        "grok-4.7":           ModelPricing(input: 2.0, output: 6.0, cacheRead: 0.50),
        "grok-4.7-thinking":  ModelPricing(input: 2.0, output: 6.0, cacheRead: 0.50),
        "grok-4.7-code":      ModelPricing(input: 2.0, output: 6.0, cacheRead: 0.50),
        // Grok 4.x / Grok 4
        "grok-4.6":           ModelPricing(input: 2.0, output: 6.0, cacheRead: 0.50),
        "grok-4":             ModelPricing(input: 2.0, output: 6.0, cacheRead: 0.50),
        // Grok 2 line
        "grok-2":             ModelPricing(input: 2.0, output: 10.0, cacheRead: 0.50),
        "grok-2-mini":        ModelPricing(input: 0.20, output: 1.0, cacheRead: 0.05),
        "grok-beta":          ModelPricing(input: 5.0, output: 15.0),
    ]

    /// Google Gemini family. Consumed by Opencode and local scanners.
    /// Prices in USD per 1M tokens based on Google Cloud official pricing.
    public static let gemini: [String: ModelPricing] = [
        // Gemini 4 Argon — public model ID `gemini-4-argon`, verified
        // against the Google Cloud Blog launch post (2026-10-13):
        // introductory $2 in / $10 out through 2026-11-30, cached input
        // 95% off (= $0.10). From 2026-12-01 the standard rate is
        // $4 / $20 (cached $0.20) — flip this key then. Explicit key, not
        // left to the `gemini-4` prefix below, so that flip cannot
        // silently reprice other Gemini 4 variants.
        "gemini-4-argon":     ModelPricing(input: 2.0, output: 10.0, cacheRead: 0.10),
        // Gemini 4 Carbon — API ID `gemini-4-carbon` now published on
        // aistudio.google.com/docs/pricing (verified 2026-11-18): same
        // introductory $2 / $10 (cached $0.10) through 2026-11-30, then
        // $4 / $20 (cached $0.20) from 2026-12-01, like Argon. Own key so
        // the flip cannot reprice other Gemini 4 variants via the prefix.
        "gemini-4-carbon":    ModelPricing(input: 2.0, output: 10.0, cacheRead: 0.10),
        // Gemini 4 Neon (launched 2026-11-18) and Hydrogen — same page, same
        // date: Neon $3 / $15 (cached $0.15), Hydrogen $1.50 / $7.50 (cached
        // $0.075), output includes thinking; no dated price change and no
        // context-length tier. Explicit keys: the `gemini-4` catch-all below
        // would price Neon 33% low and Hydrogen 33% high.
        "gemini-4-neon":      ModelPricing(input: 3.0, output: 15.0, cacheRead: 0.15),
        "gemini-4-hydrogen":  ModelPricing(input: 1.5, output: 7.5, cacheRead: 0.075),
        // Conservative catch-all for other Gemini 4 variants at Argon's
        // introductory tier.
        "gemini-4":           ModelPricing(input: 2.0, output: 10.0, cacheRead: 0.10),
        // Gemini 3.x — verified against aistudio.google.com/docs/pricing on
        // 2026-11-18. `gemini-3.8-flash` had been entered at $0.075 / $0.30,
        // 10x below the published rate. 3.8 / 3.6 Flash rise to $1.50 / $7.50
        // (cached $0.15) on 2027-01-01 — flip both keys then.
        "gemini-3.8-flash":   ModelPricing(input: 0.75, output: 3.75, cacheRead: 0.075),
        "gemini-3.6-flash":   ModelPricing(input: 0.75, output: 3.75, cacheRead: 0.075),
        "gemini-3.5-flash-lite": ModelPricing(input: 0.30, output: 2.50, cacheRead: 0.03),
        // Text/image/video rate; audio input ($0.50) is not told apart in the
        // local records.
        "gemini-3.1-flash-lite": ModelPricing(input: 0.25, output: 1.50, cacheRead: 0.025),
        // 3.1 Pro (preview): $2 / $12 (cached $0.20) for prompts up to 200K,
        // $4 / $18 (cached $0.40) above — 2x input/cache, 1.5x output.
        // NOTE: the tier is data only today. `CostMath` bills it from the
        // `ModelUsage.longContext*` subsets, and `GeminiUsageScanner` does
        // not fill them (nor for the 2.5 / 1.5 Pro tiers below), so a >200K
        // prompt is billed at the base rate until the scanner tags requests.
        "gemini-3.1-pro":     ModelPricing(input: 2.0, output: 12.0, cacheRead: 0.20,
                                           longContextThreshold: 200_000,
                                           longContextInputMultiplier: 2.0,
                                           longContextOutputMultiplier: 1.5),
        // `gemini-3-flash-preview` (legacy), text/image/video rate.
        "gemini-3-flash":     ModelPricing(input: 0.50, output: 3.00, cacheRead: 0.05),
        "gemini-3-pro":       ModelPricing(input: 1.25, output: 5.00, cacheRead: 0.3125),
        "gemini-3":           ModelPricing(input: 0.15, output: 0.60, cacheRead: 0.0375),
        // Gemini 2.5 Pro (Prompt <= 128k: $1.25 in / $5.00 out; > 128k: $2.50 in / $10.00 out)
        "gemini-2.5-pro":     ModelPricing(input: 1.25, output: 5.00, cacheRead: 0.3125,
                                           longContextThreshold: 128_000,
                                           longContextInputMultiplier: 2.0,
                                           longContextOutputMultiplier: 2.0),
        // Gemini 2.5 Flash
        "gemini-2.5-flash":   ModelPricing(input: 0.075, output: 0.30, cacheRead: 0.01875),
        // Gemini 1.5 Pro
        "gemini-1.5-pro":     ModelPricing(input: 1.25, output: 5.00, cacheRead: 0.3125,
                                           longContextThreshold: 128_000,
                                           longContextInputMultiplier: 2.0,
                                           longContextOutputMultiplier: 2.0),
        // Gemini 1.5 Flash
        "gemini-1.5-flash":   ModelPricing(input: 0.075, output: 0.30, cacheRead: 0.01875),
    ]

    /// Z.AI / Zhipu — GLM family. Consumed by Opencode and local scanners.
    /// Prices in USD per 1M tokens as of 2026-09.
    public static let zai: [String: ModelPricing] = [
        "glm-5.3":         ModelPricing(input: 1.40, output: 4.40, cacheRead: 0.26),
        "glm-5.2":         ModelPricing(input: 1.40, output: 4.40, cacheRead: 0.26),
        "glm-5.1":         ModelPricing(input: 1.40, output: 4.40, cacheRead: 0.26),
        "glm-5":           ModelPricing(input: 1.00, output: 3.20, cacheRead: 0.20),
        "glm-4.7":         ModelPricing(input: 0.60, output: 2.20, cacheRead: 0.11),
        "glm-4.6":         ModelPricing(input: 0.60, output: 2.20, cacheRead: 0.11),
        "glm-4.5":         ModelPricing(input: 0.60, output: 2.20, cacheRead: 0.11),
        "glm-4":           ModelPricing(input: 0.60, output: 2.20, cacheRead: 0.11),
        // GLM Flash family
        "glm-5.3-flashx":  ModelPricing(input: 0.37, output: 1.25, cacheRead: 0.075),
        "glm-5.3-flash":   ModelPricing(input: 0.15, output: 0.50, cacheRead: 0.03),
        "glm-5-flash":     ModelPricing(input: 0.0, output: 0.0, cacheRead: 0.0),
        "glm-4.7-flash":   ModelPricing(input: 0.05, output: 0.15, cacheRead: 0.01),
        "glm-4.5-flash":   ModelPricing(input: 0.02, output: 0.08, cacheRead: 0.005),
        "glm-4-flashx":    ModelPricing(input: 0.015, output: 0.015, cacheRead: 0.003),
        "glm-4-flash":     ModelPricing(input: 0.0, output: 0.0, cacheRead: 0.0),
        "glm-flash":       ModelPricing(input: 0.0, output: 0.0, cacheRead: 0.0),
    ]

    /// Moonshot / Kimi family. Consumed by Opencode and local scanners.
    /// Prices in USD per 1M tokens based on Moonshot official pricing (converted from CNY).
    public static let kimi: [String: ModelPricing] = [
        // Kimi K3.1 Pro (2026-10-23): flat per-token pricing across its 1M
        // window, no context tiers. Verified against
        // kimi.ai/resources/kimi-k3-1-pro-pricing on 2026-10-25. Explicit keys
        // matter: without them the bare `kimi` prefix below prices it at
        // $1.65/$3.30 and understates output 3x.
        "kimi-k3.1-pro-highspeed": ModelPricing(input: 4.00, output: 20.00, cacheRead: 0.20),
        "kimi-k3.1-pro":      ModelPricing(input: 2.00, output: 10.00, cacheRead: 0.20),
        "kimi-k2.5":          ModelPricing(input: 2.00, output: 4.00, cacheRead: 0.20),
        "kimi-k2":            ModelPricing(input: 2.00, output: 4.00, cacheRead: 0.20),
        "kimi-k1.5":          ModelPricing(input: 1.65, output: 3.30, cacheRead: 0.15),
        "kimi":               ModelPricing(input: 1.65, output: 3.30, cacheRead: 0.15),
        "moonshot-v1-128k":   ModelPricing(input: 8.25, output: 8.25, cacheRead: 0.80),
        "moonshot-v1-32k":    ModelPricing(input: 3.30, output: 3.30, cacheRead: 0.30),
        "moonshot-v1-8k":     ModelPricing(input: 1.65, output: 1.65, cacheRead: 0.15),
        "moonshot-v1-auto":   ModelPricing(input: 1.65, output: 1.65, cacheRead: 0.15),
        "moonshot-v1":        ModelPricing(input: 1.65, output: 1.65, cacheRead: 0.15),
    ]

    /// Meta — Muse family. Consumed by `MuseSessionScanner`.
    /// Published Meta Model API rates as of the 2026-10-12 launch
    /// (multiple launch reports agree; dev.meta.ai serves no static
    /// pricing page to diff against). Cache-write has no published rate,
    /// so it falls back to the input price.
    public static let meta: [String: ModelPricing] = [
        "muse-wonder-1.0": ModelPricing(input: 4, output: 20, cacheRead: 0.20),
        // Wonder Full has NO public per-token rate (Muse Code subscription
        // tiers only). Estimated at the published Wonder rate, the
        // `codex-auto-review` precedent: a missing key would price the
        // user's main subscription model at $0.
        "muse-wonder-full-1.0": ModelPricing(input: 4, output: 20, cacheRead: 0.20),
        "muse-spark-1.3":  ModelPricing(input: 1.25, output: 4.25, cacheRead: 0.15),
        "muse-spark-1.2":  ModelPricing(input: 1.25, output: 4.25, cacheRead: 0.15),
        // `muse-image-1.0` deliberately absent: no published token rate,
        // so its turns stay visible but unpriced. `-contributor` variants
        // resolve to their base model by longest-prefix.
    ]

    /// What `GeminiUsageScanner` prices with: Antigravity also routes Claude
    /// models (`claude-opus-5-5-high` measured 2026-10-15, billed by the
    /// Google subscription), so the Gemini rates plus the Anthropic table.
    /// The key sets do not overlap; the effort suffix (`-high`) resolves to
    /// the base model by longest prefix, as in `lookup`.
    public static let antigravity: [String: ModelPricing] =
        gemini.merging(anthropic) { geminiRate, _ in geminiRate }

    public static func table(for vendor: VendorId) -> [String: ModelPricing] {
        switch vendor {
        case .anthropic:  return PricingTable.anthropic
        case .openai:     return PricingTable.openai
        case .xai:        return PricingTable.xai
        case .gemini:     return PricingTable.gemini
        case .zai:        return PricingTable.zai
        case .kimi:       return PricingTable.kimi
        case .meta:       return PricingTable.meta
        default:          return [:]
        }
    }

    public static func lookup(_ model: String, table: [String: ModelPricing]) -> ModelPricing? {
        if let exact = table[model] { return exact }
        // Longest-prefix wins. Log lines may carry suffixes ("gpt-5.5-2026-04",
        // "claude-opus-4-8-thinking"); with overlapping keys ("gpt-5", "gpt-5.4",
        // "gpt-5.4-mini") a first-match scan is nondeterministic because
        // dictionary order is undefined. Pick the most specific (longest) key.
        // Two distinct matching keys are both prefixes of `model`, so they
        // never tie on length. Single pass, no intermediate dictionary.
        //
        // A key must not end in the middle of a number: `claude-fable-5-2` is
        // textually a prefix of the dated 5.0 id `claude-fable-5-20260801`
        // (every date suffix starts with "20"), and matching it billed a 5.0
        // turn at the 5.2 tier. A key ending in a digit therefore matches
        // only when the next character of `model` is not a digit.
        var best: (length: Int, pricing: ModelPricing)?
        for (key, pricing) in table where model.hasPrefix(key) {
            let length = key.count
            if key.last?.isNumber == true,
               model[model.index(model.startIndex, offsetBy: length)...].first?.isNumber == true {
                continue
            }
            if length > (best?.length ?? -1) { best = (length, pricing) }
        }
        return best?.pricing
    }
}
