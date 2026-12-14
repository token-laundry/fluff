# Branching, commits and releases

## TL;DR

- `main` is the only long-lived branch and is always releasable.
- Work happens on short `feat/<issue>-<slug>` branches, merged by squash through a PR.
- Conventional commits drive the version number and the changelog.
- A bot keeps one open "release PR". Merging it is the release. Nothing else is.
- GitHub Actions builds, signs and publishes. No release is built on a laptop.

## Why not a long-lived release branch

The obvious alternative is `feature -> release -> main`, where `main` only moves when a version ships. It was considered and dropped:

| Concern | Long-lived release branch | Trunk + release PR |
|---|---|---|
| Control over when users get a version | Merge `release` into `main` | Merge the release PR |
| Hiding unreleased work | Does not hide it, the repo is public either way | Same |
| Extra merges per change | Two (into `release`, then `main`) | One |
| Drift and back-merges | Yes, hotfixes must land twice | None |
| Changelog and version bump | Manual | Generated from commits |
| Supporting several versions at once | Good fit | Not needed, one supported version |

The release PR gives the same gate (a human decides when to ship) without a second branch to keep in sync. If Fluff ever has to patch an old version while a new one is in progress, add a `release/x.y` branch at that point and not before.

## Branches

| Branch | Purpose | Lifetime |
|---|---|---|
| `main` | Integration. Protected. Always green | Forever |
| `feat/<issue>-<slug>` | One issue, one branch, one PR. Same pattern for `fix/`, `docs/`, `chore/` | Days |
| `release-please--branches--main` | Owned by the release bot. Never edited by hand | Recreated per release |

Rules on `main`: pull request required, CI must pass, linear history, squash merge only, no force push, no direct push.

## Commits

Conventional commits. Because PRs are squash merged, the PR title becomes the commit on `main`, so CI checks the PR title and not every commit on the branch.

| Type | Effect on version (while 0.x) | In changelog |
|---|---|---|
| `feat` | minor | Features |
| `fix`, `perf` | patch | Fixes |
| `feat!`, `fix!`, or `BREAKING CHANGE:` footer | minor while 0.x, major after 1.0 | Breaking |
| `docs`, `test`, `ci`, `chore`, `refactor`, `build` | none | hidden |

Scopes match the code areas: `scan`, `rules`, `clean`, `health`, `app`, `cli`, `release`.

Hard rules for commit messages and PRs:

- No AI attribution of any kind: no `Co-Authored-By` trailers for assistants, no "generated with" lines.
- Authors use a GitHub noreply address. No personal or work email addresses.
- No em dashes, no emojis.

## Versioning

SemVer. `0.x` until the delete engine has survived real use, then `1.0.0`.

A rule catalog change is a `feat(rules)` or `fix(rules)` like any other change. A rule that starts deleting something it did not delete before is called out in the PR description and the changelog entry.

## Release flow

```
feat/12-scanner --PR, squash--> main --bot updates--> release PR --human merges--> tag vX.Y.Z --> build --> GitHub Release --> tap
```

