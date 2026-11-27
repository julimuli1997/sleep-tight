#!/usr/bin/env bash
# =============================================================================
# One version number, one place.
#
# `VERSION` in the repo root is the truth. This writes it into
# `ios/project.yml`, so the app carries it in its Info.plist and Settings shows it
# from the bundle — no version string in Swift, because a hardcoded one is a lie
# the moment somebody bumps the file.
#
#   scripts/version.sh show                 print version + build
#   scripts/version.sh bump [major|minor|patch]   default: minor
#   scripts/version.sh set 0.4.2            explicit, build number still climbs
#   scripts/version.sh check                exit 1 when project.yml or either Info.plist disagrees
#   scripts/version.sh tag                  write an annotated vX.Y.Z tag on HEAD
#
# Rule for this project (docs/versioning.md): pre-release is 0.x.y — a delivered
# round bumps the minor, a fix inside a round bumps the patch, the build number
# always climbs. "This is the release" sets 1.0.0, once, deliberately.
# =============================================================================
set -Eeuo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION_FILE="$REPO_ROOT/VERSION"
PROJECT_YML="$REPO_ROOT/ios/project.yml"
WIDGET_PLIST="$REPO_ROOT/ios/SleepTrackerWidget/Info.plist"
APP_PLIST="$REPO_ROOT/ios/SleepTracker/Info.plist"

die() { printf '\033[31merror\033[0m %s\n' "$*" >&2; exit 1; }
note() { printf '     %s\n' "$*"; }
ok() { printf '\033[32m ok \033[0m %s\n' "$*"; }
log() { printf '\033[36m==>\033[0m %s\n' "$*"; }

read_version() {
    [[ -f "$VERSION_FILE" ]] || die "no VERSION file at $VERSION_FILE"
    local raw
    raw="$(tr -d '[:space:]' < "$VERSION_FILE")"
    [[ "$raw" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "VERSION is not X.Y.Z: '$raw'"
    printf '%s' "$raw"
}

read_build() {
    local build
    build="$(sed -En 's/^ *CFBundleVersion: *(&appBuild +)?"([0-9]+)".*/\2/p' "$PROJECT_YML" | head -1)"
    printf '%s' "${build:-0}"
}

# Writes version + build into project.yml. Both lines are unique there, and the
# write is a no-op if the values already match.
write_project() {
    local version="$1" build="$2"
    python3 - "$PROJECT_YML" "$version" "$build" <<'PY'
import re, sys
path, version, build = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path).read()
new, n_ver = re.subn(r'(CFBundleShortVersionString: *(?:&appVersion +)?")[^"]*(")',
                     r'\g<1>' + version + r'\g<2>', text)
new, n_build = re.subn(r'(CFBundleVersion: *(?:&appBuild +)?")[^"]*(")',
                       r'\g<1>' + build + r'\g<2>', new)
if n_ver != 1 or n_build != 1:
    sys.exit(f"expected exactly one version/build line in project.yml, "
             f"found {n_ver}/{n_build}")
if new != text:
    open(path, "w").write(new)
PY
}

bump() {
    local kind="${1:-minor}" current major minor patch
    current="$(read_version)"
    IFS=. read -r major minor patch <<<"$current"
    case "$kind" in
        major) major=$((major + 1)); minor=0; patch=0 ;;
        minor) minor=$((minor + 1)); patch=0 ;;
        patch) patch=$((patch + 1)) ;;
        *) die "bump takes major, minor or patch (got '$kind')" ;;
    esac
    apply "$major.$minor.$patch"
}

apply() {
    local version="$1" build
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "not X.Y.Z: '$version'"
    build=$(( $(read_build) + 1 ))
    printf '%s\n' "$version" > "$VERSION_FILE"
    write_project "$version" "$build"
    ok "$(read_version) build $build"
    note "project.yml updated — 'scripts/ios.sh gen' before the next build"
}

# An annotated tag, because "0.4" is a name people ask for later. Idempotent: a tag
# that already exists is reported instead of failing, so re-running after a bump that
# was already tagged is harmless.
tag() {
    local version name
    version="$(read_version)"
    name="v$version"
    if git -C "$REPO_ROOT" rev-parse -q --verify "refs/tags/$name" >/dev/null; then
        ok "tag $name exists already ($(git -C "$REPO_ROOT" rev-parse --short "$name"))"
    else
        git -C "$REPO_ROOT" tag -a "$name" -m "Sleep Tight $version (build $(read_build))"
        ok "tag $name on $(git -C "$REPO_ROOT" rev-parse --short HEAD)"
    fi
    note "push it with: git push origin $name"
}

# One value out of an Info.plist. `plutil` is the macOS tool; a Linux host has python3
# but no plutil, and this check has to run there too — a stale app plist is exactly the
# defect nobody sees without opening Xcode.
plist_value() {
    local file="$1" key="$2"
    if command -v plutil >/dev/null 2>&1; then
        plutil -extract "$key" raw -o - "$file" 2>/dev/null && return 0
    fi
    python3 - "$file" "$key" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as handle:
    value = plistlib.load(handle).get(sys.argv[2])
if value is None:
    sys.exit(1)
print(value)
PY
}

# Both bundles have to agree with VERSION, not just project.yml. The app plist is what
# Settings and `devicectl device info apps` report — the 0.5.0 release shipped it stale
# as 0.4.5/13 and nothing noticed. The appex plist is what Xcode validates against the
# parent at signing time ("CFBundleVersion of an app extension must match that of its
# containing parent app"). Either one going stale is a broken release, so both are
# compared here, and `ios.sh gen` is the one command that fixes both.
check_plist() {
    local label="$1" path="$2" version="$3" build="$4" got_version got_build
    [[ -f "$path" ]] || die "$label Info.plist missing at ${path#"$REPO_ROOT"/} — run 'scripts/ios.sh gen'"
    got_version="$(plist_value "$path" CFBundleShortVersionString || true)"
    got_build="$(plist_value "$path" CFBundleVersion || true)"
    if [[ "$got_version" != "$version" || "$got_build" != "$build" ]]; then
        die "$label Info.plist is ${got_version:-unreadable} build ${got_build:-unreadable}, expected $version build $build — run 'scripts/ios.sh gen'"
    fi
}

check() {
    local version version_yml build
    version="$(read_version)"
    version_yml="$(sed -En 's/^ *CFBundleShortVersionString: *(&appVersion +)?"([^"]*)".*/\2/p' "$PROJECT_YML" | head -1)"
    if [[ "$version" != "$version_yml" ]]; then
        die "VERSION says $version, project.yml says ${version_yml:-nothing} — run 'scripts/version.sh set $version' (or bump)"
    fi
    build="$(read_build)"
    check_plist app "$APP_PLIST" "$version" "$build"
    check_plist widget "$WIDGET_PLIST" "$version" "$build"
    ok "VERSION $version matches project.yml, the app and the widget Info.plist (build $build)"
}

case "${1:-show}" in
    show)
        # Assign before printing: a failing `read_version` inside a `printf`
        # argument would be swallowed by the substitution, and the script would
        # print an empty version and exit 0 — the one outcome a version tool must
        # never produce.
        current="$(read_version)"
        printf '%s build %s\n' "$current" "$(read_build)"
        ;;
    bump)  shift; bump "${1:-minor}" ;;
    set)   shift; [[ $# -eq 1 ]] || die "set needs a version like 1.0.0"; apply "$1" ;;
    check) check ;;
    tag)   tag ;;
    *) die "unknown command '$1' — try: show | bump [major|minor|patch] | set X.Y.Z | check | tag" ;;
esac
