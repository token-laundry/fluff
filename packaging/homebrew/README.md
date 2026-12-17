# Homebrew tap

Everything needed to serve Fluff from `token-laundry/homebrew-tap`:

```bash
brew install --cask token-laundry/tap/fluff
```

The tap repository exists and the secret is set. [One-time setup](#one-time-setup) stays as the record of how, and for renewing the token.

## What is here

| File | Purpose |
|---|---|
| `Casks/fluff.rb` | The cask, with a placeholder `version` and `sha256`. This copy is the source. Change the cask here, not in the tap |
| `../../scripts/bump-cask.sh` | Rewrites `version` and `sha256` and drops the placeholder comment |
| `../../scripts/test-bump-cask.sh` | Tests the rewrite on a copy of the cask |
| `tap` job in `.github/workflows/release.yml` | Copies the cask to the tap with the real values and opens a pull request |

## How a release reaches the tap

1. The `publish` job uploads the dmg, the zip, the CLI binary and `SHA256SUMS` to the GitHub Release.
2. The `tap` job downloads `SHA256SUMS` from that release and takes the line for `Fluff-X.Y.Z.dmg`.
3. It clones the tap, copies `packaging/homebrew/Casks/fluff.rb` from the release tag to `Casks/fluff.rb`, and runs `scripts/bump-cask.sh X.Y.Z <sha256> Casks/fluff.rb`.
4. It pushes the branch `bump/fluff-X.Y.Z` and opens a pull request titled `fluff X.Y.Z`.
5. A maintainer merges it. Until then `brew` keeps serving the previous version.

The job does nothing, and the release still succeeds, when:

- the secret `HOMEBREW_TAP_TOKEN` is not set
- the release is a prerelease (`X.Y.Z-rc.1`). The cask follows the latest stable release, like its `livecheck`
- the tap already holds that version

Running the job again for the same release updates the same branch and does not open a second pull request.

## One-time setup

These need a person with owner rights in the `token-laundry` organization. Nothing in this repository creates repositories, tokens or secrets.

1. Create the public repository `token-laundry/homebrew-tap`. The name matters: `brew` maps `token-laundry/tap` to `homebrew-tap`. Initialize it with a README so `main` exists. The first bump pull request adds `Casks/fluff.rb`.
2. Protect `main` in the tap: require a pull request, no force pushes.
3. Create a fine-grained personal access token:
   - Resource owner: `token-laundry`
   - Repository access: only `token-laundry/homebrew-tap`
   - Repository permissions: `Contents: Read and write`, `Pull requests: Read and write`. `Metadata: Read-only` is added automatically. Nothing else
   - Expiration: one year at most. Put the renewal date in a calendar
4. Store it in `token-laundry/fluff` as the repository secret `HOMEBREW_TAP_TOKEN` (Settings > Secrets and variables > Actions).
5. Either wait for the next release, or copy the cask to the tap by hand for a release that already exists: `scripts/bump-cask.sh <version> <sha256 of the dmg> <path to the tap>/Casks/fluff.rb`.

The token can push branches and open pull requests in the tap and can do nothing in any other repository. The `tap` job is the only job that reads it, and that job has `contents: read` on this repository.

### GitHub App instead of a token

A GitHub App does not expire and is not tied to a person. It costs more setup: create an App with `Contents: Read and write` and `Pull requests: Read and write`, install it on `token-laundry/homebrew-tap` only, store the App id and private key as secrets, and add a step to the `tap` job that mints an installation token (`actions/create-github-app-token`, pinned to a commit SHA) in place of `secrets.HOMEBREW_TAP_TOKEN`. Use the token while one maintainer ships releases. Move to the App when that stops being true.

## What the tap repository contains

```
homebrew-tap/
  README.md             install command and a link back to this repository
  Casks/
    fluff.rb        written by the release workflow, not edited by hand
```

Optional: a workflow in the tap that runs `brew style` and `brew audit --cask` on pull requests.

## Cask decisions

Checked against Homebrew 7.0.19 and its documentation.

- **Quarantine.** Homebrew sets `com.apple.quarantine` on cask downloads so that Gatekeeper checks them, and the `--no-quarantine` flag is gone. Fluff is signed ad hoc and not notarized, so a quarantined copy is blocked on first launch. The cask removes the attribute from the installed app in `postflight_steps`, and the caveats say so. This only works in a third-party tap: casks in `homebrew/cask` must pass Gatekeeper without a bypass. See [Homebrew security and supply chain](https://docs.brew.sh/Homebrew-Security-and-Supply-Chain#casks-have-a-different-trust-model) and [Acceptable Casks](https://docs.brew.sh/Acceptable-Casks).
- **`postflight_steps`, not `postflight do`.** The structured step blocks are the current form. Ruby flight blocks are rejected in official taps and remain only "temporarily for third-party tap compatibility". See the [Cask Cookbook](https://docs.brew.sh/Cask-Cookbook#stanza-flight_steps). The step uses `must_succeed: false`: if `xattr` fails the install still completes and the caveats give the manual command.
- **Tap trust.** Since Homebrew 6, taps outside the official ones need explicit trust. Installing by the full name `token-laundry/tap/fluff` trusts that one cask. After `brew tap token-laundry/tap`, the short name needs `brew trust --cask token-laundry/tap/fluff` first. See [Tap Trust](https://docs.brew.sh/Tap-Trust).
- **No `binary` stanza.** A cask installs from one download, and the dmg holds only `Fluff.app`. The `fluff` CLI is a separate release asset and is not inside the app bundle, so there is nothing for `binary` to link. If the CLI moves into the bundle, add `binary "#{appdir}/Fluff.app/Contents/<path>/fluff"`.
- **`zap`** removes `~/Library/Application Support/Fluff`, `~/Library/Logs/Fluff` and the preferences of `dev.tokenlaundry.fluff`. It runs only on `brew uninstall --zap`.
- **`livecheck`** uses `:github_latest`, which ignores prereleases.

## Checking a change to the cask

```bash
scripts/test-bump-cask.sh
```

`brew style` and `brew audit --cask` only apply the cask rules to a file inside a tap, so use a scratch tap:

```bash
brew tap-new --no-git scratch/local
tap="$(brew --repository)/Library/Taps/scratch/homebrew-local"
mkdir -p "${tap}/Casks"
cp packaging/homebrew/Casks/fluff.rb "${tap}/Casks/"
brew style scratch/local
brew trust --cask scratch/local/fluff
brew audit --cask --strict scratch/local/fluff
brew untrust --cask scratch/local/fluff
brew untap scratch/local
```

`brew audit --cask --online` and a real install need a published release.
