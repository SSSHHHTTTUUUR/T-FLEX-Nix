#!/usr/bin/env bash
# Сборка прокси TFMesh.dll: clang (target windows-gnu) + GNU ld, без CRT.
# Нужны clang, ld (binutils с PE-поддержкой) и import-библиотеки MinGW.
set -euo pipefail
cd -- "$(dirname -- "$0")"

MINGW_LIB="${MINGW_LIB:-/usr/x86_64-w64-mingw32/sys-root/mingw/lib}"
CC="${CC:-clang}"
LD="${LD:-ld}"
out="build/TFMesh.dll"

if [ ! -d "$MINGW_LIB" ]; then
  echo "нет каталога import-библиотек MinGW: $MINGW_LIB (задайте MINGW_LIB)" >&2
  exit 1
fi
mkdir -p build
rm -f build/tfa-ui-proxy.o "$out"

"$CC" --target=x86_64-w64-windows-gnu -O2 -Wall -Wextra -c tfa-ui-proxy.c \
  -o build/tfa-ui-proxy.o
"$LD" -m i386pep --dll --subsystem windows -e DllMainCRTStartup \
  -L"$MINGW_LIB" -o "$out" build/tfa-ui-proxy.o TFMesh.def -lkernel32 -luser32 -lmsvcrt

# Прокси обязан сохранить единственный экспорт оригинала как форвардер.
objdump -p "$out" | grep -q 'Forwarder RVA -- TFMesh_real.SimmetrixMeshGenerateCallback' ||
  { echo "нет форвардера SimmetrixMeshGenerateCallback" >&2; exit 1; }
objdump -p "$out" | grep -q 'SimmetrixMeshGenerateCallback' ||
  { echo "нет экспорта SimmetrixMeshGenerateCallback" >&2; exit 1; }
objdump -p "$out" | grep -q 'LoadLibraryW' ||
  { echo "нет импорта LoadLibraryW" >&2; exit 1; }

echo "собрано: $out"
sha256sum "$out"
