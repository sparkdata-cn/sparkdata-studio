#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if [ -x target/debug/sparkdata-studio ] && [ -f apps/flutter/build/web/index.html ]; then
 exec target/debug/sparkdata-studio serve "$@"
fi
if [ -d release/sparkdata-studio ]; then
 for marker in $(cd release/sparkdata-studio && ls -1t */.complete); do
  bundle="$PWD/release/sparkdata-studio/${marker%/.complete}"
  if [ -x "$bundle/bin/sparkdata-studio" ] && [ -f "$bundle/web/index.html" ]; then
   APP_WEB_ROOT=${APP_WEB_ROOT:-$bundle/web}
   export APP_WEB_ROOT
   exec "$bundle/bin/sparkdata-studio" serve "$@"
  fi
 done
fi
printf '%s\n' '请先运行sh scripts/build.sh或sh scripts/build.sh release。' >&2
exit 1
