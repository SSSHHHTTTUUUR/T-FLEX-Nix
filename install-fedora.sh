#!/usr/bin/env bash
# shellcheck shell=bash
#
# Идемпотентная установка команд T-FLEX CAD 17 на Fedora без Nix.
# Повторный запуск доустанавливает пакеты и перезаписывает только
# сгенерированные команды, ярлыки и тип файлов. Wine-префикс, журналы
# и резервные копии prefix.bak-* не удаляются и не пересоздаются.
#
# sudo используется только для dnf и, если передан --with-hasp, для
# systemd и udev. SELinux не отключается, общий конфиг Wine не меняется,
# конфиг композитора не читается на запись, сетевые порты не открываются.
# Служба Sentinel HASP учебной версии не нужна и без --with-hasp не ставится.

set -o errexit
set -o nounset
set -o pipefail

unset CDPATH
ROOT=$(dirname -- "$0")
ROOT=$(cd -- "$ROOT" && pwd)
# shellcheck disable=SC1091
source "$ROOT/scripts/assemble.sh"

# Все устанавливаемые имена: нейтральные tflex* и совместимые tflex17*.
ALL_COMMANDS=("${TFLEX_COMMANDS[@]}")
for _pair in "${TFLEX_ALIASES[@]}"; do ALL_COMMANDS+=("${_pair%%:*}"); done
unset _pair

VERSION=0.1.0
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
BIN_DIR="${HOME}/.local/bin"
CMD_DIR="${DATA}/tflex17/bin"
DESKTOP_DIR="${DATA}/applications"
MIME_DIR="${DATA}/mime/packages"
HASP_LIBEXEC=/usr/local/libexec/tflex-hasp
HASP_SHARE=/usr/local/share/tflex-hasp/templates
VENDOR_LIB=haspvlib_x86_64_46113.so

# Имена с архитектурой, чтобы dnf не поставил wine.i686.
# wine.x86_64 в Fedora 45 — сборка WoW64: 32-битные Windows-программы
# исполняются без 32-битных библиотек хоста. Слабые зависимости
# (wine-dxvk, dosbox) не ставятся: T-FLEX рисует через OpenGL.
FEDORA_PKGS=(
  wine.x86_64
  binutils.x86_64
  winetricks.noarch
  cabextract.x86_64
  icoutils.x86_64
  xdpyinfo.x86_64
  glibc-langpack-ru.x86_64
  liberation-sans-fonts.noarch
  dejavu-sans-fonts.noarch
  mesa-dri-drivers.x86_64
  xorg-x11-server-Xwayland.x86_64
  glx-utils.x86_64
  zenity.x86_64
  unzip.x86_64
  7zip.x86_64
  gawk.x86_64
  shared-mime-info.x86_64
  desktop-file-utils.x86_64
  xdg-utils.noarch
  fontconfig.x86_64
  ShellCheck.x86_64
  mingw64-gcc.x86_64
  mingw64-cpp.x86_64
  mingw64-crt.noarch
  mingw64-headers.noarch
  mingw64-winpthreads.noarch
  mingw64-binutils.x86_64
)

usage() {
  cat <<'EOF'
Использование: install-fedora.sh [ПАРАМЕТРЫ]

Ставит системные пакеты Fedora (dnf) и команды tflex17* в ~/.local/bin.
Логика установки T-FLEX — те же scripts/tflex17*.sh, что и на NixOS.
Дистрибутив CAD этим скриптом не скачивается. Если TFlexCad.exe в
префиксе ещё нет, дальше запускают tflex17-install.

Параметры:
  --dpi ЧИСЛО     DPI Wine по умолчанию (48–480), как programs.tflex17.dpi
  --edition student
                  устарел и ничего не экспортирует. Флаг принимается,
                  чтобы старый вызов не падал. Редакцию задаёт ярлык
                  (TFLEX_EDITION), не установщик
  --with-hasp     поставить Sentinel HASP (aksusbd, hasplmd, udev) из
                  Prerequisites_T-FLEX_Linux.zip. Порты не открываются.
                  Для учебной версии не нужно
  --prereqs ПУТЬ  архив компонентов для --with-hasp
  --check         только проверка, без установки и без записи
  --uninstall     убрать команды, ярлыки и тип файлов; префикс оставить
  --uninstall-hasp
                  остановить и убрать службу HASP, поставленную этим
                  скриптом. /var/hasplm и /etc/hasplm не удаляются
  -h, --help      эта справка
EOF
}

die() {
  printf 'install-fedora: ошибка: %s\n' "$1" >&2
  exit "${2:-1}"
}

log() { printf 'install-fedora: %s\n' "$*" >&2; }

