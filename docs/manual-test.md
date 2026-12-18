# Manual test checklist

A person runs this on a real Mac before the release PR is merged. Automated tests cover the logic. This pass covers what they cannot: the real disk, the real Trash, macOS permissions and how the app looks.

## How to use it

- Test the build that will ship: the app artifact of the latest CI run on `main`, or `make release-local` on the commit to release. Not a debug build.
- Copy the checklist into a comment on the release PR and tick the boxes there. Note the macOS version, the Mac (Apple silicon or Intel) and the commit.
- A box is ticked only when the expected result was seen. Anything else is a failed box: open an issue, link it in the comment, and do not merge the release PR while a safety box fails.
- Sections 1 to 9 run on one Mac. Section 10 needs two.
- The safety sections remove real items. Use a Mac with a backup, and pick findings you can afford to lose.

Two launch arguments help with the visual checks. Neither touches the disk in fake data mode:

```bash
/Applications/Fluff.app/Contents/MacOS/Fluff --fake-data          # fixed sample data, the title bar says "Sample data"
/Applications/Fluff.app/Contents/MacOS/Fluff --show-onboarding    # opens onboarding even after it was shown
```

## 1. Install and first launch

- [ ] Download the dmg with a browser, open it, drag the app to Applications. Expected: the dmg shows `Fluff.app` and an `Applications` link, and the copy works.
- [ ] Double click the app. Expected: macOS refuses to open it, because the copy is quarantined and not notarized.
- [ ] System Settings > Privacy & Security > Open Anyway. Expected: the app opens, and opens with a plain double click from then on.
- [ ] On a second copy, run `xattr -dr com.apple.quarantine /Applications/Fluff.app` in place of Open Anyway. Expected: the app opens without a prompt.
- [ ] `make install` from a clean checkout. Expected: the app opens without any Gatekeeper prompt and `~/.local/bin/fluff --version` prints the version in `version.txt`.
- [ ] The About window and `fluff --version`. Expected: both show the version being released.
- [ ] [install.md](install.md) was followed as written for the steps above. Expected: no step was missing or wrong.

## 2. Onboarding

Start from a clean state: quit the app and move `~/Library/Application Support/Fluff/settings.json` aside, or start with `--show-onboarding`.

Without Full Disk Access (turn it off in System Settings first):

- [ ] First launch. Expected: the onboarding sheet opens on "What Fluff does", step 1 of 3.
- [ ] Continue to "Full Disk Access". Expected: the status reads "Full Disk Access is off." and a list of what is skipped without it is shown.
- [ ] "Open System Settings". Expected: System Settings opens at Privacy & Security > Full Disk Access. Nothing is changed for you.
- [ ] Continue to "First scan" and start the scan. Expected: a running count of items and size, then "Scan finished", then the folders skipped for lack of permission with a count each. No permission prompt appears during the scan.
- [ ] Done. Expected: the sheet closes, the screens show the scan, and the sheet does not open on the next launch.
- [ ] Skip on step 1 in a fresh state. Expected: the sheet closes, the app works, and the sheet does not open on the next launch.

With Full Disk Access:

- [ ] Stay on the "Full Disk Access" step, turn the switch on in System Settings and come back. Expected: the status changes to "Full Disk Access is on." within a few seconds, or after quitting and reopening the app. The skipped list disappears.
- [ ] Run the first scan again. Expected: fewer skipped folders than without access, or "No folders were skipped for lack of permission."
- [ ] Settings > "Show onboarding again". Expected: the main window comes forward with the sheet on step 1.
- [ ] Back, Continue and Skip with the keyboard only (Return for Continue, Escape for Skip). Expected: every step is reachable and the focus is visible.

After an update (install a build with a different version over the tested one):

- [ ] Open the "Full Disk Access" step. Expected: the status is off again even if the switch in System Settings still shows on. Toggling it off and on, then reopening the app, brings it back. This is the ad hoc signature and is documented in [install.md](install.md).

## 3. Overview

