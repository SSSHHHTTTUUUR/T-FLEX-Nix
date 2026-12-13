# shellcheck shell=bash
#
# Сборка команд tflex* и tflex17* из scripts/lib.sh и scripts/tflex17*.sh
# без Nix. Файл подключают install-fedora.sh и tests/run-local.sh; отдельно
# он не запускается. На NixOS те же тексты собирает pkgs/tflex17/default.nix.
#
# tflex* — нейтральные имена; tflex17* остаются для совместимости и
# собираются из тех же исходников (сообщения берут имя из $0).
TFLEX_COMMANDS=(
  tflex17
  tflex17-install
  tflex17-deps
  tflex17-doctor
  tflex17-winecfg
  tflex17-wine
)

# Совместимые соответствия: новое_имя:исходный_скрипт.
TFLEX_ALIASES=(
  tflex:tflex17
  tflex18:tflex17
  tflex-install:tflex17-install
  tflex-deps:tflex17-deps
  tflex-doctor:tflex17-doctor
  tflex-winecfg:tflex17-winecfg
  tflex-wine:tflex17-wine
)

tflex_repo_root() {
  local here
  here=$(dirname -- "${BASH_SOURCE[0]}")
  here=$(cd -- "$here" && pwd)
  cd -- "$here/.." && pwd
}

# tflex_assemble_one <имя> <файл> [исходный_скрипт]
# Исходный скрипт по умолчанию совпадает с именем; для tflex* задаётся
# tflex17*. Окружение: TFLEX_ASSEMBLE_VERSION, TFLEX_ASSEMBLE_WINE_PACKAGE,
# TFLEX_ASSEMBLE_DPI (может быть пустым), TFLEX_ASSEMBLE_LOCALE_ARCHIVE
# (пусто — не задавать), TFLEX_ASSEMBLE_PATH_PREFIX (пусто — не менять PATH).
# TFLEX_ASSEMBLE_EDITION не запекается: редакцию задают --edition и
# переменная процесса TFLEX_EDITION.
tflex_assemble_one() {
  local name=$1 dest=$2 source=${3:-$1}
  local root version wine_pkg dpi locale_archive path_prefix
  root=$(tflex_repo_root)
  version=${TFLEX_ASSEMBLE_VERSION:?}
  wine_pkg=${TFLEX_ASSEMBLE_WINE_PACKAGE:?}
  dpi=${TFLEX_ASSEMBLE_DPI-}
  locale_archive=${TFLEX_ASSEMBLE_LOCALE_ARCHIVE-}
  path_prefix=${TFLEX_ASSEMBLE_PATH_PREFIX-}
  [ -f "$root/scripts/${source}.sh" ] || {
    printf 'tflex17: нет скрипта %s\n' "$source" >&2
    return 1
  }
  {
    printf '%s\n' '#!/usr/bin/env bash' \
      'set -o errexit' \
      'set -o nounset' \
      'set -o pipefail'
    printf 'export TFLEX_NIX_VERSION=%q\n' "$version"
    printf 'export TFLEX_WINE_PACKAGE=%q\n' "$wine_pkg"
    printf 'export TFLEX_DEFAULT_DPI=%q\n' "$dpi"
    if [ -n "$locale_archive" ]; then
      printf 'export TFLEX_LOCALE_ARCHIVE=%q\n' "$locale_archive"
    fi
    if [ -n "$path_prefix" ]; then
      # $PATH раскрывается при запуске команды, не при сборке.
      # shellcheck disable=SC2016
      printf 'export PATH=%q":$PATH"\n' "$path_prefix"
    fi
    printf '\n'
    cat -- "$root/scripts/lib.sh"
    printf '\n'
    cat -- "$root/scripts/${source}.sh"
  } >"$dest"
  chmod 755 -- "$dest"
}

# tflex_assemble_all <каталог>
tflex_assemble_all() {
  local dest_dir=$1 name
  mkdir -p -- "$dest_dir"
  for name in "${TFLEX_COMMANDS[@]}"; do
    tflex_assemble_one "$name" "$dest_dir/$name"
  done
  for name in "${TFLEX_ALIASES[@]}"; do
    tflex_assemble_one "${name%%:*}" "$dest_dir/${name%%:*}" "${name#*:}"
  done
}