dpi=""
edition=""
with_hasp=0
prereqs=""
mode=install
while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --dpi)
      [ "$#" -ge 2 ] || die "--dpi: не указано число" 2
      dpi=$2
      shift
      ;;
    --dpi=*) dpi=${1#--dpi=} ;;
    --edition)
      [ "$#" -ge 2 ] || die "--edition: укажите student" 2
      edition=$2
      shift
      ;;
    --edition=*) edition=${1#--edition=} ;;
    --with-hasp) with_hasp=1 ;;
    --prereqs)
      [ "$#" -ge 2 ] || die "--prereqs: не указан путь" 2
      prereqs=$2
      shift
      ;;
    --prereqs=*) prereqs=${1#--prereqs=} ;;
    --check) mode=check ;;
    --uninstall) mode=uninstall ;;
    --uninstall-hasp) mode=uninstall-hasp ;;
    *) die "неизвестный параметр «$1» (справка: install-fedora.sh --help)" 2 ;;
  esac
  shift
done

case "$edition" in
  "" | student) ;;
  *) die "--edition: пусто или student, сейчас «$edition»" 2 ;;
esac
# --edition устарел и ничего не экспортирует (старый вызов не должен
# падать кодом 2). Редакцию задаёт ярлык через TFLEX_EDITION.

if [ -n "$dpi" ]; then
  case "$dpi" in
    *[!0-9]*) die "--dpi: нужно число от 48 до 480, сейчас «$dpi»" 2 ;;
  esac
  if [ "$dpi" -lt 48 ] || [ "$dpi" -gt 480 ]; then
    die "--dpi: нужно число от 48 до 480, сейчас «$dpi»" 2
  fi
fi

if [ -r /etc/os-release ]; then
  # Не source всего файла: в нём VERSION="45 (Forty Five)", и он затирал
  # VERSION скрипта, из‑за чего команды получали чужое имя версии.
  # shellcheck disable=SC1091
  ID=$(. /etc/os-release && printf '%s' "$ID")
fi
[ "${ID:-}" = fedora ] || die "этот установщик рассчитан на Fedora, сейчас ID=${ID:-неизвестно}" 2

# Как run_root, но код возврата отдаёт вызывающему. Нужен для предела
# времени dnf: 124 — это timeout(1), не ошибка пароля.
dnf_as_root() {
  local rc=0 ask
  if [ "$(id -u)" -eq 0 ]; then
    "$@" || rc=$?
    return "$rc"
  fi
  if sudo -n true 2>/dev/null; then
    sudo "$@" || rc=$?
    return "$rc"
  fi
  command -v zenity >/dev/null 2>&1 ||
    die "нужен sudo для «$*». Пароль без терминала не спросить: нет zenity и нет sudo без пароля. Выполните команду в терминале, где sudo уже разрешён."
  ask=$(mktemp)
  cat >"$ask" <<'EOF'
#!/bin/sh
exec zenity --password --title="T-FLEX CAD 17" \
  --text="Пароль администратора нужен для пакетов Fedora (dnf) или службы HASP. Конфигурация Wine, SELinux и рабочего стола не меняется."
EOF
  chmod 700 "$ask"
  log "нужен пароль администратора (окно zenity)"
  SUDO_ASKPASS=$ask sudo -A "$@" || rc=$?
  rm -f -- "$ask"
  return "$rc"
}

run_root() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
    return 0
  fi
  if sudo -n true 2>/dev/null; then
    sudo "$@"
    return 0
  fi
  command -v zenity >/dev/null 2>&1 ||
    die "нужен sudo для «$*». Пароль без терминала не спросить: нет zenity и нет sudo без пароля. Выполните команду в терминале, где sudo уже разрешён."
  local ask rc
  ask=$(mktemp)
  cat >"$ask" <<'EOF'
#!/bin/sh
exec zenity --password --title="T-FLEX CAD 17" \
  --text="Пароль администратора нужен для пакетов Fedora (dnf) или службы HASP. Конфигурация Wine, SELinux и рабочего стола не меняется."
EOF
  chmod 700 "$ask"
  log "нужен пароль администратора (окно zenity)"
  rc=0
  SUDO_ASKPASS=$ask sudo -A "$@" || rc=$?
  rm -f -- "$ask"
  [ "$rc" -eq 0 ] || exit "$rc"
}

installed_nevra() {
  rpm -qa --qf '%{NAME}.%{ARCH}\n'
}

pkg_present() {
  local spec=$1 have=$2
  # Не через пайп: при pipefail grep -q закрывает ввод сразу после совпадения,
  # printf получает SIGPIPE, и установленный пакет выглядит как отсутствующий.
  grep -Fxq -- "$spec" <<< "$have"
}