- [ ] Open Overview after a scan. Expected: volume name, state (Healthy, Tight or Critical), a usage bar, free and total space that match Finder's Get Info on the disk within rounding.
- [ ] Forecast line. Expected: hidden with less than 7 days of history or a flat trend, otherwise "Full in about N days at this pace".
- [ ] "You can get back". Expected: a Safe and a Review total that equal the group totals on the Clean up screen with the filter on All.
- [ ] The button on the Safe or Review card. Expected: the Clean up screen opens.
- [ ] "Grew most this week". Expected: with scans on fewer than two days it says that growth needs scans on at least two different days. Otherwise it lists names with a signed size.
- [ ] "Where it goes". Expected: a segmented bar by rule category whose parts add up to the scanned folder, with "Other" for what no rule matched.
- [ ] Physical disk line. Expected: the SMART status matches `diskutil info disk0 | grep SMART`.
- [ ] Scan from the toolbar, then Stop. Expected: progress is shown while it runs, Stop ends it, the previous results stay on screen.
- [ ] Before any scan (fresh state, onboarding skipped). Expected: health numbers are shown, the reclaimable totals read "Not known yet", and nothing looks like an error.

## 4. Clean up

- [ ] Open Clean up after a scan. Expected: a Safe group first, then Review, each with a finding count and a size. Safe findings are ticked, Review findings are not.
- [ ] A row. Expected: checkbox, name, last used when known, tier badge and size.
- [ ] Expand a row. Expected: why it is there, how it comes back, how it is removed, and the exact paths with sizes or the exact command ("Runs: ...").
- [ ] A rule that loses data (Trash, or a Docker rule when Docker is installed). Expected: the row carries a visible warning label, is not ticked, and the expanded row says what is gone for good.
- [ ] "Select all" and "Deselect all" on the Review group. Expected: every row of the group follows, rows that lose data included. Those are still held back by the checkbox on the sheet, see section 5.
- [ ] Tick and untick rows. Expected: the footer total and item count follow at once and equal the sum of the ticked rows.
- [ ] Expand a finding with several paths that is removed by Delete, Trash or git (stale project folders, stale git worktrees). Expected: every path has a checkbox and every path is listed. Ticking one path of an unticked finding ticks only that path, the finding's checkbox shows a dash, and the footer total, the action count and the sheet cover that path alone.
- [ ] Tick the finding itself after that. Expected: every path is ticked again. Untick every path one by one. Expected: the finding is unticked.
- [ ] Expand a finding that one command cleans (Go module cache, Docker). Expected: no checkboxes on its paths.
- [ ] Tier filter All, Safe, Review. Expected: the list narrows, and the footer total only counts what is on screen.
- [ ] A filter with no findings. Expected: "Nothing in this tier" with a hint to choose All.
- [ ] Nothing ticked. Expected: the review button is disabled.
- [ ] Start a scan while the list is shown. Expected: a line says the list is from the last scan, and the list stays usable.

## 5. Safety

These are the release blockers. Each one fails the release if the expected result is not seen.

Nothing is removed without the sheet:

- [ ] Run a scan, tick and untick rows, expand rows, switch the filter, switch screens, quit and reopen. Then compare `~/Library/Logs/Fluff/actions.jsonl` with its state before. Expected: no new lines, and the sizes of two findings you note down are unchanged on disk (`du -sh`).
- [ ] Click the review button. Expected: a sheet opens that lists every path and every command with its method (Delete, Trash or Command) and size. Nothing has been removed yet.
- [ ] Untick two actions on the sheet. Expected: they stay listed as left out, the title, the sizes and the button count only the ticked ones, and after the run the two items are untouched on disk and missing from the results and from `actions.jsonl`. Untick every action. Expected: the run button is disabled.
- [ ] On a sheet with several actions press "Deselect all", tick two actions, then "Select all". Expected: the count next to the control follows, and Command-A does the same as the control.
- [ ] With a data loss action on the sheet, untick it. Expected: the "I understand" checkbox goes away. Tick the action again. Expected: the checkbox is back and unticked.
- [ ] The menu of a finding > "Ask an AI Assistant". Expected: a sheet with a prompt that names the finding, its size and its paths written with `~`, and says to remove nothing. "Copy Prompt" puts exactly that text on the clipboard and shows "Copied". Nothing is sent and no app opens.
- [ ] Cancel on the sheet, and Escape on the sheet. Expected: the sheet closes, nothing is removed, no new lines in `actions.jsonl`.
- [ ] Press Return on the sheet. Expected: nothing runs. The "Run N actions" button is not the default button.
- [ ] Set the filter to Safe with a Review row ticked, then open the sheet. Expected: the sheet lists only Safe actions.
- [ ] The menu bar popover. Expected: it cannot remove anything.
- [ ] "Move to Trash" in Explore. Expected: it only opens the confirmation sheet with one Trash action for the selected item. Cancel closes it and nothing has moved.

