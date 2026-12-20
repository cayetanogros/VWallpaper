#!/bin/bash
# Publishes Catalog/ to a public Cloudflare R2 bucket.
#   1. npx wrangler login
#   2. scripts/upload-catalog.sh <bucket>
# Run swift scripts/make-catalog.swift first, so catalog.json matches the files.
set -euo pipefail
cd "$(dirname "$0")/../Catalog"
BUCKET="${1:?usage: scripts/upload-catalog.sh <bucket>}"

put() { # file, content type, cache control
  npx --yes wrangler r2 object put "$BUCKET/$1" --file "$1" --remote \
    --content-type "$2" --cache-control "$3" >/dev/null
  echo "uploaded $1"
}

# Videos and thumbnails never change under the same name: cache them for a year.
for file in */*.mp4 */*.mov */*.m4v; do [ -f "$file" ] && put "$file" video/mp4 "public, max-age=31536000"; done
for file in */thumbnails/*.jpg; do [ -f "$file" ] && put "$file" image/jpeg "public, max-age=31536000"; done
# The catalog itself changes: cache it for 5 minutes.
put catalog.json application/json "public, max-age=300"
