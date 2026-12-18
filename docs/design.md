# Fluff: design

Status: accepted, 2026-12-10. Changes go through a PR that updates this file.
Working name: **Fluff** (repo `token-laundry/fluff`, CLI `fluff`, bundle id `dev.tokenlaundry.fluff`)

## TL;DR

- A native macOS app that answers three questions: how healthy is my disk, what is eating it, what can I safely get back.
- It never deletes on its own. It recommends, explains, and the user approves every cleanup.
- Swift 6 + SwiftUI, macOS 14+, zero third-party dependencies, Apache-2.0.
- No App Store and no Apple Developer account needed to build, run, or ship v0. A $99/yr Developer ID only buys a smoother install for strangers and can be added later without code changes.
- The market is crowded with cleaners. The gap is a health-first tool with an auditable rule catalog that knows about AI and dev tooling bloat.

## 1. Problem

AI tooling and dev tooling fill disks silently: VM images, model weights, build caches, container layers, updater leftovers. macOS shows "System Data: 180 GB" and nothing actionable. Paid cleaners solve it with a big "Clean" button that users rightly distrust.

Measured on one developer Mac (460 GB disk, 72 GB free) in December 2026:

| Path | Size | Covered by typical cleaners |
|---|---|---|
| `~/Library/Containers/com.docker.docker` | 73 GB | partly (needs `docker` CLI, not `rm`) |
| `~/Library/Application Support/com.apple.wallpaper` | 56 GB | no (aerial wallpaper videos) |
| `~/Library/Application Support/Claude` | 15 GB | no |
| `~/Library/Caches/go-build` | 14 GB | yes |
| `~/go/pkg` | 12 GB | sometimes |
| `~/Library/Application Support/Google` + `Caches/Google` | 17 GB | partly |
| `~/Downloads` | 9 GB | no |
| `~/Library/Caches/com.spotify.client` | 6.4 GB | yes |
| `~/.npm`, `~/.cache`, Homebrew cache, DerivedData | ~9 GB | yes |

Roughly 200 GB of 390 GB used is in places a user never sees. About 40 GB is zero-risk, the rest needs a human decision. That split is the product.

## 2. Market

### Open source

