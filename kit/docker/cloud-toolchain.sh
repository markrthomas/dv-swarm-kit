#!/usr/bin/env bash
# docker/cloud-toolchain.sh — minimal toolchain for the random-regression flows in a bare cloud
# container (Ubuntu): Icarus 12 + Verilator 5.050 (from source, ~10-20 min once) + zlib/lz4 headers.
# Not installed here: Yosys/SBY/SystemC/cocotb (formal, systemc, cocotb flows) - see docs/TOOLCHAIN.md.
# Idempotent; installs to $HOME/.local and prints the PATH line to export.
set -euo pipefail
PREFIX="${PREFIX:-$HOME/.local}"
SUDO=""; [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null && SUDO=sudo
export PATH="$PREFIX/bin:$PATH"

if ! command -v iverilog >/dev/null || [ "$(iverilog -V 2>&1 | sed -n 's/.*version \([0-9]*\)\..*/\1/p' | head -1)" -lt 12 ]; then
  $SUDO apt-get update -qq
  $SUDO apt-get install -y -qq iverilog
fi
if ! command -v verilator >/dev/null || ! verilator --version | grep -q ' 5\.0[3-9]'; then
  $SUDO apt-get update -qq
  $SUDO apt-get install -y -qq git make g++ ccache autoconf flex bison libfl-dev help2man perl \
      python3 zlib1g-dev liblz4-dev
  rm -rf "$HOME/src/verilator"; mkdir -p "$HOME/src"
  git clone --depth 1 -b v5.050 https://github.com/verilator/verilator "$HOME/src/verilator"
  # Jobs capped by memory, not cores: a cloud container can report 48 cores with a few GB of RAM, and -j$(nproc)
  # got cc1plus OOM-killed (tilelink Swarm B, 2026-12-31).  ~1.5 GB per Verilator compile job; VL_BUILD_JOBS overrides.
  jobs="${VL_BUILD_JOBS:-}"
  if [ -z "$jobs" ]; then
    mem_kb=$(awk '/MemAvailable/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)
    lim=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo max)
    [ "$lim" != max ] && [ "$lim" -gt 0 ] 2>/dev/null && [ $((lim / 1024)) -lt "$mem_kb" ] && mem_kb=$((lim / 1024))
    jobs=$(( mem_kb / 1536000 )); [ "$jobs" -ge 1 ] || jobs=1
    [ "$jobs" -le "$(nproc)" ] || jobs=$(nproc)
  fi
  echo "cloud-toolchain.sh: building Verilator 5.050 with -j$jobs"
  (cd "$HOME/src/verilator" && autoconf && ./configure --prefix="$PREFIX" && make -j"$jobs" && make install)
fi
unset VERILATOR_ROOT   # breaks the UVM flow; never set it
iverilog -V 2>&1 | head -1
verilator --version
echo "export PATH=$PREFIX/bin:\$PATH"
