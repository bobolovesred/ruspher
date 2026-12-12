#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

DRY_RUN=0
NOTES_TEMPLATE="docs/RELEASE_NOTES.md"

usage() {
  cat <<'EOF'
Usage: ./scripts/release.sh [--dry-run] [--notes-file FILE]

Reads the version from Resources/Info.plist, builds the app and DMG,
creates the v<version> tag and publishes a GitHub release with the DMG
and its SHA-256 checksum. The branch must already be pushed.

  --dry-run          build and print, but do not tag or publish
  --notes-file FILE  release notes template (default: docs/RELEASE_NOTES.md)

Placeholders in the notes template: {{VERSION}}, {{DMG}}, {{SHA256}}, {{CHANGELOG}}.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --notes-file)
      [[ $# -ge 2 ]] || { usage; exit 1; }
      NOTES_TEMPLATE="$2"
      shift 2
      ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

GH="${GH_BIN:-}"
if [[ -z "$GH" ]]; then
  if command -v gh >/dev/null 2>&1; then
    GH="$(command -v gh)"
  else
    GH="$HOME/.local/bin/gh"
  fi
fi
[[ -x "$GH" ]] || { echo "gh not found (set GH_BIN)" >&2; exit 1; }

PLIST="Resources/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
[[ -n "$VERSION" && -n "$BUILD" ]] || { echo "Cannot read version from $PLIST" >&2; exit 1; }
TAG="v$VERSION"
DMG_NAME="Ruspher-$VERSION.dmg"

if [[ -n "$(git status --porcelain)" ]]; then
  echo "Working tree is dirty. Commit or stash changes before releasing." >&2
  exit 1
fi

UPSTREAM="$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)"
if [[ -z "$UPSTREAM" ]]; then
  echo "No upstream branch. Push the branch first." >&2
  exit 1
fi
if [[ "$(git rev-parse HEAD)" != "$(git rev-parse "$UPSTREAM")" ]]; then
  echo "Local branch is not pushed. Run: git push" >&2
  exit 1
fi

REPO="$("$GH" repo view --json nameWithOwner -q .nameWithOwner)"
[[ -n "$REPO" ]] || { echo "Cannot resolve GitHub repository" >&2; exit 1; }

if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  if [[ $DRY_RUN -eq 1 ]]; then
    echo "Warning: tag $TAG already exists (dry run continues)"
  else
    echo "Tag $TAG already exists." >&2
    exit 1
  fi
fi

if "$GH" release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  if [[ $DRY_RUN -eq 1 ]]; then
    echo "Warning: release $TAG already exists (dry run continues)"
  else
    echo "Release $TAG already exists." >&2
    exit 1
  fi
fi

echo "==> $TAG (build $BUILD)"
echo "==> building DMG"
./make_dmg.sh

BUILT_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' dist/Ruspher.app/Contents/Info.plist)"
if [[ "$BUILT_VERSION" != "$VERSION" ]]; then
  echo "Built app version $BUILT_VERSION does not match $VERSION" >&2
  exit 1
fi

cp dist/Ruspher.dmg "dist/$DMG_NAME"
SHA="$(shasum -a 256 "dist/$DMG_NAME" | awk '{print $1}')"
printf '%s  %s\n' "$SHA" "$DMG_NAME" > "dist/$DMG_NAME.sha256"

echo "==> dist/$DMG_NAME"
echo "==> sha256 $SHA"

LAST_TAG="$(git describe --tags --abbrev=0 HEAD 2>/dev/null || true)"
if [[ -n "$LAST_TAG" ]]; then
  CHANGELOG="$(git log --pretty=format:'- %s' "$LAST_TAG..HEAD")"
else
  CHANGELOG="$(git log --pretty=format:'- %s' HEAD)"
fi

NOTES_TMP="$(mktemp "${TMPDIR:-/tmp}/ruspher-release-notes.XXXXXX")"
trap 'rm -f "$NOTES_TMP"' EXIT

if [[ -f "$NOTES_TEMPLATE" ]]; then
  python3 - "$NOTES_TEMPLATE" "$NOTES_TMP" "$VERSION" "$DMG_NAME" "$SHA" "$CHANGELOG" <<'PY'
import sys
from pathlib import Path

template, out, version, dmg, sha, changelog = sys.argv[1:]
text = Path(template).read_text(encoding="utf-8")
text = (text.replace("{{VERSION}}", version)
            .replace("{{DMG}}", dmg)
            .replace("{{SHA256}}", sha)
            .replace("{{CHANGELOG}}", changelog or "- ..."))
Path(out).write_text(text, encoding="utf-8")
PY
else
  cat > "$NOTES_TMP" <<EOF
# Ruspher $VERSION

Локальная диктовка для macOS на GigaAM-v4. Офлайн, без облака.

## Что в релизе

$CHANGELOG

## Установка

1. Скачайте \`$DMG_NAME\` и откройте его.
2. Перетащите Ruspher в Applications.
3. Первый запуск: правый клик по приложению → **Open** (сборка не нотаризована Apple).
4. Разрешите микрофон и Accessibility.
5. Зажмите правый \`⌥\` и говорите.

Требования: macOS 14+, Apple Silicon. Модель GigaAM-v4 (255 МБ) скачается при первом запуске.

SHA-256: \`$SHA\`
EOF
fi

echo "==> notes"
cat "$NOTES_TMP"

if [[ $DRY_RUN -eq 1 ]]; then
  echo
  echo "Dry run complete. Would create tag $TAG and publish:"
  echo "  $("$GH" repo view --json url -q .url)/releases/tag/$TAG"
  exit 0
fi

echo "==> tagging $TAG"
git tag -a "$TAG" -m "Ruspher $VERSION"
git push origin "$TAG"

echo "==> publishing release"
"$GH" release create "$TAG" \
  "dist/$DMG_NAME" \
  "dist/$DMG_NAME.sha256" \
  --repo "$REPO" \
  --verify-tag \
  --title "Ruspher $VERSION" \
  --notes-file "$NOTES_TMP" \
  --latest

echo "==> $("$GH" repo view --json url -q .url)/releases/tag/$TAG"
