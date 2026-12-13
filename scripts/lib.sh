# shellcheck shell=bash
#
# Общая часть команд tflex17*. При сборке пакета (pkgs/tflex17/default.nix)
# файл вставляется в начало каждой команды; отдельно он не запускается.
# writeShellApplication уже включил errexit, nounset и pipefail, а PATH
# собран из пакетов nixpkgs (wine, winetricks, coreutils…).
#
# Порядок установки и все параметры Wine взяты из официальных материалов
# «Топ Системы» (tflex.ru/downloads):
#   * «Порядок установки T-FLEX CAD 17 на ОС Linux в среде Wine»;
#   * скрипт менеджера установки t-flex-install-rus.sh и скрипт запуска
#     start-t-flex-cad-17.sh из архива Prerequisites_T-FLEX_Linux.zip.

# ------------------------------------------------------------------ вывод

# Имя команды для сообщений: tflex17 (совместимое) или tflex* (нейтральное).
# $0 — имя установленной обёртки; в собранном скрипте оно же в shebang.
TFLEX_CMD="${TFLEX_CMD:-${0##*/}}"

tflex_log() { printf '%s: %s\n' "$TFLEX_CMD" "$*" >&2; }
tflex_warn() { printf '%s: внимание: %s\n' "$TFLEX_CMD" "$*" >&2; }

# tflex_die <сообщение> [код]. Коды: 1 — ошибка выполнения, 2 — неверный вызов.
tflex_die() {
  printf '%s: ошибка: %s\n' "$TFLEX_CMD" "$1" >&2
  if [ -n "${TFLEX_LOG_FILE:-}" ]; then
    printf '%s: журнал: %s\n' "$TFLEX_CMD" "$TFLEX_LOG_FILE" >&2
  fi
  exit "${2:-1}"
}

