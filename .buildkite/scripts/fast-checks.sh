#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

export PATH="$HOME/.cyna/current/bin:/opt/homebrew/bin:$PATH"
test "$(cyna version 2>&1)" = "cyna 0.9.0" || { echo "Cyna 0.9.0 required" >&2; exit 1; }
command -v qemu-system-aarch64 >/dev/null || { echo "qemu-system-aarch64 required" >&2; exit 1; }

QEMU_TIMEOUT=30 tools/dev.sh aarch64

if command -v qemu-system-riscv64 >/dev/null; then
  QEMU_TIMEOUT=30 tools/dev.sh riscv64
else
  echo "skipping riscv64: qemu-system-riscv64 not installed"
fi
