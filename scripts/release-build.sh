#!/usr/bin/env bash
# Builds, signs and packages the release artifacts into build/dist:
#
#   Fluff-X.Y.Z.zip   the app, zipped with ditto
#   Fluff-X.Y.Z.dmg   the app plus an Applications link
#   fluff             the CLI binary. On its own it reads the rule catalog of an
#                        installed Fluff.app
#   fluff-X.Y.Z.tar.gz  the CLI with its rule catalog: bin/fluff and share/fluff/rules
#   SHA256SUMS           checksums of the four files above
#
# The version comes from version.txt. Signing is ad hoc with hardened runtime.
# The release workflow runs this same script, and so does `make release-local`.
# See docs/releasing.md.
#
# Usage: scripts/release-build.sh

set -euo pipefail

cd "$(dirname "$0")/.."

version="$(tr -d '[:space:]' < version.txt)"
[[ "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || {
    echo "version.txt does not hold a semantic version: '${version}'" >&2
    exit 1
}

work="build/release"
dist="build/dist"
archive="${work}/Fluff.xcarchive"
app="${work}/Fluff.app"
archs="arm64 x86_64"

step() { echo "==> $*"; }

fail() {
    echo "release build failed: $*" >&2
    exit 1
}

# Fails unless the binary holds exactly the architectures in ${archs}.
check_universal() {
    local found
    found="$(lipo -archs "$1" | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')"
    [[ "${found}" == "${archs}" ]] || fail "$1 has architectures '${found}', expected '${archs}'"
}

rm -rf "${work}" "${dist}"
mkdir -p "${work}" "${dist}"

step "Building Fluff ${version} (${archs})"
xcodegen generate --quiet
xcodebuild -project Fluff.xcodeproj -scheme FluffApp -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "${work}/DerivedData" \
    -archivePath "${archive}" -quiet archive \
    ARCHS="${archs}" ONLY_ACTIVE_ARCH=NO
cp -R "${archive}/Products/Applications/Fluff.app" "${app}"

step "Building the fluff CLI (${archs})"
swift build -c release --product fluff --arch arm64 --arch x86_64
cp .build/apple/Products/Release/fluff "${dist}/fluff"

step "Signing ad hoc with hardened runtime"
# Nested code first, then the bundle. No timestamp: ad hoc signatures cannot carry one.
if [[ -d "${app}/Contents/Frameworks" ]]; then
    find "${app}/Contents/Frameworks" -depth \( -name '*.framework' -o -name '*.dylib' \) -print0 |
        xargs -0 -n 1 codesign --force --sign - --options runtime --timestamp=none
fi
codesign --force --sign - --options runtime --timestamp=none \
    --identifier dev.tokenlaundry.fluff.cli "${dist}/fluff"
# The app carries the CLI, so an assistant can start `fluff mcp` with nothing else installed.
# The script signs the copy and then the app around it.
./scripts/embed-cli.sh "${dist}/fluff" "${app}"

step "Verifying"
codesign --verify --deep --strict --verbose=2 "${app}"
codesign --verify --strict --verbose=2 "${dist}/fluff"
# Read the whole output first. Piped into `grep -q`, codesign is killed by SIGPIPE
# when grep exits at the first match, and pipefail turns that into a failure.
signature="$(codesign --display --verbose=2 "${app}" 2>&1)"
[[ "${signature}" =~ flags=[^[:space:]]*runtime ]] ||
    fail "the app is not signed with hardened runtime"

app_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${app}/Contents/Info.plist")"
[[ "${app_version}" == "${version}" ]] ||
    fail "the app says version ${app_version}, version.txt says ${version}"

check_universal "${app}/Contents/MacOS/Fluff"
check_universal "${dist}/fluff"
check_universal "${app}/Contents/Helpers/fluff"
codesign --verify --strict --verbose=2 "${app}/Contents/Helpers/fluff"
"${app}/Contents/Helpers/fluff" rules > /dev/null ||
    fail "the CLI inside the app does not find the app's rule catalog"

cli_version="$("${dist}/fluff" --version)"
[[ "${cli_version}" == "${version}" ]] ||
    fail "the CLI says version ${cli_version}, version.txt says ${version}"

step "Packaging"
zip="${dist}/Fluff-${version}.zip"
dmg="${dist}/Fluff-${version}.dmg"
cli_tar="${dist}/fluff-${version}.tar.gz"

# The CLI finds its rules in ../share/fluff/rules, so the archive carries both.
cli_stage="${work}/cli/fluff-${version}"
mkdir -p "${cli_stage}/bin" "${cli_stage}/share/fluff/rules"
cp "${dist}/fluff" "${cli_stage}/bin/fluff"
cp Sources/FluffKit/Resources/rules/*.json "${cli_stage}/share/fluff/rules/"
codesign --verify --strict "${cli_stage}/bin/fluff"
"${cli_stage}/bin/fluff" rules > /dev/null ||
    fail "the packaged CLI cannot load its rule catalog"
tar -czf "${cli_tar}" -C "${work}/cli" "fluff-${version}"

ditto -c -k --keepParent "${app}" "${zip}"

staging="${work}/dmg"
mkdir -p "${staging}"
cp -R "${app}" "${staging}/Fluff.app"
ln -s /Applications "${staging}/Applications"
hdiutil create -volname "Fluff ${version}" -srcfolder "${staging}" \
    -fs HFS+ -format UDZO -ov -quiet "${dmg}"

step "Writing SHA256SUMS"
(
    cd "${dist}"
    shasum -a 256 "Fluff-${version}.dmg" "Fluff-${version}.zip" fluff "fluff-${version}.tar.gz" > SHA256SUMS
    shasum -a 256 -c SHA256SUMS
)

step "Done"
ls -l "${dist}"