# Ошибка при запуске из меню приложений: терминала нет, поэтому сообщение
# дублируется окном zenity. Ярлык tflex17.desktop задаёт TFLEX_GUI_ERRORS=1;
# из терминала и скриптов окна не появляются.
tflex_die_gui() {
  if [ "${TFLEX_GUI_ERRORS:-0}" = 1 ] &&
    { [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; } &&
    command -v zenity >/dev/null; then
    if ! zenity --error --no-markup --width=520 --title="T-FLEX CAD" --text="$1" 2>/dev/null; then
      tflex_warn "не удалось показать окно с ошибкой (zenity)"
    fi
  fi
  tflex_die "$@"
}

# tflex_stamp <файл> [текст] — отметка времени выполнения шага.
tflex_stamp() {
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${2:-}" >"$1"
}

# ------------------------------------------------------------------ пути

# Каталоги по XDG и Wine-префикс. Префикс — только вне /nix/store: в нём
# изменяемые данные пользователя (реестр, установленные программы).
tflex_init() {
  [ -n "${HOME:-}" ] || tflex_die "не задана переменная HOME"
  TFLEX_DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
  TFLEX_STATE="${XDG_STATE_HOME:-$HOME/.local/state}/tflex17"
  TFLEX_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/tflex17"

  PREFIX="${TFLEX_WINEPREFIX:-$TFLEX_DATA/tflex17/prefix}"
  # Учебная 17 может быть установлена отдельно от коммерческой 17.
  if [ -z "${TFLEX_WINEPREFIX:-}" ] && [ "${TFLEX_REQUEST_VERSION:-}:${TFLEX_REQUEST_EDITION:-}" = 17:student ] &&
    [ -f "$TFLEX_DATA/tflex17/student17/system.reg" ]; then
    PREFIX="$TFLEX_DATA/tflex17/student17"
  fi
  while [ "$PREFIX" != / ] && [ "${PREFIX%/}" != "$PREFIX" ]; do
    PREFIX="${PREFIX%/}"
  done
  case "$PREFIX" in
    /) tflex_die "TFLEX_WINEPREFIX не может указывать на корень «/»" 2 ;;
    /nix/store/*) tflex_die "Wine-префикс не может лежать в /nix/store: «$PREFIX»" 2 ;;
    /*) ;;
    *) tflex_die "TFLEX_WINEPREFIX должен быть абсолютным путём, сейчас «$PREFIX»" 2 ;;
  esac
  # Служебные файлы T-FLEX-Nix (отметки шагов, блокировка, копия
  # компонентов) лежат внутри префикса и переезжают вместе с ним.
  META="$PREFIX/.tflex17"

  export WINEPREFIX="$PREFIX" WINEARCH=win64
  export WINEDEBUG="${TFLEX_WINEDEBUG:-${WINEDEBUG:-fixme-all}}"
  # winemenubuilder отключён: иначе Wine создаёт в домашнем каталоге
  # собственные .desktop-файлы и ассоциации со ссылками на /nix/store,
  # которые ломаются после сборки мусора. Ярлык даёт сам пакет.
  export WINEDLLOVERRIDES="winemenubuilder.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}"

  # Кодировка ANSI. Часть строк T-FLEX CAD (например, «Текущая», «От
  # начала» в параметрах резьбы) — в CP1251 и выводится через ANSI-функции.
  # Wine выбирает ANSI-кодировку по LC_CTYPE, один раз на сеанс wineserver,
  # и при английской локали показывает «Òåêóùàÿ». Поэтому LC_CTYPE —
  # русская (язык сообщений и форматы остаются из LANG), а архив локалей —
  # из пакета: в системном архиве NixOS ru_RU обычно нет. glibc из nixpkgs
  # сначала смотрит LOCALE_ARCHIVE_2_27, потом LOCALE_ARCHIVE.
  local ctype="${TFLEX_LC_CTYPE-ru_RU.UTF-8}"
  if [ -n "$ctype" ]; then
    if [ -n "${LC_ALL:-}" ]; then
      export LANG="$LC_ALL"
      unset LC_ALL
    fi
    export LC_CTYPE="$ctype"
    if [ -n "${TFLEX_LOCALE_ARCHIVE:-}" ]; then
      export LOCALE_ARCHIVE_2_27="$TFLEX_LOCALE_ARCHIVE" LOCALE_ARCHIVE="$TFLEX_LOCALE_ARCHIVE"
    fi
  fi
}

# Журнал команды: весь вывод дублируется в $XDG_STATE_HOME/tflex17/logs.
tflex_start_log() {
  mkdir -p -- "$TFLEX_STATE/logs"
  TFLEX_LOG_FILE="$TFLEX_STATE/logs/$1-$(date +%Y%m%d-%H%M%S).log"
  exec > >(tee -a -- "$TFLEX_LOG_FILE") 2>&1
  tflex_log "журнал: $TFLEX_LOG_FILE"
}

# Временный каталог — в кэше, а не в /tmp: распакованный дистрибутив
# занимает около 1 ГБ, а /tmp часто в оперативной памяти.
TFLEX_TMP=""
tflex_tmpdir() {
  [ -z "$TFLEX_TMP" ] || return 0
  mkdir -p -- "$TFLEX_CACHE"
  TFLEX_TMP="$(mktemp -d -p "$TFLEX_CACHE" tmp.XXXXXXXX)"
  trap tflex_cleanup EXIT
}

# Единственное удаление каталога во всём проекте: только временный
# каталог, созданный mktemp в этом же запуске.
tflex_cleanup() {
  case "$TFLEX_TMP" in
    "$TFLEX_CACHE"/tmp.????????) rm -rf -- "$TFLEX_TMP" ;;
  esac
}

# Сигнатура файла: msi | exe | zip | unknown.
tflex_file_kind() {
  local magic
  magic="$(od -An -tx1 -N8 -- "$1" | tr -d ' \n')"
  case "$magic" in
    d0cf11e0a1b11ae1) echo msi ;; # OLE Compound File (Windows Installer)
    4d5a*) echo exe ;;
    504b0304* | 504b0506*) echo zip ;;
    *) echo unknown ;;
  esac
}

# ------------------------------------------------------------------ префикс

# Состояние каталога префикса (одно слово):
#   missing   — каталога нет;
#   empty     — каталог пуст или в нём только служебный .tflex17;
#   win64     — 64-битный Wine-префикс;
#   win32     — 32-битный Wine-префикс (T-FLEX CAD 17 в нём не работает);
#   broken    — есть system.reg, но нет drive_c или признака разрядности;
#   foreign   — каталог с посторонними файлами, не Wine-префикс;
#   not-a-dir — по этому пути лежит не каталог.
tflex_prefix_state() {
  if [ ! -e "$PREFIX" ] && [ ! -L "$PREFIX" ]; then
    echo missing
  elif [ ! -d "$PREFIX" ]; then
    echo not-a-dir
  elif [ ! -f "$PREFIX/system.reg" ]; then
    if [ -z "$(find "$PREFIX" -mindepth 1 -maxdepth 1 ! -name .tflex17 -print -quit)" ]; then
      echo empty
    else
      echo foreign
    fi
  elif [ ! -d "$PREFIX/drive_c" ]; then
    echo broken
  elif grep -q '^#arch=win64' "$PREFIX/system.reg"; then
    echo win64
  elif grep -q '^#arch=win32' "$PREFIX/system.reg"; then
    echo win32
  else
    echo broken
  fi
}

tflex_reset_hint() {
  printf '%s' "Чтобы начать с чистого префикса, выполните «tflex17-install --reset-prefix …» (старый каталог будет переименован, а не удалён) или укажите другой путь в TFLEX_WINEPREFIX."
}

# Проверка без изменений: подходит ли каталог для работы.
tflex_prefix_guard() {
  local state
  state="$(tflex_prefix_state)"
  case "$state" in
    missing | empty | win64) ;;
    win32) tflex_die "«$PREFIX» — 32-битный Wine-префикс, а T-FLEX CAD 17 — 64-битное приложение. $(tflex_reset_hint)" ;;
    broken) tflex_die "Wine-префикс «$PREFIX» повреждён: нет drive_c или признака разрядности в system.reg. $(tflex_reset_hint)" ;;
    foreign | not-a-dir) tflex_die "«$PREFIX» существует, но это не Wine-префикс; ничего в нём не меняю. Укажите другой путь в TFLEX_WINEPREFIX." ;;
    *) tflex_die "неизвестное состояние префикса: $state" ;;
  esac
}

# Одновременная установка в один префикс его ломает (это отмечено и в
# официальной инструкции), поэтому изменяющие команды берут блокировку.
# Дескриптор наследуют процессы Wine этого запуска: пока они живы,
# повторная установка в тот же префикс не начнётся.
tflex_lock() {
  mkdir -p -- "$META"
  exec {TFLEX_LOCK_FD}>>"$META/lock"
  if ! flock -n "$TFLEX_LOCK_FD"; then
    tflex_die "с префиксом «$PREFIX» уже работает другая команда tflex17 или её процессы Wine; дождитесь завершения"
  fi
}

# 0 — если сейчас в префиксе идёт установка (блокировка занята).
tflex_busy() {
  [ -f "$META/lock" ] || return 1
  local fd busy=0
  exec {fd}>>"$META/lock"
  if flock -n "$fd"; then busy=1; fi
  exec {fd}>&-
  [ "$busy" = 0 ]
}

# Создать префикс или убедиться, что существующий годится. Идемпотентно:
# готовый префикс не пересоздаётся и не перезаписывается.
tflex_prefix_ensure() {
  tflex_prefix_guard
  tflex_lock
  case "$(tflex_prefix_state)" in
    missing | empty)
      tflex_prefix_create
      ;;
    win64)
      if [ -f "$META/prefix.creating" ]; then
        tflex_warn "прошлая инициализация префикса не завершилась — повторяю wineboot"
        tflex_prefix_create
      elif [ ! -f "$META/prefix.ok" ]; then
        tflex_warn "префикс «$PREFIX» создан не T-FLEX-Nix — использую его как есть, существующие файлы не трогаю"
        tflex_stamp "$META/prefix.ok" adopted
      fi
      ;;
  esac
}

tflex_prefix_create() {
  mkdir -p -- "$META"
  tflex_stamp "$META/prefix.creating" "$(wine --version)"
  tflex_log "создаю 64-битный Wine-префикс: $PREFIX"
  # mscoree= — не ставить Wine Mono: .NET Framework 4.8 ставит winetricks
  # (официальный скрипт делает так же). Gecko ставится из пакета Wine.
  if ! WINEDLLOVERRIDES="$WINEDLLOVERRIDES;mscoree=" wine wineboot --init; then
    tflex_die "wineboot не смог создать префикс «$PREFIX»"
  fi
  # winemenubuilder отключается и в реестре префикса: winetricks запускает
  # установщики со своим WINEDLLOVERRIDES, и переменная из tflex_init там
  # не действует (проверено на настоящей установке: без этого появлялись
  # ~/.local/share/applications/wine-extension-*.desktop).
  if ! wine reg add 'HKEY_CURRENT_USER\Software\Wine\DllOverrides' /v winemenubuilder.exe /t REG_SZ /d '' /f >/dev/null; then
    tflex_die "не удалось отключить winemenubuilder в реестре префикса"
  fi
  wineserver -w
  if [ "$(tflex_prefix_state)" != win64 ]; then
    tflex_die "после wineboot «$PREFIX» не стал 64-битным Wine-префиксом"
  fi
  mv -f -- "$META/prefix.creating" "$META/prefix.ok"
}

# Сброс по явному запросу: префикс переименовывается, ничего не удаляется.
tflex_prefix_reset() {
  local assume_yes=$1 backup answer
  case "$(tflex_prefix_state)" in
    missing)
      tflex_log "префикса «$PREFIX» нет — сбрасывать нечего"
      return 0
      ;;
    foreign | not-a-dir)
      # Защита от ошибки в TFLEX_WINEPREFIX (например, указан $HOME).
      tflex_die "«$PREFIX» — не Wine-префикс; переименовывать его не буду. Проверьте TFLEX_WINEPREFIX."
      ;;
  esac
  backup="$PREFIX.bak-$(date +%Y%m%d-%H%M%S)"
  [ ! -e "$backup" ] || tflex_die "«$backup» уже существует; повторите через секунду"
  if [ "$assume_yes" != 1 ]; then
    [ -t 0 ] || tflex_die "--reset-prefix требует подтверждения: запустите команду в терминале или добавьте --yes" 2
    printf 'Префикс «%s» будет переименован в «%s» (ничего не удаляется).\nПродолжить? Введите yes: ' "$PREFIX" "$backup" >&2
    read -r answer || answer=""
    [ "$answer" = yes ] || tflex_die "сброс префикса отменён"
  fi
  if [ -d "$PREFIX" ] && tflex_busy; then
    tflex_die "в префиксе идёт установка — сброс невозможен"
  fi
  if [ -f "$PREFIX/system.reg" ] && wineserver -k 2>/dev/null; then
    tflex_log "остановлены процессы Wine этого префикса"
  fi
  mv -- "$PREFIX" "$backup"
  tflex_log "старый префикс сохранён как «$backup»; удалите его вручную, когда убедитесь, что он не нужен"
}

# ------------------------------------------------------------------ Wine

# Путь Unix → Windows. Нужен для msiexec и regedit: путь вида /home/…
# они приняли бы за ключ командной строки.
tflex_winpath() {
  local p
  p="$(wine winepath -w "$1")" || tflex_die "winepath не смог преобразовать «$1»"
  [ -n "$p" ] || tflex_die "winepath вернул пустой путь для «$1»"
  printf '%s' "$p"
}

# Коды завершения Windows-установщиков. Unix передаёт только младший байт,
# поэтому сравнение идёт по модулю 256.
tflex_msi_code_text() {
  case "$1" in
    1602) echo "установка отменена пользователем" ;;
    1603) echo "неустранимая ошибка установки" ;;
    1618) echo "уже идёт другая установка" ;;
    1619) echo "не удалось открыть пакет установки" ;;
    1620) echo "файл не является корректным пакетом Windows Installer" ;;
    1638) echo "уже установлена другая версия продукта" ;;
    3010) echo "требуется перезагрузка (в Wine не нужна)" ;;
    *) echo "код $1" ;;
  esac
}

# tflex_try_installer <название> "<допустимые коды Windows>" <команда…>
# Код 0 — успех; иначе причина в TFLEX_INSTALLER_ERROR и код 1.
tflex_try_installer() {
  local what=$1 ok=$2 rc=0 code
  shift 2
  TFLEX_INSTALLER_ERROR=""
  "$@" || rc=$?
  # Установщики запускают дочерние процессы и выходят раньше них.
  wineserver -w
  for code in $ok; do
    if [ "$rc" = $((code % 256)) ]; then
      tflex_log "$what: готово"
      return 0
    fi
  done
  TFLEX_INSTALLER_ERROR="$what: установщик завершился с кодом $rc"
  for code in 1602 1603 1618 1619 1620 1638 3010; do
    if [ "$rc" = $((code % 256)) ]; then
      TFLEX_INSTALLER_ERROR="$what: $(tflex_msi_code_text "$code") (код завершения $rc)"
    fi
  done
  return 1
}

# То же, но ошибка завершает команду.
tflex_run_installer() {
  tflex_try_installer "$@" || tflex_die "$TFLEX_INSTALLER_ERROR"
}

# 7zz (nixpkgs) или 7z (Fedora). Флаги одни и те же, включая -mcp=866.
tflex_7z() {
  if command -v 7zz >/dev/null 2>&1; then
    7zz "$@"
  elif command -v 7z >/dev/null 2>&1; then
    7z "$@"
  else
    tflex_die "нужна команда 7zz или 7z (7-Zip), чтобы прочитать архив дистрибутива"
  fi
}

# Установщики из ZIP-архива дистрибутива («T-FLEX CAD 17.zip»,
# «TFCAD_ST_17x64_PACK.zip»). Задаёт TFLEX_MAIN_INSTALLER и массив
# TFLEX_EXTRA_INSTALLERS — пути к распакованным файлам.
#
# Имена в архивах «Топ Системы» записаны в кодировке OEM русской Windows
# (CP866) без признака UTF-8. unzip из nixpkgs такие буквы заменяет на «?»,
# а «?» недопустим в путях Windows — msiexec не нашёл бы файл. 7-Zip 26
# ключ -mcp=866 не применяет и печатает байты CP866; их перекодирует iconv.
# Имена с признаком UTF-8 7-Zip оставляет как есть.
#
# Продукты — .msi в корне архива или в каталоге первого уровня
# («T-FLEX CAD Учебная Версия 17/T-FLEX CAD Учебная Версия 17.msi»).
# «Компоненты поддержки…» — Windows-версии VC++, .NET, драйверов HASP и
# Guardant — не ставятся: в Wine их заменяют шаги tflex17-deps, а
# официальная инструкция требует их отключить. Главный продукт —
# «T-FLEX…CAD….msi»; остальные (библиотеки, учебное пособие) ставятся после
# него. Setup.exe берётся, только если .msi нет.
#
# 0 — имя уже UTF-8 и в нём нет «?» и U+FFFD. iconv нет только у
# ASCII: старший байт без iconv не считаем UTF-8.
tflex_name_utf8() {
  local s=$1 rest
  if command -v iconv >/dev/null 2>&1; then
    printf '%s' "$s" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || return 1
  else
    rest="$(printf '%s' "$s" | LC_ALL=C tr -d '[:print:][:space:]')"
    [ -z "$rest" ] || return 1
  fi
  case $s in
    *'?'*|*$'\ufffd'*) return 1 ;;
  esac
}

tflex_names_utf8() {
  local line
  [ "$#" -gt 0 ] || return 1
  for line in "$@"; do
    tflex_name_utf8 "$line" || return 1
  done
}

# 7-Zip 26 не перекодирует OEM-имена ZIP (-mcp=866 молча не действует)
# и печатает байты CP866. Каждая такая строка — допустимый CP866.
tflex_names_cp866() {
  local line conv
  local -a decoded=()
  command -v iconv >/dev/null 2>&1 || return 1
  [ "$#" -gt 0 ] || return 1
  for line in "$@"; do
    conv="$(printf '%s' "$line" | iconv -f CP866 -t UTF-8 2>/dev/null)" || return 1
    tflex_name_utf8 "$conv" || return 1
    decoded+=("$conv")
  done
  printf '%s\n' "${decoded[@]}"
}

# Имена из «unzip -l». У unzip из nixpkgs нет -I (сборка generic, без
# UNICODE_SUPPORT), а «unzip -Z1 -I» там же печатает справку ZipInfo.
# -I остаётся для Fedora, где unzip перекодирует CP866.
tflex_unzip_names() {
  local zip=$1 line name
  local -a decoded=()
  local text
  command -v unzip >/dev/null 2>&1 || return 1
  text="$(unzip -I CP866 -l -- "$zip")" || return 1
  while IFS= read -r line; do
    if [[ $line =~ [0-9]{2}-[0-9]{2}-[0-9]{4}[[:space:]]+[0-9]{2}:[0-9]{2}[[:space:]]+(.*)$ ]]; then
      name=${BASH_REMATCH[1]}
      name=${name%$'\r'}
      decoded+=("$name")
    fi
  done <<<"$text"
  [ "${#decoded[@]}" -gt 0 ] || return 1
  printf '%s\n' "${decoded[@]}"
}

# 7-Zip кладёт CP866-байты на диск. Переименовываем с листьев.
tflex_rename_cp866_tree() {
  local root=$1 path base utf parent
  while IFS= read -r -d '' path; do
    [ "$path" = "$root" ] && continue
    base=${path##*/}
    if printf '%s' "$base" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1; then
      continue
    fi
    utf="$(printf '%s' "$base" | iconv -f CP866 -t UTF-8)" || return 1
    parent=${path%/*}
    mv -T -- "$path" "$parent/$utf"
  done < <(find "$root" -depth -print0)
}

tflex_unpack_installers() {
  local zip=$1 dir e base i disk text via codepage
  local -a raw=() utf=() main=() extra=() setups=()
  local -a main_raw=() extra_raw=() setups_raw=() selected=() selected_raw=()
  tflex_tmpdir
  dir="$TFLEX_TMP/installer"
  via=7z
  codepage=utf8
  mapfile -t raw < <(tflex_7z l -ba -slt -mcp=866 -- "$zip" | sed -n 's/^Path = //p')
  if [ "${#raw[@]}" -gt 0 ] && tflex_names_utf8 "${raw[@]}"; then
    utf=("${raw[@]}")
  elif [ "${#raw[@]}" -gt 0 ] && text="$(tflex_names_cp866 "${raw[@]}")"; then
    mapfile -t utf <<<"$text"
    codepage=cp866
  elif text="$(tflex_unzip_names "$zip")"; then
    mapfile -t raw <<<"$text"
    utf=("${raw[@]}")
    via=unzip
    codepage=utf8
  else
    tflex_die "не удалось прочитать ZIP-архив «$zip»"
  fi
  [ "${#utf[@]}" -eq "${#raw[@]}" ] || tflex_die "не удалось прочитать ZIP-архив «$zip»"
  for i in "${!utf[@]}"; do
    e=${utf[$i]}
    disk=${raw[$i]}
    case "$e" in
      Компоненты\ поддержки* | */*/*) continue ;;
    esac
    base="${e##*/}"
    case "${base,,}" in
      t-flex*cad*.msi) main+=("$e"); main_raw+=("$disk") ;;
      *.msi) extra+=("$e"); extra_raw+=("$disk") ;;
      setup.exe) setups+=("$e"); setups_raw+=("$disk") ;;
    esac
  done
  # Архив модуля или библиотеки: единственный .msi и есть установщик.
  if [ "${#main[@]}" -eq 0 ] && [ "${#extra[@]}" -eq 1 ]; then
    main=("${extra[@]}")
    main_raw=("${extra_raw[@]}")
    extra=()
    extra_raw=()
  fi
  if [ "${#main[@]}" -eq 0 ] && [ "${#extra[@]}" -eq 0 ] && [ "${#setups[@]}" -eq 1 ]; then
    main=("${setups[@]}")
    main_raw=("${setups_raw[@]}")
  fi
  if [ "${#main[@]}" -ne 1 ]; then
    if [ "${#main[@]}" -eq 0 ] && [ "${#extra[@]}" -eq 0 ]; then
      tflex_die "в архиве «$zip» нет установщика T-FLEX (.msi или Setup.exe)"
    fi
    printf '  %s\n' "${main[@]}" "${extra[@]}" >&2
    tflex_die "в архиве «$zip» не удалось выбрать главный установщик (см. список выше); распакуйте архив и укажите нужный файл"
  fi
  selected=("${main[@]}" "${extra[@]}")
  selected_raw=("${main_raw[@]}" "${extra_raw[@]}")
  tflex_log "распаковываю из «${zip##*/}»: ${selected[*]}"
  if [ "$via" = unzip ]; then
    unzip -I CP866 -q -d "$dir" -- "$zip" "${selected[@]}" ||
      tflex_die "не удалось распаковать «$zip» (unzip -I CP866)"
  elif ! tflex_7z x -mcp=866 -spd -y -bso0 -bsp0 -o"$dir" -- "$zip" "${selected_raw[@]}"; then
    tflex_die "не удалось распаковать «$zip» (7-Zip)"
  elif [ "$codepage" = cp866 ] && ! tflex_rename_cp866_tree "$dir"; then
    tflex_die "не удалось перекодировать имена CP866 в «$zip»"
  fi
  TFLEX_MAIN_INSTALLER="$dir/${main[0]}"
  TFLEX_EXTRA_INSTALLERS=()
  for e in "${extra[@]}"; do
    TFLEX_EXTRA_INSTALLERS+=("$dir/$e")
  done
  for e in "$TFLEX_MAIN_INSTALLER" "${TFLEX_EXTRA_INSTALLERS[@]}"; do
    [ -f "$e" ] || tflex_die "после распаковки нет файла «$e»"
  done
}

