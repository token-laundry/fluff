# Install

Fluff needs macOS 14 or newer. It runs on Apple silicon and Intel.

## TL;DR

- Pre-release. The app is signed ad hoc and is not notarized by Apple, so macOS blocks a downloaded copy on first launch until you allow it.
- Three ways to get it: build from source (no Gatekeeper prompt), the dmg from GitHub Releases, or Homebrew.
- Full Disk Access is optional. With an ad hoc signature macOS forgets the grant after every update, so you turn it on again once per version.

| Route | Gatekeeper prompt | Gets the CLI | Needs |
|---|---|---|---|
| Build from source | None | Yes | Xcode 16 or newer, XcodeGen |
| dmg from GitHub Releases | Yes, once per download | Separate download | Nothing |
| Homebrew cask | No, the cask removes the quarantine attribute | Separate download | Homebrew, and the tap to exist |

## Build from source

Needs Xcode 16 or newer and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/token-laundry/fluff.git
cd fluff
make test      # optional: build and run the tests
make install
```

`make install` copies:

| What | Where |
|---|---|
| The app | `/Applications/Fluff.app` |
| The `fluff` CLI | `~/.local/bin/fluff` |
| The rule catalog the CLI reads | `~/.local/share/fluff/rules` |

Put `~/.local/bin` on your `PATH` to run `fluff` by name. `PREFIX` and `APP_DIR` change the two locations, for example `make install APP_DIR=~/Applications`.

An app built on your own Mac carries no quarantine attribute, so it opens with a double click and no Gatekeeper prompt. `make app` builds `build/Fluff.app` without installing anything.

## The dmg from GitHub Releases

Available once the first release is published.

1. Open the [latest release](https://github.com/token-laundry/fluff/releases/latest) and download `Fluff-X.Y.Z.dmg`. `Fluff-X.Y.Z.zip` holds the same app.
2. Optional: [verify the download](#verify-a-download).
3. Open the dmg and drag `Fluff.app` onto the `Applications` link.
4. Eject the dmg and follow [First launch](#first-launch-of-a-downloaded-app).

### The CLI from a release

The CLI is a separate download on the same release page.

- `fluff-X.Y.Z.tar.gz` holds `bin/fluff` and `share/fluff/rules`. Keep the two folders next to each other, because the binary looks for its rules in `../share/fluff/rules`:

  ```bash
  tar -xzf fluff-X.Y.Z.tar.gz
  mkdir -p ~/.local/bin ~/.local/share/fluff
  cp fluff-X.Y.Z/bin/fluff ~/.local/bin/
  rm -rf ~/.local/share/fluff/rules
  cp -R fluff-X.Y.Z/share/fluff/rules ~/.local/share/fluff/
  ```

- `fluff` on its own is the bare binary. It reads the rule catalog of a `Fluff.app` in `/Applications` or `~/Applications`, so it only works next to an installed app.

A file downloaded with a browser carries the quarantine attribute, and macOS refuses to run a quarantined ad hoc signed binary. Remove it from the archive before you unpack it, or from the binary afterwards:

```bash
xattr -d com.apple.quarantine fluff-X.Y.Z.tar.gz
```

## Homebrew

The tap is [token-laundry/homebrew-tap](https://github.com/token-laundry/homebrew-tap). A new version reaches it shortly after its release, once a maintainer merges the bump.

```bash
brew install --cask token-laundry/tap/fluff
```

- The cask installs `Fluff.app` and removes the quarantine attribute from it, so there is no Gatekeeper prompt. It prints why in its caveats.
- The `fluff` CLI is not part of the cask. Get it from the release page or build from source.
- Update with `brew upgrade --cask fluff`. After an update turn Full Disk Access on again, see [below](#full-disk-access).

Background and the cask itself: [packaging/homebrew/README.md](../packaging/homebrew/README.md).

## First launch of a downloaded app

This applies to the dmg and the zip. It does not apply to a source build or to the Homebrew cask.

### Why macOS blocks it

A browser marks every download with the `com.apple.quarantine` attribute. On first launch Gatekeeper checks a quarantined app for a Developer ID signature and an Apple notarization ticket. Fluff has neither: the release is signed ad hoc, which keeps the app intact but says nothing about who built it. Gatekeeper refuses to open it and offers to move it to the Trash. Choose Done or Cancel, not Move to Trash.

What stands in for the missing Developer ID is the build attestation, see [Verify a download](#verify-a-download).

### Open it anyway

Pick one.

**System Settings**

1. Double click `Fluff.app` once and dismiss the warning.
2. Open System Settings > Privacy & Security and scroll to Security.
3. Click Open Anyway next to the line about Fluff, then confirm with Touch ID or your password.

macOS remembers the choice for this copy of the app. On macOS 14 a Control-click on the app followed by Open does the same. macOS 15 removed that shortcut.

**Terminal**

```bash
xattr -dr com.apple.quarantine /Applications/Fluff.app
```

This removes the quarantine attribute from the app and everything inside it. Gatekeeper then does not check it on launch. To see whether the attribute is there:

```bash
xattr -l /Applications/Fluff.app | grep com.apple.quarantine
```

No output means it is gone.

## Verify a download

Every release artifact has a build provenance attestation. It shows that the file was built by the release workflow of this repository, and from which commit. It needs the [GitHub CLI](https://cli.github.com).

```bash
gh attestation verify Fluff-X.Y.Z.dmg --repo token-laundry/fluff
```

The release also carries `SHA256SUMS`. With the downloaded files and `SHA256SUMS` in one folder:

```bash
shasum -a 256 -c SHA256SUMS --ignore-missing
```

## Full Disk Access

Optional. Without it Fluff still works and skips what macOS keeps closed: Mail, Messages, Safari, other apps' data in `~/Library/Containers` and `~/Library/Group Containers`, and some other protected folders. Sizes are lower and some findings are missing. The last onboarding step lists the folders a scan skipped for lack of permission.

Turn it on:

1. Open System Settings > Privacy & Security > Full Disk Access. The onboarding step "Full Disk Access" has a button that opens this pane.
2. Turn on Fluff in the list. If it is not listed, add `/Applications/Fluff.app` with the plus button.
3. Go back to Fluff. If the status does not change, quit and reopen the app.

You can see the status at any time under Settings > Show onboarding again.

### After every update

macOS ties a Full Disk Access grant to the identity in the app's code signature. A Developer ID signature has the same identity in every version. An ad hoc signature has none: it is only a hash of that exact build, so to macOS every new version is a different app. The switch in System Settings may still show as on, but the grant does not apply to the new build.

After each update:

1. Open System Settings > Privacy & Security > Full Disk Access.
2. Turn Fluff off and on again. If that does not help, select it, remove it with the minus button and add `/Applications/Fluff.app` again.
3. Quit and reopen Fluff.

Signs of a grant that no longer applies: a scan reports folders it could not read, and moving the data of other apps to the Trash fails with a message that macOS did not allow it.

This also applies to a source build, because every build has a new ad hoc signature. A Developer ID signature would remove this step. That is planned for when the app is announced more widely, see [design.md](design.md), section 5.

### The CLI

`fluff` run from a terminal uses the permissions of the terminal app. To let it read protected folders, give Full Disk Access to that terminal app.

## Where Fluff keeps its files

Everything is in your user account. Nothing is written outside it and nothing needs an admin password.

| Path | What |
|---|---|
| `~/Library/Application Support/Fluff/history.jsonl` | Free space and bytes per rule over time, for the forecast and the History charts |
| `~/Library/Application Support/Fluff/settings.json` | Settings |
| `~/Library/Application Support/Fluff/ignore.json` | Rules and paths you told it never to suggest |
| `~/Library/Application Support/Fluff/background.json` | When the daily quick scan last ran and which notifications were already sent |
| `~/Library/Logs/Fluff/actions.jsonl` | The action log: every cleanup action with time, rule, path, bytes, method and result |

Before version 0.4.0 the app was called Lint Trap and kept the same files in `~/Library/Application Support/LintTrap` and `~/Library/Logs/LintTrap`. On first start Fluff renames those two folders to the ones above, so history, settings and the action log carry over. If the new folder is already there, the old one is left where it is.

The files are created when first needed. The CLI and the app share them. Items a cleanup moved to the Trash stay in `~/.Trash` until you empty it or put them back from the History screen.

## Uninstall

1. In Fluff, open Settings and turn off "Open at login" if it is on. Then quit the app, also from the menu bar.
2. Remove the app:
   - Homebrew: `brew uninstall --cask fluff`. Add `--zap` to also remove the files in step 4.
   - Otherwise move `/Applications/Fluff.app` to the Trash.
3. Remove the CLI if you installed it: delete `~/.local/bin/fluff` and `~/.local/share/fluff`.
4. Optional, removes history, settings, the ignore list and the action log: move `~/Library/Application Support/Fluff` and `~/Library/Logs/Fluff` to the Trash, and `~/Library/Preferences/dev.tokenlaundry.fluff.plist` if it exists.
5. Optional: in System Settings > Privacy & Security > Full Disk Access, select Fluff and remove it with the minus button. Under General > Login Items & Extensions, remove it if it is still listed.

Uninstalling does not touch anything Fluff cleaned earlier. Items it moved to the Trash stay there until you empty it.