The data loss checkbox:

- [ ] Open the sheet with only Safe findings. Expected: no checkbox, the run button is enabled.
- [ ] Tick a finding that loses data (Trash is the easiest: put a throwaway file in the Trash first) and open the sheet. Expected: the action shows its data loss text, a checkbox "I understand this cannot be undone" appears, and the run button is disabled until it is ticked.
- [ ] Untick the checkbox again. Expected: the run button is disabled again.

A real cleanup of the Safe tier:

- [ ] Note the free space in Finder. Run the sheet with every Safe finding ticked. Expected: progress per action, then a result per item, with failures and skips named.
- [ ] The totals after the run. Expected: "Freed now" and "In Trash" are two separate numbers. "Freed now" is close to the change in free space Finder shows. It is measured, not the sum of the estimates.
- [ ] `actions.jsonl` after the run. Expected: one line per action with time, rule id, path, bytes, method and result.
- [ ] Scan again. Expected: the cleaned findings are gone or much smaller, and the apps they belong to still start and work.
- [ ] Stop during a run with several actions. Expected: it stops before the next action, what is done stays done, the rest is reported as not run.

Guard refusals:

- [ ] Open an app that has a cache rule (for example Spotify or Slack), tick its cache finding and run the sheet. Expected: the action is skipped with a reason that names the running app, and the cache is untouched.
- [ ] Quit the app, back up `~/Library/Application Support/Fluff/ignore.json`, replace its content with `not json`, and run a cleanup. Expected: the cleanup refuses to run and removes nothing. Restore the file afterwards.
- [ ] Scan, then delete one of the found folders yourself and create a new empty folder with the same name, then run the sheet without scanning again. Expected: the action is refused or skipped because the item changed since the scan. The new folder is still there.
- [ ] `fluff clean --dry-run` in a terminal. Expected: every action is listed with its guard result, nothing is removed, exit code 0, or 2 when the guard refused one.
- [ ] Look through the paths on the sheet for a whole run. Expected: every path is inside the home folder, and none is in `~/Documents`, `~/Desktop`, `~/Pictures`, `~/.ssh`, `~/.gnupg`, Keychains, Mail, Messages, a cloud-synced folder or a `.git` folder.

Git worktrees, with throwaway worktrees only:

- [ ] Create a repository below the home folder (not in Documents or Desktop) with two linked worktrees made by `git worktree add`, one of them with an untracked file, and scan. Expected: both are listed under "Stale git worktrees", unticked, with the data loss warning.
- [ ] Tick only those two paths and open the sheet. Expected: two Git actions with the data loss text and the checkbox. No other worktree is on the sheet.
- [ ] Run it. Expected: the clean worktree is gone, `git worktree list` no longer shows it and its branch is still there. The one with the untracked file is reported as failed with git's reason and is untouched. `actions.jsonl` holds the git command of both.
- [ ] `git worktree lock` on a worktree, then scan. Expected: it is not listed.

Restore from the Trash:

- [ ] Clean one Review finding that is removed by Trash (for example an old installer in Downloads or a stale `node_modules`). Expected: the item is in the Trash, and the result says the space is freed when the Trash is emptied.
- [ ] History > the entry > "Put Back". Expected: a confirmation that names the original place, then the item is back at its original path with its content, and the entry shows it was put back.
- [ ] Put back an entry whose original path exists again (recreate the folder first). Expected: refused with a message that something already exists there. Nothing is overwritten and the item stays in the Trash.
- [ ] Empty the Trash, then look at an older Trash entry. Expected: no "Put Back", or a message that the item is no longer in the Trash.
- [ ] An entry that was deleted permanently or cleaned by a command. Expected: no "Put Back" button.

Ignore a rule:

- [ ] "Never suggest this" on a row, from the row menu. Expected: a confirmation that says the rule goes to `ignore.json` and nothing is removed.
- [ ] Confirm. Expected: the row disappears at once, the totals drop, the folder on disk is untouched, and `ignore.json` lists the rule id.
- [ ] Scan again, and run `fluff scan`. Expected: the rule does not come back in the app or the CLI.
- [ ] Remove the id from `ignore.json` and scan. Expected: the finding is back.

## 6. Explore