# Содержит ли реестр префикса строку (system.reg записывается на диск,
# когда wineserver завершается, поэтому сначала wineserver -w).
tflex_registry_has() {
  wineserver -w
  grep -qF -- "$1" "$PREFIX/system.reg"
}

# regedit не сообщает об ошибках кодом завершения, поэтому результат
# импорта проверяется по самому реестру.
# tflex_reg_import <32|64> <файл.reg> <строка-признак>
tflex_reg_import() {
  local view=$1 file=$2 marker=$3 regedit
  [ -f "$file" ] || tflex_die "нет файла реестра «$file»"
  if [ "$view" = 32 ]; then
    # 32-битный regedit пишет в 32-битное представление реестра (Wow6432Node).
    regedit='C:\windows\syswow64\regedit.exe'
  else
    regedit=regedit
  fi
  wine "$regedit" /S "$(tflex_winpath "$file")"
  tflex_registry_has "$marker" ||
    tflex_die "после импорта «$file» ($view-бит) в реестре нет «$marker»"
}

# ------------------------------------------------------------------ компоненты

# Состав Prerequisites_T-FLEX_Linux.zip, который использует официальный
# скрипт t-flex-install-rus.sh при установке T-FLEX CAD 17.
TFLEX_PREREQ_FILES=(
  Components/vc_redist.x86.exe
  Components/vc_redist.x64.exe
  Components/AccessDatabaseEngine.exe
  Components/Setup_TSC2.msi
  Components/fake_hasp.reg
  Components/ado-32.reg
  Components/ado-64.reg
)
TFLEX_PREREQ_DIRS=(
  "Components/Program Files/Common Files/System"
  "Components/Program Files (x86)/Common Files/System"
  Components/Windows/System32
)

# Шаги до установки T-FLEX CAD и после неё (как в t-flex-install-rus.sh).
# Нужны не всем командам, отсюда отключённая проверка SC2034.
# shellcheck disable=SC2034
TFLEX_PRE_STEPS=(winetricks tahoma vcredist accessdb tsc2 hasp-driver-reg)
# shellcheck disable=SC2034
TFLEX_POST_STEPS=(system-files ado-reg)
# Шаги, которым нужен архив компонентов (winetricks без него скачивает
# пакеты Microsoft сам; шаги «после» берут сохранённую копию).
TFLEX_PREREQ_STEPS=" vcredist accessdb tsc2 hasp-driver-reg "

tflex_step_title() {
  case "$1" in
    winetricks) echo ".NET Framework 4.8, Visual C++ 2019, d3dcompiler_47, сглаживание шрифтов (winetricks)" ;;
    tahoma) echo "шрифт Tahoma от Microsoft с полужирным начертанием (winetricks, нужна сеть)" ;;
    vcredist) echo "Microsoft Visual C++ Redistributable x86 и x64 из архива" ;;
    accessdb) echo "Microsoft Access Database Engine 2007" ;;
    tsc2) echo "TechSmith Screen Codec 2 (видео в справке)" ;;
    hasp-driver-reg) echo "сведения о драйвере Sentinel HASP в реестре Wine (fake_hasp.reg)" ;;
    system-files) echo "библиотеки ADO/OLE DB и системные DLL из архива" ;;
    ado-reg) echo "регистрация ADO в 32- и 64-битном реестре" ;;
    *) return 1 ;;
  esac
}

tflex_step_done() { [ -f "$META/steps/$1.done" ]; }

# Найти архив компонентов, если путь не указан: переменная TFLEX_PREREQS,
# затем каталог загрузок (так ищет и официальный менеджер установки).
tflex_prereqs_locate() {
  local given=$1 c
  if [ -n "$given" ]; then
    printf '%s' "$given"
    return 0
  fi
  if [ -n "${TFLEX_PREREQS:-}" ]; then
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

tflex_prereqs_hint() {
  printf '%s' "Скачайте «Компоненты поддержки T-FLEX PLM 17 (Linux)» — Prerequisites_T-FLEX_Linux.zip — с https://www.tflex.ru/downloads/ и укажите путь: --prereqs /путь/к/Prerequisites_T-FLEX_Linux.zip (или переменная TFLEX_PREREQS)."
}

# tflex_prereqs_open <zip|каталог> — задаёт PREREQS (каталог с Components/).
tflex_prereqs_open() {
  local src=$1 rc=0 f missing=()
  [ -e "$src" ] || tflex_die "нет файла или каталога компонентов «$src». $(tflex_prereqs_hint)"
  if [ -d "$src" ]; then
    PREREQS="$(cd -- "$src" && pwd -P)"
    # Допускается указать сам каталог Components.
    if [ ! -d "$PREREQS/Components" ] && [ "${PREREQS##*/}" = Components ]; then
      PREREQS="${PREREQS%/*}"
    fi
  else
    [ "$(tflex_file_kind "$src")" = zip ] ||
      tflex_die "«$src» — не ZIP-архив и не каталог. $(tflex_prereqs_hint)"
    tflex_tmpdir
    PREREQS="$TFLEX_TMP/prereqs"
    tflex_log "распаковываю нужные части «$src»…"
    # Код 11 — «нет файлов по одному из шаблонов» (например, в архиве нет
    # офлайн-кэша winetricks); состав проверяется ниже.
    unzip -q -o "$src" -d "$PREREQS" \
      'Components/*.exe' 'Components/*.msi' 'Components/*.reg' \
      'Components/Program Files/Common Files/System/*' \
      'Components/Program Files (x86)/Common Files/System/*' \
      'Components/Windows/System32/*' 'winetricks/*' || rc=$?
    case "$rc" in
      0 | 11) ;;
      *) tflex_die "не удалось распаковать «$src» (unzip, код $rc)" ;;
    esac
  fi
  for f in "${TFLEX_PREREQ_FILES[@]}"; do
    [ -f "$PREREQS/$f" ] || missing+=("$f")
  done
  for f in "${TFLEX_PREREQ_DIRS[@]}"; do
    [ -d "$PREREQS/$f" ] || missing+=("$f/")
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    tflex_die "в «$src» нет нужных файлов: ${missing[*]}. Нужен официальный архив Prerequisites_T-FLEX_Linux.zip. $(tflex_prereqs_hint)"
  fi
  tflex_log "компоненты поддержки: $src"
}

# Файлы для шагов «после установки» сохраняются в префиксе: их нужно
# применять заново после каждой установки или обновления T-FLEX CAD, а
# архив к тому времени может быть уже удалён (копия — около 15 МБ).
tflex_components_save() {
  local dst="$META/components" d
  for d in "Program Files/Common Files/System" "Program Files (x86)/Common Files/System" Windows/System32; do
    mkdir -p -- "$dst/$d"
    cp -rf --no-preserve=mode,ownership -- "$PREREQS/Components/$d/." "$dst/$d/"
  done
  cp -f --no-preserve=mode,ownership -- "$PREREQS/Components/ado-32.reg" "$PREREQS/Components/ado-64.reg" "$dst/"
  tflex_stamp "$META/components.ok"
}

tflex_components_saved() { [ -f "$META/components.ok" ]; }

# ------------------------------------------------------------------ шаги

