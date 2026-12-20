#!/bin/sh
# Builds the project site (GitHub Pages) into _site/:
#
#   sh site/build.sh                 # → _site/, for https://marcello-a.github.io/Planchette/
#   SITE_URL=http://localhost:8000/ sh site/build.sh
#   cd _site && python3 -m http.server 8000
#
# Plain files, no framework: it copies site/ (the clips are in site/media), takes the
# app icon from docs/images (one copy in the repo), and fills in {{VERSION}} (from VERSION —
# the release workflow bumps it in its release commit, so on main it names the
# latest release), {{SITE_URL}}, {{BUILD_DATE}} (the last change of the privacy pages),
# {{SITE_DATE}} (the last change of the home page) and {{MEDIA_DATE}} (of its clips,
# as a full ISO 8601 time with its offset: a video's uploadDate wants a time zone).
# It also writes robots.txt, sitemap.xml and llms-full.txt for language models: the
# short index (site/llms.txt), then the README, the main docs and the latest changes.
# .github/workflows/pages.yml runs it and publishes _site/.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/site"
OUT="${OUT:-$ROOT/_site}"
SITE_URL="${SITE_URL:-https://marcello-a.github.io/Planchette/}"
case "$SITE_URL" in */) ;; *) SITE_URL="$SITE_URL/" ;; esac
VERSION="${VERSION:-$(tr -d '[:space:]' < "$ROOT/VERSION")}"
BUILD_DATE="$(git -C "$ROOT" log -1 --format=%cs -- site/privacy.html site/datenschutz.html 2>/dev/null || true)"
[ -n "$BUILD_DATE" ] || BUILD_DATE="$(date +%Y-%m-%d)"
SITE_DATE="$(git -C "$ROOT" log -1 --format=%cs -- site/index.html 2>/dev/null || true)"
[ -n "$SITE_DATE" ] || SITE_DATE="$(date +%Y-%m-%d)"
MEDIA_DATE="$(git -C "$ROOT" log -1 --format=%cI -- site/media 2>/dev/null || true)"
[ -n "$MEDIA_DATE" ] || MEDIA_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

rm -rf "$OUT"
mkdir -p "$OUT/fonts" "$OUT/media"

cp "$SRC"/*.html "$SRC"/*.css "$SRC"/*.svg "$SRC"/*.txt "$OUT/"
[ -f "$SRC/og.png" ] && cp "$SRC/og.png" "$OUT/"
cp "$SRC"/fonts/* "$OUT/fonts/"
cp "$ROOT/docs/images/icon.png" "$OUT/icon.png"
cp "$ROOT"/site/media/* "$OUT/media/"

for page in "$OUT"/*.html "$OUT"/*.txt; do
    sed -e "s|{{VERSION}}|$VERSION|g" \
        -e "s|{{SITE_URL}}|$SITE_URL|g" \
        -e "s|{{BUILD_DATE}}|$BUILD_DATE|g" \
        -e "s|{{SITE_DATE}}|$SITE_DATE|g" \
        -e "s|{{MEDIA_DATE}}|$MEDIA_DATE|g" "$page" > "$page.tmp"
    mv "$page.tmp" "$page"
done
if grep -l '{{' "$OUT"/*.html "$OUT"/*.txt; then
    echo "error: a placeholder was left unfilled in the pages above" >&2
    exit 1
fi

# Written after the placeholders are filled: the docs may hold a literal {{ of their own.
# It opens with the short index, whose key facts (what it is, how it differs from tmux
# and Ghostty) are in no doc. Each part names its source, so a reader can tell where a
# relative link points. Docs that are design history, or that disagree with what ships
# (docs/LIVE-UPDATE.md on durable terminals), stay out: llms.txt only links them.
# A doc added here belongs in the paths of .github/workflows/pages.yml too.
{
    cat "$OUT/llms.txt"
    # The README centres its pictures with HTML, which is noise for a model: drop the
    # wrapper lines, keep each picture as its alt text and each linked badge as a link.
    for doc in README.md docs/API.md linux/README.md docs/TELEMETRY.md; do
        printf '\n\n---\n\nSource: https://github.com/marcello-a/Planchette/blob/main/%s\n\n' "$doc"
        sed -E -e '/^[[:space:]]*<\/?p( align="center")?>[[:space:]]*$/d' \
               -e 's|^<h1 align="center">(.*)</h1>$|# \1|' \
               -e 's|^[[:space:]]*<a href="([^"]*)"><img [^>]*alt="([^"]*)"[^>]*></a>[[:space:]]*$|[\2](\1)|' \
               -e 's|^[[:space:]]*<img [^>]*alt="([^"]*)"[^>]*>[[:space:]]*$|[Picture: \1]|' "$ROOT/$doc"
    done
    # Only the unreleased changes and the latest release: the whole changelog is
    # over 100 KB, and older entries describe behaviour that has changed since.
    printf '\n\n---\n\nSource: https://github.com/marcello-a/Planchette/blob/main/CHANGELOG.md (latest entries)\n\n'
    awk '/^## \[/ { n++ } n >= 1 && n <= 2' "$ROOT/CHANGELOG.md"
} > "$OUT/llms-full.txt"

# A robots.txt is only read at the root of a host, so on a project page
# (user.github.io/Planchette/) it is a pointer for people, not for crawlers;
# it starts to count once the site moves to a domain of its own.
cat > "$OUT/robots.txt" <<EOF
User-agent: *
Allow: /
Sitemap: ${SITE_URL}sitemap.xml
EOF
cat > "$OUT/sitemap.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url><loc>${SITE_URL}</loc><lastmod>${SITE_DATE}</lastmod></url>
  <url><loc>${SITE_URL}privacy.html</loc><lastmod>${BUILD_DATE}</lastmod></url>
  <url><loc>${SITE_URL}datenschutz.html</loc><lastmod>${BUILD_DATE}</lastmod></url>
  <url><loc>${SITE_URL}imprint.html</loc></url>
</urlset>
EOF
# Pages would otherwise run Jekyll over the files.
touch "$OUT/.nojekyll"

echo "→ built $OUT for $SITE_URL (Planchette $VERSION)"