ensure_packages() {
  local have spec missing=()
  have=$(installed_nevra)
  for spec in "${FEDORA_PKGS[@]}"; do
    if ! pkg_present "$spec" "$have"; then
      missing+=("$spec")
    fi
  done
  if [ "${#missing[@]}" -eq 0 ]; then
    log "системные пакеты уже установлены"
    return 0
  fi
  if [ "$mode" = check ]; then
    die "не установлены пакеты: ${missing[*]}. Запустите install-fedora.sh без --check"
  fi
  # Транзакция Wine и зависимостей — около 500 МиБ.
  # При 5 МиБ/с это около 2 минут, при 1 МиБ/с около 8, плюс распаковка.
  # 15 минут — жёсткий предел. Зеркало медленнее 100 КиБ/с обрывается
  # через 20 с, и dnf берёт другое (fastestmirror).
  local dnf_budget=900 rc=0
  log "ставлю пакеты: ${missing[*]}"
  log "скачивание: ориентир 2–8 минут, предел 15 минут"
  dnf_as_root timeout --foreground --kill-after=30s "$dnf_budget" \
    dnf install -y \
      --setopt=install_weak_deps=False \
      --setopt=fastestmirror=True \
      --setopt=max_parallel_downloads=10 \
      --setopt=timeout=20 \
      --setopt=minrate=102400 \
      "${missing[@]}" || rc=$?
  if [ "$rc" -eq 124 ]; then
    die "dnf не уложился в 15 минут. Уже скачанное осталось в кэше; запустите ./install-fedora.sh ещё раз."
  fi
  [ "$rc" -eq 0 ] || exit "$rc"
  have=$(installed_nevra)
  missing=()
  for spec in "${FEDORA_PKGS[@]}"; do
    if ! pkg_present "$spec" "$have"; then
      missing+=("$spec")
    fi
  done
  [ "${#missing[@]}" -eq 0 ] || die "после dnf всё ещё нет: ${missing[*]}"
}

# 0 — версия Wine с регрессией msxml3 (11.7–11.13).
wine_msxml_broken() {
  local version=$1
  case "$version" in
    wine-11.[7-9] | wine-11.[7-9][!0-9]* | wine-11.1[0-3] | wine-11.1[0-3][!0-9]*) return 0 ;;
  esac
  return 1
}

require_wine() {
  local version
  command -v wine >/dev/null 2>&1 || die "нет команды wine"
  version=$(wine --version 2>/dev/null) || die "wine --version не работает"
  if wine_msxml_broken "$version"; then
    die "$version попадает в 11.7–11.13: msxml3 роняет T-FLEX CAD при запуске. Нужен Wine 11.14 или новее из репозитория Fedora. Команды не перезаписаны."
  fi
  log "Wine: $version ($(command -v wine))"
  if grep -qx 'wine.i686' <<< "$(installed_nevra)"; then
    log "внимание: пакет wine.i686 уже стоял. Этот установщик его не ставит и не удаляет; для WoW64 он не нужен"
  fi
  local dir found=0
  # Fedora 45 кладёт WoW64 в /usr/lib64/wine-wow64, не в /usr/lib/wine.
  for dir in \
    /usr/lib64/wine-wow64/wine/i386-windows \
    /usr/lib/wine-wow64/wine/i386-windows \
    /usr/lib/wine/i386-windows \
    /usr/lib64/wine/i386-windows \
    /usr/lib/wine/i386-unix \
    /usr/lib64/wine/i386-unix; do
    if [ -d "$dir" ]; then
      found=1
      log "32-битные компоненты Wine (WoW64): $dir"
      break
    fi
  done
  [ "$found" = 1 ] || die "у Wine нет каталога i386-windows или i386-unix. 32-битные установщики компонентов (VC++ x86, ADO) не заработают. wine.i686 этот скрипт намеренно не ставит: нужен WoW64 из пакета wine.x86_64"
}

require_locale() {
  locale -a | grep -qiE '^ru_RU\.(utf8|UTF-8)$' ||
    die "нет локали ru_RU.UTF-8. Нужен пакет glibc-langpack-ru, иначе Wine выбирает CP1252 и кириллица T-FLEX портится"
  log "локаль ru_RU.UTF-8 есть"
}

require_tools() {
  local tool
  for tool in winetricks 7z unzip wrestool icotool zenity glxinfo xdpyinfo gawk flock pgrep; do
    command -v "$tool" >/dev/null 2>&1 || die "нет команды $tool"
  done
  [ -x /usr/bin/Xwayland ] || [ -x /usr/libexec/Xwayland ] ||
    die "нет Xwayland (/usr/bin/Xwayland или /usr/libexec/Xwayland). Под Wayland окна Wine идут через X11; пакет xorg-x11-server-Xwayland ставится и для сеанса Xorg"
}

