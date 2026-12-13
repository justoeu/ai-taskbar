# SDD — Installed CLI versions and update hints

Status: implemented (2026-12-10).

## 1. Goal

Several cards read a vendor's CLI (credentials, local usage records). The app
now shows which version of each CLI is installed and flags when a newer one is
published, with the command that upgrades it. It never runs a CLI and never
upgrades one itself.

## 2. CLIs covered

The newest version is read from the feed the INSTALL SOURCE upgrades from:
a Homebrew copy is compared with `formulae.brew.sh` (cask `version` /
formula `versions.stable`), because a cask can lag npm by a release and
`brew upgrade` cannot install what Homebrew does not have yet; an npm copy
with npm. The table lists the non-Homebrew feed.

| CLI | Card | Installed version (disk only) | Newest version |
|---|---|---|---|
| Claude Code | Claude | `ClaudeCLIVersion` (launcher symlink, versions folder, cask, npm; the source is the location holding that version); channel = `~/.claude/settings.json` `autoUpdatesChannel` (`latest`/`stable`, only key decoded) | npm dist-tag of that channel, `@anthropic-ai/claude-code` |
| Codex CLI | OpenAI | npm `@openai/codex/package.json` or Homebrew cask `codex` | npm `latest` |
| Gemini CLI | Gemini | npm `@google/gemini-cli/package.json` or formula `gemini-cli` | npm `latest` |
| Muse | Meta | `~/.local/bin/.muse-version` (launcher dir; `muse` must exist); channel from `.muse-release-info.json` | `GET api.meta.ai/muse-code/channels/<channel>` (public, the launcher's own feed) |
| Grok CLI | xAI | `~/.grok/version.json` `version` (`~/.grok/bin/grok` must exist) | same file's `stable_version` (the CLI's own check; no network) |
| opencode | About only (client of several vendors) | npm `opencode-ai` or formula `opencode`, and the install script's `~/.opencode/bin/opencode` + last `message="cli starting" version=` line of `~/.local/share/opencode/log/opencode.log` (tail, 1 MiB windows, ≤ 8 MiB) | install script: GitHub `anomalyco/opencode` `releases/latest` (the npm package stopped at 1.x while the binary is 2.x); npm copy: npm `opencode-ai`; Homebrew: formula. Newer copy wins. |

npm roots searched: each prefix (`/opt/homebrew`, `/usr/local`) `lib/node_modules`,
`~/.npm-global`, `~/.local`, bun's global folder and every nvm Node version.
With npm and Homebrew copies both present the newer is reported (which one is
first on `PATH` is not knowable from here).

**Antigravity (`agy`) is not covered:** it leaves no version file (its log
names the embedded language server, not the CLI) and has no public feed.

## 3. Rules

- **Never execute a CLI.** Muse's launcher updates itself over the network
  when started; `--version` is a side-effecting, slow way to read a number on
  disk.
- **Version text is validated** (`CLIVersionText.normalized`): digit first,
  then `[0-9A-Za-z.+-]`, ≤ 64 chars, leading `v` dropped. Files over 4 MiB,
  non-regular files and malformed JSON read as "not installed".
- **Fixed public hosts, no credentials:** `registry.npmjs.org`,
  `formulae.brew.sh`, `api.github.com`, `api.meta.ai`. Package, repo and channel names are
  re-validated before a URL is built. Reads are bounded (`sendBounded`: npm
  512 KiB, GitHub 2 MiB, Muse 64 KiB; same-origin redirects only).
- **Comparison:** `Semver.isNewer(latest, than: installed)`. A build ahead of
  its channel (Claude Code `next`, a Codex alpha) is not "outdated". Muse's
  `-R<build>` suffix compares as a SemVer prerelease (numeric build).