- [ ] Select a folder in Explore and press "Ask AI". Expected: the sheet with a prompt that names the folder with `~`, its size and its largest entries. "Copy Prompt" copies it. Nothing is sent.
- [ ] Move the pointer over a small tile without a label. Expected: a card with the full name, the size and the share of the folder appears next to the tile, does not block clicks, and goes away when the pointer leaves the treemap.
- [ ] Open Explore after a full scan. Expected: a treemap on the left and an outline sorted by size on the right, both for the home folder.
- [ ] Select a tile, then a row. Expected: the selection follows in the other pane.
- [ ] Double click a folder tile, then go back with the breadcrumb and with Command-Up Arrow. Expected: the view drills in and out, and the outline follows.
- [ ] Colors. Expected: green for a Safe rule match, orange for a Review rule match, gray for no match, and the legend says so.
- [ ] Compare three folder sizes with `du -sh`. Expected: within a few percent. Sizes are allocated bytes.
- [ ] Quick Look (Command-Y) and Reveal in Finder (Shift-Command-R) on a selection. Expected: both work on the selected item.
- [ ] "Move to Trash" with nothing selected, and in fake data mode. Expected: disabled, and the tooltip says why.
- [ ] Select a throwaway file you created below the home folder (not in Documents, Desktop or Pictures), then "Move to Trash". Expected: the confirmation sheet lists one Trash action with the exact path. After the run the file is in the Trash, History lists it as "Picked by you" with Put Back, and Put Back returns it.
- [ ] The same with a throwaway file in `~/Documents`. Expected: the sheet opens, the run reports it as skipped because the location is protected, and the file is still there.
- [ ] Drill quickly through a large folder. Expected: no stutter that gets in the way, no empty panes.

## 6a. Files

- [ ] Open Files before any scan. Expected: an empty state that asks for a scan, with a Scan button.
- [ ] After a full scan, "Large and old". Expected: files outside the rules, the Library, hidden folders and packages, each with kind icon, name, folder with `~`, age and size. The filters for kind, age and size and the sort order change the list.
- [ ] A file in `~/Documents` and one tracked by git. Expected: both carry "View only" with the reason in the tooltip, Move to Trash is disabled for them, Reveal in Finder works.
- [ ] Select one file: Quick Look (Space, Command-Y), Reveal in Finder, Show in Explore (Command-E). Expected: each works, and Explore opens with the file selected.
- [ ] Select two throwaway files you created, then "Move to Trash". Expected: one sheet with two Trash actions and the exact paths. After the run both are in the Trash, gone from the list, and in History with Put Back.
- [ ] "Duplicates". Expected: nothing is read until "Find Duplicates" is pressed. Progress counts files and bytes, the window stays responsive, Cancel returns to the start.
- [ ] With throwaway copies of one file in two folders: the result lists the group, nothing is ticked, and the totals read "up to". "Keep Newest" and "Keep Oldest" tick the other copies. Expected: the last unticked copy of a group cannot be ticked and its tooltip says why.
- [ ] Tick a throwaway copy, edit it in another app, then "Move to Trash". Expected: no sheet, a notice that one file changed, and the file is gone from the group.
- [ ] Tick a throwaway copy and "Move to Trash". Expected: the same confirmation sheet, the copy goes to the Trash, the group leaves the list when one copy remains, and History offers Put Back.
- [ ] In fake data mode. Expected: sample files and a pretend search, and Move to Trash is disabled in both lists with a tooltip that says why.

## 7. History

- [ ] Open History on a Mac with a few days of use. Expected: a free space chart and a chart by category, with the ranges 30 days, 90 days and All.
- [ ] Move the pointer over the free space chart. Expected: a vertical line, a dot and a card with the day and its free space follow the pointer, and all of it goes away when the pointer leaves.
- [ ] Move the pointer over the category chart. Expected: the legend shows the sizes of the day under the pointer, the category under the pointer stays bright while the others dim, and the card names it with its size. Point at a legend entry. Expected: its category is marked the same way.
- [ ] Open History on a fresh install. Expected: no error and no misleading chart. An empty state is fine.
- [ ] The action log after section 5. Expected: every action of that run is listed with time, name, target, size and result, grouped by day, newest first.
- [ ] A failed or refused action. Expected: it is listed with its reason.
- [ ] Settings > "Keep recording while Fluff is closed" on. Expected: no error under the toggle, and System Settings > General > Login Items lists Fluff under "Allow in the Background". Quit Fluff, wait past the next full hour or log out and in, then open History. Expected: today has a sample. Turn the setting off. Expected: the entry in Login Items goes away.
- [ ] `fluff record` in a terminal, twice. Expected: the first run says it recorded today or that today is already recorded, the second that there is nothing to do. Nothing is removed.

