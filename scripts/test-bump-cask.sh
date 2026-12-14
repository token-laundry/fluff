#!/usr/bin/env bash
# Tests scripts/bump-cask.sh against the cask in packaging/homebrew.
# Works on a copy in a temporary directory and leaves the repo untouched.
#
# Usage: scripts/test-bump-cask.sh

set -euo pipefail

cd "$(dirname "$0")/.."

source_cask="packaging/homebrew/Casks/fluff.rb"
work="$(mktemp -d)"
cask="${work}/fluff.rb"
digest="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
failures=0

check() {
    local name="$1"
    shift
    if "$@" > /dev/null 2>&1; then
        echo "ok    ${name}"
    else
        echo "FAIL  ${name}"
        failures=$((failures + 1))
    fi
}

refuses() { ! scripts/bump-cask.sh "$@"; }
unchanged() { cmp -s "${source_cask}" "${cask}"; }

cp "${source_cask}" "${cask}"

check "rejects a version that is not semantic" refuses "1.2" "${digest}" "${cask}"
check "rejects a tag instead of a version" refuses "v1.2.3" "${digest}" "${cask}"
check "rejects a short digest" refuses "1.2.3" "abc123" "${cask}"
check "rejects an uppercase digest" refuses "1.2.3" "$(tr a-f A-F <<< "${digest}")" "${cask}"
check "rejects the placeholder digest" refuses "1.2.3" "$(printf '0%.0s' {1..64})" "${cask}"
check "rejects a missing file" refuses "1.2.3" "${digest}" "${work}/missing.rb"
check "rejects a missing argument" refuses "1.2.3" "${digest}"
check "leaves the file alone after a rejection" unchanged

check "rewrites the placeholders" scripts/bump-cask.sh "1.2.3" "${digest}" "${cask}"
check "writes the version" grep -q -x '  version "1.2.3"' "${cask}"
check "writes the digest" grep -q -x "  sha256 \"${digest}\"" "${cask}"
check "drops the placeholder comment" bash -c "! grep -q -i placeholder '${cask}'"
check "drops the placeholder digest" bash -c "! grep -q 0000000000 '${cask}'"
check "keeps the url interpolation" grep -q -F 'download/v#{version}/Fluff-#{version}.dmg' "${cask}"
check "changes nothing else" bash -c \
    "[[ \"\$(diff <(grep -v -E '^  (version|sha256|#) ' '${source_cask}') <(grep -v -E '^  (version|sha256|#) ' '${cask}') | wc -l)\" -eq 0 ]]"

check "bumps an already bumped cask" scripts/bump-cask.sh "1.3.0-rc.1" "${digest/0/f}" "${cask}"
check "writes the prerelease version" grep -q -x '  version "1.3.0-rc.1"' "${cask}"
check "keeps exactly one version stanza" bash -c "[[ \"\$(grep -c '^  version ' '${cask}')\" -eq 1 ]]"

printf '  sha256 "%s"\n' "${digest}" >> "${cask}"
check "rejects a cask with two sha256 stanzas" refuses "1.4.0" "${digest}" "${cask}"

echo "left the work directory in place: ${work}"
[[ "${failures}" -eq 0 ]] || { echo "${failures} failed" >&2; exit 1; }
echo "all passed"
