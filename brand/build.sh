#!/usr/bin/env bash
# Builds every icon file from the masters in this folder. Run: brand/build.sh (needs rsvg-convert, magick, iconutil).
#
# master-soft.png is the icon, full bleed; master-flat.png is the reference for the flat shape below, which is used
# where the soft bell turns to mush: 16 and 32 px, and in one colour.
set -euo pipefail
cd "$(dirname "$0")/.."

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# The flat bell on a 1024 square, as traced from master-flat.png.
BELL='<g fill="#ffffff">
<rect x="415" y="253" width="194" height="66" rx="33"/>
<path d="M475 326H549V368C684 385 789 501 789 636Q789 642 783 642H240Q234 642 234 636C234 501 340 385 475 368Z"/>
<path d="M241 667H783Q799 667 807 681L845 747Q852 759 846 773Q838 788 822 788H202Q186 788 178 773Q172 759 179 747L217 681Q225 667 241 667Z"/>
</g>'
# The flat master's ground.
TEAL='<linearGradient id="teal" x1="0" y1="0" x2="1" y2="1">
<stop offset="0" stop-color="#218c7b"/><stop offset="1" stop-color="#57d4bc"/>
</linearGradient>'
# At tiny sizes the shape fills more of its tile than the soft bell does.
SMALL="<g transform=\"translate(512 512) scale(1.3) translate(-512 -520.5)\">$BELL</g>"
SOFT="data:image/png;base64,$(base64 -i brand/master-soft.png | tr -d '\n')"

# svg <file> <width> <height> <body>
svg() {
	printf '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 %s %s" width="%s" height="%s">%s</svg>\n' \
		"$2" "$3" "$2" "$3" "$4" >"$1"
}
# png <svg> <width> <height> <out>
png() {
	rsvg-convert "$1" -o "$tmp/full.png"
	magick "$tmp/full.png" -filter Lanczos -resize "$2x$3!" -strip "$4"
}
# The macOS icon grid: a rounded tile of 824 on 1024, with its shadow. mac <content>
mac() {
	printf '<defs>%s<clipPath id="tile"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath>
<filter id="shadow" x="-20%%" y="-20%%" width="140%%" height="140%%"><feDropShadow dx="0" dy="10" stdDeviation="10" flood-opacity="0.3"/></filter></defs>
<rect x="100" y="100" width="824" height="824" rx="185" fill="#218c7b" filter="url(#shadow)"/>
<g clip-path="url(#tile)">%s</g>' "$TEAL" "$1"
}

svg "$tmp/mac-soft.svg" 1024 1024 "$(mac "<image href=\"$SOFT\" x=\"100\" y=\"100\" width=\"824\" height=\"824\"/>")"
svg "$tmp/mac-flat.svg" 1024 1024 "$(mac "<rect width=\"1024\" height=\"1024\" fill=\"url(#teal)\"/><g transform=\"translate(100 100) scale(0.8046875)\">$SMALL</g>")"

# The app icon. 16 and 32 px come from the flat shape.
set_dir="$tmp/AppIcon.iconset"
mkdir "$set_dir"
for entry in 16x16:16:flat 16x16@2x:32:flat 32x32:32:flat 32x32@2x:64:soft 128x128:128:soft 128x128@2x:256:soft \
	256x256:256:soft 256x256@2x:512:soft 512x512:512:soft 512x512@2x:1024:soft; do
	IFS=: read -r name px source <<<"$entry"
	png "$tmp/mac-$source.svg" "$px" "$px" "$set_dir/icon_$name.png"
done
iconutil -c icns "$set_dir" -o App/Resources/AppIcon.icns
cp "$set_dir/icon_128x128@2x.png" brand/readme-icon.png

# The site's favicons, from the flat shape on a rounded tile.
svg site/public/favicon.svg 1024 1024 "<defs>$TEAL</defs><rect width=\"1024\" height=\"1024\" rx=\"224\" fill=\"url(#teal)\"/>$SMALL"
for px in 16 32 48; do png site/public/favicon.svg "$px" "$px" "$tmp/favicon-$px.png"; done
magick "$tmp/favicon-16.png" "$tmp/favicon-32.png" "$tmp/favicon-48.png" site/public/favicon.ico

# Full bleed: the system cuts its own corners.
magick brand/master-soft.png -filter Lanczos -resize 180x180 -strip site/public/apple-touch-icon.png
magick brand/master-soft.png -filter Lanczos -resize 512x512 -strip site/public/icon.png

# card <width> <height> <out>: the icon, the name and a line that META.card in site/src/words.ts repeats as its alt text.
card() {
	local x=$((($1 - 960) / 2)) y=$((($2 - 320) / 2))
	svg "$tmp/card.svg" "$1" "$2" "<rect width=\"$1\" height=\"$2\" fill=\"#f6f5f1\"/>
<clipPath id=\"round\"><rect x=\"$x\" y=\"$y\" width=\"320\" height=\"320\" rx=\"72\"/></clipPath>
<image clip-path=\"url(#round)\" href=\"$SOFT\" x=\"$x\" y=\"$y\" width=\"320\" height=\"320\"/>
<g font-family=\"Helvetica Neue, Helvetica\">
<text x=\"$((x + 390))\" y=\"$((y + 160))\" font-size=\"112\" font-weight=\"bold\" fill=\"#14201d\">ntfy-mac</text>
<text x=\"$((x + 394))\" y=\"$((y + 240))\" font-size=\"52\" fill=\"#4a5a55\">ntfy on your Mac</text>
</g>"
	rsvg-convert "$tmp/card.svg" -o "$tmp/card.png"
	magick "$tmp/card.png" -strip "$3"
}
card 1200 630 site/public/og.png
# GitHub's social preview has no API: uploaded by hand in the repository's settings.
card 1280 640 brand/github-social.png
