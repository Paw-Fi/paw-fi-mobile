#!/bin/bash
set -euo pipefail
exec python3 -u "$(dirname "$0")/ios_release.py" "$@"