| Project | Stars | License | Stack | What it is | Gap |
|---|---|---|---|---|---|
| [Mole](https://github.com/tw93/Mole) | 77.8k | GPL-3.0 | Shell core, native apps | The dominant one. clean, uninstall, analyze, purge, optimize, `--dry-run`, whitelist | Cleaner-first. `clean` and `purge` delete permanently. No trend or forecast. GPL |
| [Pearcleaner](https://github.com/alienator88/Pearcleaner) | 15.3k | source-available (not OSI) | Swift | App uninstaller with leftover search | Not a disk health tool |
| [PureMac](https://github.com/momenbasel/PureMac) | 8.4k | MIT | SwiftUI | CleanMyMac clone, scheduled auto-clean | Auto-clean is the opposite of approve-first |
| [Mac Sai](https://github.com/iliyami/MacSai) | 2.3k | BSD-3 | Swift 6, SwiftUI | Cleaner + optimizer + malware scanner, notarized | Kitchen sink |
| [ClearDisk](https://github.com/bysiber/cleardisk) | 0.8k | MIT | Swift | Menu bar dev cache cleaner, knows Ollama and HuggingFace, unsigned | Closest in spirit and further along than it looks: 79 caches, risk levels, per-cache descriptions, 90-day forecast, notifications, Sparkle updates. No whole-disk explorer, rules live in code, dev caches only |
| [Harbofly](https://github.com/carloshpdoc/Harbofly) | <100 | GPL-3.0 | Swift | Menu bar + CLI, dev caches and LLM weights, Trash-first | Very early |
| dust, gdu, dua-cli | 6k to 13k | MIT/Apache | Rust/Go | Terminal disk usage analyzers | No recommendations, no macOS knowledge |

### Paid

CleanMyMac (subscription), DaisyDisk (one-time, the best visual explorer), plus a wave of 2026 App Store apps aimed at dev and LLM caches (SpaceWise, Dev Disk Hygiene, DevPowerCleanup, Yokoi). The wave confirms the problem is real and that the App Store sandbox limits what those apps can reach.

### Practices worth copying

- Dry-run and preview before anything is removed (Mole, dehoard).
- Trash-first for anything not trivially regenerable (Harbofly, Mole `analyze`).
- Staleness heuristics: artifacts of projects touched in the last 7 days are unselected (Mole `purge`).
- Refuse when the allowlist cannot be read, instead of running without it (Mole).
- Use the owning tool's own command when one exists (`docker system prune`, `go clean -cache`) instead of `rm`.
- Count APFS clones and hard links once.

### Positioning

Honest note: if all you want is free cleanup today, `brew install mole` does it. Fluff is worth building only for what the others do not do:

1. **Health plus the whole disk.** State, trend, forecast, top growers, SMART status, and a whole-disk treemap in the same app as the recommendations. ClearDisk has the forecast but no explorer, DaisyDisk has the explorer but no idea what is safe.
2. **Rules as reviewable data.** Each rule is one small JSON file saying what, why it is safe, how it comes back, and how it is removed. A PR adds a rule, no Swift needed.
3. **Beyond dev caches.** Model weights, container data, updater leftovers, aerial wallpapers, app caches, leftovers of removed apps. The Claude desktop VM image is covered, session transcripts are planned, see the catalog in section 8.
4. **Approve-only, explained.** No scheduled auto-clean, no pre-ticked risky items, no fake urgency, full action log.

### Feature decisions against the alternatives

| Feature seen elsewhere | Decision | Why |
|---|---|---|
| Cache categories for design apps, cloud drives, browsers (Mole) | v1 | Only more rule files |
| Whole-disk treemap (Mole, DaisyDisk) | v1 | The most visible feature in the category |
| Orphan finder: leftovers of apps no longer installed (PureMac, Mole) | v1 | Directly disk space, Review tier |
| SMART status | v1 | "Disk health" should include the physical disk |
| Trashed vs actually reclaimed (ClearDisk), restore from history (Mac Sai) | v1 | Honest numbers, cheap with the action log |
| Full app uninstaller | v1.1 | Reuses the orphan matcher |
| Large and old files, exact duplicate finder (most cleaners) | Yes, as lists only | People expect them from a disk tool and the full scan already holds the candidates. Manual tier: nothing is recommended or preselected, removal is a manual pick through the Trash, and the guard still refuses user data folders, so files there are view only |
| Similar images, duplicates inside the Photos library | No | Needs content analysis and a library Fluff must not touch |
| Software update checker, CPU/GPU/temperature status, iPhone and Bluetooth | No | Different products. Stats (MIT) covers monitoring |
| Optimize / maintenance tasks | No | Needs admin, benefit cannot be shown |
| Cookies, browsing history | No | Privacy feature, frees megabytes, logs the user out |
| File shredding, free space wiping | No | Ineffective on SSD with APFS |

## 3. Principles

1. Nothing is deleted without an explicit click on a screen that lists exact paths and sizes.
2. No network, except one optional GitHub Releases version check. It is off by default, so the app makes no network request at all until the person turns it on.
3. No root, no privileged helper, no kernel or system extension. User-domain only.
4. Zero third-party dependencies. An app with Full Disk Access should be small enough to audit.
5. When unsure, show and do not recommend.

## 4. Decisions

| Topic | Decision | Why |
|---|---|---|
| Language/UI | Swift 6, SwiftUI, AppKit only where SwiftUI falls short | Native file APIs, Trash, TCC, menu bar. Tauri/Electron would ship a 100 MB+ runtime in a disk-space tool and still need native code for scanning |
| Min OS | macOS 14, arm64 + x86_64 | Observation, MenuBarExtra, Swift Charts, SMAppService all available |
| Layout | SwiftPM package `FluffKit` (core) + `fluff` (CLI) + app target generated by XcodeGen from `project.yml` | Core is testable without UI, no `.xcodeproj` merge conflicts, agent friendly |
| Sandbox | Off. Hardened runtime on | Sandbox cannot read `~/Library` of other apps |
| Permissions | Works without Full Disk Access, asks for it in onboarding, shows what is hidden without it | Degrades instead of blocking |
| Dependencies | None | Principle 4 |
| Rule format | JSON, one file per rule, bundled, validated in CI | No YAML parser dependency |
| Storage | `~/Library/Application Support/Fluff/`: `history.jsonl`, `settings.json`, `ignore.json`, `background.json` (when the daily quick scan last ran and which notifications were already sent). Log in `~/Library/Logs/Fluff/actions.jsonl` | Plain files, no database |
| Updates | Version check against GitHub Releases, link to the release page. Off by default, switch in Settings (`versionCheckEnabled`). Once a day, an hour after a failed try, from the background loop (`VersionCheck` in `FluffKit/Support`). One GET to `api.github.com/repos/token-laundry/fluff/releases/latest` with no cookie and no identifier. A release counts only when it is not a draft or pre-release, its tag is a plain version and it already holds a disk image, since the page appears before the build uploads the files. The link is built from the version, never read from the reply. The notice shows in Settings and in the menu bar popover. Nothing is downloaded or installed: the build is signed ad hoc, so a self-update could not check who built the file and would lose the Full Disk Access grant anyway. No Sparkle | Fewer moving parts. `brew upgrade` covers installing. Revisit with a Developer ID |
| Releases | Built and published by GitHub Actions from `main`, see [releasing.md](releasing.md) | No release is ever built on a laptop |
| Icon | A disk usage gauge with a puff of fluff in the middle: the ring is the same shape as in the menu bar | One mark for the app and the live indicator |
| License | Apache-2.0 with a `NOTICE` file | The Token Laundry default. No code is copied from GPL projects |
| Telemetry | None, ever | |

## 5. Distribution without the App Store

No Apple license is required. The App Store is not an option anyway, since its sandbox forbids what this app does.

| Route | Cost | User experience |
|---|---|---|
| **Build from source** (`make install`) | 0 | No Gatekeeper prompt at all. Locally built apps carry no quarantine flag |
| **Ad-hoc signed zip/dmg on GitHub Releases** | 0 | First launch is blocked. User opens System Settings > Privacy & Security > Open Anyway, or runs `xattr -dr com.apple.quarantine /Applications/Fluff.app`. Since macOS 15 the old right-click > Open shortcut is gone |
| **Own Homebrew tap** (`token-laundry/homebrew-tap`) | 0 | `brew install --cask token-laundry/tap/fluff`. The cask strips quarantine in `postflight_steps` and says so in its caveats. See `packaging/homebrew/README.md` |
| Official homebrew-cask | needs Developer ID | Casks that fail Gatekeeper are deprecated, disabled and then removed from the main repo, and `--no-quarantine` no longer exists (checked against Homebrew 7.0.19) |
| **Developer ID + notarization** | $99/yr | Double-click works. Eligible for official homebrew-cask |

Known cost of the free route: an ad-hoc signature has no stable identity, so macOS forgets the Full Disk Access grant after every update. The user re-toggles it once per release. A Developer ID fixes that.

**Decision:** v0.x ships source build + ad-hoc release + own tap. Buy a Developer ID when the app is announced to people outside the org. The only change is one CI step (`codesign` identity + `notarytool`).

## 6. Health model

No invented score. Three states from free space, plus a forecast.

| State | Rule |
|---|---|
| Healthy | free >= 20% and >= 50 GB |
| Tight | free < 20% or < 50 GB |
| Critical | free < 10% or < 20 GB (macOS upgrades and APFS snapshots start failing around here) |

Shown next to it:

- **Free now** and **free after cleanup**, split into Safe and Review.
- **Purgeable** space macOS will release itself (`volumeAvailableCapacityForImportantUsage` minus `volumeAvailableCapacity`) and local Time Machine snapshots. Informational in v1.
- **Forecast**: linear fit over the last 14 daily samples. "Full in ~N days", hidden when the trend is flat or history is under 7 days.
- **Top growers**: rule categories and folders that grew most in 7 days.
- **Trends**: per rule over the last 30 days of history: how much it grew and in how many of the steps between samples it went up. Growth in at least three steps and in three of four steps counts as steady, which tells a habit (a build cache) from one large download. Shown on the Overview as "Over the last month" and in `status --json` as `trends`.
- **Largest outside the rules**: the largest files and folders of the last scan that no rule matched, named up to three levels below the home folder. A folder that holds a rule match is opened further so only its unmatched parts are listed. It reads the scan result only, and a row opens the item in Explore. Nothing is recommended for removal here.
- **Physical disk**: SMART status of the internal disk as reported by `diskutil info` (Verified / Failing / Not supported), no admin rights. A Failing status overrides the state with a "back up now" banner. Wear level details are out of scope for v1.

## 7. Safety model

### Tiers

| Tier | Meaning | Default selection | Removal |
|---|---|---|---|
| **Safe** | Regenerates by itself, no user state. Caches, build output, updater leftovers, logs | Pre-selected | Permanent (owner tool's command if one exists) |
| **Review** | Comes back with a cost: re-download, rebuild, re-pull. Models, images, stale `node_modules`, simulators, old installers, aerial videos, stale git worktrees | Not selected | Trash, or owner tool's command (`git worktree remove` for a worktree) |
| **Manual** | User data. Large and old files, duplicate files | Never recommended and never preselected. Picked by the user in Explore or in the Files lists, see section 10 | Trash |

Every item shows: size, last used, why it is in this tier, how it comes back, exact path or command.

### Rules that lose data

Some Review rules remove data that cannot be brought back by a download or a rebuild, for example the contents of Docker volumes. Such a rule carries a `dataLoss` sentence that says what is gone for good. The rules stay available, and the user is told exactly what is lost before approving.

- A rule with `dataLoss` must be tier Review and its removal may not have a `delete` fallback. The validator refuses the catalog otherwise.
- Its finding is never pre-selected, whatever the caller asks for. `Finding.dataLoss` carries the text to the app and the CLI.
- The field is for loss that happens when the cleanup runs. A rule that moves items to the Trash does not set it, even when the item cannot be recreated (Xcode archives, JetBrains local history): the items can be put back until the Trash is emptied, and emptying it is the `system.trash` rule, which does set it.
- Clean up list: a row with `dataLoss` carries a visible warning label.
- Confirmation sheet: each such action shows its `dataLoss` text next to it. The destructive button stays disabled until a separate checkbox "I understand this cannot be undone" is ticked. The checkbox appears only when the plan contains such an action.
- CLI `clean`: prints the text in the plan and needs `--accept-data-loss` in addition to `--yes`. `--yes` alone refuses a plan with such an action.
- Stale git worktrees are such a rule. `git worktree remove` deletes the ignored files of the worktree for good (build output, but also an ignored `.env`), and commits made on a detached `HEAD` there become unreachable. The branch and its commits stay in the repository, and git refuses a worktree with modified or untracked files. Where the scan could tell, each worktree carries a note (`Item.note`) that says whether it holds ignored files and whether its detached `HEAD` is on no branch or tag. The list, the sheet and the CLI plan show the note next to the path. The note is a hint from scan time, the `dataLoss` text applies to every worktree either way.

The model and the validator are in place. The list label, the sheet and the CLI flag are built on `Finding.dataLoss` and are the contract for that work.

### Hard guarantees in the delete engine

- Target's resolved real path must be inside the user's home and inside a root declared by the rule. Symlinks are never followed.
- Hard denylist that no rule can override: `~/.ssh`, `~/.gnupg`, Keychains, `~/Documents`, `~/Desktop`, `~/Pictures`, Mail, Messages, any `.git` directory (and, for every removal kind but `git-worktree`, any directory that holds a `.git` entry), cloud-synced folders (`~/Library/CloudStorage`, `Mobile Documents`, `~/Dropbox`, `~/Google Drive`, `~/OneDrive`, `~/iCloud Drive`), anything git-tracked. The guard and rule validation read this list from one place (`GuardDenylist.userData`), so a rule the guard would refuse does not pass validation. Fluff's own action log and settings (`GuardDenylist.ownData`) are refused by the guard and left out by the matcher, so a rule over `~/Library/Logs/*` cannot remove the record History reads.
- Identity is the inode the scan recorded. The device is not compared: the scan model carries no device, and a false match would need another volume mounted over an ancestor of the item after the scan, holding an entry with the same inode number at the same path. Delete re-checks the inode through directory descriptors while it removes, Trash re-checks it right before the move.
- A command rule runs the owning tool with a fixed argument list. The guard checks that list and nothing else, so the tool decides what it removes. A Safe rule therefore uses a command only when the command removes no more than the folder the rule names, and the sheet says so when a plan holds a command.
- One removal kind runs a tool with arguments that are not fixed: `git-worktree`. Its rule file holds no argument at all. The plan carries only the worktree's path and scan inode, and the delete engine builds the list `git -c core.fsmonitor=false -C <main repository> worktree remove -- <worktree>` from two paths the guard verified right before (`GitWorktreeCommands.removeArguments` in `FluffKit/Clean`). There is no `--force` anywhere in the code, so git itself refuses a worktree with modified or untracked files and a locked one. Fluff never deletes or trashes the folder: when git refuses, the action is reported as failed with a plain message and nothing is removed. Git is found through the fixed list of `GitLsFilesCheck` and runs with its fixed environment, which leaves the user's global git configuration out. Git runs without the user's configuration, with one exception: the path of the user's own ignore file (`core.excludesFile` in `~/.gitconfig` or `~/.config/git/config`, else `~/.config/git/ignore`) is read as text by `GitUserExcludes` and passed as `-c core.excludesFile=<path>` to the question about ignored files and to the removal. Without it a globally ignored file such as `.DS_Store` counts as untracked and git refuses a worktree that is clean in the terminal. With it those files count as ignored files: the finding says so, and the removal deletes them. Includes in the configuration are not followed.
- The guard allows a `git-worktree` action only in this exact shape (`Guard.checkWorktree`), and refuses when any part cannot be verified: the target is a directory inside home, not on the denylist, not reached through a symlink and not a symlink, with the inode the scan saw. Its `.git` entry is a regular file whose one line is `gitdir: <main>/.git/worktrees/<name>`, where that record exists and `<main>/.git` is a real directory (a submodule points into `.git/modules` and is refused). The main repository lies inside home and not on the denylist. Nothing else below the worktree is called `.git`, so no submodule and no ignored clone goes with it. No enclosing repository tracks the folder. `git worktree list --porcelain` of the main repository starts with that repository, lists the worktree, not as the main worktree and not as `locked`. The rule itself must be the complete shape: detect and removal both `git-worktree`, no fallback, no command, tier Review, a `dataLoss` text.
- This is the only path that may act on a directory with a `.git` entry, and only through git. For `delete` and `trash` the refusals for "holds a `.git` entry" and "tracked by git" are unchanged, a `git-worktree` rule is refused by the path check, and no other rule can use the `git-worktree` method. The validator refuses a catalog that combines the kind with anything else: another removal kind, a fallback, a `command`, any other detect field, a tier other than Review, a missing `dataLoss`.
- The item is re-checked right before deletion: it must be the same inode the scan saw and still lie inside a root of its rule. Age and size conditions of the rule are not evaluated again, so the app does not plan or run from a scan older than a day and asks for a new one. After every run it scans again, so the tree and the remaining findings describe the disk as it is.
- App caches are skipped while the owning app is running, unless the rule says it is safe.
- Dataless (cloud placeholder) files are never read, so a scan never triggers downloads. The duplicate finder, the only part that reads file contents, skips them for the same reason.
- If `ignore.json` or the rule catalog fails to load, cleanup refuses to run.
- Every action is appended to `actions.jsonl` with time, rule id, path, bytes, method, result. A `git-worktree` line holds the worktree path and the git command that was run.
- No `sh -c`. External tools run via `Process` with argument arrays and a fixed executable lookup.

## 8. Rule catalog

```json
{
  "id": "go.build-cache",
  "name": "Go build cache",
  "category": "languages",
  "tier": "safe",
  "detect": { "kind": "paths", "paths": ["~/Library/Caches/go-build"] },
  "remove": { "kind": "command", "command": ["go", "clean", "-cache"], "fallback": "delete" },
  "why": "Compiled package cache. Go rebuilds it on the next build.",
  "restore": "Automatic. First build after cleanup is slower.",
  "minSize": "500MB"
}
```

Detect kinds:

- `paths`: fixed paths and globs under home.
- `artifact`: directory names found during the full scan (`node_modules`, `target`, `.venv`, `.terraform`, `.build`, `build`, `vendor`) with a marker file in the parent (`package.json`, `Cargo.toml`, ...). Stale when the project has no file change in 30 days. Fresh ones are listed but unselected. `names` are plain names and may start with a dot. `markers` are plain file names, or `*` and a suffix that starts with a dot (`*.csproj`) for any file name ending with it; one of them must lie in the same directory as the artifact. The suffix form matches by exact letter case, needs something in front of the suffix and never matches a hidden file. No other glob is accepted, and the validator refuses the catalog otherwise. `staleDays` sets the limit per rule. Optional `subpaths` narrows removal to named directories directly inside the artifact (`providers` inside `.terraform`, `cache` inside `.turbo`), so the rest of it stays: the guard then refuses the artifact itself. Candidates and sizes come from the scan tree. Disk is only asked whether the marker or a `.git` entry exists, with one directory listing for a suffix marker, and for the newest modification time among the project's own files, in a bounded read that skips `.git`, `.DS_Store` and every artifact directory that has its marker next to it. A directory that only shares a name with an artifact (a hand-written `bin` or `build`) counts as the project's own files. A rule gives up to two findings: stale artifacts, and fresh ones that are never preselected. Never matched: a name without its marker in the same directory, anything inside another artifact, inside `~/Library`, `~/Applications`, a protected location or a hidden directory, and anything an enclosing repository tracks or that holds a `.git` entry (a committed `Pods` or `vendor` stays). If git cannot answer, the directory is not matched. Rules may share a name with different markers (`target` for Cargo and Maven, `build` for CMake and Gradle). Each keeps to its own marker. When the markers of several such rules lie in one directory, the rule whose id sorts first reports the artifact and the others do not, so it is counted once (`maven.target` before `rust.target`, `cmake.build` before `gradle.build`). The guard checks the marker again before removal, in the same two forms. `__pycache__` is not covered: it lies in every source folder, mostly without a marker next to it.
- `git-worktree`: linked git worktrees found during the full scan. A directory matches when its `.git` entry is a file whose one line is `gitdir: <main>/.git/worktrees/<name>`, the main repository lies inside home and outside the protected locations, and `git worktree list --porcelain` of that repository lists the directory, not as its main worktree and not as `locked`. A submodule, whose `.git` file points into `.git/modules`, a clone and a main worktree never match. Stale when the worktree's own files have no change in `staleDays` (30 by default), read with the probe of the `artifact` kind: `.git`, `.DS_Store` and artifact directories next to their marker are left out. A rule gives up to two findings, stale and fresh, and neither is ever preselected. Candidates and sizes come from the scan tree, so a worktree below the scan floor is not listed. Left out, as for `artifact`: `~/Library`, `~/Applications`, protected locations and ignored paths. Hidden directories are searched for this kind only, since agent tooling often keeps worktrees in a hidden folder such as `.claude/worktrees` inside a repository; a `.git` directory is never entered. Every other check applies to them unchanged, and artifact rules still leave hidden directories alone. Also never matched: a worktree whose scan tree shows another `.git` entry inside it, one an enclosing repository tracks, one whose main repository is ignored, and any worktree git cannot answer for. Git is asked two more read-only questions per worktree for the note of section 7: `git ls-files --others --ignored --exclude-standard --directory` and, for a detached `HEAD`, `git for-each-ref --contains`. No other detect field is accepted, and the removal must be `git-worktree`.
- `downloads`: files directly in `~/Downloads` matching `extensions` (letter case ignored) and at least `minAgeDays` old, 30 by default. Age is the later of the modification time and the time the file was added to the folder. Subfolders are not looked at. The bundled installer rule covers `.dmg`, `.pkg`, `.mpkg` and `.xip`. Archives such as `.zip` are left out because they are often user data.
- `command`: size comes from a tool (`docker system df --format json`). `sizeField` names the JSON key or the `Label:` line that holds the size, and `filter` selects JSON objects by field values, for example `"sizeField": "Reclaimable", "filter": { "Type": "Build Cache" }`. Without `sizeField` the first size in the output is used. For a tool that lists what it would remove without sizes, `pathField` names the JSON key that holds the paths, at any depth, and the size is what those paths hold on disk; paths outside home are not counted and the tool still does the removing. A missing tool, a non-zero exit or output without a size marks the rule unavailable instead of failing the scan.
- `orphan`: folders in `~/Library/{Application Support,Caches,Containers,Group Containers,Preferences,Logs,Saved Application State,HTTPStorages,WebKit}` named after a bundle id that matches no installed app (Spotlight `kMDItemCFBundleIdentifier` plus a scan of `/Applications` and `~/Applications`). Always Review tier, always Trash, never pre-selected. Skipped: `com.apple.*`, names that are not bundle ids, anything modified in the last 30 days, bundle ids of installed Homebrew formulae and running processes, group containers whose team id or app group belongs to an installed app. An installed app also covers ids that extend its bundle id, ids it extends, and ids that share its first two parts (`com.example.shared` next to `com.example.app`). Helper apps and extensions inside bundles count as installed. When neither Spotlight nor the scan yields a list, or the running processes cannot be listed, nothing is reported.

Remove kinds: `delete` (permanent), `trash`, `command`, `git-worktree`. The last one takes no other field: `"remove": { "kind": "git-worktree" }`. It runs `git worktree remove` for each worktree the rule found, with arguments built by the delete engine, see section 7. It is only valid together with `"detect": { "kind": "git-worktree" }`, tier `review` and a `dataLoss` text.

`dataLoss` is optional: one plain sentence that says what is gone for good when the rule runs, such as `"dataLoss": "Everything stored in the removed volumes is deleted for good, such as the data of local databases."`. When present it must not be empty, the tier must be `review` and `remove.fallback` must not be `delete`. Leave it out when the data comes back by a download or a rebuild, and when the rule removes by `trash`. A `git-worktree` rule must have it. See section 7.

Paths are matched per component with `fnmatch` globs (`*`, `?`, `[...]`); a leading `.` is never matched by a wildcard and `**` is not supported. The catalog loader reads every `*.json` file in `Resources/rules/`, the file name must be `<id>.json`, and one invalid file fails the whole catalog.

`ignore.json` holds `{ "rules": ["<rule id>"], "paths": ["~/..."] }`. An ignored path drops every item that is the path, lies inside it or contains it.

### v1 catalog

What ships. `fluff rules` prints the same list from the catalog itself.

| Category | Safe | Review |
|---|---|---|
| AI | updater caches (`*.ShipIt`), HuggingFace `xet` cache | Ollama models, HuggingFace hub, LM Studio models, Claude desktop VM image (the downloaded image files only, never session data or machine identity) |
| Containers | | Docker build cache, unused images (dangling included, `docker image prune --all`), stopped containers, unused volumes (each separate, via `docker`), Colima and Lima download caches |
| Languages | go-build, `~/go/pkg/mod` (via `go clean -modcache`), npm cache, pnpm store prune, pip, uv cache, cargo registry cache, golangci-lint, SwiftPM cache | stale project folders, each only next to its marker file: `node_modules`, JavaScript framework build output (`.next`, `.nuxt`, `.svelte-kit`, `.angular`, `.parcel-cache`), Turborepo cache (`.turbo/cache` only), Rust and Maven `target`, Python `.venv` and tool caches (`.mypy_cache`, `.pytest_cache`, `.ruff_cache`, `.tox`), Terraform provider plugins (`.terraform/providers` only), Swift package `.build`, CocoaPods `Pods`, Gradle `build` and `.gradle`, CMake `build` and `cmake-build-*`, Composer `vendor`, .NET `bin` and `obj`. Stale git worktrees (via `git worktree remove`, never forced, loses the worktree's ignored files) |
| Apple dev | DerivedData | Xcode Archives, device support files (iOS, watchOS, tvOS), unavailable simulators (`simctl delete unavailable`) |
| Package managers | Homebrew download cache (the cache folder only, no `brew cleanup`) | |
| Apps | Spotify, Slack, Discord, Zoom, VS Code, Adobe media caches | JetBrains system directories (they hold local history) |
| Browsers | Safari, Chrome, Firefox, Edge, Brave caches only. Never cookies, history, sessions or profiles | |
| System | user logs, crash reports | Trash (it does not come back), aerial wallpaper videos (`aerials/videos/*.mov` only), old installers in Downloads |
| Leftovers | | Orphaned data of apps no longer installed |

Planned, not in the catalog yet:

- Claude Code transcripts.
- Old simulator runtimes are not offered. They live in system storage outside the home folder, and Xcode manages them itself in Settings > Components.
- Arc, Teams, Figma, Sketch, Final Cut and Premiere render files, Google Drive and OneDrive caches. No path has been verified on a real Mac yet.
- A cache inside a synced folder, such as `~/Dropbox/.dropbox.cache`, is never offered: the guard refuses the whole folder.

Paths marked from memory must be verified during implementation before the rule ships. The aerial videos folder was confirmed on a Mac: `~/Library/Application Support/com.apple.wallpaper/aerials/videos` holds only downloaded `.mov` files, with the manifest, thumbnails and the wallpaper store next to it. The Claude desktop VM bundle keeps session data next to the downloadable root filesystem. The rule `claude.vm-image` covers the image files and their `.origin` markers only, in the Review tier and through the Trash. What Claude does when the image is missing is not documented and was not tested, so the rule says so in its text: at your own risk, with Put Back as the way out. It is never preselected.

## 9. Scanner

- `getattrlistbulk` per directory, one syscall per batch of entries, requesting name, type, allocated size, inode, link count, flags, mtime. Fallback to `readdir` + `lstat` on filesystems that do not support it.
- Parallel directory walk with a bounded `TaskGroup` (cores x 2).
- Sizes are allocated bytes, not logical. Hard links counted once by inode. Mount points are not crossed. Known duplicate-entry bug in `getattrlistbulk` on macOS 15 is guarded by de-duplication per directory on inode plus name, so two hard links in one directory both stay listed.
- Symlinks are never followed. Dataless (cloud placeholder) files and directories are sized from metadata and never opened or listed, since listing one can trigger a download.
- APFS clones are flagged as "may free less than shown".
- Output is an in-memory tree pruned to directories and files of 1 MB and more plus paths the caller asks to keep (rule matches). Smaller items still count toward their parent. Target: home directory with 2M files in under 30 s cold, under 10 s warm.
- Two modes: **quick** (only rule paths, runs daily in the background for history) and **full** (whole home, on demand, feeds the explorer and artifact rules).

## 10. UI

One window, sidebar with five sections (Overview, Clean up, Explore, Files, History), plus a menu bar item. Standard macOS look, no custom chrome.

The sidebar never hides. View > Collapse Sidebar (Control-Command-S) and the toolbar button turn it into a rail of icons: larger icons without text, the active section still marked, and the disk card reduced to its usage ring. Names and the disk summary move into tooltips and VoiceOver labels. The state is kept in `settings.json` as `sidebarCollapsed`. The system item that hides the sidebar completely is replaced.

Command-1 to Command-5 switch sections. While Command is held alone, each sidebar row shows its shortcut on the trailing edge, in place of the Clean up size badge. The app watches modifier changes only, in its own windows, never typed keys. Help > Keyboard Shortcuts (Command-?), the question mark button in the toolbar (Command-Slash) and a button in Settings open a window that lists every shortcut by screen. The sidebar entries are built from `SidebarItem`, the rest of `ShortcutCatalog` is kept by hand next to the views that define the shortcuts.

Window and layout, with the numbers in `Sources/FluffApp/Components/Layout.swift`:

- The main window is at least 900 by 600 points, toolbar included. Explore needs that width for the treemap next to the outline, and both sheets fit inside that height.
- Every screen puts its content in one column that is at most 1200 points wide, centered in the window, with the same padding. Bars that span the window (filter bar, footer) keep their background edge to edge and their content in that column. Explore uses the whole width, because a treemap gains from every point. Its outline takes about 30% of the width, between 280 and 460 points.
- The confirmation sheet takes about two thirds of the window, between 520 by 420 and 900 by 800 points, so a larger window lists more actions without scrolling.

### Overview

```
+--------------------------------------------------------------+
| Fluff                                        [Scan]          |
+-----------+--------------------------------------------------+
| Overview  |  Macintosh HD            TIGHT                   |
| Clean up  |  [##########################........] 72 GB free |
| Explore   |  of 460 GB    full in ~24 days at this pace      |
| Files     |                                                  |
| History   |  You can get back                                |
|           |  +----------------+  +----------------+          |
|           |  | 41 GB  Safe    |  | 96 GB  Review  |          |
|           |  | [Review & clean]|  | [Take a look] |          |
|           |  +----------------+  +----------------+          |
|           |                                                  |
|           |  Grew most this week                             |
|           |  Docker            +8.2 GB  ####                 |
|           |  Go build cache    +3.1 GB  ##                   |
|           |  Claude            +1.4 GB  #                    |
|           |                                                  |
|           |  Where it goes                                   |
|           |  [Apps|Dev|AI|Containers|Media|System|Other]     |
+-----------+--------------------------------------------------+
```

### Clean up

Grouped list, Safe first. Each row: checkbox, name, size, last used, tier badge. Expanding a row shows why, how it comes back, and the exact paths or command. A sticky footer shows the running total and one button.

```
| [x] Go build cache              14.0 GB   Safe    used today |
|     Compiled package cache. Go rebuilds it on next build.    |
|     Runs: go clean -cache                                    |
| [x] Homebrew downloads           1.7 GB   Safe               |
| [ ] Aerial wallpaper videos     56.0 GB   Review  3 months   |
| [ ] Docker build cache          22.4 GB   Review             |
+--------------------------------------------------------------+
| 2 findings selected, 15.7 GB            [Review 2 actions]   |
```

The footer counts findings and the button counts actions. A finding with several paths gets one action per path, so when the two numbers differ a line under the total says so.

A finding whose plan holds one action per path (several paths, removed by Delete, Trash or git, or by a fallback because the tool is missing) can be cleaned in part: each path of the open row has its own checkbox, and the row lists every path instead of the first ones. Ticking a path of an unticked finding ticks the finding with that path alone, unticking the last path unticks the finding, and the finding's own checkbox shows a dash while some paths are left out. Ticking the finding or "Select all" brings every path back. Totals, the action count and the plan follow the ticked paths only (`CleanUpSelection.excluded`, `Finding.excluding`). A finding that one command cleans is all or nothing, because the tool decides what it removes. A finding that ran in part stays in the list with the paths that were not run, unticked. Nothing is ticked by this that was not ticked before, and the CLI still plans whole rules.

"Review N actions" opens a confirmation sheet listing every path and command with its method (Delete / Trash / Command / Git, the last for a worktree that git removes). Actions that lose data are listed first, so their warning is in view next to the checkbox without scrolling. Every action on the sheet has a checkbox, ticked at the start. An unticked action stays listed, marked as left out, and does not run. The title, the sizes, the data loss checkbox and the button follow the ticked actions: one control at the top unticks or ticks them all (Command-A), with nothing ticked the button is disabled, and ticking an action that loses data again clears the acknowledgement. The sheet can only leave actions out, it never adds or changes one (`CleanUpConfirmation.skipped`). The only destructive button is on that sheet. The menu of a finding also has "Ask an AI Assistant": it shows a prompt about that finding (`AssistantPrompt` in `FluffKit/Support`: the rule's name and texts, sizes, the growth of the last week, the paths with `~`, and a request to look, say what is still in use and advise, without removing anything) and copies it on request. Fluff sends it nowhere and opens no other app, so the no network rule holds and the person sees the whole text before it leaves Fluff. The answer is never read back into Fluff. Explore has the same action for the selected file or folder ("Ask AI" in the action bar), for space no rule lists: that prompt names the path, its size, its largest direct entries and the rule that covers it, when one does. A ticked path that lies inside a ticked path of another finding (a `node_modules` inside a linked worktree, with both ticked) is left out of the totals and of the plan, because the enclosing removal covers it (`CleanUpSelection.selected(in:)`). Ticked by itself it counts and runs as usual. After it runs: a result list per item with failures, and two separate totals, "freed now" and "in Trash, freed when you empty it", measured from the volume's free space before and after, not summed from estimates. Per-row "Never suggest this" writes to `ignore.json`.

A tier filter (All / Safe / Review) narrows the list. Findings the filter hides are not part of the running total and never reach a plan, so the sheet only lists what was on screen. The sheet stays up for the run and then shows the results. Its destructive button is never the default button.

### Explore

Two synchronized panes over the full scan: a squarified treemap on the left and an outline list sorted by size on the right. Selecting in one selects in the other. Pointing at a tile shows a card with its full name, its size, its share of the folder on screen and the tier of a rule match, because small tiles have no label.

- Treemap drawn with SwiftUI `Canvas`, two levels deep from the current folder, items under 0.5% of the view merged into "other". Click drills in, breadcrumb goes back.
- Color says two things. A rule match is green (Safe) or orange (Review). Everything else takes the color of its top level folder in the current view, the same color as that folder's row in the outline, so a tile can be traced to the list.
- Actions on a selection: Quick Look, Reveal in Finder, Move to Trash (with the same confirmation sheet). Rule matches link to their Clean up row.
- Move to Trash is the Manual tier in practice. The selected item becomes a plan with one Trash action (the Files lists send several picked files as one plan, with one Trash action each) and goes the same way as every cleanup: the confirmation sheet, then the executor, the guard and the action log, so it shows up in History with Put Back. No catalog rule covers a manual pick, so the run gets one rule of its own (`explore.manual-trash`, tier Manual, removal Trash only) whose roots are exactly the paths of that plan (`ManualTrash` in `FluffKit/Clean`). The guard itself is unchanged and still refuses anything outside home, on the denylist (so nothing in `~/Documents`, `~/Desktop` or `~/Pictures`), behind a symlink, changed since the scan, holding a `.git` entry, tracked by git, or owned by a running app, and any method but Trash. The button is enabled only for a selected item that is on disk, and never in fake data mode.
- Default root is the home folder. The volume root is available but system folders are view-only.

### Files

Two lists over the user's own files, both Manual tier: they show and explain, and nothing is recommended or preselected. The Files section of the sidebar shows them under a segmented control, "Large and old" and "Duplicates", and the CLI has `large-files` and `duplicates`. Both lists need a finished scan and offer the Scan button when there is none. State and every decision of the screen live in `FilesViewModel` in `FluffKit/Support`.

```
| [Large and old | Duplicates]     Your own files. Nothing ... |
| Kind [All kinds v]  Age [Any age v]  Size [At least .. v]    |
|                                            Sort by [Size v]  |
| (film) recording.mov        untouched 2 months      31.0 GB  |
|        ~/Movies                                              |
| (doc)  notes.pack  [View only]  untouched 2 days     4.6 GB  |
|        ~/Documents                                           |
+--------------------------------------------------------------+
| 1 file selected, 31.0 GB                                     |
| [Quick Look] [Reveal in Finder] [Show in Explore] [Trash]    |
```

Candidates for both come from the last full scan, with no second walk of the disk (`FileCandidates` in `FluffKit/Support`). A file is a candidate when it is at least the minimum size of its list and is not a rule match or inside one, not inside `~/Library`, not inside a hidden directory and not inside an app bundle or another package (a directory with an extension from `FileCandidates.packageExtensions`, such as `.app`, `.framework`, `.bundle` or `.photoslibrary`). Sizes in the tree are allocated bytes, and the tree lists no file below `FileCandidates.scanFloorBytes`, so no minimum can be lower than that.

- **Large and old files** (`LargeFiles`): files from `LargeFiles.minimumBytes` up. Each has its size, modification date, age in days and a kind told from the extension alone (video, audio, image, archive, disk image, document, other). Filters: minimum age, kind, minimum size. Sort by size, age or name. The minimum is a constant in the Kit, and copy formats it instead of writing a number.
- **Duplicates** (`DuplicateFinder`): runs on demand because it reads file contents, reports progress and can be cancelled. Files from `DuplicateFinder.minimumBytes` of logical size up take part. Steps, each only for files the step before could not tell apart: same logical size, one entry per inode (hard links are one file and free nothing), same first block, same last block, same SHA-256 of the whole content (CryptoKit). Files are streamed through one fixed buffer and never loaded whole. A file that cannot be read, or that changed while it was read, is skipped and reported, never fatal. Symlinks are not followed and cloud placeholders are not read.
- **Savings are an upper bound.** A group counts the allocated bytes of every copy but the smallest. APFS clones share their blocks, and the allocated size counts shared blocks in full, so removing a clone can free far less. The lists say so. Reading the private size of each copy instead is not done yet.
- **Selection** (`DuplicateSelection`): "keep newest" and "keep oldest" tick every copy of a group but one. A selection that holds every copy of a group is refused by the Kit (`validate`) as well as by the screen.
- **Removal** goes the way of a manual pick in Explore: `ManualTrash`, the confirmation sheet, executor, guard, action log, Put Back in History. Trash only. The guard is unchanged. `ManualTrash.refusal` asks it, without changing anything, whether it would let a file go, and a file it refuses (in `~/Documents`, `~/Desktop` or `~/Pictures`, tracked by git, changed since the scan) stays listed as view only, with Reveal in Finder.
- **Recheck.** Every copy carries the inode, size and modification time it had when it was hashed. `DuplicateFinder.isUnchanged` compares them with the disk right before a copy is trashed, so a file edited after the search is never removed as a duplicate.

The screen:

- **Large and old.** One row per file: kind icon, name, folder with home as `~`, age since the last modification, size. Menus filter by kind, age and minimum size (multiples of `LargeFiles.minimumBytes`, formatted, never written out) and pick the sort order. The list takes a selection of one or more rows. Actions on it: Quick Look (one file, also Space and double click), Reveal in Finder, Show in Explore (one file, selects it in Explore the way Overview does) and Move to Trash. A row a filter hides is never acted on.
- **Duplicates.** Nothing is read until "Find Duplicates" is pressed. The search hashes in a detached task, shows files and bytes done, and can be cancelled. The result lists the groups by what they could free, each with its copies: checkbox, path, modification date, size on disk, Reveal in Finder. Nothing is ticked at the start. "Keep Newest" and "Keep Oldest", per group and for all groups, tick the other copies. The last unticked copy of a group cannot be ticked, in the screen and in the view model, and `DuplicateSelection.validate` runs before a plan is built. Totals read "up to" a size and are sums of allocated bytes. Files the search skipped are in a closed note below the groups, each with its reason. A new scan keeps the result of a search, because every copy carries its own identity.
- **View only.** The guard is asked about every listed file through `ManualTrash.refusal`, in batches, off the main thread, and again after every scan. Until it has answered, a file cannot be ticked or trashed. A file it refuses carries a lock with the reason in plain words, cannot be ticked or trashed and keeps Reveal in Finder. A view only copy counts as a copy that stays.
- **Move to Trash.** Several files go into one plan with one Trash action each (`ManualTrash.finding(for:home:)` with several items), on the confirmation sheet every cleanup uses. Before the sheet opens for duplicates, every ticked copy and every copy that stays in a group with a tick is compared with the disk. A copy that changed leaves the result, a group whose staying copies all changed loses its ticks, the screen says how many files changed, and the sheet does not open until the user asks again. After a run, what went to the Trash leaves both lists. The button is never enabled in fake data mode, where the lists show sample files and a pretend search.

### History

Free space over time (Swift Charts), stacked area by category, and the action log. One range control above both charts drives both. Pointing at a chart shows the day under the pointer: the free space chart draws the day and its free space, the category chart lists that day's size per category in its legend and marks the category under the pointer by dimming the others. Pointing at a legend entry marks its category the same way. The values are those of the nearest recorded day, never interpolated. Every row of the log shows a size, struck through when the action failed or was refused. Day headers all carry the date, led by Today or Yesterday for those two days. Entries that went to Trash and are still there get a Restore button (Finder "Put Back" semantics via the recorded original path). Permanent deletions are listed without it. So are commands and git worktrees: a worktree removed by git reads "Cleaned by its own tool" with its path, a refusal by git reads "Cleanup command failed" with the reason, and there is no Put Back because nothing went to the Trash. `git worktree add <path> <branch>` brings the tracked files back.

### Menu bar

Small ring gauge. Popover: state, free space, reclaimable Safe total, top grower (wraps to a second line when the name is long), "Open Fluff". No cleaning from the menu bar. The ring fills with the used share of the disk and turns orange when Tight and red when Critical. "Open at login" in Settings registers the app as a login item through `SMAppService`, off by default.

### Notifications

Only on state change (to Tight or Critical), when a single category grows more than 10 GB in 7 days, and when the forecast says the disk is full within 14 days. Off switch in Settings. Asked for permission the first time there is something to post, not at launch.

- State: only when it got worse since the last check. A recovery is silent, and the same state is announced at most once a day.
- Growth: once per 7 days for the same rule or folder.
- Forecast: once per 7 days while the forecast of section 6 is 14 days or fewer. Silent while the state is Critical, which has its own notification, and in a check that already announces a state change. No forecast, no notification: a flat trend or a short history stays silent.

A check runs every 15 minutes while the app is open. The disk numbers are also read again when a full scan ends and when the app comes to the front, so space freed elsewhere shows at once. Once a day it also runs a quick scan of the rule locations and appends the bytes per rule to the history. The scan only reads.

While the app is closed nothing runs, unless "Keep recording while Fluff is closed" is on in Settings (`recordWhileClosed`, off by default). The app then registers the launch agent `dev.tokenlaundry.fluff.record` from its own bundle (`Contents/Library/LaunchAgents`) through `SMAppService.agent`. macOS starts `Contents/Helpers/fluff record` at login and once an hour. The command takes the daily sample (`DailyRecord` in `FluffKit/Support`): the free space and the bytes per rule of a quick scan, at most once per calendar day, with the same hour of waiting after a try that did not finish. It shares `background.json` with the app, so a day is recorded by one of the two. It posts no notification, uses no network and only reads, apart from the history and that file. Turning the setting off unregisters the agent. No root and nothing outside the bundle is installed.

### Onboarding

Three steps: what it does and does not do, Full Disk Access (deep link to the settings pane, live check), first scan. The sheet has one size that fits the smallest window, and every list in it uses the same row with a symbol in front.

## 11. CLI

Same core, useful for scripts, CI images and agents. Read-only by default.

```
fluff status [--json]
fluff scan [--full] [--json]
fluff rules [--json]
fluff clean [--rule <id>...] [--full] [--dry-run] [--yes] [--accept-data-loss] [--json]
fluff large-files [--min-size <size>] [--min-age <days>] [--json]
fluff duplicates [--min-size <size>] [--json]
fluff mcp
```

- `clean` prints the plan and exits. It changes nothing without `--yes`, and the delete engine is not even started.
- Without `--rule` the plan holds the findings a scan pre-selects, never more. Review rules and rules that lose data are cleaned only when named with `--rule`.
- `--dry-run` hands the plan to the delete engine with `dryRun`: every guard check runs and the action log gets its dry lines, nothing else changes. It wins over `--yes`.
- A plan with a `dataLoss` action prints the text under the action. `--yes` alone refuses the whole plan, `--accept-data-loss` has to be given as well.
- `large-files` and `duplicates` scan the whole home folder and list what the Files lists hold, see section 10. They only read and never start the delete engine. `--min-size` takes a size such as `500MB` and defaults to the constant of the list, `--min-age` takes days. A file the guard would not let go to the Trash is marked view only (`viewOnly` and `viewOnlyReason` in JSON). `duplicates` reads file contents, prints the groups with the most to get back first, names the total as an upper bound and reports files it could not compare. Neither is an MCP tool.
- A `git-worktree` action is listed with method `git-worktree` and its path. An item of a finding and an action carry `note` in JSON, the scan's remark about that one item or `null`, and the text plan prints it as a `Note:` line.
- `--json` prints one object with a `schemaVersion` field (currently 1). Every field is always present, a value that does not apply is `null`. Sizes are bytes, dates are ISO 8601 in UTC, paths are absolute. Text output writes paths below home with `~`.
- Exit codes: 0 ok, 1 error (bad usage, a failed load, a failed action, a data loss plan without `--accept-data-loss`), 2 the guard refused at least one action and none failed.
- Arguments are parsed by hand in `FluffKit/CLI`, which also holds the commands so they are tested with fakes. `Sources/fluff` is only the entry point.

### MCP server

`fluff mcp` is a Model Context Protocol server for AI assistants that run on the same Mac. The assistant starts it as a child process and exchanges one JSON-RPC message per line over standard input and output. There is no port, no daemon and no network call, so the "no network" rule holds. The app carries the binary at `Contents/Helpers/fluff` (not `Contents/MacOS`, where a file system that ignores case would mix it up with the app's own executable `Fluff`), and finds its rules in the app's resources. Settings has an "AI assistants" section that copies the command or the `mcpServers` entry with that path. The Claude Code command asks for user scope, so the server is there in every project and not only in the folder the command ran in. The app never writes another program's settings: the person pastes. `scripts/embed-cli.sh` puts the binary in and signs it and the app, for `make app` and for the release build. The protocol is written by hand in `FluffKit/CLI/MCPServer.swift`, with no dependency.

- Tools: `disk_status`, `scan`, `list_rules`, `explain_rule`, `plan_cleanup`. Each returns the document of the matching `--json` command.
- Every tool only reads. `plan_cleanup` builds a plan and never starts the delete engine, not even for a dry run, so the action log stays untouched. Its result names the `fluff clean` command the person runs to carry it out. An assistant can be misled by text it reads, and here a mistake costs data, so removal stays with the person.
- Prompts: `why_full`, `what_grew`, `safe_cleanup`, `explain_rule` (`MCPPrompt` in `FluffKit/CLI/MCPPrompts.swift`). A prompt is one user message that names the tools to call, so it adds no ability. Assistants that show prompts as commands list them, Claude Code as `/mcp__fluff__why_full`. Settings shows the same questions under "Try asking", taken from the prompt titles, so the two cannot drift apart. No prompt tells the assistant to remove anything, and a test holds that.
- Results hold paths and names from the disk. The server's instructions tell the assistant to treat them as data.
- Privacy: Fluff sends nothing, but the assistant's provider sees what the assistant reads. The README says so.

### Where the CLI finds the rule catalog

The catalog is a directory of JSON files, so the binary does not carry it. `RuleCatalogLocation` looks in this order and takes the first directory that exists, after resolving symlinks to the binary:

1. the SwiftPM resource bundle next to the binary (a build directory)
2. `../share/fluff/rules` from the binary. `make install` and the release archive `fluff-X.Y.Z.tar.gz` use this layout
3. the resources of the app bundle the binary is inside of, or of a loaded bundle (the app itself, a test run)
4. `Fluff.app` in `/Applications` or `~/Applications`. This is what the bare `fluff` release binary relies on

When none exists the catalog fails to load with a message and exit code 1. `Bundle.module` is not used, because it stops the process when the bundle is not where the build left it.

## 12. Repository layout

```
fluff/
  Package.swift
  project.yml                 # XcodeGen, app target only
  Makefile                    # build, test, app, install, release
  Sources/
    FluffKit/
      Scan/                   # BulkDirectoryReader, Scanner, SizeTree
      Rules/                  # Rule, RuleCatalog, Matchers
      Clean/                  # Plan, Guard, Executor, ActionLog
      Health/                 # VolumeInfo, History, Forecast
      Support/                # logic behind the screens: lists, view models, LargeFiles, DuplicateFinder
      CLI/                    # argument parsing, commands, output
      Resources/rules/*.json
    fluff/                 # CLI entry point
    FluffApp/              # SwiftUI
  Tests/FluffKitTests/
  .github/workflows/          # test, release
```

Key interfaces, fixed before parallel work starts. The full declarations with their supporting types are in `Sources/FluffKit`:

```swift
protocol Scanning        { func scan(_ root: URL, mode: ScanMode) -> AsyncStream<ScanEvent> }
protocol RuleMatching    { func findings(in tree: SizeTree) async throws -> [Finding] }
extension RuleMatching   { func evaluate(_ tree: SizeTree) async throws -> RuleEvaluation }  // findings plus rules that gave no answer; the default reports none
struct Finding           { let rule: Rule; let items: [Item]; let bytes: Int64; let lastUsed: Date?; let preselected: Bool }
extension Finding        { var dataLoss: String? { get } }       // from the rule, nil when nothing is lost for good
struct Item              { let url: URL; let bytes: Int64; let inode: UInt64?; let modified: Date?; let note: String? }  // note: what the scan learned about this one item, nil for most
struct CleanPlan         { let actions: [CleanAction] }          // built from user selection
protocol Cleaning        { func execute(_ plan: CleanPlan, dryRun: Bool) -> AsyncStream<ActionResult> }
protocol HealthReporting { func report() async throws -> HealthReport }
struct HealthReport      { let state: HealthState; let free, total, purgeable: Int64; let forecastDays: Int?; let smart: SmartStatus }
```

Git worktrees. `DetectKind`, `RemovalMethod` and `ActionLogMethod` each have a `gitWorktree` case, written `git-worktree`. A worktree action is `CleanAction(method: .gitWorktree, target: .path(url, inode:))`: `CleanTarget` is unchanged and carries no argument.

```swift
protocol GitWorktreeInspecting { func list(mainRepository: String) throws -> [GitWorktreeEntry]; func hasIgnoredFiles(worktree: String) throws -> Bool; func isReachable(commit: String, mainRepository: String) throws -> Bool }  // read-only, GitWorktreeCommands asks git
struct GitWorktreeMatcher  { func findings(for rule: Rule, among rules: [Rule], in tree: SizeTree, now: Date) -> [Finding] }  // in FluffKit/Rules
struct VerifiedWorktree    { let path: String; let mainRepository: String }
extension Guard            { func checkWorktree(_ action: CleanAction, catalog: [Rule]?) -> GuardWorktreeDecision }  // .allowed(VerifiedWorktree) or .refused(RefusalReason, detail:)
// Guard.init and ExecutorFactory take `worktrees: GitWorktreeInspecting`, Executor.init takes `gitExecutables: [String]`. All have defaults.
// Guard.check(_:catalog:) answers for every method. Guard.check(_:rule:) is for delete and trash and refuses a git-worktree rule.
```

The Files lists, in `FluffKit/Support` (the view-only question is in `FluffKit/Clean`):

```swift
enum FileCandidates      { static func files(in tree: SizeTree, matched: [URL], home: URL, minimumBytes: Int64) -> [SizeNode] }
enum LargeFiles          { static func list(in tree: SizeTree, matched: [URL], home: URL, now: Date, minimumBytes: Int64) -> [LargeFile] }  // plus filtered(_:by:) and sorted(_:by:)
protocol DuplicateFileReading { func info(of url: URL) throws -> DuplicateFileInfo; func read(_ url: URL, offset: Int64, length: Int64?, bufferSize: Int, body: (UnsafeRawBufferPointer) throws -> Void) throws }
struct DuplicateFinder   { func find(_ candidates: [URL], progress: (@Sendable (DuplicateProgress) -> Void)?) async throws -> DuplicateScanResult; func isUnchanged(_ copy: DuplicateCopy) -> Bool }
struct DuplicateGroup    { let digest: String; let logicalBytes: Int64; let copies: [DuplicateCopy]; var reclaimableBytes: Int64 { get } }  // an upper bound
enum DuplicateSelection  { static func copiesToRemove(in group: DuplicateGroup, strategy: DuplicateKeepStrategy) -> [DuplicateCopy]; static func validate(_ selection: [URL], in groups: [DuplicateGroup]) throws(DuplicateSelectionError) }
extension ManualTrash    { static func refusal(for item: Item, home: URL, safetyGuard: Guard) -> RefusalReason? }  // nil when the guard would allow the Trash
extension ManualTrash    { static func finding(for items: [Item], home: URL) -> Finding? }  // several picked items as one plan, one Trash action each; nil when any of them cannot be planned
struct FilesServices     { var refusal: @Sendable (Item) -> RefusalReason?; var findDuplicates: Search; var isUnchanged: @Sendable (DuplicateCopy) -> Bool }  // what the Files screen reads from the disk, called off the main thread
```

## 13. Testing

- Scanner: fixture trees in a temp dir (hard links, symlinks, sparse files), compared against `du -sk`.
- Guard: table-driven tests that every denylisted and out-of-root path is refused, including symlink escapes.
- Executor: only ever run against temp dirs in tests. Commands are injected and faked.
- Git worktrees: repositories are built by hand in a temp dir with a fake git for the guard table and the matcher. A few tests run real git, when it is installed, against repositories they create in a temp dir, including the removal of a clean worktree and git's refusal of a dirty one.
- Catalog: CI validates every rule file against the schema and checks no rule root is outside home or inside the denylist.
- UI: view models tested with a fake scanner. Manual pass on a real machine before each release.

## 14. Milestones

| # | Scope | Done when | Parallel |
|---|---|---|---|
| M0 | Repo scaffold, interfaces from section 12, CI running tests | `swift test` green in CI | |
| M1 | Scanner + `fluff status` and `scan` | Matches `du` within 1% on home, under 30 s | A |
| M2 | Rule engine + 45 rule catalog + orphan matcher + `fluff rules` | Findings on a real machine look right, zero false orphans on two test machines | B |
| M3 | Guard, executor, action log with restore, `fluff clean` | Guard tests pass, dry plan output reviewed | after M2 |
| M4 | App: Overview (incl. SMART) + Clean up + confirmation sheet | Full approve flow works end to end | C (mock data first) |
| M5a | Explore: treemap + outline | 2M-file tree stays at 60 fps while drilling | D, after M1 |
| M5b | History, menu bar, notifications, onboarding | | after M4 |
| M6 | Ad-hoc signed release, dmg, tap, README | Fresh Mac installs via tap | |

M1, M2 and M4 can run as three parallel agents once M0 is merged. M5a starts as a fourth when M1 lands.

## 15. Out of scope for v1

Full app uninstaller (v1.1, reuses the orphan matcher), similar image detection, duplicates inside the Photos library, automatic selection of duplicates, malware scanning, software update checking, CPU/GPU/temperature monitoring, memory or CPU "optimization", maintenance tasks, cookie and history clearing, file shredding and free space wiping, system-domain cleanup needing root, deleting Time Machine snapshots, scheduled auto-clean, external volumes, SSD wear details, localization.

## 16. Decided

1. Name: Fluff. Until 0.3.0 the name was Lint Trap (CLI `linttrap`, bundle id `dev.tokenlaundry.linttrap`). `LegacyData` renames the two data folders of that name on start and the guard keeps protecting them. The old app in `/Applications` is not touched: the user removes it, grants Full Disk Access to the new one and registers the assistant connection again.
2. Developer ID: not for v0.x. Revisit before announcing the app outside the org.
3. License: Apache-2.0 with `NOTICE`.

## Sources

- [Mole](https://github.com/tw93/Mole), [Pearcleaner](https://github.com/alienator88/Pearcleaner), [PureMac](https://github.com/momenbasel/PureMac), [Mac Sai](https://github.com/iliyami/MacSai), [ClearDisk](https://github.com/bysiber/cleardisk), [Harbofly](https://github.com/carloshpdoc/Harbofly)
- [Homebrew no longer allows bypassing Gatekeeper (HN)](https://news.ycombinator.com/item?id=45907259)
- [Handling macOS Gatekeeper as an unsigned indie dev](https://dev.to/hiyoyok/handling-macos-gatekeeper-as-an-unsigned-indie-dev-the-xattr-struggle-1028)
- [getattrlistbulk duplicate entries on macOS 15](https://developer.apple.com/forums/thread/766035)
- [readdir vs getdirentriesattr, filesystem-dev](https://lists.apple.com/archives/filesystem-dev/2019/Apr/msg00003.html)
