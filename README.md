<div align="center">

<img src="assets/app-icon.svg" width="128" height="128" alt="Fluff icon">

# Fluff

**See how healthy your Mac's disk is, what is filling it, and what you can safely get back.**

It recommends and explains. You approve every cleanup.

[![Latest release](https://img.shields.io/github/v/release/token-laundry/fluff)](https://github.com/token-laundry/fluff/releases/latest)
[![CI](https://github.com/token-laundry/fluff/actions/workflows/ci.yml/badge.svg)](https://github.com/token-laundry/fluff/actions/workflows/ci.yml)
[![License](https://img.shields.io/github/license/token-laundry/fluff)](LICENSE)

[Download](https://github.com/token-laundry/fluff/releases/latest) · [Install guide](docs/install.md) · [How it stays safe](#how-it-stays-safe) · [Add a rule](#contribute-a-rule)

<a href="docs/images/overview-light.png"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.png"><img src="docs/images/overview-light.png" alt="The Overview screen: disk state, free space, a forecast, what can be reclaimed and what grew most this week"></picture></a>

</div>

Native macOS app, free and open source. macOS 14 or newer, Apple silicon or Intel. No account, no network, no admin password.

> [!NOTE]
> Fluff is young. The app is signed ad hoc and not notarized by Apple, so a downloaded copy needs [one extra step](#install) on first launch. Expect rough edges, and keep a backup.

## A quick look

| Clean up | Explore |
|:--:|:--:|
| <a href="docs/images/cleanup-light.png"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/cleanup-dark.png"><img src="docs/images/cleanup-light.png" alt="The Clean up screen with findings grouped into Safe and Review"></picture></a> | <a href="docs/images/explore-light.png"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/explore-dark.png"><img src="docs/images/explore-light.png" alt="The Explore screen: a treemap of the home folder next to a list sorted by size"></picture></a> |
| Findings in two tiers, each with a reason and the exact paths. | Your home folder as a treemap, coloured to match the list. |

| Files | History |
|:--:|:--:|
| <a href="docs/images/files-light.png"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/files-dark.png"><img src="docs/images/files-light.png" alt="The Files screen: groups of duplicate files with the copies to remove ticked"></picture></a> | <a href="docs/images/history-light.png"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/history-dark.png"><img src="docs/images/history-light.png" alt="The History screen: free space over time and a log of every cleanup"></picture></a> |
| Your own large, old and duplicate files. You pick, nothing is selected for you. | Free space over time and every action, with Put Back. |

## What you get

- **A plain answer about your disk.** Healthy, Tight or Critical, with free space, a forecast of when it fills up, what grew most this week, and the SMART status of the internal disk.
- **Findings you can understand.** A scan matches your home folder against a catalog of rules: build and package caches, AI model weights, container data, browser and app caches, old installers, leftovers of removed apps, and build output and dependencies of projects you have not touched for a while (`node_modules`, `.build`, `target`, `Pods` and more), along with git worktrees left behind. Every finding says why it is there, how it comes back, and the exact paths or command that would run.
- **Two honest tiers.** Safe holds nothing of yours and comes back by itself the next time it is needed, which can mean a download. Review costs you something: a long download or rebuild, a setup step, or files you may still want.
- **A map of the rest.** Explore shows the home folder as a treemap next to an outline sorted by size.
- **Your own big files.** Files lists large and old files that no rule covers, and finds duplicates by content. Nothing there is recommended or ticked for you. Keep Newest and Keep Oldest tick the other copies, and one copy of every group always stays.
- **A record of everything.** History keeps free space over time and a log of every action, with Put Back for what went to the Trash.
- **A gauge in the menu bar**, and a notification when the disk gets tight or is on course to fill up soon, if you want one.
- **The same thing in a terminal**, as `fluff`.

## What it will not do

- Delete anything without your click on a sheet that lists the exact items.
- Ask for an admin password, install a helper or run anything as root.
- Use the network, with one exception you turn on yourself: "Check for new versions" in Settings asks GitHub once a day which version is the newest. It is off by default and installs nothing. No analytics, no telemetry.
- Clean on a schedule, "optimize" memory, or show alarming counters.

## Install

The full guide, with first launch, Full Disk Access and uninstall, is [docs/install.md](docs/install.md).

### Download

1. Get `Fluff-X.Y.Z.dmg` from the [latest release](https://github.com/token-laundry/fluff/releases/latest) and drag the app to Applications.
2. Open it once. macOS blocks it because the app is not notarized.
3. Allow it under System Settings > Privacy & Security > Open Anyway, or run:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Fluff.app
   ```

To check that the download was built by this repository's release workflow:

```bash
gh attestation verify Fluff-X.Y.Z.dmg --repo token-laundry/fluff
```

### Build from source

Needs Xcode 16 or newer and [XcodeGen](https://github.com/yonaskolb/XcodeGen). A local build opens without a Gatekeeper prompt.

```bash
git clone https://github.com/token-laundry/fluff.git
cd fluff
make install   # the app to /Applications, fluff to ~/.local/bin, its rules to ~/.local/share/fluff
```

### Homebrew

```bash
brew install --cask token-laundry/tap/fluff
```

The cask removes the quarantine attribute so the app can start, and prints why. The `fluff` CLI is not part of the cask: take it from the release page or build from source.

## First scan

1. Open Fluff. Onboarding explains what the app does and offers Full Disk Access. That is optional: without it the app works and tells you which folders it skipped.
2. Start the first scan on the last onboarding step, or with Scan in the toolbar. A scan only reads.
3. Overview shows the state of the disk and how much the Safe and Review tiers hold.
4. Clean up lists the findings. Expand a row to see why it is there and what would run. Tick what you want gone and click the review button.
5. The sheet lists every path and command. Nothing has been removed until you click the run button on that sheet.

Because the signature is ad hoc, macOS forgets the Full Disk Access grant after every update. Turn it on again once per version, see [docs/install.md](docs/install.md#full-disk-access).

## Command line

```bash
fluff status                    # disk health: state, free space, forecast, SMART status
fluff scan                      # what the rules found, with tier and size
fluff scan --full               # the same over the whole home folder
fluff rules                     # the rule catalog
fluff clean                     # print the plan for the pre-selected findings, change nothing
fluff clean --rule <id> --yes   # carry out the plan for the named rules
fluff clean --full --rule <id>  # scan the whole home folder first, for project rules such as node.modules
fluff record                    # note today's sample in the history, as the app does daily
fluff large-files               # your own large files that no rule covers, lists only
fluff large-files --min-age 365 # only those not modified for a year
fluff duplicates                # files with identical content, lists only
```

- `status`, `scan`, `rules`, `clean`, `large-files` and `duplicates` take `--json`.
- `large-files` and `duplicates` scan the whole home folder and remove nothing. `--min-size 2GB` sets the smallest file, `fluff --help` shows the defaults. `duplicates` reads file contents, so it takes a while, and the space it names is an upper bound: copies that share their blocks on disk free less.
- `clean` changes nothing without `--yes`. Without `--rule` the plan holds only what a scan pre-selects, which is the Safe tier.
- `--dry-run` runs every safety check and changes nothing.
- A plan that loses data for good needs `--accept-data-loss` on top of `--yes`.
- Exit codes: 0 ok, 1 error, 2 refused by the guard.

## Ask an AI assistant

An AI assistant on your Mac can ask Fluff what the disk holds, so you can ask "why is my disk full?" in plain words. The app carries everything it needs, there is nothing else to install.

Open Settings in Fluff and find **AI assistants**:

- **Claude Code**: click Copy Command, paste it into Terminal, and start a new session. The command registers Fluff for every project on your Mac, not only the folder you run it in.
- **Other assistants** that speak the Model Context Protocol: click Copy Entry and paste it into the `mcpServers` part of their settings file.

Then ask in plain words, for example:

- Why is my disk full?
- What grew this month?
- What can I safely clean up?

Fluff also offers these as ready-made requests. Claude Code shows them as commands, type `/mcp__fluff__` to pick one:

| Command | What you get |
|---|---|
| `/mcp__fluff__why_full` | What fills the disk, what has been growing, and how much could come back |
| `/mcp__fluff__what_grew` | What has taken more space lately, and at what pace |
| `/mcp__fluff__safe_cleanup` | A cleanup plan for the safe tier, with every path and command |
| `/mcp__fluff__explain_rule` | One cleanup rule in full: give it a rule id or a few words |

How it works:

- The assistant starts `fluff mcp` itself and talks to it over standard input and output. No network port is opened and nothing runs in the background.
- It can read disk health, scan results and the rule catalog, and describe a cleanup plan.
- It cannot remove anything. A plan names the command you run yourself, or you carry it out in the app.
- Fluff sends nothing anywhere, but what the assistant reads goes wherever that assistant runs. With a cloud model, folder names and paths from your home folder leave your Mac. Use a local model if that matters to you.

## How it stays safe

- Nothing is removed without an explicit click on a sheet that lists exact paths, commands and sizes. That sheet holds the only destructive button in the app.
- Safe findings are pre-selected. Review findings never are. Findings that lose data for good carry a warning, and the sheet keeps its button disabled until you tick "I understand this cannot be undone".
- Review items go to the Trash or through the owning tool's own command, so most can be put back.
- A stale git worktree is removed by git itself, with `git worktree remove` and never `--force`. Git refuses a worktree with uncommitted or untracked files, and Fluff leaves it alone. The branch and its commits stay in the repository.
- Files in a protected place show as View only on the Files screen: you can look at them, Fluff will not move them.
- A guard checks every action right before it runs: a path must be inside your home folder and inside a root the rule declares, symlinks are not followed, and the item must be the one the scan saw. A command rule runs the owning tool exactly as the sheet shows it, and that tool decides what it removes. `~/Documents`, `~/Desktop`, `~/Pictures`, `~/.ssh`, `~/.gnupg`, Keychains, Mail, Messages, cloud-synced folders, Fluff's own log and settings, `.git` folders and anything git tracks are refused whatever a rule says.
- If the rule catalog or the ignore list cannot be read, cleanup refuses to run.
- Every action is written to `~/Library/Logs/Fluff/actions.jsonl`.
- "Never suggest this" on a finding adds its rule to `~/Library/Application Support/Fluff/ignore.json`.

The full model is in [docs/design.md](docs/design.md), section 7.

## Contribute a rule

A rule is one JSON file. No Swift is needed for a rule that matches fixed paths.

1. Open an issue that says what the rule would remove and how it comes back.
2. Add `Sources/FluffKit/Resources/rules/<id>.json`. The file name must be the rule id. `fluff rules --json` shows every existing rule, and [docs/design.md](docs/design.md), section 8, describes the format.

   ```json
   {
     "id": "example.cache",
     "name": "Example cache",
     "category": "apps",
     "tier": "safe",
     "detect": { "kind": "paths", "paths": ["~/Library/Caches/com.example.app"] },
     "remove": { "kind": "delete" },
     "why": "Downloaded files the app keeps for speed. It fetches them again when needed.",
     "restore": "Automatic. The first start after cleanup is slower."
   }
   ```

3. Pick the tier honestly. Safe only when the data holds no user state and comes back by itself when it is next needed. Review when getting it back takes a long download or rebuild, a setup step or a decision, with removal by `trash` or the owning tool's command. A Safe rule does not run a command that removes more than the folder it names. If something is gone for good, add a `dataLoss` sentence that says what.
4. Verify the path on a real Mac. Do not add a path from memory.
5. Add a fixture test for a match and for a non-match in `Tests/FluffKitTests`, next to the existing catalog tests. Tests only ever touch a temporary directory they created.
6. `swift test` validates the whole catalog. One invalid file fails it.
7. Open a PR with a conventional title such as `feat(rules): add the Example cache rule`. A rule that starts removing something it did not remove before says so in the PR description.

Working agreement and hard rules for all contributions: [CLAUDE.md](CLAUDE.md).

## Docs

- [Install, first launch, Full Disk Access, uninstall](docs/install.md)
- [Design](docs/design.md)
- [Branching, commits and releases](docs/releasing.md)
- [Manual test checklist](docs/manual-test.md)
- [Homebrew tap](packaging/homebrew/README.md)

## License

Apache-2.0, see [LICENSE](LICENSE) and [NOTICE](NOTICE). Part of [Token Laundry](https://github.com/token-laundry).
