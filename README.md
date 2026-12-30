<img src="docs/icon.png" width="96" alt="Trundle's icon: a green tortoise whose shell is half full">

# Trundle

Slow and steady: a small macOS menu bar app that shows how much of your Claude limits you've used, and whether you're on pace to run out before the week resets.

<img src="docs/screenshot.png" width="294" alt="Trundle's popover: session and weekly bars, a forecast for the end of the week, and a chart of the week so far against an even pace">

## What it does

- **Menu bar:** your session (`S`) and weekly (`W`) usage. The tortoise's shell fills up as you use the week's limit, and everything turns red at a level you choose. You can show tokens instead of percentages.
- **Forecast:** "On track to finish the week at about 75%", or when you'd reach 100%.
- **Weekly chart:** the week so far against an even pace, or day by day, with earlier weeks to look back on.
- **By tool:** an estimate of how much of your limit went on Claude Code and how much on chats and other devices. If you use [OpenCode](https://opencode.ai), it's split out too, along with other models such as DeepSeek.
- **Optional alerts:** when a limit is nearly used up, when a used-up session resets, and when the week may run out early.

There's no account to set up and no key to paste. Trundle asks Claude Code, which you're already signed in to. It has no analytics, and your history stays on your Mac.

## Install

You need:

- a Mac with macOS 13 or later (so far tested only on macOS 27.2)
- [Claude Code](https://code.claude.com/docs/en/setup), signed in to a Pro or Max plan
- Apple's Command Line Tools: open Terminal and run `xcode-select --install`

Then paste this into Terminal:

```sh
git clone https://github.com/Dimuha1989/Trundle.git
cd Trundle
scripts/build-app.sh
cp -R build/Trundle.app /Applications/
open /Applications/Trundle.app
```

There's no ready-made download, because Apple requires a paid developer account for apps that open without warnings.

To start it automatically, turn on **Launch at login** in Trundle's settings.

## Questions

**Does it use up my limit?** No. It runs Claude Code's own usage report (`claude -p "/usage"`) every few minutes, which sends no message to Claude.

**Does it include claude.ai chat?** Yes, the percentages are for your whole plan.

**Can it separate chats from Claude Code?** It can estimate it. Claude only reports one figure for the whole plan, so Trundle compares when that figure rises with when Claude Code was working on your Mac. The By tool view appears once your weekly figure has risen about 5 points with Claude Code at work, and gets steadier over time. If you usually chat while Claude Code is working, it will credit some of that chat to Claude Code. "Chats, other devices" is everything your Mac can't see, including Claude Code on another computer.

**Why is the chart empty?** Claude only reports the current figure, so Trundle builds its own history from the day you install it. Days it missed say "not recorded".

**How does the forecast work?** It assumes you'll carry on at your average rate since the weekly reset. It appears 12 hours into the week and settles down as the week goes on.

**Why does the menu bar show "–"?** Trundle can't get your percentages from Claude Code. Usually Claude Code has been signed out, which happens from time to time, and it has its own sign-in, separate from the Claude app. Click the tortoise, then **Sign In…**. If you're signed in and it still doesn't work, a Claude Code update may have changed its report; please open an issue.

**Can it show tokens instead?** Yes: Settings > Menu bar > **Tokens**. These are new tokens Claude used on this Mac, so chats and other devices aren't included.

**Where is my data?** History is in `~/Library/Application Support/Trundle/history.jsonl`: times and percentages for the last 26 weeks, nothing else. The By tool view takes token counts from Claude Code's and OpenCode's own records on your Mac. Those records also hold your conversations; Trundle picks out only the counts, keeps no copy and sends nothing anywhere.

**How do I remove it?** Turn off **Launch at login**, quit Trundle, then delete it from Applications along with the `Trundle` folder above.

## For developers

How it works, tests and known gaps are in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## About

Built with [Claude Code](https://code.claude.com). Released under the [MIT licence](LICENSE).

Trundle is an independent project. It isn't made, endorsed or supported by Anthropic. Claude and Claude Code are Anthropic's trademarks.
