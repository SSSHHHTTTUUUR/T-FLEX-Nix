#!/usr/bin/env bash
# shellcheck shell=bash
#
# Сборка FEMProxy.exe кросс-компилятором MinGW-w64.
# Выход по умолчанию — ./FEMProxy.exe. Компилятор: x86_64-w64-mingw32-gcc
# или TFLEX_MINGW_GCC. Пакеты Fedora: mingw64-gcc, mingw64-cpp,
# mingw64-crt, mingw64-headers, mingw64-winpthreads, mingw64-binutils.
# На NixOS тот же исходник собирает pkgs/tflex17/default.nix.

set -o errexit
set -o nounset
set -o pipefail

root=$(dirname -- "$0")
root=$(cd -- "$root/.." && pwd)
out=${1:-FEMProxy.exe}
cc=${TFLEX_MINGW_GCC:-}

if [ -z "$cc" ]; then
  if command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
    cc=$(command -v x86_64-w64-mingw32-gcc)
  fi
fi
if [ -z "$cc" ]; then
  printf 'build-femproxy: нет x86_64-w64-mingw32-gcc (пакет mingw64-gcc) и не задан TFLEX_MINGW_GCC\n' >&2
  exit 1
fi

out_dir=$(dirname -- "$out")
if [ "$out_dir" != . ] && [ -n "$out_dir" ]; then
  mkdir -p -- "$out_dir"
fi

# PE-штамп и random-seed фиксированы. Если SOURCE_DATE_EPOCH не задана,
# компилятор видит 0 только на время своего запуска.
cc_femproxy() {
  "$cc" -O2 -Wall -Wextra -Werror -frandom-seed=femproxy \
    -Wl,--no-insert-timestamp \
    -o "$out" "$root/scripts/femproxy.c" \
    -lws2_32 -lshell32 -liphlpapi
}

if [ -z "${SOURCE_DATE_EPOCH+x}" ]; then
  SOURCE_DATE_EPOCH=0 cc_femproxy
else
  cc_femproxy
fi
printf 'build-femproxy: %s\n' "$out" >&2
