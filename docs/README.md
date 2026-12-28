# Watt Pages source

The HTML files use the shared static masthead in `site-header.html`. Stage the site before previewing it, rather than opening the source HTML directly:

```sh
preview=$(mktemp -d)
PAGES_SOURCE="$PWD" PAGES_DIR="$preview/watt" bash scripts/stage-pages-site.sh
python3 -m http.server --bind 127.0.0.1 --directory "$preview" 8000
```

Visit `http://localhost:8000/watt/` and stop the server with Ctrl+C.
The staged HTML has no runtime templates or scripts, and includes the locally served
IBM Plex fonts. The stage script creates a SHA-256-addressed stylesheet and
updates every HTML reference, preventing old cached CSS from styling new markup.
The public `site.css` path remains available for compatibility. Run `bash scripts/check-pages-artifact.sh` to verify the staged site
and that existing signed update files remain untouched.
