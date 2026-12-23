#!/usr/bin/env bash
# Native tests, then a wasm type check of the web layer.
set -euo pipefail
cd "$(dirname "$0")/.."
tools/demo.sh
odin test vcs -collection:vcs=. -define:ODIN_TEST_THREADS=1 -o:speed -out:build/test.bin
if [[ -f src/web/main.odin ]]; then odin check src/web -collection:vcs=. -target:js_wasm32 -vet-shadowing -vet-unused; fi