1. PRs merge into `main`. On every push to `main` the release workflow runs [release-please](https://github.com/googleapis/release-please) with `release-type: simple`.
2. release-please opens or updates one PR titled `chore(main): release X.Y.Z`. It contains the version bump (`version.txt` plus the marked line in `project.yml`) and the generated `CHANGELOG.md`.
3. When a maintainer wants to ship, they merge that PR. That is the only manual step.
4. release-please tags `vX.Y.Z` and creates the GitHub Release. The same workflow run continues with the build job, gated on the `release_created` output. It is one workflow on purpose: a tag pushed with the default `GITHUB_TOKEN` does not trigger other workflows.
5. The build job, on a macOS runner with a pinned Xcode version:
   - builds a universal (arm64 + x86_64) release archive
   - signs ad hoc (`codesign --sign -`), with hardened runtime
   - packages `Fluff-X.Y.Z.zip` and `Fluff-X.Y.Z.dmg`, plus the `fluff` CLI binary and `fluff-X.Y.Z.tar.gz`, which holds the binary together with its rule catalog (`bin/fluff`, `share/fluff/rules`). The bare binary reads the catalog of an installed `Fluff.app`
   - writes `SHA256SUMS`
   - creates a build provenance attestation for every artifact
   - uploads everything to the GitHub Release
6. A final job opens a PR in `token-laundry/homebrew-tap` that bumps the cask version and checksum. It copies `packaging/homebrew/Casks/fluff.rb` from the tag, fills in the version and the dmg line of `SHA256SUMS` with `scripts/bump-cask.sh`, and pushes `bump/fluff-X.Y.Z`. A maintainer merges that PR in the tap. The job is skipped, and the release still succeeds, when the secret `HOMEBREW_TAP_TOKEN` is missing or the release is a prerelease. Setup: [packaging/homebrew/README.md](../packaging/homebrew/README.md).

Moving to Developer ID later changes step 5 only: the signing identity comes from repository secrets and a `notarytool` step is added.

### Trust without a Developer ID

Ad hoc signing proves nothing about who built the app. Two things compensate:

- Build provenance: `gh attestation verify Fluff-X.Y.Z.dmg --repo token-laundry/fluff` shows the artifact came from this repo's workflow at a given commit.
- Reproducible path: `make install` builds the same app from source with no Gatekeeper prompt.

### Trying a build before it is released

Every PR and every push to `main` uploads the built app as a workflow artifact (kept 14 days). It is not a release and has no tag. For a wider test round, mark the release PR with a `Release-As: X.Y.Z-rc.1` commit footer to cut a prerelease.

To test the packaging itself, `make release-local` runs the same script as the release workflow (`scripts/release-build.sh`) and writes the zip, the dmg, the CLI binary and `SHA256SUMS` to `build/dist`. It does not attest or publish anything.

### Hotfix

Same flow. `fix:` PR into `main`, merge the release PR. There is no separate hotfix branch because there is no second line of development.

## First release

One-time steps for a person with admin rights on the repository. Nothing in this repository changes settings, creates repositories or stores secrets. Do them in this order.

### Before the release PR exists

1. **Let the workflow open pull requests.** Settings > Actions > General > Workflow permissions: turn on "Allow GitHub Actions to create and approve pull requests". Without it the `Release PR` job fails when release-please tries to open the PR. The organization has the same switch, and it has to allow it first. After changing it, rerun the failed `Release` run or merge any PR into `main`.
2. **Keep immutable releases off.** Settings > General > Releases: leave "Enable release immutability" off. release-please publishes the GitHub Release first, and the `publish` job uploads the artifacts to it afterwards. An immutable release refuses those uploads.
3. **Add a ruleset on `main`.** Settings > Rules > Rulesets > New branch ruleset, targeting the default branch, enforcement Active:
   - Require a pull request before merging, with squash as the only allowed merge method
   - Require status checks to pass: `Build and test` and `PR title`. These are the job names in `ci.yml`
   - Require linear history
   - Block force pushes
   - Restrict deletions

   No bypass is needed for the release workflow. It never pushes to `main`: it pushes the release branch and the tag, and the release itself is a PR merged by a person.
4. **Optional: the Homebrew tap.** Create `token-laundry/homebrew-tap` and the `HOMEBREW_TAP_TOKEN` secret as described in [packaging/homebrew/README.md](../packaging/homebrew/README.md#one-time-setup). Without the secret the `tap` job passes and does nothing, and the cask can be copied to the tap by hand later.

### The release PR

5. **Check the version.** The manifest starts at `0.0.0`. With `bump-minor-pre-major` a `feat` commit bumps the minor version, so the first release PR is `chore(main): release 0.1.0`. If it proposes anything else, stop and find out why before merging.
6. **Get CI to run on it.** A pull request opened with the default `GITHUB_TOKEN` does not trigger workflows, so the release PR shows no checks and the ruleset blocks the merge. Close the PR and reopen it: the reopen event comes from a person and starts `ci.yml`. Do the same after release-please pushed new commits to the PR, because those pushes do not trigger CI either.

   ```bash
   gh pr close <number> --repo token-laundry/fluff
   gh pr reopen <number> --repo token-laundry/fluff
   ```

7. **Run the manual checklist.** Go through [manual-test.md](manual-test.md) on the build of that commit and put the result in a comment on the release PR.
8. **Merge the release PR** with squash. That is the release.

### After the merge

9. Watch the `Release` run: `Release PR`, `Build and sign`, `Attest and publish`, `Bump the Homebrew cask`. If the macOS job is not picked up, see [Known weakness](#known-weakness-hosted-macos-runners).
10. Verify the published dmg:

    ```bash
    gh release download vX.Y.Z --repo token-laundry/fluff --dir /tmp/fluff-release
    cd /tmp/fluff-release
    shasum -a 256 -c SHA256SUMS
    gh attestation verify Fluff-X.Y.Z.dmg --repo token-laundry/fluff
    ```

11. Finish section 12 of [manual-test.md](manual-test.md) on the downloaded dmg.
12. If the tap is set up, merge the `fluff X.Y.Z` PR in `token-laundry/homebrew-tap`.

Steps 5 to 12 repeat for every release. Steps 1 to 4 are done once.

## CI

| Workflow | Trigger | Does |
|---|---|---|
| `ci.yml` | PR, push to `main` | `swift build`, `swift test`, rule catalog validation, app build, PR title check, uploads the app artifact |
| `release.yml` | push to `main` | release-please, then build, publish and open the tap PR when a release was created |

Workflow rules:

- Third-party actions are pinned to a full commit SHA. Dependabot keeps them current.
- `permissions:` is set per job and starts from `contents: read`.
- `persist-credentials: false` on checkout unless the job has to push.
- The PR title check is a short script in the repo, not a third-party action.
- One secret: `HOMEBREW_TAP_TOKEN`, a fine-grained token that can write to the tap repository only. Only the `tap` job reads it. Developer ID signing will add more later.

### Known weakness: hosted macOS runners

GitHub-hosted macOS runners are sometimes not assigned in time. The job waits in the queue and fails after about 15 minutes with "The job was not acquired by Runner of type hosted", before any step ran. It says nothing about the change.

- On a PR or on `main`: rerun the failed job (`gh run rerun <run id> --failed --repo token-laundry/fluff`, or "Re-run failed jobs" in the Actions tab).
- In the `Release` run after a release PR was merged: rerun the failed jobs of that same run. The tag and the GitHub Release already exist, and release-please does not run again, so the build continues from `Build and sign` with the outputs of the first attempt. Do not create a new tag or a new release by hand.

Nothing in the workflows retries this on its own.
