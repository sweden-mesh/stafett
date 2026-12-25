#!/bin/bash
# Stops the build when a picture or film in git holds the place it was taken: phones write it into the file, and whoever
# downloads the picture can read it. Prints the file's name, never the position. A file that cannot be read stops it too.
# Take the position out with: exiftool -overwrite_original -gps:all= -xmp:all= FILE
set -euo pipefail
root=$(git rev-parse --show-toplevel); cd "$root"
command -v exiftool >/dev/null || { echo "exiftool is missing: sudo apt-get install libimage-exiftool-perl" >&2; exit 2; }
list=$(mktemp); trap 'rm -f "$list"' EXIT
git ls-files -z > "$list"
mapfile -d '' files < <(grep -zaiE '\.(jpe?g|jfif|png|webp|avif|jxl|hei[cf]|tiff?|dng|gif|mp4|m4v|mov|3gp|webm|mkv|avi)$' "$list")
[ ${#files[@]} -gt 0 ] || { echo "no pictures"; exit 0; }
code=0
found=$(exiftool -q -q -m -ee -if '$GPSLatitude or $GPSLongitude or $GPSPosition or $GPSCoordinates or $LocationInformation or $LocationShownGPSLatitude or $LocationCreatedGPSLatitude or $MIMEType !~ m{^(image|video)/}' \
  -p '$Directory/$FileName' -- "${files[@]}") || code=$?
# exiftool ends with 2 when no file met the condition, which is what we want.
if [ "$code" = 2 ] && [ -z "$found" ]; then echo "${#files[@]} pictures, none with a position"; exit 0; fi
echo "These hold a position, or cannot be read:" >&2; echo "$found" >&2; exit 1