install_commands() {
  local wine_id wine_lines
  wine_lines=$(rpm -q --qf '%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}\n' wine 2>/dev/null || true)
  wine_id=$(printf '%s\n' "$wine_lines" | grep -m1 'x86_64$' || true)
  [ -n "$wine_id" ] || wine_id=wine
  export TFLEX_ASSEMBLE_VERSION=$VERSION
  export TFLEX_ASSEMBLE_WINE_PACKAGE=$wine_id
  export TFLEX_ASSEMBLE_DPI=$dpi
  # Локаль берётся из системы (glibc-langpack-ru). Свой LOCALE_ARCHIVE
  # не подменяем: неполный архив скрыл бы ru_RU.
  export TFLEX_ASSEMBLE_LOCALE_ARCHIVE=
  export TFLEX_ASSEMBLE_PATH_PREFIX=/usr/bin:/bin
  # Редакция не запекается в команды: TFLEX_EDITION задаёт ярлык.
  unset TFLEX_ASSEMBLE_EDITION
  mkdir -p -- "$CMD_DIR" "$BIN_DIR"
  tflex_assemble_all "$CMD_DIR"
  local name
  for name in "${ALL_COMMANDS[@]}"; do
    ln -sfn -- "$CMD_DIR/$name" "$BIN_DIR/$name"
  done
  # Старые тела команд от переносного Wine (LOCPATH и каталог wine/).
  # Префикс и сам каталог wine/ не трогаем.
  local stale
  for stale in "$CMD_DIR"/.tflex17 "$CMD_DIR"/.tflex17-*; do
    if [ -f "$stale" ]; then
      rm -f -- "$stale"
    fi
  done
  log "команды: ${ALL_COMMANDS[*]} → $BIN_DIR"
  mkdir -p -- "$DATA/tflex17/lib"
  install -m644 "$ROOT/scripts/cad-instance.py" "$DATA/tflex17/lib/cad-instance.py"
  if ! bash "$ROOT/scripts/build-fem-memory.sh" "$DATA/tflex17/lib"; then
    log "Защита памяти FEM не собрана. Нужен cc с заголовками Linux и glibc."
  fi
  if ! bash "$ROOT/scripts/build-gl3-present.sh" "$DATA/tflex17/lib/gl3"; then
    log "Не собрана поддержка вращения для TFLEX_RENDER=threads. Нужны cc и заголовки EGL/OpenGL."
  fi
  if ! "$ROOT/scripts/build-femproxy.sh" "$DATA/tflex17/lib/FEMProxy.exe"; then
    log "FEMProxy.exe не собран. Для обхода решателя нужен mingw64-gcc; повтор: scripts/build-femproxy.sh $DATA/tflex17/lib/FEMProxy.exe"
  fi
}

# Три постоянных id, те же пути при каждом запуске: cat >, не
# xdg-desktop-menu (он плодит *-2.desktop) и не rm по glob tflex*.desktop.
# Обе учебные записи ставятся всегда, даже если этой редакции в префиксе
# нет: отсутствующий продукт должен дать ошибку при запуске, а не
# исчезнуть из меню. Умолчание MIME (mimeapps.list) не пишем и не меняем:
# шим tflex17.desktop сохраняет уже записанный application/x-tflex-grb.
install_desktop() {
  local name src exec_cmd body repl
  mkdir -p -- "$DESKTOP_DIR" "$MIME_DIR"
  for name in tflex17-student.desktop tflex18-student.desktop tflex17.desktop; do
    src=$ROOT/pkgs/tflex17/desktops/$name
    [ -f "$src" ] || die "нет шаблона ярлыка $src"
    # Шим зовёт tflex17 без версии и редакции. Видимые пункты зовут
    # нейтральный tflex: имя tflex17 само задаёт мажор 17 и конфликтует
    # с TFLEX_VERSION=18.
    case "$name" in
      tflex17.desktop) exec_cmd=${BIN_DIR}/tflex17 ;;
      *) exec_cmd=${BIN_DIR}/tflex ;;
    esac
    body=$(<"$src")
    # В ${var/pat/repl} символы \ и & особые.
    repl=${exec_cmd//\\/\\\\}
    repl=${repl//&/\\&}
    body=${body//@TFLEX_EXEC@/$repl}
    cat >"$DESKTOP_DIR/$name" <<EOF
$body
EOF
    if grep -q '@TFLEX_EXEC@' "$DESKTOP_DIR/$name"; then
      die "не подставился @TFLEX_EXEC@ в $name"
    fi
    if command -v desktop-file-validate >/dev/null 2>&1; then
      desktop-file-validate "$DESKTOP_DIR/$name" ||
        die "ярлык $name не прошёл desktop-file-validate"
    fi
  done
  cp -f -- "$ROOT/pkgs/tflex17/tflex17-mime.xml" "$MIME_DIR/tflex17.xml"
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$DESKTOP_DIR" || die "update-desktop-database завершился с ошибкой"
  fi
  if command -v update-mime-database >/dev/null 2>&1; then
    mkdir -p -- "${DATA}/mime"
    update-mime-database "${DATA}/mime" || die "update-mime-database завершился с ошибкой"
  fi
  log "ярлыки и тип файлов .grb установлены"
}

# Учебная редакция по имени каталога продукта — только чтобы выбрать файл
# иконки, не exe для запуска. «Student» в теле exe не ищем.
product_dir_is_student() {
  local name=$1 lower=${1,,}
  case "$name" in
    *Учебн* | *учебн* | *УЧЕБН*) return 0 ;;
  esac
  case "$lower" in
    *student*) return 0 ;;
  esac
  return 1
}