## 8. Menu bar, notifications and Settings

- [ ] The menu bar item. Expected: a ring that fills with the used share of the disk, in the normal menu bar color when Healthy, orange when Tight and red when Critical.
- [ ] Click it. Expected: a popover with the state, free space, the Safe total (or a hint to scan first), the top grower when there is one, and "Open Fluff". No cleanup control.
- [ ] "Open Fluff" with the main window closed. Expected: the main window opens and comes forward.
- [ ] Close the main window. Expected: the menu bar item stays.
- [ ] Settings > "Open at login" on, then log out and in. Expected: the app starts and the menu bar item is there. Turn it off: it does not start on the next login. The caption under the switch describes the state.
- [ ] Notifications, first time. Expected: no permission prompt at launch. The prompt appears only when there is something to post.
- [ ] State notification. Fill the disk with a large throwaway file until the state turns Tight, and wait for the next check (up to 15 minutes with the app open). Expected: one notification that the disk is getting tight. No second one for the same state on the same day, and none when the file is removed and the state recovers.
- [ ] Forecast notification. Needs at least 7 days of history and a forecast on Overview of 14 days or fewer. Expected: one notification that the disk is full in about that many days at the next check, and no second one for 7 days.
- [ ] Settings > "Show notifications" off, then repeat. Expected: no notification.
- [ ] "Check for new versions" is off after a fresh install. Expected: a network monitor shows no connection from Fluff during a whole session.
- [ ] Turn "Check for new versions" on. Expected: one request to `api.github.com` right away and no other host. With the newest version installed the row below says "Version" and the number. `background.json` holds `lastVersionCheck` and `latestVersion`.
- [ ] Install an older release and turn the switch on. Expected: "Fluff x.y.z is available" in Settings and in the menu bar popover, and "View Release" opens that release page on GitHub in the browser. Nothing is downloaded.
- [ ] Turn the switch off. Expected: the notice goes away, `background.json` no longer holds `lastVersionCheck` or `latestVersion`, and no further request is made.
- [ ] Change each setting, quit and reopen. Expected: the settings are kept, and `settings.json` holds them.

## 9. CLI

Run each in a terminal. `clean` without `--yes` changes nothing, so the first six are safe anywhere.

- [ ] `fluff --help` and `fluff --version`. Expected: the usage text with the four commands, and the version being released.
- [ ] `fluff status`. Expected: state, free space, forecast and SMART status that agree with the Overview screen. Exit code 0.
- [ ] `fluff rules`. Expected: the catalog as a table with id, tier, category and removal, and a rule count that equals the number of files in `Sources/FluffKit/Resources/rules`.
- [ ] `fluff scan` and `fluff scan --full`. Expected: findings with tier and size that agree with the Clean up screen after the same kind of scan. Paths below home are written with `~`.
- [ ] `fluff status --json`, `scan --json`, `rules --json`, `clean --json`, each piped to `python3 -m json.tool`. Expected: valid JSON with `schemaVersion`, sizes in bytes and absolute paths.
- [ ] `fluff clean`. Expected: the plan for the pre-selected Safe findings, the line "Nothing was changed. Run again with --yes to carry out this plan.", exit code 0, and no new lines in `actions.jsonl`.
- [ ] `fluff clean --rule system.trash --yes` with a throwaway file in the Trash. Expected: refused with a message that asks for `--accept-data-loss` and ends with "Nothing was changed.", exit code 1, the Trash is untouched.
- [ ] `fluff clean --rule <a review rule id>`. Expected: the plan names only that rule and changes nothing.
- [ ] `fluff clean --rule <one safe rule id> --yes` on a finding you can lose. Expected: the action runs, the result is printed, `actions.jsonl` has the line, exit code 0.
- [ ] `fluff clean --rule no.such.rule` and `fluff frobnicate`. Expected: a clear error and exit code 1.
- [ ] The bare `fluff` release binary with `Fluff.app` installed, and the one from `fluff-X.Y.Z.tar.gz` without the app. Expected: `fluff rules` works in both cases.

