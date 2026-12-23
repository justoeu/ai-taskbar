# Project: ai-taskbar

Native macOS menu-bar app monitoring LLM usage across Anthropic, OpenAI/Codex,
OpenRouter, Z.AI, Kimi/Moonshot, Gemini, DeepSeek, xAI, TypeSafe (Jev) and
Meta (Muse).
Swift Package Manager, SwiftUI
`MenuBarExtra`, targets macOS 13+.

## Validation policy (MANDATORY)

**After EVERY code change, run `make validate`.** No exceptions. This is not
a suggestion — it's the gate before any change is considered done. The script
fails fast on the first regression and exits non-zero, so it doubles as the
CI contract.

```bash
make validate
```

What it runs (`scripts/validate.sh`):

1. `swift build -c debug` — catches compile errors across all targets.
2. `swift run ai-taskbar-validate` — **160+ runtime assertions** in
   `Sources/AiTaskbarValidate/main.swift`. Covers: wire-type fixtures for
   every vendor (Anthropic, OpenAI, OpenRouter, Z.AI, Kimi, Gemini), OAuth
   error parsing, JWT decode, AppError equality + `isRateLimited`,
   JSONValue round-trip, KimiConfig URL validation, DiskCache TTL+stale
   semantics (default TTL = 300 s), AtomicFileWrite permissions,
   ConfigLoader TOML int↔double tolerance (default
   `refresh_interval_seconds = 300`), UsageHistoryStore append/load/compact,
   PricingTable, CostMath.
3. `swift test --no-parallel --enable-code-coverage` via `scripts/coverage.sh` —
   runs the Swift Testing suites in `Tests/` and reports line coverage on
   `AiTaskbarCore` + `AiTaskbarProviders`. Coverage floor is enforced via
   `COVERAGE_FLOOR` env var (see "Testing policy" below).
4. `make app` — assembles the `.app` bundle with ad-hoc code signature.
5. **Smoke launch** — `open build/AiTaskbar.app`, waits 3 s, confirms
   process is still alive, then kills it. Proves the Mach-O actually loads
   under SwiftUI's MenuBarExtra runtime.
6. **Permission audit** — verifies `~/Library/Application Support/ai-taskbar/`
   is `0700`, `config.toml` is `0600`, `~/.codex/auth.json` is `0600`.
   These hold credentials; loose perms are a security regression.

If any step fails, **fix it before claiming the work is done**. Don't paper
over with comments or `try?`-swallowing.

**Pre-commit / pre-PR gate (non-negotiable):** `make validate` must be green
**before** `git commit`, `git push`, `gh pr create`, or any tool that adds
follow-up commits to an existing PR. Order: stage → `make validate` →
commit/push/PR. On red, stop and root-cause; never commit on red and never
re-run `--no-verify`. This applies to every commit on a PR branch, not just
the first one — landing a broken commit and "fixing it in the next" still
breaks `git bisect` and CI for collaborators.

**PR review pipeline:** once a PR is open (or refreshed), fan out the
following passes in parallel and report a combined summary:

1. `/code-review` — correctness bugs in the diff.
2. `/security-review` — auth, secrets, file perms, host allow-lists,
   TOCTOU, TLS pinning, SAST.
3. Swift-best-practices Agent — Swift 6 strict concurrency
   (`Sendable`, `@MainActor`), `try?` discipline, `JSONValue` over
   `[String: Any]`, lenient TOML decoders.
4. Performance / CVE Agent — hot-path allocation, Combine fan-out,
   DiskCache I/O, SPM dep CVE scan.

## Testing policy (MANDATORY)

Two mandates with non-negotiable status:

### 1. Line coverage ≥ 90% on `AiTaskbarCore` + `AiTaskbarProviders`

Measured via `swift test --enable-code-coverage` + `llvm-cov report`,
filtered to those two targets only. Excluded:

- `AiTaskbarApp` (SwiftUI view bodies are out of scope — CLI-only coverage
  tooling can't meaningfully exercise them without an XCTest UI host).
- `AiTaskbarTesting` (fixtures/stubs by definition).
- `AiTaskbarValidate` (it IS a test runner; covering its body is circular).

Enforce with `COVERAGE_FLOOR=90 make validate` (default in `Makefile` and
`scripts/validate.sh`). **Hard fail at 90%** in CI and local `make validate`.
Override only for local experiments (`COVERAGE_FLOOR=0 make coverage`).

Don't ship new code that adds uncovered surface area. New file → new test.

### 2. Snapshot / golden testing on every vendor wire type

Each vendor in `AiTaskbarProviders` ships a `*WireTypes.swift`. Every
wire-type struct gets a **golden test**:

1. A canonical JSON fixture lives in `Sources/AiTaskbarTesting/Fixtures.swift`.
2. The test decodes that fixture, converts to `VendorSnapshot`, then
   compares the snapshot field-by-field against a frozen reference.
3. The reference values live in the test file itself (not in a separate
   golden directory) so a diff in the test = a deliberate schema decision.

The point: a careless edit to `*Snapshot` props or decoder logic must
fail the test, not "succeed silently with the wrong number." This is what
the user means by "imutabilidade" — the public Snapshot shape is a
contract, not an implementation detail.

### 3. Writing tests

- We use **Swift Testing** (`import Testing`, `@Test`, `#expect`), not
  XCTest. XCTest doesn't work on Command Line Tools alone.
- Tests using `StubURLProtocol` must mark their suite `.serialized`
  AND `make test` runs with `--no-parallel`, because `StubURLProtocol.handler`
  is process-wide static state.
- Keep assertions atomic. One `#expect` per fact. Tests that fail with
  "expected 5, got 3" are useful; tests that fail with "got non-nil"
  send you to the debugger.
- **Keep the Boolean assertion guards introduced for the former mixed
  Apple Swift 6.3.2 / standalone Testing 0.99.0 stack.** Every one of these
  PASSED with a value that made it false on that stack — verified by running
  them, not inferred:

  ```swift
  #expect(false == true)                                 // passes (!)
  let x: Bool? = false; #expect(x ?? false)               // passes (!)
  let x: Bool? = true;  #expect(x == Optional(false))     // passes (!)
  let x: Bool? = true;  #expect(x.map { !$0 } ?? false)   // passes (!)
  ```

  and one was inverted outright: `#expect(!(x ?? true))` **failed** for
  `x == .some(false)`, where plain Swift evaluates the same expression to
  `true`. This was found because 43 asserts across 16 files were written the
  `== true` way and none of them could ever fail; fixing them surfaced a real
  dead-code bug in `ClaudeSessionScanner` that had been invisible for months.

  **Rule:** for any condition involving an optional, use `expectTrue` /
  `expectFalse` from the shared `Sources/AiTaskbarTestSupport/ExpectBool.swift`
  file. They take a plain `Bool`
  *parameter*, so the condition is evaluated as ordinary Swift at the call
  site and the macro only ever sees a bare identifier. A non-optional
  `#expect(flag)` / `#expect(!flag)` is safe, and so are non-`Bool`
  comparisons (`#expect(3 == 4)` and `#expect(s == "b")` fail correctly).
  `scripts/check-source-ratchets.sh` (run by both `validate.sh` and CI) fails
  the build on any known-vacuous form in `#expect` or `#require`, including
  ones with a message argument, `!=`, or split across lines; closure bodies
  inside the arguments are exempt. `scripts/source-ratchet-selftest.sh` plants
  every rejected and every allowed form and runs first, so a pattern that
  stops matching fails the gate. Widen the self-test with the check.
- For pure logic without I/O, you can still extend
  `Sources/AiTaskbarValidate/main.swift` — it runs faster than `swift test`
  for sanity checks and double-checks the `Testing` results.

### 4. When you implement anything new

- **New wire type / vendor** → golden test (see above). Not optional.
- **New file in Core or Providers** → at least one `@Test` covering its
  happy path. Aim higher; coverage gate enforces this.
- **New security surface** (e.g. inline secret in config) → add a
  permission check to `scripts/validate.sh`.
- **UI-only changes** that can't be asserted headlessly → exercise via the
  smoke launch and document what was visually verified in the PR.

### 5. Zero warnings outside classic-Keychain deprecations

`scripts/validate.sh` and CI share `scripts/check-swift-warnings.sh`, covering
source, test, macro-expansion and linker diagnostics. Only deprecations in
`Sources/AiTaskbarCore/Credentials/Keychain{AccessAuthorizer,CredentialReader,PromptSuppressor}.swift`
and `MetaCredentialReader.swift` (same unavoidable classic API: `kSecUseAuthenticationUIFail`
on the prompt-free Muse CLI item read)
and their isolated-keychain test fixtures (`KeychainAccessAuthorizerTests.swift`,
`KeychainCredentialReaderTests.swift`, `TemporaryKeychain.swift` in
`Tests/AiTaskbarCoreTests/`) are allowlisted. Other warnings in those files fail
too. The fixtures exercise the same unavoidable classic API; previously all
test warnings were accidentally excluded by a Sources-only matcher.
Both measure with a **clean** build (`--scratch-path` to a temp dir): an
incremental build recompiles nothing and reports zero no matter how bad things
are.

Two things this bar encodes, both learned by getting them wrong:

- **The legacy-keychain deprecations are unavoidable.** `SecKeychain*`,
  `SecACL*` and `kSecUseAuthenticationUI` are the only route to classic
  file-keychain ACLs, and Swift has no per-call suppression. Annotating the
  enclosing function `@available(macOS, deprecated:)` was tried and **reverted**
  — it silences the call *into* the C API but makes every caller of the
  annotated function warn instead, turning one warning into four. Allowlisting
  is honest; annotating was cosmetics that made it worse.
- **The check must capture STDOUT.** SwiftPM writes compiler diagnostics to
  stdout, not stderr. The first version of this ratchet sent stdout to
  `/dev/null` and grepped stderr, so it reported "0 warnings" unconditionally
  and could not fail — two commits landed on that number, including one whose
  message claimed a clean tree. `scripts/warn-ratchet-selftest.sh` plants a
  warning and asserts the gate catches it; run it whenever you touch the
  pipeline. A gate that cannot fail is worse than no gate, because it stops
  anyone from looking.

The failure mode being guarded against is not "a warning appeared" but
"warnings piled up until nobody read them": the `swift-testing` package was
emitting a deprecation on every `@Test`/`@Suite` — hundreds — which is how a
double-optional bug in `AppConfig.flexibleDoubleIfPresent` and a non-Sendable
capture in `NotificationService` sat in plain sight.

Two conventions came out of that cleanup:

- **Use only toolchain-bundled Testing.** Neither `swift-testing` nor its
  transitive `swift-syntax` belongs in the package dependency graph. Mixing
  the package with toolchain macros caused ignored assertions, warnings and,
  with standalone 6.3.2, linker failures. The former regular
  `AiTaskbarTestSupport` target could not import bundled Testing on CLT.
  Its canonical `Sources/AiTaskbarTestSupport/ExpectBool.swift` is now compiled
  directly by each test target through a relative `ExpectBool.swift` symlink;
  preserve those three links and do not add a production dependency on Testing.
  `TestingInfrastructureTests` pins the remaining dependency and verifies that
  false helper assertions reach the runner. After removing old package modules,
  run `swift package clean` before validation. The app still targets macOS 13;
  tests require full Xcode and the minimum macOS supported by its Testing
  framework. CLT 6.3.2 has broken framework/runtime discovery for bundled
  Testing. `make test`, `make coverage` and `make validate` use
  `scripts/with-test-toolchain.sh`: preserve explicit `DEVELOPER_DIR` or the
  selected full Xcode; otherwise use `/Applications/Xcode.app` if installed.
  Invalid explicit selections fail without fallback. No global `xcode-select`
  change or SDK/linker-path workaround is allowed. Direct `swift test` and
  warning self-tests must run with a full-Xcode `DEVELOPER_DIR` too.
- **Don't reach for `@available(deprecated:)` to hide a warning you could fix.**
  See above for why it usually doesn't even hide it.

## Documentation layout

The README is the product page (~150 lines): pitch, features as one-liners,
install, the providers table, a minimal config, a troubleshooting table and a
short privacy list. Depth goes elsewhere, and the README links to it:

- `docs/providers.md` — what each card reads, setup and every recovery path
- `docs/pricing.md` — cost estimates and price tables
- `docs/how-it-works.md` — refresh cycle, CLI versions, status sources, pins,
  data locations, the full privacy & security list
- `CONTRIBUTING.md` — toolchain, build, tests, signing, releasing
- `docs/SDD-*.md` — design records per feature

A new feature gets one line in the README's Features list and its details in
the matching `docs/` page. Do not grow the README back into a manual (it had
reached 906 lines). Release notes live in GitHub Releases, not the README.

## Build commands

```bash
swift build                    # debug build, all targets
swift run ai-taskbar           # run app from .build (no .app bundle, will Dock-icon)
swift run ai-taskbar-validate  # standalone validation suite
make test                      # swift test --no-parallel (Swift Testing)
make coverage                  # swift test + coverage report (no floor)
COVERAGE_FLOOR=90 make coverage  # fail if Core+Providers < 90%
make app                       # release build + assemble .app bundle with ad-hoc sign
make run                       # make app && open it
make dmg                       # make app + hdiutil into ai-taskbar-X.Y.Z.dmg
make validate                  # the policy gate — see above
make clean                     # nuke .build, build/, generated DMGs
```

## Releasing / versioning (automatic on `main`)

**Don't hand-edit version strings to cut a release, and don't push a `v*` tag
yourself for a normal change.** Every push to `main` (typically a PR merge)
triggers `.github/workflows/auto-tag.yml`, which decides the next version,
bumps it everywhere, tags it, and calls `release.yml` — which validates the
tagged commit and creates a **draft** GitHub Release with notes. **CI does NOT
build or attach DMGs** (the Developer ID key stays off the repo on purpose);
the maintainer publishes assets locally with `make ship` (push → wait for the
CI tag → pull the bump → `make publish`, which enforces clean-tree +
HEAD-is-tagged guards, builds, signs and notarizes the arm64 AND universal
DMGs, uploads both + checksums, and flips draft → published). `ship` aborts
cleanly on `[skip release]` heads.

- **Bump level** is inferred from commit subjects/bodies since the last `v*`
  tag: `BREAKING CHANGE` / `type!:` / `[bump:major]` → **major**;
  `feat:` / `feat(scope):` / `[bump:minor]` → **minor**; everything else →
  **patch** (the default — this repo's subjects are free-form).
- **Opt out** of a release for a push by putting `[skip release]` anywhere in
  the head commit message (docs-only tweaks, chores). The bump commit the
  workflow itself makes carries this marker so it never recurses.
- **The version lives in four files** kept in lockstep by the workflow:
  `Makefile` (`VERSION`), `Bundler.toml` (`version`), `Resources/Info.plist`
  (`CFBundleShortVersionString` + `CFBundleVersion`), and
  `AboutView.swift` (the `-dev` fallback). If you ever bump by hand, change all
  four together.
- **Manual / pre-release** tags still work: `git tag v0.3.0-beta1 && git push
  origin v0.3.0-beta1` runs `release.yml` directly (pre-release auto-detected
  from the `-` suffix).
- `release.yml` re-runs the runtime validation suite before drafting, but it
  is **not** a substitute for the green `make validate` gate before you push.
- The two DMG names are a contract with `UpdateChecker.pickDMGAsset`:
  `ai-taskbar-X.Y.Z-arm64.dmg` (Apple Silicon) and `ai-taskbar-X.Y.Z.dmg`
  (universal). Renaming either breaks in-app update downloads.
- The in-app download **fails closed** without a matching line in the
  release's `checksums-X.Y.Z.txt` (so `make publish` must keep uploading it;
  `make release-assets-check` refuses to flip the draft unless the release
  lists the checksums file and both DMGs),
  requires the DMG's `.app` to be signed by the running app's Developer ID
  team (skipped on ad-hoc builds), and sets `com.apple.quarantine` so
  Gatekeeper assesses it. See `UpdateChecker.download` + `DMGVerifier.swift`.
  The download only REVEALS the DMG; mounting needs the user's **Open DMG**
  click (`UpdateChecker.openDownloadedUpdate`), which re-hashes the file
  against the release checksum (a DMG that changed between verification
  and the click is not opened; a mismatch or missing file is `.failed`),
  mounts it with `NSWorkspace.open` and then quits the app — a running app
  cannot be replaced in /Applications. A failed mount keeps `.downloaded`
  and shows `openError` on the banner, so a retry needs no new download. The button used to call
  `activateFileViewerSelecting` only, which from a menu-bar app looked like
  nothing happened.
  The release JSON (2 MiB) and checksums file (64 KiB) are read with
  `HTTPClient.sendBounded`; the checksums redirect and the DMG download's
  redirect (`HTTPClient.download(_:allowRedirect:)`) are followed only to
  `UpdateChecker.isAllowedDownloadURL` hosts on the default HTTPS port; a
  refused redirect cancels the download before the target is requested.
  `UpdateChecker` takes `env.http`
  (no default client), so `pin_hosts` reaches it. `/releases/latest` never
  returns a prerelease, so `include_prereleases = true` reads
  `/releases?per_page=20` and picks the newest non-draft by `Semver` (SemVer
  2.0 prerelease precedence; `beta10` > `beta9`).
- The automatic update check runs **at every launch** and **once per calendar
  day while running**. The launch check (`checkAtLaunch` /
  `isLaunchCheckDue`) skips only when the last check is under
  `launchMinimumInterval` (5 min) old — relaunch bursts must stay within the
  unauthenticated GitHub API budget (60/h); a future last check (clock skew)
  checks, and so does a pending update (`pendingUpdateTagKey`, the TAG only —
  never URLs or checksums — of a newer release the last check found), so a
  quick relaunch never drops the banner until the next day. Drafts are never offered: `/releases/latest` returns published
  releases only and the prerelease path filters drafts.
  `UpdateChecker.isCheckDue` (no previous check, an earlier LOCAL day, or
  >= 24 h) and `delayUntilNextCheck` (next local midnight or +24 h, whichever
  first, clamped to 60 s...24 h) are pure over an injected `Calendar` + clock;
  `RefreshScheduler` sleeps that delay and recomputes it after every round
  from the stored last-check date. A fixed 24 h sleep after a skipped launch
  check once delayed checks to ~48 h (UPDATE-SCHED-001). The 60 s floor lives
  in the instance `delayUntilNextCheck()` only (not in the loop), and `check()`
  records the attempt BEFORE validating `owner_repo`, so an invalid repo fails
  once a day instead of waking the loop every minute (BUG-MAE-012).

### DMG release runbook (generating the signed DMG)

The `.app` and both DMGs are built, signed, **notarized** and published
**locally** — CI only tags + drafts. To cut a release from a clean `main`:

1. **One-time setup.** Store an app-specific password (generated at
   account.apple.com → Sign-In & Security → App-Specific Passwords) as a
   notarytool keychain profile so it never touches env vars or shell history:
   ```bash
   xcrun notarytool store-credentials "ai-taskbar-notary" \
     --apple-id you@example.com --team-id 5HHL78743R --password <app-specific-pw>
   ```
   Verify: `xcrun notarytool history --keychain-profile ai-taskbar-notary`.
   The Developer ID identity (`Developer ID Application: Valmir Robson Justo
   (5HHL78743R)`) must already be in the login keychain — check with
   `security find-identity -v -p codesigning`.

   Storing a profile types an Apple ID and an app-specific password, so it is
   the maintainer's step, not the agent's. **But check before asking anyone to
   do it, and check by USING the profile** — `xcrun notarytool history
   --keychain-profile <name>`. A keychain query
   (`security find-generic-password -s "com.apple.gke.notary.tool"`) returns
   nothing even when working profiles exist; on 2026-07-25 that false negative
   produced a confident "notarization is blocked" and a pointless request to
   re-run `store-credentials`, when `ai-taskbar-notary` and `ai-taskbar` had
   both been working since July 2nd. Absence of evidence from the wrong query
   is not evidence of absence.

   `DEVELOPER_ID` is auto-detected when the keychain holds exactly one
   `Developer ID Application` certificate, so you normally do not pass it. With
   two or more it stays unset on purpose — picking one silently could sign a
   release under the wrong team.
2. **Gate.** `make validate` must be green **and** the tree must be clean
   (commit/stash first — `make publish` refuses a dirty tree or an untagged
   HEAD).
3. **Ship.** One command does push → wait for the CI tag → pull the bump →
   build → sign → notarize → staple → upload → flip draft to published:
   ```bash
   make ship DEVELOPER_ID="Developer ID Application: Valmir Robson Justo (5HHL78743R)" \
             NOTARY_PROFILE="ai-taskbar-notary"
   ```
   (Or `export` both first.) `APPLE_ID` + `APPLE_TEAM_ID` + `APPLE_PASSWORD`
   work in place of `NOTARY_PROFILE`.

After a successful publish, `make prune-old-releases` (run by `publish`)
deletes `ai-taskbar-*.dmg` / `checksums-*.txt` of versions OLDER than
`VERSION` (`sort -V`) from the repo root, so the latest is what stays (all
gitignored; older ones stay on their GitHub release). It never deletes a
newer one: publishing an old tag must not remove a newer local build. It runs only once the release is live, so a failed
publish never removes the last good build.

`publish` waits for the CI's draft release before uploading
(`scripts/wait-for-release-draft.sh`: wall-clock 30 min cap; only gh's
"release not found" is retried — gh missing, logged out or any other error
fails at once with gh's message; self-tested against a fake `gh` by both
`validate.sh` and `ci.yml`, every case bounded so a broken waiter goes red
instead of hanging). The CI drafts only after re-validating the tag (~10 min);
on v0.32.0 the notarized DMGs were ready first and the upload died with
"release not found". To resume a failed upload, `make publish-upload` reuses
the notarized DMGs instead of rebuilding — but only those `release` built on
this exact clean tagged commit: `release` writes `.release-$(VERSION).stamp`
(commit, "dirty" if it was, both DMGs' SHA-256) and `publish-upload` refuses
on any mismatch, since the gitignored DMGs are named by VERSION alone and a
later commit builds the same names.

Related targets: `make publish` is the second half alone (tag already exists
locally); `make release` builds + notarizes both DMGs without uploading;
`make dmg` is an unsigned ad-hoc local build for testing only.

**Publishing a tag that `main` has already moved past.** `make publish` requires
`HEAD` to carry the `v$(VERSION)` tag, so once any commit lands on `main` after
the bump, publishing from `main` refuses. Check out the tag instead — the tree
is clean and `HEAD` carries it, which is all the guard wants:

```bash
git checkout v0.16.1 && make publish && git checkout main
```

**Where releases actually go wrong** (each of these has happened):

| Symptom | Cause | Now |
|---|---|---|
| `DEVELOPER_ID not set` after a 3-minute build | `publish` had no up-front guard and `DEVELOPER_ID` had no default, while `APP_SIGN_IDENTITY` auto-detected the same certificate one line above | auto-detected when unambiguous; `publish` checks signing + notarization credentials in its first second |
| Release job fails on a tag that CI passed | `ci.yml` and `release.yml` selected Swift independently and drifted (6.2.4 vs 6.0) | both call `.github/actions/select-swift`, which requires >= 6.2 |
| Universal DMG that is arm64-only | `make dmg` writes a host-arch app to `$(DMG)`, the universal name `UpdateChecker.pickDMGAsset` serves to Intel Macs | `universal-check` asserts x86_64 + arm64 and gates `release-universal` |
| Release notes missing the actual feature | the changelog spans previous-tag..this-tag; a tag that never produced a release swallows everything before it | regenerate with `gh release edit <tag> --notes-file` over the right range |
| `gh release upload` → "release not found" after both DMGs were notarized (v0.32.0) | `ship` waited for the TAG, but the CI drafts the release only after re-validating it (~10 min), and the build finished first | `publish-upload` waits for the draft (`scripts/wait-for-release-draft.sh`); resume a failed upload with `make publish-upload`, no rebuild |
| A merged CI-action bump cuts a release | a Dependabot `github-actions` PR changes no shipped code, but without the marker its merge is an ordinary push to `main` | `.github/dependabot.yml` sets that ecosystem's commit prefix to `ci(deps) [skip release]`; keep the marker if you edit the prefix |
| `publish-upload` → "working tree not clean" after both DMGs were notarized (v0.35.2) | `app` / `app-universal` depended on `icon`, which rewrote the tracked `Resources/AppIcon.icns`; `iconutil` output changed with the 2026-11 Xcode update (visually identical), so every build dirtied the tree and the release stamp read `dirty` | `make icon` is manual (run it after editing `generate_icon.swift`, commit the result); builds copy the committed icon, and `validate.sh` fails if `make app` modifies anything under `Resources/` |
| Universal DMG built from the PREVIOUS release's code (caught before v0.35.2 shipped) | `app-universal` copied from the fixed `.build/<arch>-apple-macosx/release/` paths; Swift 6.4 writes every `--arch` to `.build/out/Products/Release` and leaves the old paths untouched, so a machine that once built with an older toolchain got stale binaries (v0.35.1's) and the resource bundle copy was `\|\| true`; `universal-check` still passed (both archs present) | paths come from `swift build --show-bin-path` per arch, stale copies are removed first, each arch is copied right after its own build, and a missing resource bundle fails the build |

**Squash merges inherit every commit's `[skip release]`.** GitHub's default
squash message concatenates all commit messages of the PR, and `auto-tag.yml`
skips any push whose message *contains* the marker. A PR that mixes product
fixes with `[skip release]` commits (e.g. an audit pack) therefore lands on
`main` with no version bump — this is how the #32 deep-audit fixes merged
without a release. When squash-merging such a PR, set the message explicitly
(`gh pr merge --squash --subject … --body …`) without the marker, or keep
`[skip release]` out of commits on PR branches that ship product code.

**Doc-only commits pushed to `main` MUST carry `[skip release]`** — otherwise
they trigger a redundant version bump (this is how an accidental extra
`v0.10.1` got cut alongside `v0.10.0`).

**Dependabot** (`.github/dependabot.yml`) watches two ecosystems weekly.
`github-actions` bumps the SHA-pinned `uses:` lines and commits with the prefix
`ci(deps) [skip release]`, so merging one never releases; removing that marker
from the prefix would make every action bump cut a version. `swift` watches
the SwiftPM graph (TOMLKit) with the plain prefix `deps`: a dependency bump
changes shipped code, so it releases normally.

## Architecture (don't break these)

- **`AiTaskbarCore`** — vendor-agnostic. Models, HTTP, Cache, Credentials,
  Config, Cost helpers, History, Util (JSONValue, SharedCoders).
  **One `Codable` value per vendor on disk → `VendorJSONStore<Value>`**
  (`Cache/VendorJSONStore.swift`, `docs/SDD-vendor-json-store.md`): cache
  with a remembered miss, one lock for read-modify-write (`update`) and
  `clear`, memory before disk, failures logged and never fatal. A file that
  exists but cannot be READ is not a miss: it is retried and `update` writes
  nothing over it (re-seeding there destroyed a credits peak); only ENOENT /
  ENOTDIR and invalid JSON read as absent. Directories come from
  `Paths.supportSubdirectory(_:)`.
  `CreditBaselineStore` and `LastSeenWindowStore` are thin domain layers over
  it; they were two copies that had already drifted. Do not hand-roll
  another lock + cache + `AtomicFileWrite` store for such a value. Not for
  secrets (no `0600` of its own: use `MetaTokenStore`/`SecretBox`), nor for
  multi-key (`PinStore`) or append-only (`UsageHistoryStore`) data.
  `HTTPClient.send` / `sendDecoding` refuse a body larger than
  `HTTPClient.defaultMaximumResponseBytes` (8 MiB) before buffering it or
  writing it to `DiskCache`. The Gemini provider's `ProcessAntigravityExecutor`
  runs `agy` with a 35 s budget, closed stdin, stdout capped at 4 MiB (a larger
  answer is rejected, not parsed) and only the first 64 KiB of stderr kept.

### Several Claude accounts — one card, one instance per account

`docs/SDD-claude-multi-account.md`. Measured on 2026-10-30, not documented by
Anthropic: a Claude Code account is a config FOLDER — `~/.claude` (config file
`~/.claude.json`, outside the folder) or a `CLAUDE_CONFIG_DIR` folder (config
file inside) — with one Keychain item per folder: `Claude Code-credentials`,
or `Claude Code-credentials-<first 8 hex of SHA-256(absolute folder path)>`
(rule checked against the real CLI; the tests freeze it on a fictitious
path, `/Users/example/.claude-work` → `dd1118a7`, never a real one).

- **Discovery** (`ClaudeAccountDiscovery`, at launch in
  `AppEnvironment.live()`): candidates are `~/.claude`, every
  `~/.claude[-_.]<suffix>` DIRECTORY (symlinks skipped: the CLI hashes the
  path it was given), `CLAUDE_CONFIG_DIR`, and `[anthropic] config_dirs`. An
  account needs a logged-in config (only `oauthAccount.accountUuid` is
  decoded) AND its Keychain item present — asked by ATTRIBUTES only
  (`KeychainItemPresenceProbe`: no `kSecReturnData`, suppressed, `UIFail`).
  Build discovery from the folders, never from the Keychain: it piles up
  suffixed items for folders that no longer exist (agents run with throwaway
  `CLAUDE_CONFIG_DIR`s), and a copied backup folder can carry a config but
  no item.
  NOT merged by `accountUuid`: each folder has its own Keychain item, and
  `oauthAccount` is a cache the CLI rewrites lazily (measured 2026-11-21:
  `~/.claude.json` still named the previous login 45 min after `claude auth
  login` wrote another account's token, so merging hid a live account's
  card). Same account in two folders = two cards; on a key collision
  between extras the first by path keeps the UUID key, the other is keyed
  by `SHA-256("dir:" + path)`. A config that exists but
  cannot be read (permissions, over 16 MiB, invalid JSON mid-rewrite) is
  `.unknown`, never "logged out": it is logged and not memoized, and the
  default account is kept on its Keychain item alone (as before
  multi-account); only a missing file or valid JSON without a login is
  logged out. `CLAUDE_CONFIG_DIR=~/.claude` is not a second account. Labels
  are unique (`work`, `work 2`); a folder named `.claude` takes its parent's
  name. Tests inject the probe; never point discovery at the real home in a
  test.
- **Identity vs presentation.** `ProviderInstanceKey` (vendor + account) is
  the card's identity: cache dir, history file, notification identifiers
  and dedupe, Re-login/Authorize view state. `VendorId` stays presentation
  (name, icon, pricing, status page, card order) and owns the PIN: one
  menu-bar item per vendor (`pinned_menu_bar_vendors` holds vendor ids,
  `autosaveName` `ai-taskbar.pinned.<vendor>`) that draws the account the
  card shows (`UsageStore.vendorVM(_:)`) and redraws on `selectedAccounts`,
  so stepping through accounts switches the pinned %. Per-account values a
  build of PR #55 stored (`anthropic.<k>`) fold into their vendor. The default account's
  `storageKey` is the bare `anthropic`, so a one-account user migrates
  nothing; extras are `anthropic.<first 8 hex of SHA-256(accountUuid)>` (path-keyed on a collision, see above; the
  UUID itself is never stored or logged).
- **One card per vendor** (`UsageStore.vendorGroups`): accounts sit behind an
  `AccountSwitcherView` (‹ • • name ›, dots ringed orange for a hidden account
  that needs a look) on the home card and on the Analytics card ("All" + one
  position per account, each from the same `AnalyticsAggregator` run as if
  it were the vendor's only instance). "All" sums cost and tokens, but a
  quota % is not summable: its snapshot AND history come from one account,
  the most used (`AnalyticsStore.quotaAccount`), never one account's % with
  another's history. Order, `expanded_<vendor>` and the
  status page stay per vendor; folding the card folds every account, and the
  menu-bar % folds every account of an open card. `@Published` emits in
  willSet, so the sibling-expansion sync carries a reentrancy guard (without
  it two accounts overflowed the stack). Hovering an arrow highlights it and
  turns the name into its destination ("← main"): the bare chevron with a
  slow tooltip read as nothing. ← / → go through `PopoverKeyMonitor` to
  `AccountSwitcherKeyboard`: only ENABLED switchers count (home cards stay
  mounted, disabled, under Analytics), target = hovered, else last used,
  else the only one; ambiguous → the key is left alone. Never while a
  focused control uses the arrows itself (`firstResponder` is an `NSText`
  or, with Full Keyboard Access, an `NSControl` such as the segmented
  timeframe picker) or a modal is up. The name label reserves the width of
  its widest variant, so the hover preview never moves the right arrow out
  from under the pointer. The keyboard resolves the destination at key time
  from `AccountSwitcherHandle`'s live state (ids, selection, action),
  refreshed on every render: rebuilding a captured closure in
  `onChange(of: selectedID)` went stale, because on macOS 13 that action runs
  with the PREVIOUS view value — after a click, → re-selected the account
  already shown and the keys looked dead. Reproduced in the running app
  (click ›, press →: no change) and fixed there, not just in tests.
- **Cost:** `ClaudeSessionScanner.estimate(roots:)` scans every account's
  `projects/` (whenever any non-default account exists — with `~/.claude`
  logged out the single card is an extra's), attributes lines per folder and
  dedupes responses ACROSS
  folders; `CostEstimator.byInstance` holds each account, `byVendor` the sum.
  opencode rows show on the default account's card only.
- **Providers** are read-only for every account; `manage_oauth_refresh`,
  `keychain_service` and `keychain_account` apply to the default account only.
  An extra account's re-login is `CLAUDE_CONFIG_DIR=<folder> claude auth
  login` (folder single-quoted when needed). Providers are built once: an
  account added or logged out later raises the "relaunch" banner
  (`ClaudeAccountWatcher`, checked when the popover opens).

### CLI versions — read from disk, never by running the CLI

`docs/SDD-cli-versions.md`. Cards list their vendor's CLI (About lists all,
opencode included) with the installed version and, when a newer one is
published, "`<v>` available" plus a copy-the-command button. Rules:
installed versions come from FILES only (`CLIInstalledVersionReader`: npm
manifests / Homebrew folders, `ClaudeCLIVersion`, Muse's `.muse-version`,
Grok's `version.json`, the tail of opencode's log for the install-script
binary) — never execute a CLI (Muse's launcher self-updates over the
network when run). Version text passes `CLIVersionText.normalized`.
Newest versions: npm dist-tags (Claude Code on its `autoUpdatesChannel`,
Codex, Gemini CLI), GitHub `anomalyco/opencode` (the npm `opencode-ai`
package is stuck on 1.x), Meta's public Muse channel, Grok's own
`stable_version` (no network). Fixed hosts, no credentials, `sendBounded`.
`CLIVersionStore` re-reads installed versions on every popover open (and at
launch + whenever a feed falls due via `startPeriodicChecks`, which sleeps
`delayUntilNextCheck` from the stored attempt dates on `ContinuousClock` — a
fixed 6 h sleep woke a hair early, skipped every feed and checked every 12 h)
and asks each feed at most every 6 h, keyed by `CLILatestSource.cacheKey` in
`UserDefaults`, recording the attempt BEFORE the request (a failing feed is
not retried per open; the last answer is kept). `[updates] enabled = false`
or `check_cli_versions = false` stops only the lookups. The feed follows the
INSTALL SOURCE: a Homebrew copy is compared with `formulae.brew.sh` (a cask
lags npm; `brew upgrade` cannot install what Homebrew lacks), an npm copy
with npm, opencode's install-script binary with GitHub. Claude Code's source
is the location that holds `ClaudeCLIVersion`'s answer (versions folder →
native, cask folder → Homebrew, manifest → npm). Symlinked files are
followed; opencode's log is memoized by inode + size and only appended bytes
are scanned. A build ahead of its
channel is never "outdated". A CLI outdated for 24 h (clock from the first
time the app SAW it outdated, `CLIUpdateNag`, persisted; cleared when seen
up to date or uninstalled; a newer release does not restart it) raises an
orange reminder at the top of the popover; × dismisses the versions shown
until a newer one appears. No reminder with lookups off. Antigravity is not covered (no version file, no
feed) — do not guess it from the language-server version in its log.

### Claude limit resets — the CLI surface, same rule as OpenAI

`docs/SDD-claude-limit-reset.md`. Claude Code's `/limit-reset` (program
`cedar_ember`, measured 2026-11-12): status in `GET /api/oauth/usage?cedar_ember=1`,
claim `POST /api/organizations/{org}/reset_rate_limits` with
`{program, grant_id, request_id}`. Anthropic marks the status `eligible` only
for `claude-cli/<recent version> (external, cli)`; by the maintainer's
decision the reset calls (and only they) send the INSTALLED CLI's version
(`ClaudeCLIVersion`, read from install folders, never by running it, digits
only). No CLI → no status read, no button. Kinds follow Claude Code
(`gives_back_weekly` → Fable, else `type`, else `clears`).
`AnthropicSnapshot.limitResetOffers` = OpenAI's rule: a usable grant AND a
window it refills strictly above 90%, not awaiting reset; the controller adds
the 5-minute freshness gate. The provider reads the status only while a window
is above 90%; any status failure falls back to the plain call and pauses
status reads for 1 h, a reshaped `cedar_ember` is ignored on its own, and the
cached payload keeps only the decoded allow-list (no `event_props`). Reset
calls use `sendBounded` (same-origin redirects only). The org comes from
`/api/oauth/profile` for the same token, decoding only the two UUIDs. Only a
transport failure / 5xx / unreadable 2xx on the claim is `submissionUncertain`
and resumable with the same `request_id`; never read an unknown `result` as a
reset. Read-only credential: never refresh or write back for a reset.

### Z.AI quota resets — the console's "Reset Quota", same rule

`docs/SDD-zai-quota-reset.md`. Read from the console bundle and checked
against the live list with the API key (2026-11-21): list
`GET api.z.ai/api/biz/customer-package-reset/list?targetType=PERSONAL`, use
`POST …/customer-package-reset/use` with `{targetType, resetType
(FIVE_HOUR|WEEK), recordId, requestId, grantType}`, same raw-key header as the
usage call. The POST was NOT exercised with the key (it spends a reset): the
first real confirmation is the acceptance test. A WEEK reset also clears the
5-hour window, so `ZAISnapshot.limitResetOffers` offers it when EITHER window
is strictly above 90% (the confirmation says it clears both). The provider
reads the list only above 90% and pauses it 1 h on any failure; the list is
merged into the cached payload under the namespaced `_aiTaskbarResetList`,
allow-listed (`customerId`, organization and project ids are never decoded).
`requestId` is kept across a `submissionUncertain` retry exactly like the
console, and on a retry ANY thrown error keeps it. A server answer other than
success/5xx is a receipt, not an error (so the card refreshes): `refused` on a
first attempt (nothing spent), `unconfirmed` on a retry — never claim
"nothing spent" there, the lost attempt may have been applied. Claude and Z.AI share
`LimitResetController` / `LimitResetControls`; add a vendor by giving it an
`Interpretation` and a `Presentation`, not by copying the controller.

### Cost scanners — token semantics differ per source, do not generalize

Each scanner reads a different vendor's local records, and the same-sounding
fields do not mean the same thing. Copying an assumption from one into another
produces numbers that are wrong by multiples while looking plausible:

| | `input` includes cached? | reasoning tokens |
|---|---|---|
| `CodexSessionScanner` (`~/.codex/sessions`) | **yes** — cached is subtracted out | folded into output |
| `OpencodeScanner` (`~/.local/share/opencode/opencode.db`, 1.x `message` / 2.x `session_message`) | **no** — carried across as-is | **separate field**, added to output |
| `MuseSessionScanner` (`~/.local/share/muse/sessions`) | **yes** — cache read (`cache_read_tokens` ?? `cached_tokens`) is subtracted out | subset of output, **not** added |
| `GeminiUsageScanner` — Gemini CLI (`~/.gemini/tmp/*/chats/session-*.jsonl`) | **yes** — cached is subtracted out | **separate field** (`thoughts`), added to output |
| `GeminiUsageScanner` — Antigravity (`~/.gemini/antigravity-cli/conversations/*.db`) | **no** — field 2 is the non-cached part only | folded into output (`field3 == field9 + field10`) |

`MuseSessionScanner` counts only `model_completed` /
`automated_review_completed` events and buckets by `recorded_at`
(microseconds), never the `YYYY/MM/DD` folder date; `record.quantity`,
`goal_usage_attribution` and `resource_usage_sampled` are rollups over the
same steps and counting them doubles every total.
**Muse weekly carry.** The mint omits `subs_usage` ENTIRELY while the 5 h
session window is idle — weekly included — which is exactly what a spent
weekly cap causes, so the card read "quota not included" with an empty 0%
while the week was at 100% (measured in `history/meta.jsonl`: weekly 66→100%
over three days, back to 0 at every idle response). `MetaProvider` records
each LIVE weekly window in `LastSeenWindowStore` (`quota/meta.json`, not a
secret) and, on read (`decodeSnapshot`, so it expires at its own reset),
`MetaSnapshot.carryingWeekly` puts it back only for the idle shape
(`acceptsCarriedWeekly`: `.active`, no session AND no weekly window), with
`weeklyLastSeenAt` set; the card says "last reading …". A lower bound
(weekly only grows until reset) only within one plan of one login: the
reading is scoped to `subs_tier_name` and carries only under the same plan,
and a missing login (`muse logout`) clears it. It feeds `maxUtilization`.
Never carried: past `resetsAt`, without a `resetsAt`, under another plan,
for PAYG/billing-incomplete, or a reading stamped in the future. The cache holds
only what Meta sent; never record a cached or carried window as live.
The Muse CLI has no other source either: `muse usage --json` returns
`allowance: null`, `reason: server_sent_no_usage` in the same state
(measured 2026-10-25), so with no stored reading the card says the week is
UNKNOWN and links to dev.meta.ai — never a 0% bar. Likewise
`VendorViewModel.recordsHistorySample` skips any snapshot with no window: its
`maxUtilization` is 0 by construction and the sparkline drew a fake "0%". Dollars are estimated
at the published Meta Model API rates in `PricingTable.meta` (Wonder
$4/$20, Spark $1.25/$4.25 per 1M; Wonder Full has no public rate and is
estimated at the Wonder rate, the `codex-auto-review` precedent;
`muse-image-1.0` stays unpriced). Quota lives elsewhere: `MetaProvider`
reads subscription windows from `POST api.meta.ai/muse-code/key` with the
Muse CLI's device-code (`dca:`) login token — read-only via
`MetaCredentialReader` (scheduled reads prompt-free; the single prompt is
the user-clicked Authorize affordance over `KeychainAccessAuthorizer`,
like Anthropic — but **no `/usr/bin/security` fallback**: the `muse` binary
writes the item natively, its rewrite of 2026-10-14 dropped the tool's
grant, and the tool, a separate process outside the suppressor, then raised
its own password dialog; a blocked read shows the Authorize banner). **The
Muse self-update rewrites the item and drops EVERY grant** (1.4.8 → 1.4.9 in
one day; CodexBar documents the same loss), so an ACL grant alone means a
password per update. `MetaTokenStore` keeps the app's own copy of the `dca:`
token — `SecretBox` `enc:v2` only (no copy without a hardware UUID), field
`meta.token_copy`, 0600 at `credentials/meta-token` in a 0700 dir, all
checked by `validate.sh` — saved on every silent read and served as
`.storedToken` when the read is blocked or fails. A **401** discards any copy
of the token sent; only when the copy was what got sent does it mean
"Authorize again" — a 401 on a LIVE Keychain token is a dead login and
surfaces as the plain 401 (re-login), never as the banner (all three
reviews of #51 caught that). A 403 keeps the copy. `muse logout` (item
gone) and an inline `auth.json` token clear it; Settings detection mirrors
`resolve()`. Honest scope: the copy protects the file copied off this Mac,
not against same-user processes (the UUID is public) — a step down from the
Keychain ACL, accepted over a password per Muse update. The authorizer
itself still never keeps the bytes it reads), decode by allow-list (the minted key and
payment metadata are never decoded or cached); API keys and
`META_API_KEY` get 401 there and are never consulted. See
`docs/SDD-meta-muse.md` (§18 field addendum).

Both were established against real data, not documentation, and both are pinned
by tests that fail if the other reading is applied. `CodexSessionScanner` also
skips a `token_count` event whose `total_token_usage` equals the previous
event's: Codex re-emits the last turn's `last_token_usage` with an unchanged
running total, and billing it again over-reported a real week by ~6%
(BUG-ART-005). An event with no total carries no such signal and is kept.

Every scanner (Claude, Codex rollouts and logs, opencode) and
`AnalyticsAggregator` (Day and Week) take their windows from the one `CostWindow`: "today"
starts at local midnight, and "last 7 days" is today plus the six previous
local calendar days, built with `Calendar.date(byAdding:)` so DST does not
shift it. Their figures are summed, so a scanner with its own cutoff (a
rolling `now - 7 * 86_400`, or `startOfToday - 7 days`) disagrees with the
others; do not reintroduce one. `OpencodeScanner` reads
per-MESSAGE, never `session.model` — that column holds the last model a session
used, so session-level attribution files every pre-switch token under the wrong
model (measured: ~20M tokens on this machine).
It reads BOTH opencode layouts, chosen by `OpencodeScanner.Schema.detect` from
`sqlite_master`, never from an installed binary's version (it need not be the
one that wrote the file): 1.x `message` (`$.role`, `$.modelID`, `$.providerID`)
and 2.x `session_message` (role in the `type` column, `$.model.id`,
`$.model.providerID`; measured on v2.1.4, 2026-10-25, with the same
`tokens`/`cost` shape and semantics). With both tables present (an in-place
upgrade) both are read, but `message` contributes only turns OLDER than the
first `session_message` turn: whether 2.x copied old turns is not knowable,
and this neither double counts a copy nor drops turns left behind (reading
2.x alone dropped them). With neither table the scan is `.unavailable`. The 2.x upgrade made
`prepare` fail on `FROM message`, and every card silently lost its opencode
rows until this was added.

opencode is a **client, not a vendor**. Its usage is attributed to whichever
vendor billed it and is never merged into that vendor's own totals: OpenAI
traffic rides a subscription (zero marginal cost, so tokens are shown and
dollars are not), and xAI's card already reports account-wide cycle spend from
the Management API, so adding opencode's dollars there would double-count.

`ClaudeSessionScanner` counts each API response once: Claude Code writes the
same response to transcripts several times (same `message.id` + `requestId`,
also across resumed/forked files), so lines are deduped by that pair across
the whole window — memo replays included — keeping the largest
`output_tokens`. Lines missing either id are counted individually. Summing
every line measured ~1.9x too high.

### Claude fast mode is a per-request premium, not a separate model

Fast mode (`usage.speed == "fast"` in `~/.claude/projects` transcripts) keeps
the same model id, so it cannot be priced by a table key. `ClaudeSessionScanner`
copies a fast request's tokens into `ModelUsage.fast*` SUBSETS (same pattern as
the long-context fields: they carry only the premium, so visible token totals
are never double-counted), and `CostMath` adds
`(fastModeMultiplier − 1) × standard rate` for every category, cache reads and
writes included — Anthropic stacks the caching multipliers on top of the fast
price. Fable/Mythos 5.2 ($16/$80), Opus 5.6 and 5.5 ($8/$40), Opus 5 and Opus 4.8
($10/$50) have fast mode — 2x their standard rates. Opus 4.7 rejects it and Opus 4.6 runs it at standard
price, so a model with no `fastModeMultiplier` bills a fast-tagged request at
standard rates; do not give it one. As of 2026-09-28 no local transcript
carried `"speed":"fast"` (all 109k were `"standard"`); the `"fast"` value
follows the API's `speed: "fast"` request parameter.

### Claude prompt-length pricing (Haiku 5.5) is per request, too

Haiku 5.5 is the only current Claude model priced by prompt length (every
other 4.6+ model bills the full 1M window at standard rates — do not give
them a `longContextThreshold`). A request whose prompt — `input_tokens` +
`cache_read_input_tokens` + cache writes — is **over** 100,000 tokens pays 5x
on every category, output included. `ClaudeSessionScanner` decides this per
line and fills the `ModelUsage.longContext*` subsets for the whole request;
`CostMath` adds the surcharge. Note the threshold here counts cache WRITES,
unlike `CodexSessionScanner` (input + cache reads only); keep each scanner's
rule matched to its vendor's docs.

### TypeSafe (Jev) — no usage API, never run an evaluation

Measured with a real key on 2026-09-29 (`docs/SDD-typesafe-jev.md`):

- The public API has **one** free call the app may make: `GET /v1/models`
  (Bearer key). It lists aliases only (`jev-latest`, `jev-preview`), never the
  version they resolve to. **Never call `POST /v1/systemone`** from the app —
  every evaluation bills input tokens and shows up in the user's own usage.
  `TypeSafeProviderTests` fails if any request leaves `/v1/models`.
- There is no usage/billing endpoint for API keys (`/v1/usage`, `/v1/billing`,
  `/v1/credits` are 404, routed before auth). Spend, balance and tokens come
  from the **console session** (SDD §16), read by `TypeSafeConsoleClient`:
  - **Login is in-app, never copy-paste.** `TypeSafeLoginController` opens
    `console.typesafe.ai/login` in a `WKWebView` with a `.nonPersistent()`
    store (system browsers' cookies are never read) and, once the URL is a
    console page outside `/login`, copies ONLY `session`, `session_id`,
    `organization_id` (`TypeSafeConsoleSession.capture`), and only from
    `console.typesafe.ai` / `.typesafe.ai` (not other subdomains). Values
    must be printable ASCII without separators; a stored header is
    re-validated on load, and an expiry of 0 means "none". Sign out removes
    the local copy only (the console session lives on TypeSafe's side).
    Never ask the user to copy a cookie or open DevTools/a terminal.
  - Stored encrypted as `console_session` (+ `console_session_expires_at`)
    via `ConfigLoader.applyChanges`, and handed to the provider through
    `TypeSafeSessionStore` so a sign-in applies without a relaunch. Settings
    diff does not touch these keys.
  - **Honest client only:** the app's own User-Agent, cookie-less ephemeral
    session, host `console.typesafe.ai` only, every redirect refused. Never
    spoof a browser UA or reuse `cf_clearance`/`__cf_bm`; a Cloudflare
    interstitial reads as "unavailable", not as "signed out".
  - Billing = `GET /api/billing/overview` (plain JSON, `{billing:{…}}`; since
    2026-11-01 — the console removed the server action and `/billing` 404s, which
    left the card on "console not responding" with `billing action id not found`).
    Only on a 404 does it fall back to the old server action (`getBillingOverviewResult`,
    id discovered from same-origin chunks, cached 12 h, rediscovered once on
    `x-nextjs-action-not-found`). A failed discovery is remembered for 1 h, and
    one discovery is capped at 16 MiB of chunks / 30 s. Usage =
    `GET /api/usage?granularity=hour|day`; billing and both usage reads run
    concurrently. The 7-day window is `CostWindow`'s local days.
  - **PII is never decoded:** only `spent`, `balance`, `purchased`,
    `freeCreditsRemaining`, `plan`, `cycleLabel`, `resetsInDays` and per credit
    `amount`/`remaining`/`expiresAt`/`reason`; per bucket only the period and
    three counters. The cache holds the interpreted `TypeSafeSnapshot`. Money
    comes only from `billing.spent`; never recompute it from tokens.
  - 401/403/3xx/login page → `.expired` (no numbers); 408/429/5xx, transport,
    format drift → `.unavailable` with the last good numbers from memory. A
    console failure never fails the card — the key/models part still renders.
  - **Analytics:** tokens/requests reach the Analytics card through
    `VendorAnalyticsSummary.activity` (`AnalyticsAggregator.activity`), never
    through `CostEstimate` — there is no dollar figure for the window. Day =
    today's hours, Week = the 7 console days (UTC dates re-anchored at local
    midnight), Month = nil (the console series is 7 days). Activity also
    suppresses the "no recent usage" empty state.
  - The card renders with empty `windows` (`VendorSectionView.rendersSnapshot`):
    for a vendor that never reports utilization, empty windows are not schema
    drift. Its sparkline and pin toggle are hidden.
- 403 = missing key, 401 = invalid key; `TypeSafeProvider.normalize` folds an
  `authentication_error` 403 into 401 so the card reads "key refused".
- No utilization exists: `windows` is empty and `VendorId.reportsUtilization`
  is false, so TypeSafe can't be pinned and is skipped by the rotating label.
  Don't invent a percentage from balance or spend.
- **Disabled by default, structurally** (`TypeSafeConfig.enabled = false`, the
  snippet writes `enabled = false`). Saving a non-empty key in Settings enables
  it in the same write (`SettingsViewModel.typeSafeAfterSave`); clearing the key
  does not disable it.
- Its status feed has one item per **update**. Like every RSS vendor it
  needs a case in `RSSStatusSource.validateDescriptor` AND `identityToken`
  (`"typesafe"`), or every real fetch is rejected — `TypeSafeStatusFetchTests`
  runs the production fetch path, which the parse-only tests did not. `RSSStatusDescriptor.typeSafe`
  sets `groupsUpdatesByIncidentLink` (newest update decides, updates after
  `now` ignored) and `staleUnresolvedAfter = 48 h` (an incident whose resolving
  update was never published — "API issues", 21/09 — would read as degraded
  forever). Other RSS descriptors keep per-item behavior.

### Pinned menu-bar items — measured macOS 26 behavior, not assumptions

`PinnedStatusItemManager` went through four "fix" PRs (#26–#29) built on
guesses. These are the facts, measured on macOS 26 with a standalone
`NSStatusItem` probe plus the Accessibility API and `CGWindowList`:

- **A new status item is placed LEFT of every existing one.** So creation
  order is display order, right to left: the main `MenuBarExtra` item must
  exist before any pinned item, and pinned items are created in
  `pinnedVendorOrder`. `configure` runs in `App.init`, before the scene exists,
  and neither the initial `@Published` emission nor `DispatchQueue.main.async`
  waits long enough — the same build put xAI on either side of the main icon
  from launch to launch. Creation is gated on `MainStatusItemHolder.mainButton`
  being set (with a 3 s fallback so a failed lookup degrades to misordered,
  never to invisible).
- **An anonymous item re-created after another was removed never reaches the
  screen.** Its window reports x = 0 (or a stale slot) and WindowServer draws
  nothing — the unpin → re-pin path. Every pinned item therefore gets a stable
  `autosaveName` (`ai-taskbar.pinned.<vendor>`); with it every sequence tried
  stayed visible. Do not remove it.
- **Every status item window is owned by Control Center**, not by this app, so
  `CGWindowList` cannot be filtered by owner, and it omits items the system has
  already hidden for lack of room. The space check takes the minimum of the
  visible-window minX and this app's own item frames (which still report the
  would-be position of a hidden item), so an overflow that already happened
  reads as "full".
- **Measure the badge, don't guess it.** The check uses the widest the real
  `PinnedStatusBadgeView` can render (stacked `100%` + flame). The old 50 pt
  guess was narrower than a loaded badge (56 pt measured) and let the last pin
  slide under the notch — the "icons overlapping" report.
- The geometry check must not depend on finding the main button: a failed
  lookup used to return "allowed", which is how every LLM could be pinned.
- **macOS 27 opens the popover through a scene session, not a click.**
  Measured on 27.2.1 (2026-11-13) with a standalone MenuBarExtra probe: the
  main item is an `NSSceneStatusItem`, a real click arrives as a scene action
  (no mouse event reaches the app), and its button has NO target/action —
  `performClick`, `accessibilityPerformPress` and synthesized mouse events
  all leave the popover closed. That is how clicking a pinned % (and Esc)
  silently stopped working after the OS update. `MainPopoverTrigger` keeps
  the old target/action route whenever the button has one and otherwise
  calls the status item's `_requestExpandedInterfaceSession` (open; it never
  closes) / `_endExpandedInterfaceSession:animate:` (two BOOLs; NO, animate)
  (close, in sync: `onDisappear` runs and the next real click still
  toggles). Both private, both checked with `responds(to:)` first, and
  only on macOS 27+ (`isSceneStatusItemOS`): macOS 13–26 keep the previous
  route byte for byte (target/action, else `performClick`) — not everyone
  has upgraded.
  `window.close()` / `orderOut` / `NSApp.hide` hide the window without
  telling MenuBarExtra and it never reopens — do not use them. Also on 27:
  a click on any status item dismisses the open popover BEFORE the item's
  action runs, so the "click the same LLM again to close" toggle is
  `PinnedStatusItemManager.decideClick`'s `recentClose` rule (same vendor
  within `dismissedByClickWindow`, 0.5 s → leave it closed; macOS 27+
  only, older systems never swallow a click). The label's
  `StatusItemButtonFinder` is never mounted on 27, so the main button comes
  from the `NSApp.windows` scan.
- **macOS 27 keeps the popover view alive: `onAppear` runs on the FIRST
  open only and `onDisappear` never runs** (measured in the real app,
  2026-11-13). Everything the popover did there — `isPopoverPresented`, the
  Esc/arrow key monitor, activating the app, landing on the home screen,
  cancelling a pending confirmation, clearing the pinned focus — silently
  stopped. The work lives in `popoverDidOpen` / `popoverDidClose`; SwiftUI's
  lifecycle calls them everywhere, and on 27 `PopoverWindowObserver` (the
  window's real visibility: occlusion / key / willClose) calls them too,
  guarded by `isOpenHandled` so a close is applied once. A status-item
  click hides the popover BEFORE the item's action and the observer hears
  it later — or never, when a pinned click on another LLM reopens it at
  once — so `PinnedStatusItemManager.reconcileClosedPopover` resyncs the
  observer from the click itself (store "presented" + window gone), and a
  close applied there does not clear the focus the click just set. On 27 the
  window is also shown WITHOUT being key (`keyWindow` nil), so no key event
  reached the app; `popoverDidOpen` makes it key there. Synthetic key events
  (CGEvent) are not delivered to any app on this system, so Esc is verified
  by hand, not by script.
  The window is also on screen ~20 ms BEFORE the first open signal (key /
  occlusion notifications arrive after it is drawn), so the content
  dissolve (`hasAppeared`) is OFF on 27
  (`MainPopoverTrigger.dissolvesContentOnOpen`): zeroing the opacity at
  close and fading it back at open showed the header, then a blank window,
  then the cards — the flicker reported right after the fix above. macOS
  13–26 keep the dissolve.

### Codex credits are a QUANTITY — never render them as money

`GET /backend-api/wham/usage` returns `"balance": "4890.3162520000"`: a bare
decimal string, ten decimal places, **no currency symbol**. It was parsed by a
`parseDollar` helper, stored as `creditsUSD`, and displayed via
`"Credits: $%.2f"` — the `$` was fabricated in three separate places. Rules
that came out of fixing that:

- No layer may emit a currency symbol for credits. `OpenAICredits` tolerates a
  stray symbol or thousands separator on input and never re-emits one; the UI
  formats a locale-aware quantity, not currency.
- **There is no granted total on the wire.** `spend_control.individual_limit`
  and `promo` are null on real accounts. The progress bar's denominator is the
  observed high-water mark, persisted by `CreditBaselineStore` in
  `credits/<vendor>.json`; a balance above it means a top-up and re-baselines.
  A first sighting draws NO bar: the peak equals the balance, so it carries no
  information, and a green 0% would tell a user who had already spent 90% that
  they had spent nothing. Do not invent a denominator from a hard-coded plan
  tier.
- **A falling balance is never guessed at.** Consumption and an expiring grant
  look identical in the number, so the peak drops only on a signal that
  actually exists in the payload: `has_credits` false → true (credits came
  back), or a `promo` object present → absent (a promotional grant ended).
  `CreditBaselineMath.decide` owns that rule and is pinned by tests including
  the "50k promo expires, 5k purchased remains" case. Do NOT add a
  drop-size heuristic — it would mistake a heavy usage day for an expiry.
  Only the PRESENCE of `promo` is read; its inner shape has never been observed
  populated, so do not decode fields inside it without a verbatim fixture.
  The residual case (a promo shrinking while credits remain) is covered by the
  manual `recalibrateCreditBaseline()`, surfaced as a context-menu item on the
  credits row — not by widening the heuristic.
- **No denominator, no bar.** `consumedPercent` returns nil for an unmetered
  account, a missing baseline, or a non-finite balance, so the UI shows the
  plain number. Never let NaN reach `ProgressView`.
- Credits are **not** part of `VendorSnapshot.windows`, so they never move the
  menu-bar percentage. Plan windows reset on a clock; credits drain against a
  locally-derived denominator. Folding them together made the menu bar read 80%
  from credits while the plan sat at 10%.
- `approx_local_messages` and `approx_cloud_messages` are nested inside
  `credits`, so they are credit-funded estimates by construction. Keep both, as
  structured `CreditMessageRange` values — local (Codex CLI) and cloud (cloud
  tasks) are different things and neither may stand in for the other. The old
  code kept one pre-rendered English sentence, built in Providers, which is how
  a pt-BR card ended up showing `local msgs left`. **Never build a
  user-facing sentence inside a wire type**; emit structure and let the
  localized view render it.
- `rate_limit.allowed == false` (or `limit_reached == true`) with
  `has_credits` and no `overage_limit_reached` means every request is now
  credit-funded; surface that, because a bare red 100% bar reads as "blocked".
  Conversely, only claim requests ARE blocked when the plan is spent **and**
  the ceiling is hit (`requestsBlocked`): an overage ceiling alone stops
  nothing while the plan window still has room.
- **A missing `balance` must not discard the credits block.** An unmetered
  account is the one most likely to omit the number, and it is also the one
  `unlimited` and the message ranges describe; `balance` is therefore optional
  and the block is built whenever the `credits` object exists.

- **`AiTaskbarProviders`** — one file per vendor. All providers use the
  `CachedFetch` helper for the cache → fetch → write → decode → stale fallback
  lifecycle. **Do NOT re-introduce per-provider boilerplate.** If a vendor
  needs special behavior, extend `CachedFetch`, don't fork it.
- **`AiTaskbarApp`** — SwiftUI. `UsageStore` is `@MainActor`. Long-running
  state on `RefreshScheduler` (timer + 24h compactor). Default cadence is
  300 s; the scheduler reads `UsageStore.hasRateLimitedVendor` between
  cycles and adds `RefreshScheduler.rateLimitBackoff` (60 s) to the next
  sleep whenever any vendor's last refresh ended in HTTP 429. Aggregates
  (`maxUtilization`, `isAnyVendorLoading`, `hasRateLimitedVendor`) are
  pre-computed inside `recomputeAggregates()` so the per-second header
  TimelineView reads flat `@Published` properties instead of re-scanning
  vendors. **`maxUtilization` only folds vendors whose popover card is
  expanded (open)** — a collapsed (closed) card is excluded from the menu-bar
  percentage. The source of truth for that is `VendorViewModel.isExpanded`
  (seeded from UserDefaults key `expanded_<vendor>`, default open), NOT a
  view-local `@State`, precisely so the aggregate can read it. The `loading`
  and `rate-limited` flags still consider every vendor regardless of expand
  state (they drive the countdown + scheduler back-off). The merged stream
  now merges both `$state` and `$isExpanded` (erased to `Void`), throttled at
  50 ms with `Publishers.MergeMany.throttle(latest:true)` to coalesce the
  bursts of synchronous `.loading` → `.ok/.failed` transitions a single
  `refreshAll()` produces and to recompute the % when a card is toggled. The popover header runs a 1-Hz countdown
  anchored on `UsageStore.lastScheduledTickAt`; localized strings are
  memoized at type init. `DiskCache` TTL is set in `AppEnvironment` to
  `max(15, refresh_interval_seconds − 5)` so the scheduled tick trips
  `freshPayload()` without needing `forceRefresh: true` — when the previous
  fetch finished within ~5 s of dispatch (ticks are spaced from dispatch, so
  a slower fetch can be served from cache once, then refetched). A scheduled
  tick skips only vendors whose own fetch is still in flight; it never skips
  the whole cycle, so one hung vendor cannot freeze the others. A fetch in
  flight for `UsageStore.maxInFlightAge` (600 s) or longer is no longer
  skipped: the next tick supersedes (cancels) it, so a hung vendor recovers
  without a manual refresh. The age is measured on `RefreshScheduler`'s
  injected clock, which tests advance with the scripted sleeper.
- **Esc closes the popover from any screen** (`PopoverKeyMonitor`): a local
  key monitor, scoped to the popover's own window, because on the home screen
  no control holds focus and `onExitCommand` never fired. Opening the popover
  activates the app (an accessory app isn't, so keys went to the previous
  app). An open modal (pin-limit alert, About's quit confirmation) gets Esc
  first. Closing goes through the main status button
  (`closeMainPopover`), never `window.close()`, which desyncs MenuBarExtra.
  Reopening always lands on the home screen (`overlay` reset on disappear).
- **No native `.alert` / `.confirmationDialog` in the app.** They open a
  separate window; the MenuBarExtra window loses key to it and closes, so the
  click never lands and the dialog's presented state survives into the next
  open (the OpenAI reset looked stuck: "Confirm" closed the popover, reopening
  showed the same dialog). Present a `ConfirmationRequest` through
  `ConfirmationCenter`; the popover draws it in-window above every page, Esc
  cancels it first, and closing the popover cancels it. `NoNativeDialogsTests`
  fails on any `.alert(` / `.confirmationDialog(` / `NSAlert(` under
  `Sources/AiTaskbarApp`. A destructive request (`isDestructive`: Restore
  defaults, spending an OpenAI reset) is click-only — Return confirms only
  harmless ones. A new request cancels the open one.
- **"Restore defaults" backs up first.** `ConfigLoader.backupCurrentFile`
  writes `config.toml.bak-<yyyyMMdd-HHmmss>` (0600) before the rewrite, and the
  confirmation says plainly that API keys and the TypeSafe session are wiped.
  It used to say only "comments will be lost" and kept no copy; a reset on
  2026-10-05 erased a user's keys, recovered only from Time Machine.
- **Vendor icons:** every in-app page draws a vendor with `VendorBrandIcon`
  (brand colour from `AnalyticsFormatters.vendorColor`, grey when the vendor
  is off). Don't tint `VendorIconView` by hand per screen. The menu-bar items
  are the one exception and stay monochrome (macOS status-item style).
- **`AiTaskbarValidate`** — runtime test runner, see "Validation policy".
- **`AiTaskbarTesting`** — fixtures + StubURLProtocol, shared by tests +
  validate.

## Hard rules

- **Analytics "busiest day" comes from the daily token series**
  (`AnalyticsAggregator.computePeakDay(from: [DailyModelUsage])`: most tokens,
  then dollars, then the later day) — the series the stacked chart draws.
  Quota history is only the fallback, for vendors without one and for Month
  (the series covers 7 days): weekly windows are cumulative, so every day
  after a cap reads 100% and the tie named the latest day, not the tallest
  bar (reported 2026-10-25 on Claude and Codex). The fallback breaks a tie
  toward the EARLIEST day, the one that took the window to its peak, and
  reads only the selected period (the history spans 90 days; Week once named
  a September day). `OpencodeScanner` returns a per-day series
  (`OpencodeScan.daily`, `CostWindow` days, tokens only) and
  `AnalyticsStore.mergingOpencode` folds it into `dailyUsage` — it used to
  DROP the scanner's series on merge — so opencode-only vendors (Z.AI) get
  the chart; opencode dollars still never reach a vendor's figures.

- **Claude plan names are not the credential ids.** Anthropic renamed the
  consumer tiers (verified on claude.com/pricing, 2026-10-30): Max 20x is now
  **Ultra** ($200) and Max 5x is now **Max** ($100). The OAuth credential
  still says `subscriptionType: "max"` + `rateLimitTier:
  "default_claude_max_20x"` / `…_5x`, while Claude Code's own
  `planDisplayName` reads "Ultra". `AnthropicProvider.credLabel` maps the ids
  to the current names; do not bring back "Max 20x" / "Max 5x". Ultra drops
  the 5-hour limit for verified accounts: `five_hour` is optional and a
  missing one simply hides the session bar AND the pinned badge's second line
  (`menuBarDisplayPercentages.current` is nil whenever a weekly exists without
  a session-like window — falling back to `maxUtilization` there drew the
  weekly twice, "77% / 77%", reported 2026-11-01). The badge's flame reads
  `peak` (`maxUtilization`), not the drawn figures, so a capped scoped /
  credits window still warns with only the weekly drawn.

- **Never use `[String: Any]`** for anything that crosses an actor boundary
  or is stored on a `Sendable` type. Use `JSONValue` (in `AiTaskbarCore/Util/`).
- **All files containing secrets must be `0o600`** at write time, not via
  a post-hoc chmod. Use `AtomicFileWrite.write(_, to:, permissions: 0o600)`.
- **Inline secrets are machine-bound `enc:v2:`** (`SecretBox`): AES-GCM,
  key = HKDF-SHA256(IKM = `MachineIdentity.current`, the `IOPlatformUUID`;
  fixed salt; fixed info label), and each value is bound to its field
  (`"section.key"`) as GCM AAD, so a value moved to another slot fails to
  open. The golden vector in `SecretBoxTests` freezes the format: changing
  derivation or binding needs a v3 prefix. Salt and label are public and the UUID is readable by any
  local process (and sits in Time Machine metadata), so this protects the file
  on its own, not a full disk image; say so, never claim more. `enc:v1:`
  (constant only) is still read, and written only when no UUID can be read. Every secret field lives in the one `ConfigLoader.secretFields`
  table, which `save`, `load` and `upgradeSecretsIfNeeded` walk — a new secret
  field goes there, never into a copy-pasted block. `AppEnvironment.live()`
  runs the upgrade once per launch (plaintext and v1 → v2) and logs a failure
  instead of swallowing it. **The upgrade writes no backup file** — a copy of
  the original keeps the plaintext on disk forever (review finding on #44);
  it holds the original bytes in memory, re-loads after the rewrite and puts
  them back unless the decoded config is identical. An undecryptable value (another
  Mac, tampering) is cleared on load so the card asks for the key again; the
  upgrade leaves it on disk untouched. Not the Keychain, by the user's
  decision (2026-10-05): it prompts, and a lost item loses every key. Tests
  inject `ConfigLoader.machineID`.
- **All new vendor base_url fields must be host-allowlisted** (see
  `KimiConfig.validate`). User-controlled URLs are an exfil vector.
- **Providers must call `try Task.checkCancellation()`** at fetch entry,
  after OAuth refresh, after the network call, before writing the cache.
- **TOML decoders must use `KeyedDecodingContainer.flexibleDouble` /
  `flexibleDoubleArray`** when expecting a `Double` field. TOML's `70`
  literal parses as `Int64`, not `Double`, and TOMLKit will not auto-cast.
- **Never convert an external Double with a bare `Int(_:)` / `Int64(_:)`.**
  It traps on NaN, infinity or out-of-range values, and vendor JSON,
  credential files, JWT claims and persisted history can all carry `1e300`.
  Use `Int(saturating:)` for display/ordering or `Int(checkedTruncating:)`
  (nil = absent) for decoded fields — both in `Util/SafeNumeric.swift`.
  Utilization is sanitized once by `UtilizationPercent.sanitized` (NaN → 0,
  clamped to 0…1000 %) inside `UsageWindow`, `ModelShare` and
  `UsageHistoryStore.Sample`, at init AND on decode. `validate.sh` rejects
  bare integer conversions in `*WireTypes.swift` (point-free `Int.init`
  included), via the same shared script and self-test.
- **Integer format specifiers in `Localizable.strings` are `%ld`, never
  `%d` / `%i`.** Every integer a call site formats is a Swift `Int` (64-bit);
  `%d` reads 32 bits of it, so a discreet notification for an unclamped
  `notify_at` of 5000000000 printed `705032704%` (BUG-MAE-015). Positional
  forms are `%1$ld`. If an argument is ever genuinely `Int32`, widen it to
  `Int` at the call site instead of carving out a `%d`. The same ratchet in
  `scripts/check-source-ratchets.sh` requires en, pt-BR and es to carry the
  identical key set and, per key, the identical specifier list (by argument
  index, so a translation may reorder positional forms), and each key defined
  once per file (`"done"` once carried two different pt-BR words, BUG-MAE-016).
  The unsigned `%u` / `%o` / `%x` / `%X` need the 64-bit modifier too. Inline
  `String(format: "...")` literals in `Sources/` are checked for `%d` / `%i`
  the same way (`%04ld-%02ld`, not `%04d-%02d`); unsigned hex there stays
  32-bit because it formats explicit `UInt8` / `UInt32` values. The self-test
  plants each rejected form, a duplicate key, a missing key and a mismatched
  specifier.
- **Don't swallow errors with `try?`** unless it's truly best-effort (cache
  cleanup, marker writes). If a credential write fails, the user must see it.
- **Keychain reads AND writes** must run inside
  `KeychainPromptSuppressor.withPromptsSuppressed` AND pass
  `kSecUseAuthenticationUI = kSecUseAuthenticationUIFail`. UIFail alone only
  suppresses the trusted-app Allow/Deny confirmation; the **partition-list
  password dialog ignores it** (verified via securityd `kcacl` logs +
  two-binary probe on macOS 26) and only
  `SecKeychainSetUserInteractionAllowed(false)` blocks it. We're an
  `LSUIElement` menu-bar app, so a SecurityAgent password prompt would
  freeze the refresh cycle behind an invisible window — and visibly spam
  the user on every `make validate` smoke launch. Under suppression an
  ACL-blocked op fast-fails with `errSecInteractionNotAllowed` (-25308) or
  `errSecAuthFailed` (-25293) — treat BOTH as ACL-blocked
  (`KeychainCredentialReader.isACLBlockedStatus`); they drive the Authorize
  banner. The only tolerated swallow is those two codes on `SecItemUpdate` /
  `SecItemAdd` in `KeychainCredentialReader.writeBack` — log and return (the
  renewed token still works in memory; the next OAuth cycle retries
  persistence). Every other OSStatus must throw. The single intentional
  prompt in the app — `KeychainAccessAuthorizer.authorize`'s exact-item read —
  must run inside `withPromptsAllowed` ONLY after the user clicks Authorize,
  with `kSecUseAuthenticationUIAllow`. This user-approved exception never
  applies to scheduled reads or writes. Require a silent read of the same
  item afterward; do not report persistent authorization from an interactive
  success alone. Do not capture the Keychain password or execute shell ACL commands.
  **One read-only exception:** when the direct read fast-fails with either
  ACL code, `KeychainCredentialReader` retries the *same item* through
  `SecurityToolCredentialReader` (`/usr/bin/security find-generic-password -s
  <service> -a <account> -w`). The Claude Code CLI writes the item with that
  tool, so the tool is on its trusted-app list and `apple-tool:` partition no
  matter how this binary is signed — which is what made ad-hoc dev builds
  re-prompt after every rebuild (36 dead `cdhash` grants on one machine).
  It does NOT cover the Muse CLI item (`MetaCredentialReader`) — revoked
  2026-10-15. An ACL dump on 2026-10-12 showed `apple-tool:` in that item's
  partition list and the tool read it silently, but the `muse` binary
  (Meta-signed, team V9WTTPBFK9) writes the item natively, and its rewrite of
  2026-10-14 dropped the grant: the tool, a separate process outside this
  suppressor, then raised its own password dialog. A partition entry seen
  once is not a guarantee: only an item its CLI writes WITH
  `/usr/bin/security` keeps the tool trusted across rewrites — the Claude
  items: `Claude Code-credentials` AND its per-config-folder siblings
  `Claude Code-credentials-<h>` (extra accounts), written by the same CLI
  with the same tool; their ACLs (trusted app `/usr/bin/security`, partition
  `apple-tool:`) were verified identical on 2026-10-30, after the CLI had
  rewritten both. Never extend the fallback to another item on a one-off dump.
  Rules: exact-match arguments only (`-s` is exact, verified; `-a ""` for the
  legacy account-less item), the item's own keychain file is passed and must
  be **unlocked** (a locked keychain fast-fails with the same code and the
  tool would raise the unlock dialog), `canPersistCredentials` turns false so
  `manage_oauth_refresh` never rotates a token it cannot write back, stdin
  `/dev/null`, stderr discarded, payload never logged, 5 s budget that kills
  the child (dismissing any dialog securityd raised for it) then a 1 h
  cooldown (5 min after an ordinary failure), the blocking read hops off the
  cooperative pool via `readOffPool()`, and **never for writes** — `writeBack` stays `SecItemUpdate`. When
  the fallback fails the original ACL error is rethrown so the Authorize
  banner still appears.
- **The shared-credential OAuth providers (Anthropic + OpenAI/Codex) must
  default to read-only credentials.** Both `AnthropicConfig.manageOAuthRefresh`
  and `OpenAIConfig.manageOAuthRefresh` default to `false`, and the providers'
  `manageOAuthRefresh` init params default to `false` too (safe-by-default is
  structural, not applied only at `AppEnvironment.makeProviders`). The app
  shares the `Claude Code-credentials` Keychain item with the Claude Code CLI
  and `~/.codex/auth.json` with the Codex CLI, and **both vendors rotate the
  refresh token on every exchange** — so refreshing here invalidates the token
  other running CLI sessions hold (→ forced re-login), and the Anthropic
  write-back also trips the Keychain ACL prompt on ad-hoc builds. Read-only mode
  reads whatever token the CLI keeps current and lets the CLI own renewal; a
  briefly-expired token serves the last cached snapshot (or surfaces the error
  on a cold cache). Only `manage_oauth_refresh = true` (opt-in, standalone use
  without that CLI) is allowed to call `…OAuth.refresh` + `writeBack`. Do not
  flip the defaults back to `true`. Any future vendor that reads a credential
  shared with a CLI must follow the same read-only-by-default rule.

## Adding a new LLM vendor (checklist)

1. Add case to `VendorId` + `displayName` + `dashboardURL`.
2. Add `XxxSnapshot` to `Models/UsageSnapshot.swift` + extend the discriminator.
3. Add `[xxx]` section to `AppConfig` + add to `ConfigLoader.defaultSnippets`
   so `ensureAllVendorSections` will populate it for existing users.
4. Add `XxxConfig` with `enabled`, `api_key_env`, optional `api_key`, and
   any vendor-specific knobs. URLs MUST be validated.
5. Add `XxxProvider` using `CachedFetch`. Don't duplicate the lifecycle.
6. Add `XxxWireTypes.swift` with lenient (int-or-float) decoders.
7. Add to `PricingTable` if cost tracking applies.
8. Add to `AppEnvironment.makeProviders()`.
9. Add `shortLabel(for:)` case in `MenuBarLabelView` (rotating mode).
10. **Add fixtures + section() to `AiTaskbarValidate/main.swift`** AND a
    **golden test** for the wire type (see "Testing policy" above). Both
    are mandatory — fixtures alone aren't enough to satisfy the
    immutability mandate.
11. Run `make validate` — must pass before commit.
12. Run `COVERAGE_FLOOR=<current floor> make coverage` — new vendor code
    should not drop the % below the active floor.

## Config schema

`~/Library/Application Support/ai-taskbar/config.toml`. Missing sections are
auto-appended on launch by `ConfigLoader.ensureAllVendorSections`, preserving
user edits. See `config.example.toml` for the full schema. A **symlinked**
`config.toml` (e.g. managed from a dotfiles repo) is read normally but never
written: `AtomicFileWrite` refuses symlinked destinations, so the launch
top-up is skipped and logged as an error (`AppEnvironment.topUpConfigSections`,
never `try?`), and saving from Settings reports the failure. An existing
`config.toml` that cannot be read (permissions, encoding) makes the top-up
throw instead of rewriting the file from defaults; only a missing file is
skipped.

## Known limitations / future work

- Distribution DMGs are signed + notarized **locally** (`make release` /
  `make publish`, credentials via `NOTARY_PROFILE` keychain profile or
  `APPLE_ID`/`APPLE_TEAM_ID`/`APPLE_PASSWORD`). CI deliberately has no signing
  secrets — see "Releasing / versioning".
- **The Gemini card's API source is heartbeat/quota only — per-model usage
  comes from local client records, never from a Google API** (see
  `docs/providers.md`, "Google Gemini"). The consumer Gemini app subscription
  (Plus/Pro/Ultra) has no public usage API; the developer Cloud Monitoring
  API measures GCP-project API requests, not the subscription; Code Assist's
  `cloudcode-pa…v1internal:retrieveUserQuota` is undocumented and retired for
  individuals on 2026-06-18; the Antigravity CLI (`agy`) exposes no per-model
  usage command (its `/usage` is quota per model GROUP — that is what the
  card's bars show; group membership is NOT usage and is never presented as
  "models in use"). What IS used, since 2026-10-14: `GeminiUsageScanner`
  reads the clients' own records — Gemini CLI chat JSONL and Antigravity's
  per-conversation SQLite databases (protobuf fields calibrated against
  `agy --print` JSON ground truth; semantics in the scanner table above).
  Still do NOT build against `v1internal` or scrape Electron cookies.
  Two facts measured on real data (2026-10-15): (1) Antigravity leaves its
  conversation databases in WAL mode with NO `-shm` (23 of 93); a `mode=ro`
  open of those SUCCEEDS and then fails the first statement with
  SQLITE_CANTOPEN, so `openReadOnly` proves each candidate with a real read
  before falling back to `immutable=1` — checking only the open made every
  such database read as empty and the card showed $0. The first candidate
  carries `readonly_shm=1`: plain `mode=ro` CREATES a missing `-shm` in the
  other app's directory. The path is percent-encoded into the URI, symlinked
  or non-regular files are skipped (not via `SQLITE_OPEN_NOFOLLOW`, which
  rejects a symlink anywhere in the path, e.g. `/var`), blobs over
  8 MiB and chat logs over 64 MiB are skipped, a statement that stops short
  of `SQLITE_DONE` is drift (never "no usage"), JSONL token sums saturate
  (an `Int.max` row used to trap the app), and an unchanged database (size +
  mtime of db and wal) is replayed from an in-process memo. (2) Antigravity also
  routes Claude (`claude-opus-5-5-high`), billed by the Google subscription:
  it stays on the Gemini card, priced through `PricingTable.antigravity`
  (Gemini + Anthropic rates; the effort suffix resolves by longest prefix).
- **TOMLKit is the single runtime dependency and is effectively unmaintained**
  (no release in ~2.5 years, no commits in ~18 months, pinned at 0.6.0 in
  `Package.resolved`). **Accepted residual risk** (ultra-deep DEP-PRI-001):
  it parses a local config file we write the schema for, has no network
  surface, and the pin is reproducible. Migration risk only — if it stops
  building on a future Swift, vendor the ~2k lines we use or hand-roll the
  small TOML subset `AppConfig` needs. Re-evaluate on Swift major; don't
  swap preemptively. Dependabot's `swift` ecosystem watches it weekly; a PR
  there is a prompt to re-evaluate, not an instruction to merge.
- **`codex-auto-review` is priced by estimate.** Codex writes that model alias
  to its rollout logs for the automatic review pass, and OpenAI publishes no
  rate for it, so `PricingTable.openai` carries it at the Codex flagship tier
  (`gpt-5.3-codex`, $1.75/$14). It is not a negligible slice — on a real 7-day
  window it was ~6% of the Codex total. Replace with published numbers when
  they exist; do NOT drop the entry, since a missing key prices every review
  turn at $0.
- v0.2 candidates (open): start-at-login via `SMAppService` works only when
  the `.app` lives in `/Applications`; global hotkey via
  `MenuBarExtraAccess`; OpenAI Platform API (`sk-...`) for actual budget caps.
