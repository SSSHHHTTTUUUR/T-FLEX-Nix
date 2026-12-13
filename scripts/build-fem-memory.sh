#!/usr/bin/env bash
set -euo pipefail

src=$(dirname -- "$0")
dest=${1:?укажите каталог для fem-memory.so}
mkdir -p -- "$dest"
tmp=$(mktemp -- "$dest/.fem-memory.XXXXXXXX")
trap 'if [ -f "$tmp" ]; then unlink -- "$tmp"; fi' EXIT
"${CC:-cc}" -shared -fPIC -O2 -Wall -Wextra -Werror "$src/fem-memory.c" -o "$tmp"
chmod 755 "$tmp"
mv -f -- "$tmp" "$dest/fem-memory.so"
