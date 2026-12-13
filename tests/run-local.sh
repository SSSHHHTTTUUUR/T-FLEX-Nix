#!/usr/bin/env bash
# shellcheck shell=bash
#
# Прогон tests/scenarios.sh без Nix. Собирает команды tflex17* так же,
# как install-fedora.sh, но с фальшивым Wine из tests/mocks.
# Это проверка логики обёрток, а не запуск T-FLEX CAD.

set -o errexit
set -o nounset
set -o pipefail

unset CDPATH
root=$(dirname -- "$0")
root=$(cd -- "$root/.." && pwd)
# shellcheck disable=SC1091
source "$root/scripts/assemble.sh"

for tool in zip unzip iconv bash; do
  command -v "$tool" >/dev/null 2>&1 || {
    printf 'run-local: нет команды %s\n' "$tool" >&2
    exit 1
  }
done
if ! command -v 7zz >/dev/null 2>&1 && ! command -v 7z >/dev/null 2>&1; then
  printf 'run-local: нужна команда 7zz или 7z\n' >&2
  exit 1
fi

stage=$(mktemp -d)
cleanup() {
  rm -rf -- "$stage"
}
trap cleanup EXIT

mkdir -p -- "$stage/mock/bin" "$stage/locale" "$stage/bin"
for name in wine wineserver winetricks; do
  {
    printf '%s\n' '#!/usr/bin/env bash' 'set -o errexit' 'set -o nounset' 'set -o pipefail'
    cat -- "$root/tests/mocks/${name}.sh"
  } >"$stage/mock/bin/$name"
  chmod 755 -- "$stage/mock/bin/$name"
done
printf '%s\n' '#!/bin/sh' 'exit 0' >"$stage/mock/bin/.wine"
chmod 755 -- "$stage/mock/bin/.wine"
printf 'locale-archive\n' >"$stage/locale/locale-archive"
if ! command -v 7zz >/dev/null 2>&1; then
  ln -s -- "$(command -v 7z)" "$stage/mock/bin/7zz"
fi

export TFLEX_ASSEMBLE_VERSION=0.1.0
export TFLEX_ASSEMBLE_WINE_PACKAGE="$stage/mock"
export TFLEX_ASSEMBLE_DPI=
export TFLEX_ASSEMBLE_LOCALE_ARCHIVE="$stage/locale/locale-archive"
export TFLEX_ASSEMBLE_PATH_PREFIX="$stage/mock/bin"
tflex_assemble_all "$stage/bin"

if command -v cc >/dev/null && printf '#include <EGL/egl.h>\n#include <GL/gl.h>\n' | cc -E -x c - >/dev/null 2>&1; then
  cc -Wall -Wextra -Werror -O2 "$root/tests/gl3-present.c" -ldl -o "$stage/check-gl3"
  "$stage/check-gl3"
  echo "ok   gl3-present"
else
  echo "SKIP gl3-present: нужны cc и заголовки EGL/OpenGL" >&2
fi

if command -v cc >/dev/null; then
  bash "$root/tests/fem-memory.sh" "$stage/fem"
else
  echo "SKIP fem-memory: нужен cc" >&2
fi

if command -v python3 >/dev/null; then
  python3 -B "$root/tests/test_cad_instance.py"
else
  echo "SKIP cad-instance: нужен python3" >&2
fi

export PATH="$stage/bin:$stage/mock/bin:$PATH"
bash "$root/tests/scenarios.sh"
