#!/usr/bin/env bash
# Rewrites the version and sha256 stanzas of a Homebrew cask in place.
# The release workflow runs this on the copy of
# packaging/homebrew/Casks/fluff.rb that goes to the tap.
# See packaging/homebrew/README.md.
#
# Usage: scripts/bump-cask.sh <version> <sha256> <cask file>

set -euo pipefail

fail() {
    echo "bump-cask: $*" >&2
    exit 1
}

[[ $# -eq 3 ]] || fail "usage: scripts/bump-cask.sh <version> <sha256> <cask file>"

version="$1"
sha256="$2"
cask="$3"

[[ "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] ||
    fail "not a semantic version: '${version}'"
[[ "${sha256}" =~ ^[0-9a-f]{64}$ ]] ||
    fail "not a lowercase sha256 digest: '${sha256}'"
[[ "${sha256}" =~ ^0+$ ]] && fail "refusing to write the placeholder digest"
[[ -f "${cask}" ]] || fail "no such file: ${cask}"

# Exactly one of each, so a cask that grew per-architecture stanzas fails
# here instead of being half rewritten.
count() { grep -c -E "^  $1 \"[^\"]*\"\$" "${cask}" || true; }
[[ "$(count version)" == "1" ]] || fail "expected exactly one version stanza in ${cask}"
[[ "$(count sha256)" == "1" ]] || fail "expected exactly one sha256 stanza in ${cask}"

tmp="$(mktemp "${cask}.XXXXXX")"
sed -E \
    -e "s|^  version \"[^\"]*\"\$|  version \"${version}\"|" \
    -e "s|^  sha256 \"[^\"]*\"\$|  sha256 \"${sha256}\"|" \
    -e '/^  # PLACEHOLDERS\./,/^  # scripts\/bump-cask\.sh /d' \
    "${cask}" > "${tmp}"
# Check the result before it replaces the cask.
grep -q -x -F "  version \"${version}\"" "${tmp}" || fail "version was not written, see ${tmp}"
grep -q -x -F "  sha256 \"${sha256}\"" "${tmp}" || fail "sha256 was not written, see ${tmp}"
[[ "$(tail -n 1 "${tmp}")" == "end" ]] || fail "the rewrite truncated the cask, see ${tmp}"

chmod 0644 "${tmp}"
mv "${tmp}" "${cask}"

echo "bump-cask: ${cask} is now ${version} (${sha256})"