## 10. Orphan finder: zero false positives on two Macs

The rule `leftovers.orphaned-app-data` suggests data of apps that are no longer installed. A false positive here is user data of an installed app in the Trash, so the bar is zero. Do this on two Macs with different sets of apps, one of them a developer machine with Homebrew.

On each Mac:

- [ ] `fluff scan --full --json` and read the items of `leftovers.orphaned-app-data`, or expand "Data of removed apps" on the Clean up screen. Expected: the finding is in the Review tier, not ticked, removed by Trash.
- [ ] For every listed folder, decide whether the app it belongs to is installed: look in `/Applications`, `~/Applications`, `brew list`, Setapp or other stores, and at running processes. Expected: no listed folder belongs to an installed app, a Homebrew formula, a command line tool in use, or a helper of an installed app.
- [ ] Expected: no `com.apple.*` folder, no folder changed in the last 30 days, and no group container of an installed app is listed.
- [ ] Record the number of listed folders and the number of false positives for this Mac in the release PR comment. Expected: zero false positives.
- [ ] Move one true orphan to the Trash through the app and put it back from History. Expected: it returns to its original path.

Any false positive blocks the release. Open an issue with the folder name and the app it belongs to, without personal paths.

## 11. Window, appearance and accessibility

Fake data mode is fine for this section.

- [ ] Resize the main window to its minimum size on every screen. Expected: nothing overlaps or is cut off, long names truncate, the Clean up footer and its button stay visible.
- [ ] Make the window very wide and full screen on every screen. Expected: the layout uses the space sensibly, the treemap redraws.
- [ ] Collapse the sidebar with the toolbar button, with View > Collapse Sidebar and with Control-Command-S. Expected: a rail of icons without text, the active section marked, the usage ring at the bottom, a tooltip with the name on every icon, and the detail screen uses the space. The same three ways expand it again, and the state is kept after quit and reopen.
- [ ] With the sidebar collapsed, hold Command and use Command-1 to Command-5. Expected: the numbers show on the icons and the sections switch.
- [ ] Open the confirmation sheet with many actions. Expected: the list scrolls and the buttons stay visible.
- [ ] Switch macOS between Light and Dark with the app open, on every screen, the sheet, onboarding, Settings and the menu bar popover. Expected: readable text and tier colors in both, no hardcoded white or black areas.
- [ ] Turn on Increase Contrast and a larger text size in System Settings > Accessibility. Expected: still readable, nothing cut off.
- [ ] Hold Command in the main window. Expected: every sidebar row shows its Command-number hint, and the hints go away on release and when another app comes to the front.
- [ ] Help > Keyboard Shortcuts, the question mark button in the toolbar, Command-?, Command-Slash, and Settings > Keyboard shortcuts > Show. Expected: each opens the same window with the shortcuts grouped by screen, and every listed shortcut does what the list says.
- [ ] Keyboard only: Command-1 to Command-5 switch screens, Tab reaches every control, Space toggles a checkbox, the sheet can be cancelled with Escape. Expected: a full approve flow is possible without the mouse.
- [ ] VoiceOver on the Clean up list, the sheet and the Overview. Expected: every control has a spoken label, rows read name, tier and size, and the data loss warning is spoken.
- [ ] The app icon in Finder, the Dock and the About window, and the menu bar glyph on a light and a dark menu bar. Expected: sharp at every size.

## 12. Release artifacts

After the release workflow ran, before announcing the version:

- [ ] The release page. Expected: `Fluff-X.Y.Z.dmg`, `Fluff-X.Y.Z.zip`, `fluff`, `fluff-X.Y.Z.tar.gz` and `SHA256SUMS`.
- [ ] `shasum -a 256 -c SHA256SUMS` in a folder with all downloads. Expected: every line says OK.
- [ ] `gh attestation verify Fluff-X.Y.Z.dmg --repo token-laundry/fluff`. Expected: verification succeeds and names the release workflow.
- [ ] `codesign --display --verbose=2 /Applications/Fluff.app`. Expected: `flags=0x10002(adhoc,runtime)`, and `lipo -archs /Applications/Fluff.app/Contents/MacOS/Fluff` lists both `x86_64` and `arm64`.
- [ ] `brew install --cask token-laundry/tap/fluff` on a Mac that never had the app. Expected: it installs, prints the caveats, and the app opens without a Gatekeeper prompt.
