#!/usr/bin/env bash
# Puts the linttrap CLI inside the app bundle and signs both ad hoc.
#
#   scripts/embed-cli.sh <linttrap binary> <LintTrap.app>
#
# The binary goes to Contents/Helpers, not Contents/MacOS: on a file system that ignores case
# it would replace the app's own executable there. Adding a file breaks the app's signature,
# so the copy is signed first and the app after it.
set -euo pipefail

[[ $# -eq 2 ]] || { echo "usage: $0 <linttrap binary> <LintTrap.app>" >&2; exit 1; }
binary="$1"
app="$2"
[[ -f "${binary}" ]] || { echo "error: ${binary} is not a file" >&2; exit 1; }
[[ -d "${app}/Contents/MacOS" ]] || { echo "error: ${app} is not an app bundle" >&2; exit 1; }

helpers="${app}/Contents/Helpers"
mkdir -p "${helpers}"
cp "${binary}" "${helpers}/linttrap"
chmod 755 "${helpers}/linttrap"

codesign --force --sign - --options runtime --timestamp=none \
    --identifier dev.tokenlaundry.linttrap.cli "${helpers}/linttrap"
if [[ -d "${app}/Contents/Frameworks" ]]; then
    find "${app}/Contents/Frameworks" -depth \( -name '*.framework' -o -name '*.dylib' \) -print0 |
        xargs -0 -n 1 codesign --force --sign - --options runtime --timestamp=none
fi
codesign --force --sign - --options runtime --timestamp=none "${app}"
codesign --verify --deep --strict "${app}"