# Окружение winetricks: кэш загрузок и настоящий загрузчик Wine.
tflex_winetricks_env() {
  export W_CACHE="${W_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/winetricks}"
  # bin/wine в nixpkgs — shell-обёртка над bin/.wine. По ней winetricks не
  # определяет разрядность Wine («Unknown file arch»), не распознаёт режим
  # WoW64 и не находит 64-битный загрузчик. Для обёрток winetricks
  # предусматривает переменную WINE_BIN с путём к настоящему бинарнику.
  # У Wine из Fedora /usr/bin/wine — сам загрузчик WoW64, файла .wine нет,
  # и WINE_BIN не задаётся.
  if [ -z "${WINE_BIN:-}" ] && [ -n "${TFLEX_WINE_PACKAGE:-}" ] && [ -x "$TFLEX_WINE_PACKAGE/bin/.wine" ]; then
    export WINE_BIN="$TFLEX_WINE_PACKAGE/bin/.wine"
  fi
}

tflex_step_winetricks() {
  local verb cache
  tflex_winetricks_env
  cache="$W_CACHE"
  if [ -n "${PREREQS:-}" ] && [ -d "$PREREQS/winetricks" ]; then
    # Офлайн-кэш из официального архива; winetricks сверяет SHA-256
    # каждого файла и при несовпадении скачивает его заново.
    mkdir -p -- "$cache"
    cp -r --update=none --no-preserve=mode,ownership -- "$PREREQS/winetricks/." "$cache/"
    tflex_log "офлайн-кэш winetricks из архива скопирован в $cache"
  fi
  # Набор и порядок — как в install_tricks() из t-flex-install-rus.sh.
  for verb in dotnet48 vcrun2019 d3dcompiler_47 fontsmooth=rgb; do
    tflex_log "winetricks $verb"
    if ! winetricks --unattended "$verb"; then
      tflex_die "winetricks $verb завершился с ошибкой; повторить: tflex17-deps --only winetricks"
    fi
  done
  wineserver -w
}

# Встроенная в Wine замена Tahoma Bold (tahomabd.ttf) рисует полужирными
# только буквы, совпадающие по форме с латинскими, а «н», «т», «в», «И»,
# «Б»… — обычными, и подписи вкладок и диалогов T-FLEX выглядят
# вперемешку. Оригинальная Tahoma Microsoft (winetricks tahoma) — с
# полной кириллицей. Её нет в офлайн-кэше официального архива, нужна
# сеть; без неё шаг не мешает установке (код 1 — шаг не отмечается
# выполненным и повторяется при следующем tflex17-deps).
tflex_step_tahoma() {
  tflex_winetricks_env
  tflex_log "winetricks tahoma"
  if ! winetricks --unattended tahoma; then
    tflex_warn "winetricks tahoma завершился с ошибкой (нет сети?): полужирный шрифт интерфейса будет со смешанной кириллицей; повторить: tflex17-deps --only tahoma"
    return 1
  fi
  wineserver -w
}

tflex_step_vcredist() {
  local arch
  for arch in x86 x64; do
    tflex_run_installer "Visual C++ Redistributable ($arch)" "0 1638 3010" \
      wine "$PREREQS/Components/vc_redist.$arch.exe" /install /quiet /norestart
  done
}

tflex_step_accessdb() {
  tflex_run_installer "Access Database Engine 2007" "0 3010" \
    wine "$PREREQS/Components/AccessDatabaseEngine.exe" /quiet
}

tflex_step_tsc2() {
  tflex_run_installer "TechSmith Screen Codec 2" "0 1638 3010" \
    wine msiexec /i "$(tflex_winpath "$PREREQS/Components/Setup_TSC2.msi")" /qn
}

# fake_hasp.reg из официального архива записывает в реестр Wine только
# сведения об установленном драйвере Sentinel HASP 8.23. Ключ при этом
# по-прежнему обслуживает служба HASP License Manager на хосте; проверки
# лицензии этот шаг не меняет. Импорт в оба представления реестра:
# официальный скрипт вызывает «wine regedit», разрядность которого
# зависит от сборки Wine.
tflex_step_hasp_driver_reg() {
  local file="$PREREQS/Components/fake_hasp.reg"
  tflex_reg_import 64 "$file" '[Software\\Aladdin Knowledge Systems\\HASP\\Driver\\Installer]'
  tflex_reg_import 32 "$file" '[Software\\Wow6432Node\\Aladdin Knowledge Systems\\HASP\\Driver\\Installer]'
}

# Официальный скрипт удаляет «Common Files/System» и копирует его заново.
# Здесь файлы копируются поверх, без удаления: результат для файлов из
# архива тот же, а посторонние файлы префикса не пропадают.
tflex_step_system_files() {
  local src="$META/components" dst="$PREFIX/drive_c" d
  for d in "Program Files/Common Files/System" "Program Files (x86)/Common Files/System"; do
    mkdir -p -- "$dst/$d"
    cp -rf --no-preserve=mode,ownership -- "$src/$d/." "$dst/$d/"
  done
  mkdir -p -- "$dst/windows/system32"
  cp -f --no-preserve=mode,ownership -- "$src/Windows/System32/"*.dll "$dst/windows/system32/"
}

# Признак — путь к msadox.dll: в собственном реестре Wine его нет.
tflex_step_ado_reg() {
  local src="$META/components"
  tflex_reg_import 32 "$src/ado-32.reg" 'C:\\Program Files (x86)\\Common Files\\System\\ADO\\msadox.dll'
  tflex_reg_import 64 "$src/ado-64.reg" 'C:\\Program Files\\Common Files\\System\\ADO\\msadox.dll'
}

# Установка поверх работающего T-FLEX CAD ломает файлы в префиксе, а
# «wineserver -w» ждал бы закрытия программы.
tflex_ensure_not_running() {
  if pgrep -u "$(id -u)" -f -i 'tflexcad\.exe' >/dev/null; then
    tflex_die "T-FLEX CAD запущен — закройте его и повторите команду"
  fi
}

# tflex_run_step <шаг> <повторить: 0|1>
tflex_run_step() {
  local step=$1 force=$2
  if [ "$force" != 1 ] && tflex_step_done "$step"; then
    tflex_log "шаг «$step» уже выполнен — пропускаю (повторить: --force)"
    return 0
  fi
  tflex_log "шаг «$step»: $(tflex_step_title "$step")"
  case " $TFLEX_PREREQ_STEPS " in
    *" $step "*)
      [ -n "${PREREQS:-}" ] || tflex_die "для шага «$step» нужен архив компонентов. $(tflex_prereqs_hint)"
      ;;
  esac
  case "$step" in
    system-files | ado-reg)
      tflex_components_saved || tflex_die "для шага «$step» нужен архив компонентов. $(tflex_prereqs_hint)"
      ;;
  esac
  if [ "$step" = tahoma ]; then
    tflex_step_tahoma || return 0
  else
    "tflex_step_${step//-/_}"
  fi
  mkdir -p -- "$META/steps"
  tflex_stamp "$META/steps/$step.done"
}

# Нужен ли архив компонентов для этих шагов (с учётом выполненных).
# tflex_steps_need_prereqs <повторить: 0|1> <шаги…>
tflex_steps_need_prereqs() {
  local force=$1 step
  shift
  for step in "$@"; do
    if [ "$force" != 1 ] && tflex_step_done "$step"; then continue; fi
    case " $TFLEX_PREREQ_STEPS " in *" $step "*) return 0 ;; esac
    case "$step" in
      system-files | ado-reg) tflex_components_saved || return 0 ;;
    esac
  done
  return 1
}

# ------------------------------------------------------------------ T-FLEX

# Установленный T-FLEX CAD ищется по реальным файлам префикса:
# «Program Files*/<продукт>/Program/TFlexCad.exe». Имя каталога продукта
# зависит от редакции и языка («T-FLEX CAD 17», «T-FLEX CAD Учебная
# Версия 17», «T-FLEX Parametric CAD 17»…), поэтому не задаётся заранее.
tflex_find_exes() {
  local pf
  for pf in "$PREFIX/drive_c/Program Files" "$PREFIX/drive_c/Program Files (x86)"; do
    [ -d "$pf" ] || continue
    find "$pf" -mindepth 3 -maxdepth 3 -type f -iname tflexcad.exe -ipath '*/program/tflexcad.exe'
  done | LC_ALL=C sort
}

tflex_product_of() {
  local d=${1%/*}
  d=${d%/*}
  printf '%s' "${d##*/}"
}

# tflex_parse_product_args <аргументы…>
# Флаги лаунчера и доктора до «--». После «--» токены не разбираются.
# Задаёт TFLEX_REQUEST_VERSION, TFLEX_REQUEST_EDITION и TFLEX_CAD_ARGS.
# Код 2 — плохой вызов; wine не запускается (функция вызывается до tflex_init).
tflex_parse_product_args() {
  local flag_ver="" flag_ed="" saw_ver=0 saw_ed=0 ended=0
  local -a rest=()
  while [ "$#" -gt 0 ]; do
    if [ "$ended" = 1 ]; then
      rest+=("$1")
      shift
      continue
    fi
    case "$1" in
      --)
        ended=1
        shift
        ;;
      -h | --help)
        tflex_usage
        exit 0
        ;;
      --version)
        [ "$saw_ver" = 0 ] || tflex_die "--version указан дважды" 2
        saw_ver=1
        if [ "$#" -lt 2 ] || [ "${2#-}" != "$2" ]; then
          tflex_die "--version: укажите 17 или 18" 2
        fi
        flag_ver=$2
        case "$flag_ver" in
          17 | 18) ;;
          *) tflex_die "--version: 17 или 18, сейчас «$flag_ver»" 2 ;;
        esac
        shift 2
        ;;
      --version=*)
        [ "$saw_ver" = 0 ] || tflex_die "--version указан дважды" 2
        saw_ver=1
        flag_ver=${1#--version=}
        if [ -z "$flag_ver" ]; then
          tflex_die "--version: укажите 17 или 18" 2
        fi
        case "$flag_ver" in
          17 | 18) ;;
          *) tflex_die "--version: 17 или 18, сейчас «$flag_ver»" 2 ;;
        esac
        shift
        ;;
      --edition)
        [ "$saw_ed" = 0 ] || tflex_die "--edition указан дважды" 2
        saw_ed=1
        if [ "$#" -lt 2 ] || [ "${2#-}" != "$2" ]; then
          tflex_die "--edition: укажите student или commercial" 2
        fi
        flag_ed=$2
        case "$flag_ed" in
          student | commercial) ;;
          *) tflex_die "--edition: student или commercial, сейчас «$flag_ed»" 2 ;;
        esac
        shift 2
        ;;
      --edition=*)
        [ "$saw_ed" = 0 ] || tflex_die "--edition указан дважды" 2
        saw_ed=1
        flag_ed=${1#--edition=}
        if [ -z "$flag_ed" ]; then
          tflex_die "--edition: укажите student или commercial" 2
        fi
        case "$flag_ed" in
          student | commercial) ;;
          *) tflex_die "--edition: student или commercial, сейчас «$flag_ed»" 2 ;;
        esac
        shift
        ;;
      -*)
        tflex_die "неизвестный параметр «$1» (справка: $TFLEX_CMD --help)" 2
        ;;
      *)
        rest+=("$1")
        shift
        ;;
    esac
  done

  local env_ver="" env_ed="" cmd_ver="" final="" final_ed=""
  if [ -n "${TFLEX_VERSION:-}" ]; then
    case "$TFLEX_VERSION" in
      17 | 18) env_ver=$TFLEX_VERSION ;;
      *) tflex_die "TFLEX_VERSION: 17 или 18, сейчас «$TFLEX_VERSION»" 2 ;;
    esac
  fi
  if [ -n "${TFLEX_EDITION:-}" ]; then
    case "$TFLEX_EDITION" in
      student | commercial) env_ed=$TFLEX_EDITION ;;
      *) tflex_die "TFLEX_EDITION: student, commercial или пусто, сейчас «$TFLEX_EDITION»" 2 ;;
    esac
  fi
  case "$TFLEX_CMD" in
    tflex17) cmd_ver=17 ;;
    tflex18) cmd_ver=18 ;;
  esac
  # Несколько непустых источников должны совпасть. Не «побеждает флажок».
  if [ -n "$cmd_ver" ] && [ -n "$flag_ver" ] && [ "$cmd_ver" != "$flag_ver" ]; then
    tflex_die "конфликт версии: имя команды задаёт $cmd_ver, а флаг --version задаёт $flag_ver" 2
  fi
  if [ -n "$cmd_ver" ] && [ -n "$env_ver" ] && [ "$cmd_ver" != "$env_ver" ]; then
    tflex_die "конфликт версии: имя команды задаёт $cmd_ver, а TFLEX_VERSION задаёт $env_ver" 2
  fi
  if [ -n "$flag_ver" ] && [ -n "$env_ver" ] && [ "$flag_ver" != "$env_ver" ]; then
    tflex_die "конфликт версии: флаг --version задаёт $flag_ver, а TFLEX_VERSION задаёт $env_ver" 2
  fi
  if [ -n "$flag_ver" ]; then
    final=$flag_ver
  elif [ -n "$env_ver" ]; then
    final=$env_ver
  else
    final=$cmd_ver
  fi
  # Запас совместимости, не подстановка другого установленного продукта.
  if [ -z "$final" ]; then
    case "$TFLEX_CMD" in
      tflex | tflex17) final=17 ;;
    esac
  fi
  if [ -n "$flag_ed" ] && [ -n "$env_ed" ] && [ "$flag_ed" != "$env_ed" ]; then
    tflex_die "конфликт редакции: флаг --edition задаёт $flag_ed, а TFLEX_EDITION задаёт $env_ed" 2
  fi
  if [ -n "$flag_ed" ]; then
    final_ed=$flag_ed
  else
    final_ed=$env_ed
  fi
  TFLEX_REQUEST_VERSION=$final
  TFLEX_REQUEST_EDITION=$final_ed
  # TFLEX_CAD_ARGS читает скрипт команды после склейки.
  # shellcheck disable=SC2034
  TFLEX_CAD_ARGS=()
  if [ "${#rest[@]}" -gt 0 ]; then
    # shellcheck disable=SC2034
    TFLEX_CAD_ARGS=("${rest[@]}")
  fi
}

