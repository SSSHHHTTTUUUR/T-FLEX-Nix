#!/usr/bin/env bash
set -euo pipefail

src=$(dirname -- "$0")
dest=${1:?укажите каталог для libEGL.so.1}
cc=${CC:-cc}
egl=${2:-}
if [ -z "$egl" ]; then
  egl=$("$cc" -print-file-name=libEGL.so.1)
  if [ -f "$egl" ]; then
    egl=$(realpath -s -- "$egl")
  fi
fi
[[ "$egl" = /* && -f "$egl" ]] || { echo "Не найдена системная EGL: $egl" >&2; exit 1; }
mkdir -p -- "$dest"
work=$(mktemp -d -- "$dest/.build.XXXXXXXX")
cleanup() {
  local file
  for file in "$work/egl.so" "$work/libEGL.so.1"; do
    if [ -f "$file" ]; then unlink -- "$file"; fi
  done
  rmdir -- "$work"
}
trap cleanup EXIT

# Записываем абсолютный DT_NEEDED через временную библиотеку с таким SONAME.
# Обычное -lEGL дало бы ссылку на саму обёртку. Другие символы EGL
# доступны через зависимость, дублировать API драйвера не нужно.
"$cc" -shared -fPIC -Wl,-soname,"$egl" -x c /dev/null -o "$work/egl.so"
"$cc" -shared -fPIC -O2 -Wall -Wextra -Werror "$src/gl3-present.c" \
  -Wl,--no-as-needed "$work/egl.so" -ldl -o "$work/libEGL.so.1"
mv -f -- "$work/libEGL.so.1" "$dest/libEGL.so.1"