- **Cadence:** installed versions are re-read every time the popover opens
  (off the main actor), and `CLIVersionStore.startPeriodicChecks` refreshes
  at launch and then whenever the earliest feed falls due again
  (`delayUntilNextCheck`: from the stored attempt dates, +1 s, clamped to
  60 s…6 h; a fixed 6 h sleep woke a hair early and skipped every feed, so
  lookups ran every 12 h), on `ContinuousClock` so a Mac that slept checks
  on wake. Each feed is asked at most every 6 h; the attempt is
  recorded before the request, so a failing feed is not retried on every
  open, and a failure keeps the last answer. Answers and attempt dates are
  kept in `UserDefaults` per feed (`cacheKey`, e.g. `npm:@openai/codex@latest`)
  so a relaunch burst does not re-ask GitHub (60/h unauthenticated, shared
  with the app's own update check) and a channel switch is due at once.
- `[updates] enabled = false` (master switch) or `check_cli_versions = false`
  stops the network lookups only; installed versions still show, and so does
  Grok's self-reported newest.
- Symlinked files (dotfiles) are followed. opencode's log is memoized by
  inode + size: an open scans only appended bytes, and the last version
  found is kept while the file is the same (a long session cannot push the
  start line out of reach and hide opencode).

## 4. UI

- Each vendor card (expanded) lists its CLI under the cost footer: name,
  installed version, then either a check mark (up to date) or
  "`<version>` available" in orange with a button copying the upgrade command
  (`claude update`, `npm install -g …@latest` or `brew upgrade …` per install
  source, `opencode upgrade`). Muse says it updates itself on its next run;
  Grok has no documented command, so none is offered.
- About lists every installed CLI, opencode included.
- When the version sentence does not fit (Muse's `1.4.28-R10562.1
  available`), the row shows the bare version (`ViewThatFits`); the full
  sentence is in the tooltip.

## 4a. Update reminder (added 2026-12-12)

- An orange banner at the top of the popover, below the app's own update
  banner, when one or more CLIs have been outdated for **24 h or more**:
  "Codex CLI has a newer version. Consider updating!" /
  "3 CLIs have newer versions. Consider updating!", with the versions (one
  CLI) or the names (several) and how long the oldest has waited.
- The clock starts the first time the app SEES a CLI outdated (no feed
  reports release dates uniformly), survives relaunches
  (`CLIUpdateNagState` as JSON in `UserDefaults`, `cliUpdateNagState`: tool
  ids, dates and version strings only), and is cleared when the CLI is seen
  up to date or uninstalled. A still newer release does not restart it. An
  unknown newest version (not fetched yet) leaves it alone; a clock in the
  future (clock skew) restarts now; an unreadable state starts over.
- **View** opens About scrolled to the CLI list (copy buttons there).
  **×** dismisses the versions listed; the banner returns only when one of
  those CLIs publishes a version newer than the dismissed one.
- Pure rules in `CLIUpdateNag` (Core); the store applies them on every
  publish (each popover open and each periodic refresh).
- With lookups off (`enabled = false` / `check_cli_versions = false`) there
  is no reminder: it would rest on cached answers the user chose not to
  refresh. An unreadable state is removed (logged once) and starts over.

## 5. Code

- `AiTaskbarCore/CLI/CLITool.swift` — tools, install, status, sources, validation.
- `AiTaskbarCore/CLI/CLIInstalledVersionReader.swift` — disk reads.
- `AiTaskbarCore/CLI/CLILatestVersionFetcher.swift` — feeds + wire types.
- `AiTaskbarCore/CLI/CLIUpdateNag.swift` — reminder rules and state.
- `AiTaskbarApp/ViewModels/CLIVersionStore.swift` — cadence, cache, reminder.
- `AiTaskbarApp/Views/CLIVersionsView.swift` — card footer, About section,
  reminder banner.
- Tests: `CLIVersionModelTests`, `CLIInstalledVersionReaderTests`,
  `CLILatestVersionFetcherTests` (golden fixtures in `Fixtures.swift`,
  measured 2026-12-10), `CLIUpdateNagTests`, `CLIVersionStoreTests`.