# Хвост « редакции student» / « редакции commercial» или пусто.
tflex_edition_suffix() {
  case "${TFLEX_REQUEST_EDITION:-}" in
    student) printf ' редакции student' ;;
    commercial) printf ' редакции commercial' ;;
    *) printf '' ;;
  esac
}

tflex_join_semi() {
  local out="" item
  for item in "$@"; do
    if [ -n "$out" ]; then
      out+="; $item"
    else
      out=$item
    fi
  done
  printf '%s' "$out"
}

# Редакция по тексту DisplayName или SetupProductName. Каталог не сигнал.
tflex_edition_from_name() {
  local name=$1 low folded
  [ -n "$name" ] || {
    printf 'unknown'
    return 0
  }
  low=$(printf '%s' "$name" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')
  case "$low" in
    *student*)
      printf 'student'
      return 0
      ;;
  esac
  folded=$name
  folded=${folded//У/у}
  folded=${folded//Ч/ч}
  folded=${folded//Е/е}
  folded=${folded//Б/б}
  folded=${folded//Н/н}
  case "$folded" in
    *учебн*)
      printf 'student'
      return 0
      ;;
  esac
  printf 'commercial'
}

# Сегмент ключа Top Systems, иначе SetupProductName тем же правилом.
tflex_edition_from_product() {
  local product=$1 setup_name=$2 rest
  case "$product" in
    "T-FLEX CAD ST "[0-9]*)
      rest=${product#"T-FLEX CAD ST "}
      case "$rest" in
        [0-9]*)
          printf 'student'
          return 0
          ;;
      esac
      ;;
    "T-FLEX CAD 3D "[0-9]*)
      rest=${product#"T-FLEX CAD 3D "}
      case "$rest" in
        [0-9]*)
          printf 'commercial'
          return 0
          ;;
      esac
      ;;
  esac
  case "$product" in
    *Parametric*)
      printf 'commercial'
      return 0
      ;;
  esac
  tflex_edition_from_name "$setup_name"
}

tflex_request_matches() {
  local major=$1 edition=$2
  if [ -n "${TFLEX_REQUEST_VERSION:-}" ] && [ "$major" != "$TFLEX_REQUEST_VERSION" ]; then
    return 1
  fi
  if [ -n "${TFLEX_REQUEST_EDITION:-}" ] && [ "$edition" != "$TFLEX_REQUEST_EDITION" ]; then
    return 1
  fi
  return 0
}

tflex_identity_brief() {
  local path=$1 ver=$2 edition=$3 name=$4 ver_part
  if [ -n "$ver" ]; then
    ver_part="версия $ver"
  else
    ver_part="версия неизвестна"
  fi
  printf '%s — %s, редакция %s, имя «%s»' "$path" "$ver_part" "$edition" "$name"
}

tflex_select_apply() {
  local exe=$1
  TFLEX_EXE_FOUND=$exe
  TFLEX_PRODUCT_VERSION=$2
  TFLEX_PRODUCT_MAJOR=$3
  TFLEX_PRODUCT_EDITION=$4
  TFLEX_PRODUCT_NAME=$5
  TFLEX_PROFILE_KEY=$6
}

# Выбрать один TFlexCad.exe по запросу версии и редакции.
# Успех: TFLEX_EXE_FOUND и TFLEX_PRODUCT_*. Код 1: текст в TFLEX_SELECT_ERROR.
# Wine не вызывается. Ноль совпадений и больше одного — код 1, без подстановки.
tflex_select_exe() {
  local exe rc=0 list="" conflict="" i
  local -a found=() briefs=() match_briefs=()
  local -a match_path=() match_ver=() match_maj=() match_ed=() match_name=() match_key=()
  # Поля выбора читают лаунчер и доктор (склейка assemble), не этот файл.
  # shellcheck disable=SC2034
  TFLEX_EXE_FOUND=""
  # shellcheck disable=SC2034
  TFLEX_PRODUCT_VERSION=""
  # shellcheck disable=SC2034
  TFLEX_PRODUCT_MAJOR=""
  # shellcheck disable=SC2034
  TFLEX_PRODUCT_EDITION=""
  # shellcheck disable=SC2034
  TFLEX_PRODUCT_NAME=""
  # shellcheck disable=SC2034
  TFLEX_PROFILE_KEY=""
  # shellcheck disable=SC2034
  TFLEX_SELECT_ERROR=""
  if [ -n "${TFLEX_EXE:-}" ]; then
    if [ ! -f "$TFLEX_EXE" ]; then
      TFLEX_SELECT_ERROR=$(printf 'TFLEX_EXE: нет файла «%s»' "$TFLEX_EXE")
      return 1
    fi
    tflex_product_identity "$TFLEX_EXE" || rc=$?
    if [ "$rc" = 3 ]; then
      TFLEX_SELECT_ERROR=$TFLEX_ID_ERROR
      return 1
    fi
    if [ "$rc" != 0 ]; then
      TFLEX_SELECT_ERROR=$(printf 'TFLEX_EXE: нет файла «%s»' "$TFLEX_EXE")
      return 1
    fi
    if ! tflex_request_matches "$TFLEX_ID_MAJOR" "$TFLEX_ID_EDITION"; then
      TFLEX_SELECT_ERROR=$(printf 'TFLEX_EXE «%s» — T-FLEX CAD %s, редакция %s, имя «%s»; запрошен T-FLEX CAD %s%s. Не запускаю.' \
        "$TFLEX_EXE" "${TFLEX_ID_VERSION:-неизвестна}" "$TFLEX_ID_EDITION" "$TFLEX_ID_NAME" \
        "${TFLEX_REQUEST_VERSION:-}" "$(tflex_edition_suffix)")
      return 1
    fi
    tflex_select_apply "$TFLEX_EXE" "$TFLEX_ID_VERSION" "$TFLEX_ID_MAJOR" "$TFLEX_ID_EDITION" \
      "$TFLEX_ID_NAME" "$TFLEX_ID_PROFILE_KEY"
    return 0
  fi
  mapfile -t found < <(tflex_find_exes)
  if [ "${#found[@]}" -eq 0 ]; then
    TFLEX_SELECT_ERROR=$(printf 'не найден T-FLEX CAD %s%s. Другую версию и редакцию не запускаю. В префиксе: %s' \
      "${TFLEX_REQUEST_VERSION:-}" "$(tflex_edition_suffix)" "нет TFlexCad.exe")
    return 1
  fi
  for exe in "${found[@]}"; do
    rc=0
    tflex_product_identity "$exe" || rc=$?
    if [ "$rc" = 3 ]; then
      [ -n "$conflict" ] || conflict=$TFLEX_ID_ERROR
      continue
    fi
    [ "$rc" = 0 ] || continue
    briefs+=("$(tflex_identity_brief "$exe" "$TFLEX_ID_VERSION" "$TFLEX_ID_EDITION" "$TFLEX_ID_NAME")")
    if tflex_request_matches "$TFLEX_ID_MAJOR" "$TFLEX_ID_EDITION"; then
      match_path+=("$exe")
      match_ver+=("$TFLEX_ID_VERSION")
      match_maj+=("$TFLEX_ID_MAJOR")
      match_ed+=("$TFLEX_ID_EDITION")
      match_name+=("$TFLEX_ID_NAME")
      match_key+=("$TFLEX_ID_PROFILE_KEY")
    fi
  done
  if [ "${#match_path[@]}" -eq 1 ]; then
    tflex_select_apply "${match_path[0]}" "${match_ver[0]}" "${match_maj[0]}" "${match_ed[0]}" \
      "${match_name[0]}" "${match_key[0]}"
    return 0
  fi
  if [ "${#match_path[@]}" -gt 1 ]; then
    for i in "${!match_path[@]}"; do
      match_briefs+=("$(tflex_identity_brief "${match_path[$i]}" "${match_ver[$i]}" "${match_ed[$i]}" "${match_name[$i]}")")
    done
    list=$(tflex_join_semi "${match_briefs[@]}")
    TFLEX_SELECT_ERROR=$(printf 'несколько T-FLEX CAD %s%s, ни один не запущен: %s. Уточните --edition или TFLEX_EXE.' \
      "${TFLEX_REQUEST_VERSION:-}" "$(tflex_edition_suffix)" "$list")
    return 1
  fi
  if [ "${#briefs[@]}" -eq 0 ] && [ -n "$conflict" ]; then
    TFLEX_SELECT_ERROR=$conflict
    return 1
  fi
  if [ "${#briefs[@]}" -eq 0 ]; then
    list="нет TFlexCad.exe"
  else
    list=$(tflex_join_semi "${briefs[@]}")
  fi
  # shellcheck disable=SC2034
  TFLEX_SELECT_ERROR=$(printf 'не найден T-FLEX CAD %s%s. Другую версию и редакцию не запускаю. В префиксе: %s' \
    "${TFLEX_REQUEST_VERSION:-}" "$(tflex_edition_suffix)" "$list")
  return 1
}

# Иконка приложения извлекается из установленного TFlexCad.exe (icoutils)
# в ~/.local/share/icons — только локально, в репозитории иконки нет.
# tflex_install_icon <exe> [имя]
# Имя — основа файла в hicolor (по умолчанию tflex17), без .png.
tflex_install_icon() {
  local exe=$1 icon_name=${2:-tflex17} work icos=() ico png size n=0
  tflex_tmpdir
  work="$TFLEX_TMP/icon"
  mkdir -p -- "$work/ico" "$work/png"
  if ! wrestool -x -t 14 -o "$work/ico" "$exe" 2>/dev/null; then
    tflex_warn "не удалось извлечь иконку из «$exe» — в меню будет значок по умолчанию"
    return 0
  fi
  # Первая группа иконок исполняемого файла — значок приложения.
  mapfile -t icos < <(find "$work/ico" -type f -name '*.ico' | LC_ALL=C sort)
  ico="${icos[0]:-}"
  if [ -z "$ico" ] || ! icotool -x -o "$work/png" "$ico" 2>/dev/null; then
    tflex_warn "в «$exe» не найдено иконок — в меню будет значок по умолчанию"
    return 0
  fi
  for png in "$work/png"/*.png; do
    [ -f "$png" ] || continue
    # Имена icotool: <файл>_<номер>_<ширина>x<высота>x<глубина>.png
    size="$(printf '%s' "${png##*/}" | sed -n 's/.*_\([0-9]*\)x\([0-9]*\)x[0-9]*\.png$/\1x\2/p')"
    case "$size" in
      16x16 | 24x24 | 32x32 | 48x48 | 64x64 | 128x128 | 256x256)
        mkdir -p -- "$TFLEX_DATA/icons/hicolor/$size/apps"
        cp -f -- "$png" "$TFLEX_DATA/icons/hicolor/$size/apps/${icon_name}.png"
        n=$((n + 1))
        ;;
    esac
  done
  if [ "$n" -gt 0 ]; then
    tflex_log "иконка установлена в $TFLEX_DATA/icons/hicolor"
  else
    tflex_warn "иконки стандартных размеров не найдены — в меню будет значок по умолчанию"
  fi
}