# Мажор для иконки: самая частая четвёрка FileVersion, если её мажор
# строго чаще остальных и это 17 или 18. Ничья разных мажоров — не
# угадываем. Нет ни одной четвёрки — хвост каталога « 17» или « 18».
exe_file_major() {
  local exe=$1 product=$2 ranked first second
  local c1="" m1="" c2=""
  if command -v strings >/dev/null 2>&1; then
    ranked=$(
      strings -el -- "$exe" 2>/dev/null |
        sed -n 's/^\([0-9][0-9]*\)\.[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*$/\1/p' |
        LC_ALL=C sort | LC_ALL=C uniq -c | LC_ALL=C sort -k1,1nr -k2,2n || true
    )
    if [ -n "$ranked" ]; then
      first=$(printf '%s\n' "$ranked" | sed -n '1p')
      second=$(printf '%s\n' "$ranked" | sed -n '2p')
      read -r c1 m1 <<< "$first"
      if [ -n "$second" ]; then
        read -r c2 _ <<< "$second"
      else
        c2=0
      fi
      if [ -n "$c1" ] && [ "$c1" -gt "$c2" ]; then
        case "$m1" in
          17 | 18)
            printf '%s' "$m1"
            return 0
            ;;
        esac
      fi
      return 1
    fi
  fi
  case "$product" in
    *' 17')
      printf '17'
      ;;
    *' 18')
      printf '18'
      ;;
    *)
      return 1
      ;;
  esac
}

# Первая группа ico (LC_ALL=C). Размеры 20 и 40 по-прежнему пропускаются.
# Печатает число записанных png.
extract_app_icon() {
  local exe=$1 dest_name=$2
  local work ico png size n=0
  work=$(mktemp -d)
  mkdir -p -- "$work/ico" "$work/png"
  if wrestool -x -t 14 -o "$work/ico" "$exe" 2>/dev/null; then
    ico=$(find "$work/ico" -type f -name '*.ico' | LC_ALL=C sort | head -n 1 || true)
    if [ -n "$ico" ] && icotool -x -o "$work/png" "$ico" 2>/dev/null; then
      for png in "$work/png"/*.png; do
        [ -f "$png" ] || continue
        size=$(printf '%s' "${png##*/}" | sed -n 's/.*_\([0-9]*\)x\([0-9]*\)x[0-9]*\.png$/\1x\2/p')
        case "$size" in
          16x16 | 24x24 | 32x32 | 48x48 | 64x64 | 128x128 | 256x256)
            mkdir -p -- "$DATA/icons/hicolor/$size/apps"
            cp -f -- "$png" "$DATA/icons/hicolor/$size/apps/$dest_name"
            n=$((n + 1))
            ;;
        esac
      done
    fi
  fi
  rm -rf -- "$work"
  printf '%s' "$n"
}

# Ошибка кэша не валит установку: ярлыки уже на месте.
update_user_icon_cache() {
  local theme="$DATA/icons/hicolor"
  if ! command -v gtk-update-icon-cache >/dev/null 2>&1; then
    log "предупреждение: нет gtk-update-icon-cache, кэш значков не обновлён"
    return 0
  fi
  if ! gtk-update-icon-cache -f -t "$theme"; then
    log "предупреждение: gtk-update-icon-cache не обновил $theme"
  fi
}

