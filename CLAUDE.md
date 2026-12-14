# Fluff

Native macOS app that shows disk health, what is using the space, and what can safely be removed. It recommends and explains. The user approves every cleanup. Swift 6, SwiftUI, macOS 14+.

Read [docs/design.md](docs/design.md) before changing anything. It defines the safety model, the rule format and the module interfaces every feature builds on. Read [docs/releasing.md](docs/releasing.md) before touching CI, versions or commit conventions.

## Working agreement

- One session, one issue. Do the issue you were given and nothing else.
- Branch `feat/<issue-number>-<slug>` from `main` (`fix/`, `docs/`, `chore/` for those kinds of work). Open a PR that says `Closes #<n>`.
- Conventional commits with a scope when it helps: `feat(scan): ...`. Scopes: `scan`, `rules`, `clean`, `health`, `app`, `cli`, `release`. The PR title follows the same format because PRs are squash merged.
- Do not merge your own PR. Do not push to `main`.
- If the issue needs a change to the interfaces in section 12 of the design, say so in the PR description. Other sessions depend on them.
- If the work changes a decision in `docs/design.md`, update that file in the same PR.

## Definition of done

- `swift build` and `swift test` pass.
- New logic in `FluffKit` has unit tests.
- A new rule has a fixture test for a match and for a non-match, and passes catalog validation.
- Works in light and dark appearance, with keyboard only, and with VoiceOver labels on controls.

## Hard rules

- Nothing is deleted outside the delete engine in `FluffKit/Clean`. No `rm`, no `FileManager.removeItem` anywhere else.
- Tests never delete, trash or run cleanup commands outside a temporary directory they created.
- No network calls except the optional GitHub Releases version check. No analytics, no telemetry.
- No third-party dependencies. Ask in an issue first.
- No root, no privileged helper, no `sh -c`. External tools run through `Process` with an argument array.
- No hardcoded sizes or savings in UI copy or docs. Compute them.
- No AI attribution in commits, PRs or files: no `Co-Authored-By` trailers for assistants, no "generated with" lines.
- Never put a real person's name, email address, account id, home directory path or machine name in the repo. Use `~` and placeholders in examples and fixtures.
- No em dashes and no emojis in repo files. English for code, comments and docs.

## Layout

| Path | Owns |
|------|------|
| `Sources/FluffKit/Scan/` | Directory reading, the scanner, the size tree |
| `Sources/FluffKit/Rules/` | Rule model, catalog loading and validation, matchers |
| `Sources/FluffKit/Clean/` | Plans, the guard, the executor, the action log |
| `Sources/FluffKit/Health/` | Volume info, SMART status, history, forecast |
| `Sources/FluffKit/Resources/rules/` | The rule catalog, one JSON file per rule |
| `Sources/FluffKit/CLI/` | CLI argument parsing, commands and output |
| `Sources/fluff/` | CLI entry point |
| `Sources/FluffApp/` | SwiftUI app |
| `docs/` | Design and release process |
