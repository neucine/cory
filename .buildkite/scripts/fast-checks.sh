#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

export PATH="$HOME/.cyna/current/bin:/opt/homebrew/bin:$PATH"
if [[ -n "${CYNA:-}" && "${CYNA}" == */* ]]; then
  cyna_dir="$(cd "$(dirname "$CYNA")" && pwd)"
  export PATH="$cyna_dir:$PATH"
fi
cyna_bin="${CYNA:-cyna}"
expected_version="${CYNA_EXPECT_VERSION:-0.9.3}"
test "$("$cyna_bin" version 2>&1)" = "cyna $expected_version" || { echo "Cyna $expected_version required" >&2; exit 1; }
command -v qemu-system-aarch64 >/dev/null || { echo "qemu-system-aarch64 required" >&2; exit 1; }

QEMU_TIMEOUT=30 tools/dev.sh aarch64

if command -v qemu-system-riscv64 >/dev/null; then
  QEMU_TIMEOUT=30 tools/dev.sh riscv64
else
  echo "skipping riscv64: qemu-system-riscv64 not installed"
fi