# png учебной редакции — только из её exe. Коммерческую картинку на имя
# student не копируем. tflex17.png берём из мажора 17, не из 18: на неё
# ссылается шим. Нет exe — не ошибка, пункт меню всё равно остаётся.
install_icon_if_present() {
  local prefix exe product major student found=0
  local src_student_17="" src_student_18="" src_plain_17=""
  local wrote=0 n=0
  prefix=${TFLEX_WINEPREFIX:-$DATA/tflex17/prefix}
  [ -d "$prefix/drive_c" ] || return 0
  while IFS= read -r exe; do
    [ -n "$exe" ] || continue
    found=1
    product=$(basename -- "$(dirname -- "$(dirname -- "$exe")")")
    if product_dir_is_student "$product"; then
      student=1
    else
      student=0
    fi
    major=$(exe_file_major "$exe" "$product") || major=""
    case "${major}:${student}" in
      17:1)
        if [ -z "$src_student_17" ]; then
          src_student_17=$exe
        fi
        ;;
      18:1)
        if [ -z "$src_student_18" ]; then
          src_student_18=$exe
        fi
        ;;
      17:0)
        if [ -z "$src_plain_17" ]; then
          src_plain_17=$exe
        fi
        ;;
    esac
  done < <(
    find "$prefix/drive_c/Program Files" "$prefix/drive_c/Program Files (x86)" \
      -mindepth 3 -maxdepth 3 -type f -iname tflexcad.exe -ipath '*/program/tflexcad.exe' \
      2>/dev/null | LC_ALL=C sort || true
  )
  [ "$found" -eq 1 ] || return 0
  if [ -n "$src_student_17" ]; then
    n=$(extract_app_icon "$src_student_17" tflex17-student.png)
    if [ "$n" -gt 0 ]; then
      wrote=$((wrote + n))
      log "иконка tflex17-student извлечена из $src_student_17"
    else
      log "иконку учебной 17 из $src_student_17 извлечь не удалось"
    fi
  else
    log "учебной 17 в префиксе нет — tflex17-student.png не создаётся"
  fi
  if [ -n "$src_student_18" ]; then
    n=$(extract_app_icon "$src_student_18" tflex18-student.png)
    if [ "$n" -gt 0 ]; then
      wrote=$((wrote + n))
      log "иконка tflex18-student извлечена из $src_student_18"
    else
      log "иконку учебной 18 из $src_student_18 извлечь не удалось"
    fi
  else
    log "учебной 18 в префиксе нет — tflex18-student.png не создаётся"
  fi
  if [ -n "$src_plain_17" ]; then
    n=$(extract_app_icon "$src_plain_17" tflex17.png)
    if [ "$n" -gt 0 ]; then
      wrote=$((wrote + n))
      log "иконка tflex17 извлечена из $src_plain_17"
    else
      log "иконку из $src_plain_17 извлечь не удалось"
    fi
  fi
  if [ "$wrote" -gt 0 ]; then
    update_user_icon_cache
  fi
}

# Свои png во всех размерах пользовательского hicolor. Чужие имена не трогаем.
remove_user_icons() {
  local size name
  for size in 16x16 24x24 32x32 48x48 64x64 128x128 256x256; do
    for name in tflex17.png tflex17-student.png tflex18-student.png; do
      rm -f -- "$DATA/icons/hicolor/$size/apps/$name"
    done
  done
}

locate_prereqs() {
  local c
  if [ -n "$prereqs" ]; then
    [ -f "$prereqs" ] || die "нет архива компонентов «$prereqs»"
    printf '%s' "$prereqs"
    return 0
  fi
  if [ -n "${TFLEX_PREREQS:-}" ] && [ -f "$TFLEX_PREREQS" ]; then
    printf '%s' "$TFLEX_PREREQS"
    return 0
  fi
  for c in "$HOME/Downloads/Prerequisites_T-FLEX_Linux.zip" "$HOME/Загрузки/Prerequisites_T-FLEX_Linux.zip"; do
    if [ -f "$c" ]; then
      printf '%s' "$c"
      return 0
    fi
  done
  return 1
}

