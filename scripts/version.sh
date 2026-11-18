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
#   scripts/version.sh check                exit 1 when project.yml disagrees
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

check() {
    local version version_yml build widget_version widget_build
    version="$(read_version)"
    version_yml="$(sed -En 's/^ *CFBundleShortVersionString: *(&appVersion +)?"([^"]*)".*/\2/p' "$PROJECT_YML" | head -1)"
    if [[ "$version" != "$version_yml" ]]; then
        die "VERSION says $version, project.yml says ${version_yml:-nothing} — run 'scripts/version.sh set $version' (or bump)"
    fi
    build="$(read_build)"
    if [[ -f "$WIDGET_PLIST" ]]; then
        widget_version="$(plutil -extract CFBundleShortVersionString raw -o - "$WIDGET_PLIST")"
        widget_build="$(plutil -extract CFBundleVersion raw -o - "$WIDGET_PLIST")"
        if [[ "$widget_version" != "$version" || "$widget_build" != "$build" ]]; then
            die "widget Info.plist is $widget_version build $widget_build, expected $version build $build — run 'scripts/ios.sh gen'"
        fi
    else
        die "widget Info.plist missing — run 'scripts/ios.sh gen'"
    fi
    ok "VERSION $version matches project.yml and widget Info.plist (build $build)"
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
