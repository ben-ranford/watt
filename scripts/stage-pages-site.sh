#!/bin/bash
# Stage static landing pages into a Pages artifact, expanding the shared masthead.
# This script never creates, deletes, or replaces updates/.
set -euo pipefail

source_root=${PAGES_SOURCE:?}
dest=${PAGES_DIR:?}

if [[ ! -d "$source_root/docs" ]]; then
  echo "Landing page source is missing docs/." >&2
  exit 1
fi
if [[ -e "$source_root/docs/updates" || -L "$source_root/docs/updates" ]]; then
  echo "The landing page source must not contain docs/updates." >&2
  exit 1
fi

files=(
  index.html
  why-is-my-mac-charging-slowly.html
  compare.html
  robots.txt
  sitemap.xml
  site.css
  icon.png
  social-preview.png
)
fonts=(
  IBMPlexSans-Regular.woff2
  IBMPlexSans-Light.woff2
  IBMPlexMono-Regular.woff2
  OFL-IBM-Plex-Sans.txt
)
shots=(
  menu-bar-light.png
  menu-bar-dark.png
  panel-light.png
  panel-dark.png
  settings-light.png
  settings-dark.png
)

for name in "${files[@]}"; do
  if [[ ! -f "$source_root/docs/$name" ]]; then
    echo "Missing docs/$name." >&2
    exit 1
  fi
done
for name in "${shots[@]}"; do
  if [[ ! -f "$source_root/docs/screenshots/$name" ]]; then
    echo "Missing docs/screenshots/$name." >&2
    exit 1
  fi
done

for name in "${fonts[@]}"; do
  if [[ ! -f "$source_root/docs/fonts/$name" ]]; then
    echo "Missing docs/fonts/$name." >&2
    exit 1
  fi
done

if [[ ! -s "$source_root/docs/site-header.html" ]]; then
  echo "Missing docs/site-header.html." >&2
  exit 1
fi

mkdir -p "$dest/screenshots" "$dest/fonts"
for name in "${fonts[@]}"; do
  cp "$source_root/docs/fonts/$name" "$dest/fonts/$name"
done
for name in "${files[@]}"; do
  case "$name" in
    *.html) ;;
    *) cp "$source_root/docs/$name" "$dest/$name" ;;
  esac
done
for name in "${shots[@]}"; do
  cp "$source_root/docs/screenshots/$name" "$dest/screenshots/$name"
done

# Resolve exactly one static include per page at build time; the deployed
# artifact stays plain HTML and does not carry source partials or scripts.
python3 - "$source_root/docs" "$dest" <<'RENDER'
from pathlib import Path
import hashlib
import sys

source, dest = map(Path, sys.argv[1:])
header = (source / 'site-header.html').read_text(encoding='utf-8').rstrip('\n')
marker = '  <!-- include:site-header -->'
# A Pages deployment may be served alongside a ten-minute cached stylesheet.
# Keep the old public path for compatibility and point new HTML at the exact
# stylesheet bytes shipped with this artifact.
css = (dest / 'site.css').read_bytes()
css_name = 'site-' + hashlib.sha256(css).hexdigest() + '.css'
(dest / css_name).write_bytes(css)
css_link = 'href="site.css"'
for page in ('index.html', 'why-is-my-mac-charging-slowly.html', 'compare.html'):
    html = (source / page).read_text(encoding='utf-8')
    if html.count(marker) != 1:
        raise SystemExit(f'{page} requires exactly one shared site header include.')
    if html.count(css_link) != 1:
        raise SystemExit(f'{page} requires exactly one site.css link.')
    rendered = html.replace(marker, header).replace(css_link, f'href="{css_name}"')
    (dest / page).write_text(rendered, encoding='utf-8')
RENDER

if [[ -e "$dest/updates/index.html" ]]; then
  echo "updates/index.html would hide the update manifest directory." >&2
  exit 1
fi
echo "Staged the landing page."