# ------------------------------------------------------------------ версия

# tflex_unescape_reg <строка> — раскрывает \xXXXX из .reg Wine в UTF-8.
# Wine пишет не-ASCII кодом UTF-16 (3–4 hex-цифры), например \x423 = «У».
tflex_unescape_reg() {
  local s=$1 dec="" m h
  while [[ $s =~ \\x([0-9A-Fa-f]{1,4}) ]]; do
    m=${BASH_REMATCH[0]}
    h=${BASH_REMATCH[1]}
    dec+=${s%%"$m"*}
    dec+=$(printf '%b' "\\u$h")
    s=${s#*"$m"}
  done
  printf '%s' "$dec$s"
}

# tflex_uninstall_match <exe> <InstallLocation> <DisplayVersion> <DisplayName>
# Печатает версию, если exe лежит внутри InstallLocation (метаданные
# установки из записи Uninstall). Иначе код 1.
# Каталог InstallLocation / SetupDirectory из .reg (обратные косые удвоены)
# → путь внутри префикса без концевого слэша. Иначе код 1.
tflex_reg_location_prefix() {
  local loc=$1 path
  [ -n "$loc" ] || return 1
  case "$loc" in
    [Cc]:*) loc=${loc#??} ;;
    *) return 1 ;;
  esac
  path="$PREFIX/drive_c$loc"
  path=${path//\\\\//}
  path=$(tflex_unescape_reg "$path")
  path=${path%/}
  [ -n "$path" ] || return 1
  printf '%s' "$path"
}

# InstallLocation / SetupDirectory покрывает exe. Иначе код 1.
tflex_reg_path_covers() {
  local exe=$1 loc=$2 path
  path=$(tflex_reg_location_prefix "$loc") || return 1
  case "$exe" in
    "$path"/*) return 0 ;;
  esac
  return 1
}

# DisplayVersion, иначе хвост DisplayName ровно 17 или 18. Другой хвост — код 1.
tflex_uninstall_version_text() {
  local ver=$1 name=$2 tail
  if [ -n "$ver" ]; then
    printf '%s' "$ver"
    return 0
  fi
  tail=$(printf '%s' "$name" | sed -n 's/.*[^0-9]\([0-9][0-9]*\)$/\1/p')
  case "$tail" in
    17 | 18)
      printf '%s' "$tail"
      return 0
      ;;
  esac
  return 1
}

# tflex_uninstall_match <exe> <InstallLocation> <DisplayVersion> <DisplayName>
# Печатает версию, если exe лежит внутри InstallLocation. Иначе код 1.
tflex_uninstall_match() {
  local got=""
  tflex_reg_path_covers "$1" "$2" || return 1
  got=$(tflex_uninstall_version_text "$3" "$4") || return 1
  printf '%s' "$got"
}

# Запись Uninstall, чей InstallLocation покрывает exe.
# Задаёт TFLEX_UNINSTALL_VERSION и TFLEX_UNINSTALL_NAME (уже unescape).
tflex_uninstall_apply() {
  local exe=$1 loc=$2 ver=$3 name=$4 got=""
  tflex_reg_path_covers "$exe" "$loc" || return 1
  TFLEX_UNINSTALL_NAME=$(tflex_unescape_reg "$name")
  TFLEX_UNINSTALL_VERSION=""
  if got=$(tflex_uninstall_version_text "$ver" "$name"); then
    TFLEX_UNINSTALL_VERSION=$got
  fi
  return 0
}

tflex_uninstall_lookup() {
  local exe=$1 line loc="" ver="" name="" in_uninstall=0
  TFLEX_UNINSTALL_VERSION=""
  TFLEX_UNINSTALL_NAME=""
  [ -f "${PREFIX:-}/system.reg" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    case "$line" in
      \[*)
        if [ "$in_uninstall" = 1 ] && tflex_uninstall_apply "$exe" "$loc" "$ver" "$name"; then
          return 0
        fi
        loc=""
        ver=""
        name=""
        case "$line" in
          *Uninstall*) in_uninstall=1 ;;
          *) in_uninstall=0 ;;
        esac
        ;;
      *)
        [ "$in_uninstall" = 1 ] || continue
        case "$line" in
          '"InstallLocation"='*)
            loc=${line#*=}
            loc=${loc#\"}
            loc=${loc%\"}
            ;;
          '"DisplayVersion"='*)
            ver=${line#*=}
            ver=${ver#\"}
            ver=${ver%\"}
            ;;
          '"DisplayName"='*)
            name=${line#*=}
            name=${name#\"}
            name=${name%\"}
            ;;
        esac
        ;;
    esac
  done <"$PREFIX/system.reg"
  if [ "$in_uninstall" = 1 ] && tflex_uninstall_apply "$exe" "$loc" "$ver" "$name"; then
    return 0
  fi
  return 1
}

# tflex_exe_version_registry <exe> — версия из записей Uninstall в
# system.reg префикса. Это метаданные установщика, а не имя каталога.
tflex_exe_version_registry() {
  tflex_uninstall_lookup "$1" || return 1
  [ -n "$TFLEX_UNINSTALL_VERSION" ] || return 1
  printf '%s' "$TFLEX_UNINSTALL_VERSION"
}

# Точные FileVersion из strings -el. Несколько разных major — код 1
# (частотой не выбираем). Один major — самая частая четвёрка.
tflex_exe_version_file() {
  local exe=$1 line maj seen="" count=0 versions
  local -a vers=()
  [ -f "$exe" ] || return 1
  command -v strings >/dev/null 2>&1 || return 1
  versions=$(strings -el -- "$exe" 2>/dev/null |
    sed -n 's/^\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$/\1/p') || return 1
  [ -n "$versions" ] || return 1
  mapfile -t vers <<<"$versions"
  for line in "${vers[@]}"; do
    maj=${line%%.*}
    case " $seen " in
      *" $maj "*) ;;
      *)
        seen+=" $maj"
        count=$((count + 1))
        ;;
    esac
  done
  [ "$count" -eq 1 ] || return 1
  printf '%s\n' "${vers[@]}" | LC_ALL=C sort | LC_ALL=C uniq -c | LC_ALL=C sort -k1,1nr -k2,2V |
    sed -n '1s/^ *[0-9][0-9]* //p'
}

# tflex_exe_version <exe> — версия T-FLEX CAD из метаданных:
#   1) VERSIONINFO исполняемого файла (FileVersion, strings -el);
#   2) запись Uninstall установщика в реестре префикса.
# Пустой вывод — версия неизвестна (вызывающий решает, что делать).
tflex_exe_version() {
  local exe=$1 v=""
  [ -f "$exe" ] || return 1
  if v="$(tflex_exe_version_file "$exe")" && [ -n "$v" ]; then
    printf '%s' "$v"
    return 0
  fi
  tflex_exe_version_registry "$exe"
}

# Ключ Top Systems, чей SetupDirectory — предок exe. Несколько языков
# одного каталога — все такие ключи. Чужой SetupDirectory не включается.
tflex_profile_note() {
  local exe=$1 product=$2 lang=$3 setup=$4 setup_name=$5 dir ed
  [ -n "$setup" ] || return 0
  dir=$(tflex_reg_location_prefix "$setup") || return 0
  case "$exe" in
    "$dir"/*) ;;
    *) return 0 ;;
  esac
  ed=$(tflex_edition_from_product "$product" "$setup_name")
  if [ -n "$TFLEX_ID_PROFILE_KEY" ]; then
    TFLEX_ID_PROFILE_KEY+=$'\n'"$product/$lang"
  else
    TFLEX_ID_PROFILE_KEY="$product/$lang"
  fi
  if [ -z "$TFLEX_ID_SETUP_NAME" ] && [ -n "$setup_name" ]; then
    TFLEX_ID_SETUP_NAME=$setup_name
  fi
  if [ "$ed" != unknown ]; then
    if [ "$TFLEX_ID_KEY_EDITION" = unknown ]; then
      TFLEX_ID_KEY_EDITION=$ed
      TFLEX_ID_KEY_LABEL=$product
    elif [ "$TFLEX_ID_KEY_EDITION" != "$ed" ]; then
      TFLEX_ID_KEY_CONFLICT=1
      TFLEX_ID_KEY_CONFLICT_LABEL=$product
      TFLEX_ID_KEY_CONFLICT_EDITION=$ed
    fi
  elif [ -z "$TFLEX_ID_KEY_LABEL" ]; then
    TFLEX_ID_KEY_LABEL=$product
  fi
}

tflex_collect_profile_keys() {
  local exe=$1 line in_ts=0 product="" lang="" setup="" setup_name="" norm body raw
  TFLEX_ID_PROFILE_KEY=""
  TFLEX_ID_KEY_EDITION=unknown
  TFLEX_ID_KEY_LABEL=""
  TFLEX_ID_SETUP_NAME=""
  TFLEX_ID_KEY_CONFLICT=0
  TFLEX_ID_KEY_CONFLICT_LABEL=""
  TFLEX_ID_KEY_CONFLICT_EDITION=""
  [ -f "${PREFIX:-}/system.reg" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    case "$line" in
      '['*)
        if [ "$in_ts" = 1 ]; then
          tflex_profile_note "$exe" "$product" "$lang" "$setup" "$setup_name"
        fi
        in_ts=0
        product=""
        lang=""
        setup=""
        setup_name=""
        norm=${line//\\\\/|}
        case "$norm" in
          '[Software|Top Systems|'*)
            in_ts=1
            body=${norm#\[Software|Top Systems|}
            body=${body%%]*}
            lang=${body##*|}
            product=${body%|*}
            product=$(tflex_unescape_reg "$product")
            lang=$(tflex_unescape_reg "$lang")
            ;;
        esac
        ;;
      '"SetupDirectory"='*)
        [ "$in_ts" = 1 ] || continue
        setup=${line#*=}
        setup=${setup#\"}
        setup=${setup%\"}
        ;;
      '"SetupProductName"='*)
        [ "$in_ts" = 1 ] || continue
        raw=${line#*=}
        raw=${raw#\"}
        raw=${raw%\"}
        setup_name=$(tflex_unescape_reg "$raw")
        ;;
    esac
  done <"$PREFIX/system.reg"
  if [ "$in_ts" = 1 ]; then
    tflex_profile_note "$exe" "$product" "$lang" "$setup" "$setup_name"
  fi
}

# tflex_product_identity <exe>
# Код 0 — поля TFLEX_ID_*. Код 1 — файла нет. Код 3 — сигналы редакции
# противоречат, текст в TFLEX_ID_ERROR. Имя каталога не используется.
tflex_product_identity() {
  local exe=$1 file_ver="" un_ed key_ed key_label key_show
  TFLEX_ID_VERSION=""
  TFLEX_ID_MAJOR=""
  TFLEX_ID_EDITION=unknown
  TFLEX_ID_NAME=""
  TFLEX_ID_PROFILE_KEY=""
  TFLEX_ID_ERROR=""
  [ -f "$exe" ] || return 1
  if ! tflex_uninstall_lookup "$exe"; then
    TFLEX_UNINSTALL_VERSION=""
    TFLEX_UNINSTALL_NAME=""
  fi
  tflex_collect_profile_keys "$exe"
  if file_ver=$(tflex_exe_version_file "$exe"); then
    TFLEX_ID_VERSION=$file_ver
  elif [ -n "$TFLEX_UNINSTALL_VERSION" ]; then
    TFLEX_ID_VERSION=$TFLEX_UNINSTALL_VERSION
  fi
  if [ -n "$TFLEX_ID_VERSION" ]; then
    TFLEX_ID_MAJOR=${TFLEX_ID_VERSION%%.*}
  fi
  TFLEX_ID_NAME=$TFLEX_UNINSTALL_NAME
  if [ -z "$TFLEX_ID_NAME" ]; then
    TFLEX_ID_NAME=$TFLEX_ID_SETUP_NAME
  fi
  un_ed=$(tflex_edition_from_name "$TFLEX_UNINSTALL_NAME")
  key_ed=$TFLEX_ID_KEY_EDITION
  if [ "$TFLEX_ID_KEY_CONFLICT" = 1 ]; then
    key_label=$TFLEX_ID_KEY_CONFLICT_LABEL
    key_show=$TFLEX_ID_KEY_CONFLICT_EDITION
    TFLEX_ID_ERROR=$(printf 'противоречивая идентичность «%s»: Uninstall «%s» (%s), ключ «%s» (%s). Не запускаю.' \
      "$exe" "$TFLEX_UNINSTALL_NAME" "$un_ed" "$key_label" "$key_show")
    return 3
  fi
  if [ "$un_ed" != unknown ] && [ "$key_ed" != unknown ] && [ "$un_ed" != "$key_ed" ]; then
    TFLEX_ID_ERROR=$(printf 'противоречивая идентичность «%s»: Uninstall «%s» (%s), ключ «%s» (%s). Не запускаю.' \
      "$exe" "$TFLEX_UNINSTALL_NAME" "$un_ed" "${TFLEX_ID_KEY_LABEL:-}" "$key_ed")
    return 3
  fi
  if [ "$un_ed" != unknown ]; then
    TFLEX_ID_EDITION=$un_ed
  elif [ "$key_ed" != unknown ]; then
    TFLEX_ID_EDITION=$key_ed
  else
    TFLEX_ID_EDITION=unknown
  fi
  return 0
}

# Wine-значение REG_SZ: \\ → \, \" → ". \xNNNN не трогаем — это делает
# tflex_unescape_reg (printf %b съел бы \x42 как байт).
tflex_reg_decode_escapes() {
  local s=$1 pair slash eq
  pair=$'\\\\'
  slash=$'\\'
  eq=$'\\"'
  s=${s//"$pair"/"$slash"}
  s=${s//"$eq"/'"'}
  printf '%s' "$s"
}

tflex_paths_equal() {
  local a b
  a=$(realpath -m -- "$1") || return 1
  b=$(realpath -m -- "$2") || return 1
  [ "$a" = "$b" ]
}

# Windows-путь exe (уже с одинарными «\») → файл в префиксе.
tflex_win_exe_to_prefix() {
  local win=$1 path
  win=${win//\\//}
  case "$win" in
    [A-Za-z]:*) win=${win:2} ;;
    *) return 1 ;;
  esac
  path="${PREFIX}/drive_c${win}"
  printf '%s' "$path"
}

# Exe из команды TFLEX.Document\shell\open\command, если она разбирается.
# Нет ключа — код 1 (вызывающий пробует ProgIDOpen).
# Значение есть, но exe не извлечён — код 2: ProgIDOpen не вызывать,
# файл идёт аргументом выбранной программы.
tflex_progid_exe() {
  local file line in_cmd=0 raw decoded win norm saw_unparsed=0
  for file in "$PREFIX/user.reg" "$PREFIX/system.reg"; do
    [ -f "$file" ] || continue
    in_cmd=0
    while IFS= read -r line || [ -n "$line" ]; do
      line=${line%$'\r'}
      norm=${line//\\\\/|}
      case "$norm" in
        '['*)
          case "$norm" in
            *'TFLEX.Document|shell|open|command]'*) in_cmd=1 ;;
            *) in_cmd=0 ;;
          esac
          continue
          ;;
      esac
      [ "$in_cmd" = 1 ] || continue
      case "$line" in
        '@='*) ;;
        *) continue ;;
      esac
      raw=${line#@=}
      if [ "${raw:0:1}" = '"' ] && [ "${raw: -1}" = '"' ] && [ "${#raw}" -ge 2 ]; then
        raw=${raw:1:$((${#raw} - 2))}
      fi
      decoded=$(tflex_reg_decode_escapes "$raw")
      decoded=$(tflex_unescape_reg "$decoded")
      win=""
      if [[ $decoded == \"* ]]; then
        win=${decoded:1}
        win=${win%%\"*}
      elif [[ $decoded =~ ([A-Za-z]:\\.*[Tt][Ff]lex[Cc]ad\.exe) ]]; then
        win=${BASH_REMATCH[1]}
      fi
      if [ -n "$win" ] && tflex_win_exe_to_prefix "$win"; then
        return 0
      fi
      saw_unparsed=1
    done <"$file"
  done
  if [ "$saw_unparsed" = 1 ]; then
    return 2
  fi
  return 1
}

# tflex_render_default <старшая_версия> — устройство 3D по умолчанию.
# 18: gl1 (под Wine GL3 теряет второе 3D-окно и колесо мыши);
# 17 и неизвестная версия: keep — прежнее поведение, профиль не меняется.
tflex_render_default() {
  case "$1" in
    18) printf 'gl1' ;;
    *) printf 'keep' ;;
  esac
}

# ------------------------------------------------------------------ настройки

# tflex_config_device <configuration.xml> — значение ActiveDevice или код 1.
tflex_config_device() {
  [ -f "$1" ] || return 1
  sed -n 's/.*<RenderOptions [^>]*ActiveDevice="\([0-9][0-9]*\)".*/\1/p' -- "$1" |
    head -n 1
}

# tflex_config_set_device <configuration.xml> <0|1> [режим] — атомарно и
# идемпотентно. Если значение уже нужное, файл не переписывается.
# Коды: 0 — успех (в том числе «уже так»), 1 — ошибка, 2 — в файле нет
# RenderOptions с ActiveDevice.
tflex_config_set_device() {
  local cfg=$1 device=$2 mode=${3:-} cur dir tmp rc=1
  local edits=(-e "s/(<RenderOptions [^>]*ActiveDevice=\")[0-9]+\"/\\1$device\"/")
  cur="$(tflex_config_device "$cfg")" || return 1
  local visible='<RenderOptions [^>]*ShowThreads="false"'
  if [ "$cur" = "$device" ] && { [ "$mode" != threads ] || grep -q "$visible" -- "$cfg"; }; then
    return 0
  fi
  if [ "$mode" = threads ]; then
    # В профиле CAD 18 true подавляет шейдер THREAD. Флаг документа отдельный.
    if grep -q '<RenderOptions [^>]*ShowThreads="' -- "$cfg"; then
      edits+=(-e 's/(<RenderOptions [^>]*ShowThreads=")[^"]*"/\1false"/')
    else
      edits+=(-e 's/(<RenderOptions [^>]*ActiveDevice="[0-9]+")/\1 ShowThreads="false"/')
    fi
  fi
  if ! grep -q '<RenderOptions [^>]*ActiveDevice="' -- "$cfg"; then
    return 2
  fi
  dir=${cfg%/*}
  tmp="$(mktemp -- "$dir/.configuration.XXXXXX")" || return 1
  if sed -E "${edits[@]}" -- "$cfg" >"$tmp" &&
    [ "$(tflex_config_device "$tmp")" = "$device" ] &&
    { [ "$mode" != threads ] || grep -q "$visible" -- "$tmp"; }; then
    if ! chmod --reference="$cfg" -- "$tmp" 2>/dev/null; then
      tflex_warn "не удалось сохранить права «$cfg»"
    fi
    if mv -f -- "$tmp" "$cfg"; then
      rc=0
    fi
  fi
  if [ "$rc" -ne 0 ]; then
    rm -f -- "$tmp"
  fi
  return "$rc"
}

# tflex_config_create <configuration.xml> <0|1> — минимальный профиль,
# если приложение ещё не создало файл. Запись атомарная.
tflex_config_create() {
  local cfg=$1 device=$2 mode=${3:-} dir tmp thread_attr=""
  if [ "$mode" = threads ]; then
    thread_attr=' ShowThreads="false"'
  fi
  dir=${cfg%/*}
  if ! mkdir -p -- "$dir"; then
    return 1
  fi
  tmp="$(mktemp -- "$dir/.configuration.XXXXXX")" || return 1
  if printf '<?xml version="1.0" encoding="utf-8"?>\n<Settings><Options3D><Options3D><RenderOptions><RenderOptions ActiveDevice="%s"%s/></RenderOptions></Options3D></Options3D></Settings>\n' "$device" "$thread_attr" >"$tmp" &&
    mv -f -- "$tmp" "$cfg"; then
    return 0
  fi
  rm -f -- "$tmp"
  return 1
}

# tflex_reg_dword_get <ключ> <имя> — печатает десятичное значение или
# завершается с кодом 1, если значения нет. Реестр не меняет.
tflex_reg_dword_get() {
  local line
  if ! line="$(wine reg query "$1" /v "$2" 2>/dev/null | sed -n 's/.*REG_DWORD[[:space:]]*//p' | head -n 1)"; then
    return 1
  fi
  line=${line%$'\r'}
  line=${line#"${line%%[![:space:]]*}"}
  line=${line%"${line##*[![:space:]]}"}
  [ -n "$line" ] || return 1
  printf '%d' "$((line))"
}

# tflex_reg_dword_ensure <ключ> <имя> <десятичное> — пишет DWORD только
# если текущее значение другое.
tflex_reg_dword_ensure() {
  local cur=""
  if cur="$(tflex_reg_dword_get "$1" "$2")"; then
    if [ "$cur" = "$3" ]; then
      return 0
    fi
  fi
  wine reg add "$1" /v "$2" /t REG_DWORD /d "$3" /f >/dev/null
}

# Чёрные WPF-попапы: DisableHWAcceleration=1 только в этом префиксе и
# только если значение ещё не такое. TFLEX_WPF_HW=1 возвращает ускорение
# WPF (значение удаляется). 3D-вид идёт через OpenGL и здесь не настраивается.
tflex_wpf_configure() {
  local key='HKEY_CURRENT_USER\Software\Microsoft\Avalon.Graphics'
  local name=DisableHWAcceleration
  case "${TFLEX_WPF_HW:-0}" in
    1 | yes | on)
      if tflex_reg_dword_get "$key" "$name" >/dev/null; then
        wine reg delete "$key" /v "$name" /f >/dev/null ||
          tflex_warn "не удалось удалить DisableHWAcceleration"
      fi
      ;;
    0 | no | off | "")
      tflex_reg_dword_ensure "$key" "$name" 1 ||
        tflex_warn "не удалось отключить аппаратное ускорение WPF (DisableHWAcceleration)"
      ;;
    *)
      tflex_die_gui "TFLEX_WPF_HW: 0 или 1, сейчас «${TFLEX_WPF_HW}»"
      ;;
  esac
}

