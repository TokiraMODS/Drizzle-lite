#!/usr/bin/env bash
# Build the distributable shader pack zip from pack/.
#
#   ./build.sh 2.0            -> Drizzle-Lite-v2.0.zip
#   GLSLANG=... PYTHON=... ./build.sh 2.0   # also compile + verify
#
# Runs the offline shader checks first, so a broken pack can never be packaged.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:-1.1}"
OUT="Drizzle-Lite-v${VERSION}.zip"
GLSLANG="${GLSLANG:-$(command -v glslangValidator || command -v glslang || true)}"

PY="${PYTHON:-python3}"
"$PY" tools/check_glsl.py ${GLSLANG:+--glslang "$GLSLANG"}
[ -n "$GLSLANG" ] || echo "NOTE  set GLSLANG=/path/to/glslangValidator to also compile the shaders"

# The look guarantees are checks, not comments: the AgX curve against its reference, the
# rainbow geometry, the disabled-option identities, and the dither/gamma error budgets.
# They need numpy, so they run when PYTHON points somewhere that has it and say so when
# it does not - a skipped check must never look like a passed one.
if "$PY" -c "import numpy" >/dev/null 2>&1; then
  for t in verify_agx verify_sky verify_scene verify_dither verify_wet; do
    "$PY" "tools/$t.py" >/dev/null || { echo "error: tools/$t.py failed"; exit 1; }
  done
  echo "verified: agx, sky, scene, dither, wet"
else
  echo "NOTE  $PY has no numpy - numeric verifiers skipped"
fi

command -v zip >/dev/null || { echo "error: zip not found"; exit 1; }

# Iris/OptiFine accept either a folder or a zip whose root holds shaders/.
# The zip is what goes into .minecraft/shaderpacks/.
rm -f "$OUT"
( cd pack && zip -q -r -X "../$OUT" README.txt shaders )

echo "built $OUT  ($(du -h "$OUT" | cut -f1), $(unzip -l "$OUT" | tail -1 | awk '{print $2}') files)"