install_hasp() {
  local zip work bin rules
  zip=$(locate_prereqs) ||
    die "для --with-hasp нужен Prerequisites_T-FLEX_Linux.zip (--prereqs или ~/Downloads)"
  work=$(mktemp -d)
  unzip -q -o "$zip" -d "$work" \
    'HASP_Linux/aksusbd/bin/aksusbd_x86_64' \
    'HASP_Linux/aksusbd/bin/hasplmd_x86_64' \
    'HASP_Linux/aksusbd/bin/*.alp' \
    'HASP_Linux/aksusbd/bin/hasp_x86_64.rules' \
    'HASP_Linux/haspvlib_x86_64_46113.so' || {
    rm -rf -- "$work"
    die "не удалось распаковать HASP из «$zip»"
  }
  bin=$work/HASP_Linux/aksusbd/bin
  [ -f "$bin/aksusbd_x86_64" ] && [ -f "$bin/hasplmd_x86_64" ] && [ -f "$work/HASP_Linux/$VENDOR_LIB" ] || {
    rm -rf -- "$work"
    die "в архиве нет 64-битных aksusbd/hasplmd или $VENDOR_LIB"
  }
  if ldd "$bin/aksusbd_x86_64" | grep -q 'not found'; then
    rm -rf -- "$work"
    die "у aksusbd_x86_64 не разрешаются библиотеки (ldd). Служба не установлена"
  fi
  rules=$work/80-tflex-hasp.rules
  sed -e "s|/usr/sbin/aksusbd_x86_64|$HASP_LIBEXEC/aksusbd_x86_64|g" \
    -e 's/GROUP="plugdev", //g' \
    "$bin/hasp_x86_64.rules" >"$rules"
  # Чужой юнит не перезаписываем.
  if [ -e /etc/systemd/system/aksusbd.service ] &&
    ! grep -q 'tflex-hasp' /etc/systemd/system/aksusbd.service; then
    rm -rf -- "$work"
    die "уже есть /etc/systemd/system/aksusbd.service не от install-fedora.sh; не трогаю его"
  fi
  run_root mkdir -p -- "$HASP_LIBEXEC" "$HASP_SHARE" /var/hasplm /etc/hasplm/templates
  run_root install -m 0755 "$bin/aksusbd_x86_64" "$bin/hasplmd_x86_64" "$HASP_LIBEXEC/"
  run_root install -m 0755 "$work/HASP_Linux/$VENDOR_LIB" "/var/hasplm/$VENDOR_LIB"
  run_root install -m 0644 "$bin"/*.alp "$HASP_SHARE/"
  run_root cp -f -- "$HASP_SHARE"/*.alp /etc/hasplm/templates/
  run_root install -m 0644 "$rules" /etc/udev/rules.d/80-tflex-hasp.rules
  rm -rf -- "$work"
  local unit_dir
  unit_dir=$(mktemp -d)
  cat >"$unit_dir/aksusbd.service" <<EOF
[Unit]
Description=Sentinel LDK Runtime Environment (aksusbd daemon)
Before=hasplmd.service
Requires=hasplmd.service

[Service]
Type=forking
ExecStart=$HASP_LIBEXEC/aksusbd_x86_64

[Install]
WantedBy=multi-user.target
EOF
  cat >"$unit_dir/hasplmd.service" <<EOF
[Unit]
Description=Sentinel LDK Runtime Environment (hasplmd daemon)
Requires=aksusbd.service
After=aksusbd.service

[Service]
Type=forking
ExecStart=$HASP_LIBEXEC/hasplmd_x86_64 -s

[Install]
WantedBy=multi-user.target
EOF
  # Метка в юните, чтобы повторный запуск узнал свой файл.
  printf '# tflex-hasp\n' >>"$unit_dir/aksusbd.service"
  run_root install -m 0644 "$unit_dir/aksusbd.service" "$unit_dir/hasplmd.service" /etc/systemd/system/
  rm -rf -- "$unit_dir"
  if command -v restorecon >/dev/null 2>&1; then
    run_root restorecon -F "$HASP_LIBEXEC/aksusbd_x86_64" "$HASP_LIBEXEC/hasplmd_x86_64" ||
      die "restorecon не смог выставить контекст SELinux для HASP. Служба не запущена, SELinux не отключался"
  fi
  run_root udevadm control --reload
  run_root systemctl daemon-reload
  run_root systemctl enable --now aksusbd.service hasplmd.service
  log "Sentinel HASP запущен. Порт 1947 в межсетевом экране не открывался. Ключи: http://localhost:1947"
}

uninstall_commands() {
  local name
  for name in "${ALL_COMMANDS[@]}"; do
    rm -f -- "$BIN_DIR/$name" "$CMD_DIR/$name"
  done
  local stale
  for stale in "$CMD_DIR"/.tflex17 "$CMD_DIR"/.tflex17-*; do
    if [ -e "$stale" ]; then
      rm -f -- "$stale"
    fi
  done
  # Свои id и png. Префикс, mimeapps.list и wine-extension-*.desktop не удаляем.
  rm -f -- \
    "$DESKTOP_DIR/tflex17-student.desktop" \
    "$DESKTOP_DIR/tflex18-student.desktop" \
    "$DESKTOP_DIR/tflex17.desktop" \
    "$MIME_DIR/tflex17.xml" \
    "$DATA/tflex17/lib/cad-instance.py" \
    "$DATA/tflex17/lib/fem-memory.so" \
    "$DATA/tflex17/lib/gl3/libEGL.so.1" \
    "$DATA/tflex17/lib/FEMProxy.exe"
  remove_user_icons
  if command -v update-desktop-database >/dev/null 2>&1 && [ -d "$DESKTOP_DIR" ]; then
    update-desktop-database "$DESKTOP_DIR" || log "update-desktop-database вернул ошибку"
  fi
  if command -v update-mime-database >/dev/null 2>&1 && [ -d "${DATA}/mime" ]; then
    update-mime-database "${DATA}/mime" || log "update-mime-database вернул ошибку"
  fi
  if [ -d "$DATA/icons/hicolor" ]; then
    update_user_icon_cache
  fi
  log "команды, ярлыки и тип .grb убраны"
  log "собранный FEMProxy.exe убран из ${DATA}/tflex17/lib; копия в префиксе и SolverPath остаются (откат: TFLEX_SOLVER=native tflex или TFAnalysis.ini.bak-tflex)"
  log "префикс не удалён: ${TFLEX_WINEPREFIX:-$DATA/tflex17/prefix}"
  log "журналы не удалены: ${XDG_STATE_HOME:-$HOME/.local/state}/tflex17"
  log "каталог ${DATA}/tflex17 (в том числе прежний переносной Wine) тоже оставлен"
}

uninstall_hasp() {
  if [ -e /etc/systemd/system/aksusbd.service ] &&
    ! grep -q 'tflex-hasp' /etc/systemd/system/aksusbd.service; then
    die "aksusbd.service установлен не этим скриптом; не останавливаю его"
  fi
  if [ -e /etc/systemd/system/aksusbd.service ]; then
    run_root systemctl disable --now aksusbd.service hasplmd.service ||
      die "не удалось остановить aksusbd/hasplmd"
    run_root rm -f -- /etc/systemd/system/aksusbd.service /etc/systemd/system/hasplmd.service
    run_root systemctl daemon-reload
  fi
  run_root rm -f -- /etc/udev/rules.d/80-tflex-hasp.rules
  run_root rm -rf -- "$HASP_LIBEXEC" /usr/local/share/tflex-hasp
  if command -v udevadm >/dev/null 2>&1; then
    run_root udevadm control --reload || log "udevadm control --reload вернул ошибку"
  fi
  log "служба HASP, поставленная этим скриптом, убрана"
  log "/var/hasplm и /etc/hasplm не удалялись (там могут быть ключи)"
}

check_runtime() {
  local rc=0
  ensure_packages || rc=$?
  if [ "$rc" -ne 0 ]; then
    return "$rc"
  fi
  require_wine
  require_locale
  require_tools
  local name
  for name in "${ALL_COMMANDS[@]}"; do
    [ -x "$BIN_DIR/$name" ] || die "нет команды $BIN_DIR/$name"
    "$BIN_DIR/$name" --help >/dev/null
  done
  local desk
  for desk in tflex17-student.desktop tflex18-student.desktop tflex17.desktop; do
    [ -f "$DESKTOP_DIR/$desk" ] || die "нет ярлыка $desk"
    desktop-file-validate "$DESKTOP_DIR/$desk"
  done
  if [ -n "${DISPLAY:-}" ]; then
    xdpyinfo >/dev/null 2>&1 || die "X-сервер $DISPLAY недоступен (XWayland)"
    glxinfo -B >/dev/null 2>&1 || die "glxinfo не получил контекст OpenGL"
  fi
  log "проверка команд и системных зависимостей прошла"
  log "это не проверка самого T-FLEX CAD. Её делает запуск tflex17 и tflex17-doctor"
}

case "$mode" in
  uninstall)
    uninstall_commands
    ;;
  uninstall-hasp)
    uninstall_hasp
    ;;
  check)
    check_runtime
    ;;
  install)
    ensure_packages
    require_wine
    require_locale
    require_tools
    install_commands
    install_desktop
    install_icon_if_present
    if [ "$with_hasp" = 1 ]; then
      install_hasp
    else
      log "Sentinel HASP не ставится (нет --with-hasp). Учебной версии он не нужен; порты не открывались"
    fi
    prefix=${TFLEX_WINEPREFIX:-$DATA/tflex17/prefix}
    exe=""
    if [ -d "$prefix/drive_c/Program Files" ]; then
      exe=$(find "$prefix/drive_c/Program Files" -iname tflexcad.exe -print -quit 2>/dev/null || true)
    fi
    if [ -n "$exe" ]; then
      log "T-FLEX CAD уже лежит в префиксе $prefix — установщик MSI повторно не запускался"
    else
      log "T-FLEX CAD в префиксе ещё нет. Когда дистрибутив скачан:"
      log "  tflex17-install --prereqs ~/Downloads/Prerequisites_T-FLEX_Linux.zip ~/Downloads/\"T-FLEX CAD 17.zip\""
    fi
    log "запуск: tflex17    диагностика: tflex17-doctor"
    ;;
esac
