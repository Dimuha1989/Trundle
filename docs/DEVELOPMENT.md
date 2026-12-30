# Development notes

## Build and test

```sh
scripts/build-app.sh          # release build into build/Trundle.app
scripts/build-app.sh debug
scripts/test.sh               # 138 checks; exits non-zero on failure
scripts/make-icon.sh          # only after changing the tortoise
```

The Command Line Tools are enough, with two consequences:

- They lack SwiftUI's macro plugin, so the code uses `@StateObject` and `@Published` instead of `@State`.
- They ship neither XCTest nor the Swift Testing macro plugin, so `swift test` can't work. `scripts/test.sh` compiles everything except `App/` with `Tests/Checks` into one program and runs it. Each test file has a `register…Tests()` function called from `Tests/Checks/main.swift`.

To check the UI with invented data, which stores nothing:

```sh
open build/Trundle.app --args --mock-scenario red --show popover
```

- Scenarios: `normal`, `amber`, `red`, `partial`, `stale`, `error`, `signedout`.
- `--show` takes `popover` or `settings`.
- `--test-alerts` with a mock scenario sends real notifications titled "Test:", which remove themselves.

## Layout

```
Sources/Trundle/
  App/         entry point, status item, settings window
  Models/      snapshot, history, forecast and comparison rules, thresholds, settings
  Providers/   Claude Code, local logs, OpenCode, Auto fallback, mock
  Services/    store, scheduler, history file, notifications, login item, formatting
  Views/       menu bar label, tortoise, popover, chart, glass panel, settings
Tests/         Checks/ and Fixtures/ (all invented data)
docs/          these notes and the README's pictures
```

The rules worth testing (forecast, per-day split, comparison, alerts, stale data, backoff) are pure functions with no clock or file access.

## Claude Code source

Runs `claude -p "/usage" --output-format json` and reads the two "Current …: 30% used · resets Dec 23 at 4:10pm (Europe/London)" lines.

- Checked on 23 December 2026 with Claude Code 2.1.327: 0 turns, $0, about 1.2 seconds, and no session files left behind.
- `--no-session-persistence`, `--setting-sources ""`, `--strict-mcp-config` and `--tools ""` keep it from saving anything or starting the user's hooks, plugins, MCP servers or tools.
- It gets a minimal environment (no `ANTHROPIC_*` variables) and a 30-second limit.
- Menu bar apps don't inherit the shell's PATH, so the app looks in the usual install folders.
- When signed out, the report has no limit lines. `claude auth status` then tells a signed-out Claude Code from a plan without limits. The popover's **Sign In…** button runs `claude auth login` in Terminal, so Trundle never handles the sign-in itself.

After failures the wait between tries doubles, up to 30 minutes. When Auto falls back to local logs, the source line gives the reason.

Claude Code's [status line](https://code.claude.com/docs/en/statusline) is the only place these figures are documented as data (`rate_limits`). It wasn't used because it means editing the user's settings, and it isn't documented to run in the desktop app.

## Local logs source

Reads new lines from `~/.claude/projects/**/*.jsonl`, skipping files untouched for about eight days. Claude Code logs the same response several times, so entries are counted once per `message.id`. Tokens are input, output and cache creation; text that was already cached and only re-read is left out, as in By tool.

Assumed, not documented by Anthropic: a session starts at the first message, rounded down to the hour, and lasts five hours; whether cache reads count towards limits in the same way.

## By tool

Shown when OpenCode's database has recent replies, or once there's enough to estimate shares from.

- OpenCode rows come from `~/.local/share/opencode/opencode.db`, opened read-only. The query reads only provider, model, time and token counts from `session_message`. The layout is undocumented; if it changes, OpenCode is left out rather than shown wrongly.
- The Claude Code row comes from its logs, leaving out entries whose `entrypoint` is `opencode`, because OpenCode's `claude-agent` provider runs Claude Code behind the scenes and would be counted twice. On 23 December 2026 both records of those replies agreed exactly.
- Figures are new tokens: input, output, reasoning and cache writes, but not cache reads.
- Hours are the smallest unit, so a reset partway through an hour is rounded.
- It covers one Mac and about 30 days, which is how long Claude Code keeps its logs.

### Estimating shares of the limit

Claude reports whole percentages for the whole plan, and how tokens become percentages isn't published. `LimitSplit` estimates it:

1. Each Claude reply in the logs is weighed by its API price, from the [pricing page](https://platform.claude.com/docs/en/about-claude/pricing) as of 23 December 2026. Only the ratios matter. New models need adding to `LimitSplit.cost`; unknown Claude families count as nothing.
2. Over the last five weeks, it finds the stretch where the weekly figure rose at least 5 points with the most Claude Code work per point. Chat during a stretch only makes it look like less work per point, so the best stretch is the one with the least chat.
3. That gives the work in one point, and so each tool's points. The rest is "Chats, other devices".

On 23 December 2026, each of 7 rises matched the estimate to within 1 point. That's one afternoon on one Mac and a Pro plan. In the tests' invented weeks, where the truth is known, it lands within 2 to 4 points.

It goes wrong when chat always runs alongside Claude Code (Claude Code's share comes out too high), when limits don't follow API prices, or when Anthropic changes the limits. The leftover is hidden for weeks that began before the oldest log.

## History and forecast

- A reading is stored when the weekly figure changes, otherwise once an hour. Reset times are rounded to 10 minutes, so small differences between reports don't split a week in two.
- Per-day figures are differences between readings. Gaps of 3 to 24 hours that cross midnight are spread evenly ("about"). Longer gaps aren't assigned to a day ("at least" or "not recorded").
- The forecast is the average rate since the reset, shown after 12 hours.
- The early run-out alert needs at least a day of the week gone, 25% used, and 100% forecast at least 12 hours before the reset.
- Comparisons need a reading from the previous week close to the same point.

## Signing

The build script signs with an Apple Development certificate if it finds one, or whatever `SIGN_IDENTITY` names. Otherwise it signs ad-hoc, which is enough to run on the Mac that built it. The app isn't notarised.

## Known gaps

- Refresh on wake and launch at login haven't been checked by hand.
- The look on macOS 13 to 15 is untested; those versions use a different background material.
- The usage report is text written for people. If its wording changes, `ClaudeCodeProvider.parse` needs updating.
- Claude Code is only found in the usual install folders.
- It uses about 30 MB of memory after opening the popover, more after Settings.
