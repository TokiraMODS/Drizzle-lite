#!/usr/bin/env bash
# Build the distributable shader pack zip from pack/.
#
#   ./build.sh          -> Drizzle-Lite-v1.1.zip
#   ./build.sh 1.2      -> Drizzle-Lite-v1.2.zip
#
# Runs the offline shader checks first, so a broken pack can never be packaged.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:-1.1}"
OUT="Drizzle-Lite-v${VERSION}.zip"
GLSLANG="${GLSLANG:-$(command -v glslangValidator || command -v glslang || true)}"

python3 tools/check_glsl.py ${GLSLANG:+--glslang "$GLSLANG"}
[ -n "$GLSLANG" ] || echo "NOTE  set GLSLANG=/path/to/glslangValidator to also compile the shaders"

command -v zip >/dev/null || { echo "error: zip not found"; exit 1; }

# Iris/OptiFine accept either a folder or a zip whose root holds shaders/.
# The zip is what goes into .minecraft/shaderpacks/.
rm -f "$OUT"
( cd pack && zip -q -r -X "../$OUT" README.txt shaders )

echo "built $OUT  ($(du -h "$OUT" | cut -f1), $(unzip -l "$OUT" | tail -1 | awk '{print $2}') files)"
