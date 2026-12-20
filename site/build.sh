#!/bin/sh
# Builds the project site (GitHub Pages) into _site/:
#
#   sh site/build.sh                 # → _site/, for https://marcello-a.github.io/Planchette/
#   SITE_URL=http://localhost:8000/ sh site/build.sh
#   cd _site && python3 -m http.server 8000
#
# Plain files, no framework: it copies site/, takes the pictures from docs/images and
# hints/ (one copy of each in the repo), and fills in {{VERSION}} (from VERSION —
# the release workflow bumps it in its release commit, so on main it names the
# latest release), {{SITE_URL}} and {{BUILD_DATE}} (the last change of the privacy pages).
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

rm -rf "$OUT"
mkdir -p "$OUT/fonts" "$OUT/media"

cp "$SRC"/*.html "$SRC"/*.css "$SRC"/*.svg "$OUT/"
[ -f "$SRC/og.png" ] && cp "$SRC/og.png" "$OUT/"
cp "$SRC"/fonts/* "$OUT/fonts/"
cp "$ROOT/docs/images/icon.png" "$OUT/icon.png"
cp "$ROOT"/site/media/* "$OUT/media/"

for page in "$OUT"/*.html; do
    sed -e "s|{{VERSION}}|$VERSION|g" \
        -e "s|{{SITE_URL}}|$SITE_URL|g" \
        -e "s|{{BUILD_DATE}}|$BUILD_DATE|g" "$page" > "$page.tmp"
    mv "$page.tmp" "$page"
done
if grep -l '{{' "$OUT"/*.html; then
    echo "error: a placeholder was left unfilled in the pages above" >&2
    exit 1
fi

cat > "$OUT/robots.txt" <<EOF
User-agent: *
Allow: /
Sitemap: ${SITE_URL}sitemap.xml
EOF
cat > "$OUT/sitemap.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url><loc>${SITE_URL}</loc></url>
  <url><loc>${SITE_URL}privacy.html</loc><lastmod>${BUILD_DATE}</lastmod></url>
  <url><loc>${SITE_URL}datenschutz.html</loc><lastmod>${BUILD_DATE}</lastmod></url>
  <url><loc>${SITE_URL}imprint.html</loc></url>
</urlset>
EOF
# Pages would otherwise run Jekyll over the files.
touch "$OUT/.nojekyll"

echo "→ built $OUT for $SITE_URL (Planchette $VERSION)"