# Каталог собранного FEMProxy.exe: явный TFLEX_FEMPROXY, иначе файл
# пакета (TFLEX_FEMPROXY_DEFAULT), иначе копия install-fedora.sh.
tflex_femproxy_source() {
  local data
  if [ -n "${TFLEX_FEMPROXY:-}" ]; then
    if [ -f "$TFLEX_FEMPROXY" ]; then
      printf '%s' "$TFLEX_FEMPROXY"
      return 0
    fi
    tflex_warn "TFLEX_FEMPROXY=«$TFLEX_FEMPROXY» не найден"
    return 1
  fi
  if [ -n "${TFLEX_FEMPROXY_DEFAULT:-}" ] && [ -f "$TFLEX_FEMPROXY_DEFAULT" ]; then
    printf '%s' "$TFLEX_FEMPROXY_DEFAULT"
    return 0
  fi
  data="${XDG_DATA_HOME:-$HOME/.local/share}/tflex17/lib/FEMProxy.exe"
  if [ -f "$data" ]; then
    printf '%s' "$data"
    return 0
  fi
  return 1
}

# tflex_analysis_ini_apply <TFAnalysis.ini> <proxy|native> <win-путь>
# Атомарно правит SolverPath в секции [SETTINGS]. Кодировка остаётся
# UTF-16LE с одной меткой BOM, остальные строки и перевод строки
# сохраняются. Совпадающее содержимое не переписывается. Первая смена
# оставляет TFAnalysis.ini.bak-tflex рядом (уже существующую копию не
# затирает).
tflex_analysis_ini_apply() {
  local ini=$1 mode=$2 solver=$3
  local text new line raw crlf=0 in_settings=0 saw_solver=0 placed_solver=0
  local current="" bom_fix=0 dir tmp bak payload
  local -a lines=()
  [ -f "$ini" ] || return 1
  command -v iconv >/dev/null 2>&1 || {
    tflex_warn "нет iconv — TFAnalysis.ini не изменён"
    return 1
  }
  if ! text="$(iconv -f UTF-16 -t UTF-8 -- "$ini" 2>/dev/null)"; then
    text="$(iconv -f UTF-16LE -t UTF-8 -- "$ini")" || return 1
  fi
  # Вторая метка BOM (ошибка прошлой записи) остаётся символом U+FEFF.
  while [[ $text == $'\ufeff'* ]]; do
    text=${text#$'\ufeff'}
    bom_fix=1
  done
  case $text in
    *$'\r'*) crlf=1 ;;
  esac
  # here-string добавляет перевод строки; один концевой у файла снимаем,
  # чтобы не появилась лишняя пустая строка.
  if [ -n "$text" ] && [ "${text: -1}" = $'\n' ]; then
    text=${text%$'\n'}
  fi
  if [ -n "$text" ]; then
    mapfile -t lines <<<"$text"
  fi
  in_settings=0
  for raw in "${lines[@]}"; do
    line=${raw%$'\r'}
    case $line in
      \[SETTINGS\]) in_settings=1 ;;
      \[*\]) in_settings=0 ;;
    esac
    if [ "$in_settings" = 1 ] && [ "${line#"SolverPath="}" != "$line" ]; then
      current=${line#SolverPath=}
    fi
  done
  if [ "$bom_fix" = 0 ]; then
    if [ "$mode" = proxy ] && [ "$current" = "$solver" ]; then
      return 0
    fi
    if [ "$mode" = native ] && [ -z "$current" ]; then
      return 0
    fi
  fi
  new=""
  in_settings=0
  for raw in "${lines[@]}"; do
    line=${raw%$'\r'}
    case $line in
      \[SETTINGS\]) in_settings=1 ;;
      \[*\])
        if [ "$in_settings" = 1 ] && [ "$saw_solver" = 0 ] && [ "$placed_solver" = 0 ] && [ "$mode" = proxy ]; then
          new+="SolverPath=${solver}"$'\n'
          placed_solver=1
        fi
        in_settings=0
        ;;
    esac
    if [ "$in_settings" = 1 ] && [ "${line#"SolverPath="}" != "$line" ]; then
      saw_solver=1
      if [ "$mode" = proxy ]; then
        new+="SolverPath=${solver}"$'\n'
      fi
      continue
    fi
    new+="${line}"$'\n'
  done
  if [ "$mode" = proxy ] && [ "$saw_solver" = 0 ] && [ "$placed_solver" = 0 ]; then
    case $new in
      *'[SETTINGS]'*) ;;
      *) new+="[SETTINGS]"$'\n' ;;
    esac
    new+="SolverPath=${solver}"$'\n'
  fi
  payload=$new
  if [ "$crlf" = 1 ]; then
    payload=$(printf '%s' "$new" | sed 's/$/\r/')
  fi
  dir=${ini%/*}
  tmp="$(mktemp -- "$dir/.tfanalysis.XXXXXX")" || return 1
  # pipefail включён в обеих сборках. Не публикуем обрыв записи.
  if ! printf '\377\376' >"$tmp" ||
    ! printf '%s' "$payload" | iconv -f UTF-8 -t UTF-16LE >>"$tmp"; then
    rm -f -- "$tmp"
    return 1
  fi
  bak="${ini}.bak-tflex"
  local rc=0
  if ! cmp -s -- "$tmp" "$ini"; then
    if [ ! -e "$bak" ] && ! cp -a -- "$ini" "$bak"; then
      tflex_warn "не удалось сохранить копию «$ini»"
    else
      if ! chmod --reference="$ini" -- "$tmp" 2>/dev/null; then
        tflex_warn "не удалось сохранить права «$ini»"
      fi
      if mv -f -- "$tmp" "$ini"; then
        return 0
      fi
    fi
    rc=1
  fi
  rm -f -- "$tmp"
  return "$rc"
}

# tflex_analysis_configure <TFlexCad.exe>
# Ставит FEMProxy.exe рядом с FEMEngine.exe и указывает SolverPath на него.
# TFLEX_SOLVER=native убирает SolverPath (откат обхода). Нет модуля
# «Анализ» — ничего не делает. FEMEngine.exe не изменяется.
tflex_analysis_configure() {
  local exe=$1 prog src dest win mode tmp
  prog=${exe%/*}
  [ -f "$prog/FEMEngine.exe" ] || return 0
  mode=${TFLEX_SOLVER:-proxy}
  case $mode in
    proxy | native) ;;
    *) tflex_die_gui "TFLEX_SOLVER: proxy или native, сейчас «$mode»" ;;
  esac
  if [ "$mode" = native ]; then
    if [ -f "$prog/TFAnalysis.ini" ]; then
      if ! tflex_analysis_ini_apply "$prog/TFAnalysis.ini" native ""; then
        tflex_warn "не удалось убрать SolverPath из TFAnalysis.ini"
        return 1
      fi
    fi
    return 0
  fi
  dest="$prog/FEMProxy.exe"
  if ! src="$(tflex_femproxy_source)"; then
    if [ -f "$dest" ]; then
      src=$dest
    else
      tflex_warn "FEMProxy.exe не собран — SolverPath не изменён. Соберите: scripts/build-femproxy.sh (нужен mingw64-gcc)"
      return 0
    fi
  fi
  if [ ! -f "$dest" ] || ! cmp -s -- "$src" "$dest"; then
    # cp прямо в dest обнуляет уже стоящий exe. Публикуем через mv.
    tmp="$(mktemp -- "$prog/.FEMProxy.XXXXXX")" || {
      tflex_warn "не удалось подготовить копию FEMProxy.exe в «$prog»"
      return 1
    }
    if ! "${TFLEX_CP:-cp}" -f -- "$src" "$tmp" || ! chmod 755 -- "$tmp" || ! mv -f -- "$tmp" "$dest"; then
      rm -f -- "$tmp"
      tflex_warn "не удалось опубликовать FEMProxy.exe в «$prog»"
      return 1
    fi
  fi
  if [ ! -f "$prog/TFAnalysis.ini" ]; then
    tflex_warn "нет TFAnalysis.ini — SolverPath будет записан, когда T-FLEX создаст файл"
    return 0
  fi
  win="$(tflex_winpath "$dest")"
  if ! tflex_analysis_ini_apply "$prog/TFAnalysis.ini" proxy "$win"; then
    tflex_warn "не удалось записать SolverPath в TFAnalysis.ini"
    return 1
  fi
}
