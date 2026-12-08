#!/bin/sh
set -eu
cd "$(dirname "$0")"
exec sh scripts/start-web-macos.sh
