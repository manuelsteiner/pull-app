#!/bin/sh
# The drawings of brewers, machines and prep tools, from Pull Web's
# design/pictures/pictures.py, into Native/Pictures.xcassets/Pictures/KEY
# (light and dark appearances, vector data kept). Run it again after the
# drawings change:
#
#   scripts/import-pictures.sh [path to pull-web]   # default ../pull-web
#
# The catalogue is for the iPhone and iPad app only: the project keeps it out
# of the watch target (a membership exception on the Native folder).
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
web=${1:-"$here/../pull-web"}
script="$web/design/pictures/pictures.py"
[ -f "$script" ] || { echo "no $script" >&2; exit 1; }

svgs=$(mktemp -d)
trap 'rm -rf "$svgs"' EXIT
python3 "$script" --app "$svgs" >/dev/null

catalogue="$here/Native/Pictures.xcassets"
folder="$catalogue/Pictures"
rm -rf "$folder"
mkdir -p "$folder"

cat > "$catalogue/Contents.json" <<'EOF'
{
  "info" : { "author" : "xcode", "version" : 1 }
}
EOF
cat > "$folder/Contents.json" <<'EOF'
{
  "info" : { "author" : "xcode", "version" : 1 },
  "properties" : { "provides-namespace" : true }
}
EOF

count=0
for light in "$svgs"/*-light.svg; do
  key=$(basename "$light" -light.svg)
  set="$folder/$key.imageset"
  mkdir -p "$set"
  cp "$light" "$set/$key-light.svg"
  cp "$svgs/$key-dark.svg" "$set/$key-dark.svg"
  cat > "$set/Contents.json" <<EOF
{
  "images" : [
    { "filename" : "$key-light.svg", "idiom" : "universal" },
    {
      "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ],
      "filename" : "$key-dark.svg",
      "idiom" : "universal"
    }
  ],
  "info" : { "author" : "xcode", "version" : 1 },
  "properties" : { "preserves-vector-representation" : true }
}
EOF
  count=$((count + 1))
done
echo "$count pictures in $folder (pull-web $(git -C "$web" rev-parse --short HEAD 2>/dev/null || echo '?'))"
