#!/usr/bin/env bash
# Assembles the demo cartridge that the page starts with.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
python3 tools/asm.py demo/demo.asm build/demo.a26
