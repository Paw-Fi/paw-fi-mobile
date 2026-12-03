#!/bin/bash
set -euo pipefail
if [[ $# -lt 1 || "$1" == --help ]]; then
    printf 'Usage: %s ARCHIVE [--derived-data PATH]\nVerifies and uploads symbols from the exact archive, without rebuilding.\n' "$0"
    [[ $# -gt 0 ]]
    exit
fi
exec "$(dirname "$0")/deploy_ios.sh" --upload-symbols "$@"
