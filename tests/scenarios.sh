# shellcheck shell=bash
#
# Сценарии команд tflex17* на фальшивом Wine (tests/mocks). Проверяется
# логика установщика: входные файлы, префикс, порядок шагов, повторные
# запуски, блокировки, обработка ошибок, пробелы в путях. Работу самого
# T-FLEX CAD и настоящего Wine эти проверки НЕ подтверждают.
#
# Запуск через Nix: nix build .#checks.x86_64-linux.scenarios
# Запуск без Nix: bash tests/run-local.sh
# PATH: tflex17 с фальшивым Wine, zip, coreutils, findutils, gnugrep,
# gnused, util-linux, 7zz или 7z. Фальшивый Wine не проверяет сам T-FLEX CAD.

set -euo pipefail

T="$(mktemp -d)"
FX="$T/fixtures with spaces"
passed=0
failed=()

# ------------------------------------------------------------ помощники

fresh() {
  HOME="$(mktemp -d "$T/home.XXXXXX")"
  export HOME
  unset TFLEX_SCOPE TFLEX_IN_SCOPE TFLEX_NEW_INSTANCE TFLEX_GL3_LIMIT_ONLY
  unset TFLEX_FEM_RESERVE TFLEX_FEM_LIMITS TFLEX_FEM_GUARD TFLEX_FEM_GUARD_DEFAULT TFLEX_FEM_LOG TFLEX_CP
  unset XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME TFLEX_WINEPREFIX TFLEX_PREREQS \
    TFLEX_EXE TFLEX_VERSION TFLEX_EDITION TFLEX_DPI TFLEX_VIRTUAL_DESKTOP DISPLAY WAYLAND_DISPLAY \
    MESA_GL_VERSION_OVERRIDE MESA_GLSL_VERSION_OVERRIDE TFLEX_MESA_OVERRIDE TFLEX_RENDER TFLEX_GL3_DIR \
    TFLEX_GL3_DIR_DEFAULT TFLEX_GUI_ERRORS \
    LC_ALL LC_CTYPE TFLEX_LC_CTYPE force_compat_shaders TFLEX_WPF_HW TFLEX_SOLVER TFLEX_FEMPROXY \
    TFLEX_FEMPROXY_DEFAULT
  export MOCK_LOG="$HOME/mock.log"
  : >"$MOCK_LOG"
  PFX="$HOME/.local/share/tflex17/prefix"
}

# Сценарий крутится в субшелле run. exit 1 завершает только его:
# return 1 при выключенном errexit (вызов из if) не останавливал тест.
fail() {
  echo "    $*"
  exit 1
}

# expect_fail <регулярное выражение в выводе> <команда…>
expect_fail() {
  local re=$1 out rc=0
  shift
  out="$("$@" 2>&1)" || rc=$?
  [ "$rc" -ne 0 ] || fail "ожидалась ошибка: $* — вывод: $out"
  grep -qE -- "$re" <<<"$out" || fail "в выводе нет «$re»: $out"
}

# count <строка> — сколько раз строка встречается в журнале mock.
count() {
  local n
  n="$(grep -cF -- "$1" "$MOCK_LOG")" || n=0
  echo "$n"
}

# Номер строки журнала. Выход из fail внутри $(...) убивает только
# подстановку: сценарий продолжал бы сравнение и получал «integer expected».
# Поэтому отсутствие строки — это статус 1 на stderr, а вызывающий пишет
# «$(line_of …) || fail», и exit 1 срабатывает уже в субшелле сценария.
line_of() {
  local n
  n="$(grep -nF -m1 -- "$1" "$MOCK_LOG" | cut -d: -f1)" || n=""
  if [ -z "$n" ]; then
    echo "    в журнале mock нет «$1»" >&2
    return 1
  fi
  printf '%s\n' "$n"
}

assert_count() {
  local got
  got="$(count "$2")"
  [ "$got" = "$1" ] || fail "ожидалось $1 вызовов «$2», найдено $got"
}

# Снимок дерева для проверки «ничего не изменилось».
snapshot() { (cd "$1" && find . -printf '%p %s %T@\n' | LC_ALL=C sort | sha256sum); }

run() {
  local name=$1 out rc=0
  out="$T/$name.out"
  # Родителю set +e нужен, чтобы ненулевой сценарий не оборвал раннер
  # до записи rc. Субшелл наследует опции, а if вокруг субшелла гасит
  # errexit у всего сценария. Включать его надо уже внутри.
  set +e
  (set -e; "$name") >"$out" 2>&1
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    passed=$((passed + 1))
    echo "ok   $name"
  else
    failed+=("$name")
    echo "FAIL $name"
    sed 's/^/    | /' "$out"
  fi
}

# ------------------------------------------------------------ фикстуры

msi() { # msi <путь> <каталог продукта> [код завершения]
  mkdir -p "$(dirname "$1")"
  printf '\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1\nMOCK-PRODUCT=%s\nMOCK-EXIT=%s\n' "$2" "${3:-0}" >"$1"
}

exe() { # exe <путь>
  mkdir -p "$(dirname "$1")"
  printf 'MZ\nmock\n' >"$1"
}

make_fixtures() {
  local c="$FX/prereqs/Components"
  exe "$c/vc_redist.x86.exe"
  exe "$c/vc_redist.x64.exe"
  exe "$c/AccessDatabaseEngine.exe"
  msi "$c/Setup_TSC2.msi" ""
  printf '%s\r\n' 'Windows Registry Editor Version 5.00' '' \
    '[HKEY_LOCAL_MACHINE\Software\Aladdin Knowledge Systems\HASP\Driver\Installer]' \
    '"DrvPkgVersion"="8.23"' >"$c/fake_hasp.reg"
  printf '%s\r\n' 'Windows Registry Editor Version 5.00' '' \
    '[HKEY_CLASSES_ROOT\CLSID\{00000602-0000-0010-8000-00AA006D2EA4}\InprocServer32]' \
    '@="C:\\Program Files (x86)\\Common Files\\System\\ADO\\msadox.dll"' >"$c/ado-32.reg"
  printf '%s\r\n' 'Windows Registry Editor Version 5.00' '' \
    '[HKEY_CLASSES_ROOT\CLSID\{00000602-0000-0010-8000-00AA006D2EA4}\InprocServer32]' \
    '@="C:\\Program Files\\Common Files\\System\\ADO\\msadox.dll"' >"$c/ado-64.reg"
  mkdir -p "$c/Program Files/Common Files/System/ado" "$c/Program Files (x86)/Common Files/System/ado" \
    "$c/Windows/System32" "$FX/prereqs/winetricks/dotnet48"
  echo native64 >"$c/Program Files/Common Files/System/ado/msadox.dll"
  echo native32 >"$c/Program Files (x86)/Common Files/System/ado/msadox.dll"
  echo msxml >"$c/Windows/System32/msxml6.dll"
  echo cached >"$FX/prereqs/winetricks/dotnet48/ndp48-x86-x64-allos-enu.exe"
  # Лишнее содержимое настоящего архива, которое распаковывать не нужно.
  mkdir -p "$c/Program Files/Common Files/Microsoft Shared/ink"
  echo big >"$c/Program Files/Common Files/Microsoft Shared/ink/big.dat"

  mkdir -p "$FX/downloads dir"
  (cd "$FX/prereqs" && zip -qr "$FX/downloads dir/Prerequisites_T-FLEX_Linux.zip" .)

  msi "$FX/downloads dir/T-FLEX CAD 17.msi" "T-FLEX CAD 17"
  msi "$FX/downloads dir/T-FLEX CAD Учебная Версия 17.msi" "T-FLEX CAD Учебная Версия 17"
  msi "$FX/downloads dir/broken.msi" "T-FLEX CAD 17" 1603
  msi "$FX/zip src/T-FLEX CAD 17/T-FLEX CAD 17.msi" "T-FLEX CAD 17"
  (cd "$FX/zip src" && zip -qr "$FX/downloads dir/T-FLEX CAD 17.zip" "T-FLEX CAD 17")
  echo "not an installer" >"$FX/downloads dir/readme.txt"

  # Пакеты как TFCAD_ST_17x64_PACK.zip: имена в CP866 без признака UTF-8,
  # главный продукт, библиотека, Setup.exe и Windows-компоненты, которые
  # ставить нельзя.
  local main="T-FLEX CAD Учебная Версия 17" lib="Стандартные элементы 17" comp="Компоненты поддержки T-FLEX 17"
  local pk cp_main cp_lib cp_comp
  cp_main="$(printf '%s' "$main" | iconv -f UTF-8 -t CP866)"
  cp_lib="$(printf '%s' "$lib" | iconv -f UTF-8 -t CP866)"
  cp_comp="$(printf '%s' "$comp" | iconv -f UTF-8 -t CP866)"
  for pk in pack badlib; do
    msi "$FX/$pk/$cp_main/$cp_main.msi" "$main"
    msi "$FX/$pk/$cp_lib/$cp_lib.msi" "" "$([ "$pk" = badlib ] && echo 1603 || echo 0)"
    msi "$FX/$pk/$cp_comp/Guardant Control Center/grdcontrol-4.5.3.msi" "GUARDANT-MUST-NOT-INSTALL"
    exe "$FX/$pk/Setup.exe"
  done
  (cd "$FX/pack" && LC_ALL=C zip -qr "$FX/downloads dir/TFCAD_ST_17x64_PACK.zip" .)
  (cd "$FX/badlib" && LC_ALL=C zip -qr "$FX/downloads dir/pack-badlib.zip" .)
  mkdir -p "$FX/docs dir"
  echo grb >"$FX/docs dir/My Drawing.grb"
}

MSI="$FX/downloads dir/T-FLEX CAD 17.msi"
ZIP_PRE="$FX/downloads dir/Prerequisites_T-FLEX_Linux.zip"

# Полная установка в свежий HOME.
install_ok() {
  tflex17-install --prereqs "$ZIP_PRE" "$MSI" >"$HOME/install.out" 2>&1 ||
    fail "установка не удалась: $(cat "$HOME/install.out")"
}

# ------------------------------------------------------------ сценарии

t_help() {
  fresh
  tflex17 --help | grep -q TFLEX_WINEPREFIX
  tflex17-install --help | grep -q -- --prereqs
  tflex17-deps --help | grep -q -- --only
  tflex17-winecfg --help >/dev/null
  tflex17-wine --help >/dev/null
  tflex17-doctor --help >/dev/null
  # Нейтральные имена — те же команды; имя в подсказке берётся из $0.
  tflex --help | grep -q '^Использование: tflex \['
  tflex17 --help | grep -q '^Использование: tflex17 \['
  tflex18 --help | grep -q '^Использование: tflex18 \['
  tflex --help | grep -q '0.1.0'
  tflex17-doctor --help | grep -q '0.1.0'
  tflex17-doctor --help | grep -q -- '--version'
  tflex-install --help | grep -q -- --prereqs
  tflex-deps --help | grep -q -- --only
  tflex-doctor --help >/dev/null
  tflex-winecfg --help >/dev/null
  tflex-wine --help >/dev/null
}

t_missing_installer() {
  fresh
  expect_fail 'нет файла установщика' tflex17-install --prereqs "$ZIP_PRE" "$FX/нет такого файла.msi"
  expect_fail 'не указан установщик' tflex17-install
  [ ! -e "$HOME/.local/share/tflex17" ] || fail "при ошибке входных данных создан префикс"
  [ "$(count wine)" = 0 ] || fail "wine вызывался до проверки входных файлов"
}

t_bad_installer_format() {
  fresh
  expect_fail 'не MSI, не EXE и не ZIP' tflex17-install --prereqs "$ZIP_PRE" "$FX/downloads dir/readme.txt"
  [ ! -e "$HOME/.local/share/tflex17" ] || fail "создан префикс"
}

t_missing_prereqs() {
  fresh
  expect_fail 'нужны компоненты поддержки' tflex17-install "$MSI"
  expect_fail 'нет файла или каталога компонентов' tflex17-install --prereqs "$FX/нет.zip" "$MSI"
  [ ! -e "$PFX/system.reg" ] || fail "создан префикс без компонентов"
}

t_incomplete_prereqs() {
  fresh
  mkdir -p "$HOME/partial/Components"
  cp "$FX/prereqs/Components/vc_redist.x86.exe" "$HOME/partial/Components/"
  expect_fail 'нет нужных файлов: .*AccessDatabaseEngine.exe' tflex17-install --prereqs "$HOME/partial" "$MSI"
}

t_full_install() {
  fresh
  install_ok
  grep -q '#arch=win64' "$PFX/system.reg" || fail "префикс не 64-битный"
  # Префикс создаётся без Wine Mono и без winemenubuilder.
  grep -q 'wineboot env WINEARCH=win64 WINEDLLOVERRIDES=winemenubuilder.exe=d;mscoree=' "$MOCK_LOG" ||
    fail "wineboot без нужных WINEARCH/WINEDLLOVERRIDES"
  grep -qF 'Wine\DllOverrides /v winemenubuilder.exe /t REG_SZ /d  /f' "$PFX/user.reg" ||
    fail "winemenubuilder не отключён в реестре префикса"
  # Порядок шагов как в официальном скрипте.
  local prev=0 n s
  for s in '[wineboot]' '[dotnet48]' '[vcrun2019]' '[d3dcompiler_47]' '[fontsmooth=rgb]' '[tahoma]' \
    'vc_redist.x86.exe] [/install] [/quiet] [/norestart]' 'vc_redist.x64.exe] [/install] [/quiet] [/norestart]' \
    'AccessDatabaseEngine.exe] [/quiet]' 'Setup_TSC2.msi] [/qn]' \
    'regedit-import view=64 file=fake_hasp.reg' 'regedit-import view=32 file=fake_hasp.reg' \
    'T-FLEX CAD 17.msi] [/l*v]' \
    'regedit-import view=32 file=ado-32.reg' 'regedit-import view=64 file=ado-64.reg'; do
    n="$(line_of "$s")" || fail "в журнале mock нет «$s»"
    [ "$n" -gt "$prev" ] || fail "шаг «$s» не на своём месте (строка $n, предыдущий $prev)"
    prev=$n
  done
  # msiexec получил Windows-путь с пробелами одним аргументом.
  grep -qF "[msiexec] [/i] [Z:\\" "$MOCK_LOG" || fail "msiexec получил не Windows-путь"
  grep -qF 'downloads dir\T-FLEX CAD 17.msi]' "$MOCK_LOG" || fail "путь с пробелами разбит"
  # Офлайн-кэш winetricks из архива.
  [ -f "$HOME/.cache/winetricks/dotnet48/ndp48-x86-x64-allos-enu.exe" ] || fail "кэш winetricks не скопирован"
  # winetricks получает настоящий загрузчик Wine, а не обёртку bin/wine.
  # На Nix путь лежит в /nix/store, локальный прогон кладёт mock-wine в каталог сборки.
  grep -qE 'winetricks .*WINE_BIN=.*/bin/\.wine$' "$MOCK_LOG" || fail "winetricks без WINE_BIN"
  # Файлы «после установки» и отметки шагов.
  [ "$(cat "$PFX/drive_c/Program Files/Common Files/System/ado/msadox.dll")" = native64 ] || fail "ADO x64 не скопирован"
  [ "$(cat "$PFX/drive_c/Program Files (x86)/Common Files/System/ado/msadox.dll")" = native32 ] || fail "ADO x86 не скопирован"
  [ -f "$PFX/drive_c/windows/system32/msxml6.dll" ] || fail "System32 DLL не скопированы"
  for s in winetricks tahoma vcredist accessdb tsc2 hasp-driver-reg system-files ado-reg; do
    [ -f "$PFX/.tflex17/steps/$s.done" ] || fail "нет отметки шага $s"
  done
  [ -f "$PFX/.tflex17/components/ado-64.reg" ] || fail "компоненты не сохранены в префиксе"
  grep -q 'найден T-FLEX CAD: .*/Program Files/T-FLEX CAD 17/Program/TFlexCad.exe' "$HOME/install.out" ||
    fail "установленная программа не обнаружена"
  ls "$HOME/.local/state/tflex17/logs"/install-*.log >/dev/null || fail "нет журнала установки"
  # Временные каталоги удалены, лишнее из архива не распаковывалось.
  [ -z "$(find "$HOME/.cache/tflex17" -mindepth 1 -maxdepth 1 -name 'tmp.*')" ] || fail "временный каталог не удалён"
  # Вне XDG-каталогов в HOME ничего не создано.
  [ "$(cd "$HOME" && find . -mindepth 1 -maxdepth 1 | LC_ALL=C sort | tr '\n' ' ')" = "./.cache ./.local ./install.out ./mock.log " ] ||
    fail "лишние файлы в HOME: $(cd "$HOME" && ls -A)"
}

t_reinstall_idempotent() {
  fresh
  install_ok
  : >"$MOCK_LOG"
  # Повторно: без архива компонентов — шаги «до» выполнены, копия «после» сохранена.
  tflex17-install "$MSI" >"$HOME/re.out" 2>&1 || fail "повторная установка не удалась: $(cat "$HOME/re.out")"
  assert_count 0 '[wineboot]'
  assert_count 0 'winetricks ['
  assert_count 0 'vc_redist'
  assert_count 0 'Setup_TSC2.msi'
  assert_count 1 'T-FLEX CAD 17.msi] [/l*v]'
  assert_count 1 'file=ado-32.reg'
  assert_count 1 'file=ado-64.reg'
  grep -q 'уже выполнен — пропускаю' "$HOME/re.out" || fail "нет сообщения о пропуске шагов"
}

t_deps_commands() {
  fresh
  expect_fail 'нужны компоненты поддержки' tflex17-deps
  tflex17-deps --prefix-only >/dev/null 2>&1 || fail "--prefix-only не создал префикс"
  grep -q '#arch=win64' "$PFX/system.reg" || fail "нет префикса после --prefix-only"
  assert_count 0 'winetricks ['
  # Только winetricks — архив не нужен.
  tflex17-deps --only winetricks >/dev/null 2>&1 || fail "--only winetricks не сработал"
  assert_count 1 '[dotnet48]'
  tflex17-deps --only winetricks >/dev/null 2>&1
  assert_count 1 '[dotnet48]'
  tflex17-deps --only winetricks --force >/dev/null 2>&1
  assert_count 2 '[dotnet48]'
  expect_fail 'неизвестный шаг' tflex17-deps --only nosuchstep
  # Все шаги из каталога компонентов (не ZIP) с пробелами в пути.
  TFLEX_PREREQS="$FX/prereqs" tflex17-deps >/dev/null 2>&1 || fail "tflex17-deps с каталогом не сработал"
  tflex17-deps --list | grep -q 'ado-reg' || fail "--list без шагов"
  if tflex17-deps --list | grep -q 'не выполнен'; then fail "после deps остались невыполненные шаги"; fi
  assert_count 1 '[wineboot]'
}

t_render_metadata() {
  fresh
  install_ok
  # Версия — из метаданных установщика, а не из имени каталога: продукт с
  # версией 18 лежит в каталоге без «18», ключ продукта 18 есть в реестре.
  local dir cfg18 before
  dir="$PFX/drive_c/Program Files/CAD Test 2026/Program"
  mkdir -p "$dir"
  printf 'MOCK-TFLEXCAD\n' >"$dir/TFlexCad.exe"
  cat >>"$PFX/system.reg" <<'EOF'

[Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{MOCK-META-18}] 1
"DisplayName"="T-FLEX CAD 18"
"DisplayVersion"="18.0.60.0"
"InstallLocation"="C:\\Program Files\\CAD Test 2026\\"
[Software\\Top Systems\\T-FLEX CAD 3D 18\\Rus] 1
"SetupDirectory"="C:\\Program Files\\CAD Test 2026\\"
"SetupProductName"="T-FLEX CAD 18"
"SetupProductVersion"="18.0.60.0"
EOF
  cfg18=("$PFX"/drive_c/users/*/AppData/Local/'Top Systems/T-FLEX CAD 3D 18/Rus/Profiles/[Current]/Configuration/configuration.xml')
  [ ! -e "${cfg18[0]}" ] || fail "профиль 18 создан до запуска"
  tflex18 || fail "запуск 18 не удался"
  cfg18=("$PFX"/drive_c/users/*/AppData/Local/'Top Systems/T-FLEX CAD 3D 18/Rus/Profiles/[Current]/Configuration/configuration.xml')
  [ -f "${cfg18[0]}" ] || fail "версия 18 не определена по метаданным: профиль не создан"
  grep -q 'ActiveDevice="0"' "${cfg18[0]}" || fail "18 без TFLEX_RENDER: ожидался GL1"
  local cfg17=("$PFX"/drive_c/users/*/AppData/Local/'Top Systems/T-FLEX CAD 3D 17/Rus/Profiles/[Current]/Configuration/configuration.xml')
  [ ! -e "${cfg17[0]}" ] || fail "запуск 18 изменил профиль 17"

  # Посторонние настройки XML сохраняются, меняется только ActiveDevice.
  printf '%s\n' '<?xml version="1.0" encoding="utf-8"?>' \
    '<Settings><Options3D><Options3D><RenderOptions ActiveDevice="0" MSAA="8" Shadows="2"/></Options3D></Options3D><Interface Theme="dark"/></Settings>' >"${cfg18[0]}"
  TFLEX_RENDER=gl3 tflex18 || fail "запуск gl3 не удался"
  grep -qF 'ActiveDevice="1" MSAA="8" Shadows="2"' "${cfg18[0]}" || fail "gl3 потерял атрибуты RenderOptions"
  grep -qF '<Interface Theme="dark"/>' "${cfg18[0]}" || fail "gl3 потерял посторонние настройки XML"
  before="$(stat -c '%i %y' "${cfg18[0]}")"
  TFLEX_RENDER=gl3 tflex --version 18 || fail "повторный gl3 не удался"
  [ "$before" = "$(stat -c '%i %y' "${cfg18[0]}")" ] || fail "повторный запуск переписал неизменившийся configuration.xml"
  TFLEX_RENDER=keep tflex18 || fail "запуск keep не удался"
  grep -qF 'ActiveDevice="1"' "${cfg18[0]}" || fail "keep изменил настройку"
  TFLEX_RENDER=gl1 tflex --version 18 || fail "tflex --version 18 не запустил 18"
  grep -qF 'ActiveDevice="0"' "${cfg18[0]}" || fail "gl1 не сработал"
  local egl="$HOME/.local/share/tflex17/lib/gl3"
  mkdir -p "$egl"
  : >"$egl/libEGL.so.1"
  LD_LIBRARY_PATH=/existing TFLEX_RENDER=gl1 tflex18
  grep -qxF 'CAD_LIBS=/existing' "$MOCK_LOG" || fail "GL1 изменил путь библиотек"
  LD_LIBRARY_PATH=/existing TFLEX_RENDER=threads tflex18 || fail "запуск threads не удался"
  [ "$(grep '^CAD_LIMIT_ONLY=' "$MOCK_LOG" | tail -n 1)" = CAD_LIMIT_ONLY=0 ] || fail "CAD 18 не получил обработку кадра"
  local libs
  libs="$(sed -n 's/^CAD_LIBS=//p' "$MOCK_LOG" | tail -n 1)"
  [ "${libs#*:}" = /existing ] && [ -f "${libs%%:*}/libEGL.so.1" ] ||
    fail "threads не подключил EGL или потерял путь библиотек"
  grep -qF 'ActiveDevice="1" ShowThreads="false" MSAA="8" Shadows="2"' "${cfg18[0]}" ||
    fail "threads не добавил ShowThreads или потерял настройки"
  printf '%s\n' '<Settings><RenderOptions ShowThreads="true" MSAA="8" ActiveDevice="1"/><Assembly ShowThreads="true"/></Settings>' >"${cfg18[0]}"
  TFLEX_RENDER=gl3 tflex18
  grep -qF '<RenderOptions ShowThreads="true"' "${cfg18[0]}" || fail "gl3 изменил ShowThreads"
  TFLEX_RENDER=threads tflex18
  grep -qxF '<Settings><RenderOptions ShowThreads="false" MSAA="8" ActiveDevice="1"/><Assembly ShowThreads="true"/></Settings>' "${cfg18[0]}" ||
    fail "threads должен менять только ShowThreads профиля при уже выбранном GL3"
  before="$(stat -c '%i %y' "${cfg18[0]}")"
  TFLEX_RENDER=threads tflex18
  [ "$before" = "$(stat -c '%i %y' "${cfg18[0]}")" ] || fail "threads переписал готовый профиль"
  [ ! -e "${cfg17[0]}" ] || fail "threads изменил профиль 17"
  : >"$MOCK_LOG"
  local out rc=0
  out="$(tflex --version 18 --edition student 2>&1)" || rc=$?
  [ "$rc" = 1 ] || fail "commercial 18 запущен как student (rc=$rc): $out"
  grep -qF 'не запускаю' <<<"$out" || fail "нет отказа редакции: $out"
  ! grep -qF 'run TFlexCad.exe' "$MOCK_LOG" || fail "student-запрос запустил exe: $(cat "$MOCK_LOG")"
  for f in "${cfg18[0]%/*}"/.configuration.*; do
    if [ -e "$f" ]; then
      fail "остался временный файл настройки: $f"
    fi
  done
}

t_launcher() {
  fresh
  expect_fail 'не установлен' tflex17
  install_ok
  : >"$MOCK_LOG"
  tflex17 || fail "запуск не удался"
  grep -qF "run TFlexCad.exe PWD=$PFX/drive_c/Program Files/T-FLEX CAD 17/Program MESA_GL=<unset> MESA_GLSL=<unset> COMPAT=true CTYPE=ru_RU.UTF-8 ALL=<unset> ARCHIVE=ok" "$MOCK_LOG" ||
    fail "TFlexCad.exe запущен не из каталога программы, с MESA_*, без force_compat_shaders или русской LC_CTYPE: $(cat "$MOCK_LOG")"
  grep -qF 'T-FLEX CAD 3D 17\Rus\Profiles\[Current]\Options /v USED_COMMON_3D_IMPORT_MULTIPROCESS' "$PFX/user.reg" ||
    fail "не записан USED_COMMON_3D_IMPORT_MULTIPROCESS"
  : >"$MOCK_LOG"
  LC_ALL=C.UTF-8 tflex17
  grep -qF 'CTYPE=ru_RU.UTF-8 ALL=<unset>' "$MOCK_LOG" || fail "LC_ALL не снят: $(cat "$MOCK_LOG")"
  : >"$MOCK_LOG"
  TFLEX_LC_CTYPE='' tflex17
  grep -qF 'CTYPE=<unset> ALL=<unset> ARCHIVE=missing' "$MOCK_LOG" || fail "пустая TFLEX_LC_CTYPE не отключила локаль: $(cat "$MOCK_LOG")"
  : >"$MOCK_LOG"
  TFLEX_MESA_OVERRIDE=1 tflex17
  grep -q 'MESA_GL=3.2 MESA_GLSL=330' "$MOCK_LOG" || fail "TFLEX_MESA_OVERRIDE не сработал: $(cat "$MOCK_LOG")"
  cfg=("$PFX"/drive_c/users/*/AppData/Local/'Top Systems/T-FLEX CAD 3D 17/Rus/Profiles/[Current]/Configuration/configuration.xml')
  [ ! -e "${cfg[0]}" ] || fail "без TFLEX_RENDER создан configuration.xml"
  TFLEX_RENDER=gl1 tflex17
  cfg=("$PFX"/drive_c/users/*/AppData/Local/'Top Systems/T-FLEX CAD 3D 17/Rus/Profiles/[Current]/Configuration/configuration.xml')
  grep -q '<RenderOptions ActiveDevice="0"/>' "${cfg[0]}" || fail "TFLEX_RENDER=gl1: не создан configuration.xml с GL1"
  printf '<Settings><RenderOptions><RenderOptions ActiveDevice="0" MSAA="8"/></RenderOptions></Settings>\n' >"${cfg[0]}"
  TFLEX_RENDER=gl3 tflex17
  grep -qF '<RenderOptions ActiveDevice="1" MSAA="8"/>' "${cfg[0]}" || fail "TFLEX_RENDER=gl3 не сработал"
  TFLEX_RENDER=keep tflex17
  tflex17
  grep -qF 'ActiveDevice="1"' "${cfg[0]}" || fail "TFLEX_RENDER=keep или запуск без него изменил настройку"
  expect_fail 'TFLEX_RENDER: gl1' env TFLEX_RENDER=dx tflex17
  TFLEX_DPI=144 tflex17
  grep -qF 'Control Panel\Desktop /v LogPixels /t REG_DWORD /d 144' "$PFX/user.reg" || fail "TFLEX_DPI не записан"
  expect_fail 'TFLEX_DPI должен быть' env TFLEX_DPI=huge tflex17
  expect_fail 'TFLEX_DPI должен быть' env TFLEX_DPI=1000 tflex17
  # Учебная версия: и ключ, и DisplayName — учебные. Каталог установки тот же.
  sed -i 's/T-FLEX CAD 3D 17/T-FLEX CAD ST 17/' "$PFX/system.reg"
  sed -i 's/"DisplayName"="T-FLEX CAD 17"/"DisplayName"="T-FLEX CAD Учебная Версия 17"/' "$PFX/system.reg"
  TFLEX_RENDER=gl1 tflex17
  grep -qF 'T-FLEX CAD ST 17\Rus\Profiles\[Current]\Options /v USED_COMMON_3D_IMPORT_MULTIPROCESS' "$PFX/user.reg" ||
    fail "USED_COMMON_3D_IMPORT_MULTIPROCESS не записан в ключ учебной версии"
  cfg=("$PFX"/drive_c/users/*/AppData/Local/'Top Systems/T-FLEX CAD ST 17/Rus/Profiles/[Current]/Configuration/configuration.xml')
  [ -f "${cfg[0]}" ] || fail "TFLEX_RENDER: не создан профиль учебной версии"
  mv -- "${cfg[0]}" "${cfg[0]}.gl1"
  mkdir -p "$HOME/.local/share/tflex17/lib/gl3"
  : >"$HOME/.local/share/tflex17/lib/gl3/libEGL.so.1"
  LD_LIBRARY_PATH=/unchanged TFLEX_RENDER=threads tflex17 --edition student
  libs="$(sed -n 's/^CAD_LIBS=//p' "$MOCK_LOG" | tail -n 1)"
  egl="${libs%:/unchanged}"
  [ "$libs" = "$egl:/unchanged" ] || fail "CAD 17 потерял путь EGL: $libs"
  [ -f "$egl/libEGL.so.1" ] || fail "CAD 17 подставил каталог без libEGL.so.1: $egl"
  grep -qxF 'CAD_LIMIT_ONLY=1' "$MOCK_LOG" || fail "CAD 17 подключил обработку кадра CAD 18"
  grep -qF '<RenderOptions ActiveDevice="1" ShowThreads="false"/>' "${cfg[0]}" ||
    fail "threads не создал профиль учебной 17"
  mv "$PFX" "${PFX%/*}/student17"
  TFLEX_VERSION=17 TFLEX_EDITION=student tflex || fail "ярлык 17 не выбрал отдельный префикс"
  expect_fail 'не установлен' env TFLEX_WINEPREFIX="$PFX" TFLEX_VERSION=17 TFLEX_EDITION=student tflex
  expect_fail 'не установлен' tflex18 --edition student
}

t_scope() {
  fresh
  install_ok
  expect_fail 'TFLEX_SCOPE' env TFLEX_SCOPE=bad tflex17
  mkdir -p "$HOME/mock"
  cat >"$HOME/mock/systemd-run" <<'SCOPE'
#!/bin/sh
printf '%s\n' "$*" >>"$HOME/scope.log"
while [ "$1" != -- ]; do shift; done
shift
exec "$@"
SCOPE
  chmod +x "$HOME/mock/systemd-run"
  PATH="$HOME/mock:$PATH" TFLEX_SCOPE=on tflex17
  grep -qF -- '--slice=app-tflex.slice -p MemoryHigh=5G -p MemoryMax=7G' "$HOME/scope.log" ||
    fail "не заданы лимиты scope"
  PATH="$HOME/mock:$PATH" TFLEX_SCOPE=off tflex17
  [ "$(wc -l <"$HOME/scope.log")" = 1 ] || fail "повторный вход в scope"
}

t_launcher_files() {
  fresh
  install_ok
  : >"$MOCK_LOG"
  (cd "$FX/docs dir" && tflex17 "My Drawing.grb") || fail "открытие файла не удалось"
  grep -qF "[start] [/ProgIDOpen] [TFLEX.Document] [Z:\\" "$MOCK_LOG" || fail "файл не открыт через TFLEX.Document"
  grep -qF 'docs dir\My Drawing.grb]' "$MOCK_LOG" || fail "путь к файлу с пробелами искажён"
  assert_count 0 'run TFlexCad.exe'
  # Тип документа не зарегистрирован — файл передаётся программе.
  : >"$MOCK_LOG"
  MOCK_NO_PROGID=1 tflex17 "$FX/docs dir/My Drawing.grb"
  grep -qF "TFlexCad.exe] [Z:\\" "$MOCK_LOG" || fail "нет запасного пути открытия файла"
  # Аргумент, не являющийся файлом, передаётся как есть.
  : >"$MOCK_LOG"
  tflex17 /SomeOption
  grep -qF 'TFlexCad.exe] [/SomeOption]' "$MOCK_LOG" || fail "аргумент не передан программе"
}

t_virtual_desktop() {
  fresh
  install_ok
  : >"$MOCK_LOG"
  TFLEX_VIRTUAL_DESKTOP=1920x1080 tflex17
  grep -qF "[explorer] [/desktop=TFLEX17,1920x1080] [Z:\\" "$MOCK_LOG" || fail "виртуальный рабочий стол не задан"
  expect_fail 'ШИРИНАxВЫСОТА' env TFLEX_VIRTUAL_DESKTOP='1920x1080; rm -rf ~' tflex17
}

t_quiet() {
  fresh
  tflex17-install --quiet --prereqs "$ZIP_PRE" "$MSI" >"$HOME/out" 2>&1 || fail "тихая установка не удалась: $(cat "$HOME/out")"
  grep -qF 'T-FLEX CAD 17.msi] [/l*v]' "$MOCK_LOG" || fail "нет вызова msiexec"
  grep -qE 'T-FLEX CAD 17\.msi\] \[/l\*v\] \[[^]]*\] \[/qn\]' "$MOCK_LOG" || fail "нет /qn"
  expect_fail 'только для .msi' tflex17-install --quiet "$FX/prereqs/Components/vc_redist.x64.exe"
}

t_zip_installer() {
  fresh
  tflex17-install --prereqs "$ZIP_PRE" "$FX/downloads dir/T-FLEX CAD 17.zip" >"$HOME/out" 2>&1 ||
    fail "установка из ZIP не удалась: $(cat "$HOME/out")"
  [ -f "$PFX/drive_c/Program Files/T-FLEX CAD 17/Program/TFlexCad.exe" ] || fail "программа не установлена"
  [ -z "$(find "$HOME/.cache/tflex17" -mindepth 1 -maxdepth 1 -name 'tmp.*')" ] || fail "распакованный дистрибутив не удалён"
  # Архив без установщика — ошибка до создания префикса и установки компонентов.
  fresh
  (cd "$FX/downloads dir" && zip -q "$HOME/empty.zip" readme.txt)
  expect_fail 'нет установщика' tflex17-install --prereqs "$ZIP_PRE" "$HOME/empty.zip"
  [ ! -e "$PFX/system.reg" ] || fail "префикс создан до проверки архива"
  [ -z "$(find "$HOME/.cache/tflex17" -mindepth 1 -maxdepth 1 -name 'tmp.*')" ] || fail "временный каталог не удалён после ошибки"
}

t_pack_installer() {
  fresh
  local pack="$FX/downloads dir/TFCAD_ST_17x64_PACK.zip"
  tflex17-install --prereqs "$ZIP_PRE" "$pack" >"$HOME/out" 2>&1 ||
    fail "установка пакета не удалась: $(cat "$HOME/out")"
  # Имена из CP866 дошли до msiexec в UTF-8, без «?».
  local m l a
  m="$(line_of 'T-FLEX CAD Учебная Версия 17.msi] [/l*v]')" ||
    fail "в журнале mock нет msiexec главного продукта"
  l="$(line_of 'Стандартные элементы 17.msi] [/l*v]')" ||
    fail "в журнале mock нет msiexec библиотеки"
  a="$(line_of 'file=ado-32.reg')" ||
    fail "в журнале mock нет ado-32.reg"
  [ "$m" -lt "$l" ] || fail "библиотека поставлена раньше T-FLEX CAD"
  [ "$l" -lt "$a" ] || fail "шаги после установки выполнены раньше библиотеки"
  assert_count 0 'grdcontrol'
  assert_count 0 'Setup.exe'
  assert_count 0 '?'
  [ -f "$PFX/drive_c/Program Files/T-FLEX CAD Учебная Версия 17/Program/TFlexCad.exe" ] || fail "программа не установлена"
  # Из пакета распаковано только нужное, временный каталог удалён.
  [ -z "$(find "$HOME/.cache/tflex17" -mindepth 1 -maxdepth 1 -name 'tmp.*')" ] || fail "временный каталог не удалён"

  fresh
  tflex17-install --main-only --prereqs "$ZIP_PRE" "$pack" >"$HOME/out" 2>&1 ||
    fail "--main-only не сработал: $(cat "$HOME/out")"
  assert_count 1 'T-FLEX CAD Учебная Версия 17.msi] [/l*v]'
  assert_count 0 'Стандартные элементы'
}

t_pack_extra_failure() {
  fresh
  expect_fail 'T-FLEX CAD установлен, но не установились: Стандартные элементы 17.msi' \
    tflex17-install --prereqs "$ZIP_PRE" "$FX/downloads dir/pack-badlib.zip"
  # Главная программа на месте, шаги после установки выполнены.
  [ -f "$PFX/drive_c/Program Files/T-FLEX CAD Учебная Версия 17/Program/TFlexCad.exe" ] || fail "программа не установлена"
  assert_count 1 'file=ado-32.reg'
}

t_foreign_dir() {
  fresh
  export TFLEX_WINEPREFIX="$HOME/Мои документы"
  mkdir -p "$TFLEX_WINEPREFIX"
  echo important >"$TFLEX_WINEPREFIX/diploma.grb"
  local before
  before="$(snapshot "$TFLEX_WINEPREFIX")"
  expect_fail 'не Wine-префикс' tflex17-install --prereqs "$ZIP_PRE" "$MSI"
  expect_fail 'не Wine-префикс' tflex17-deps --prereqs "$ZIP_PRE"
  expect_fail 'не Wine-префикс; переименовывать' tflex17-install --reset-prefix --yes --prereqs "$ZIP_PRE" "$MSI"
  [ "$(snapshot "$TFLEX_WINEPREFIX")" = "$before" ] || fail "чужой каталог изменён"
  [ ! -e "$TFLEX_WINEPREFIX/.tflex17" ] || fail "в чужом каталоге создан .tflex17"
}

t_win32_prefix() {
  fresh
  export TFLEX_WINEPREFIX="$HOME/old prefix"
  mkdir -p "$TFLEX_WINEPREFIX/drive_c"
  printf 'WINE REGISTRY Version 2\n#arch=win32\n' >"$TFLEX_WINEPREFIX/system.reg"
  local before
  before="$(snapshot "$TFLEX_WINEPREFIX")"
  expect_fail '32-битный' tflex17-install --prereqs "$ZIP_PRE" "$MSI"
  expect_fail '32-битный' tflex17-doctor
  [ "$(snapshot "$TFLEX_WINEPREFIX")" = "$before" ] || fail "32-битный префикс изменён"
}

t_broken_prefix() {
  fresh
  mkdir -p "$PFX"
  printf 'WINE REGISTRY Version 2\n' >"$PFX/system.reg"
  expect_fail 'повреждён' tflex17-install --prereqs "$ZIP_PRE" "$MSI"
}

t_reset_prefix() {
  fresh
  install_ok
  mkdir -p "$PFX/drive_c/users"
  echo "user data" >"$PFX/drive_c/users/notes.txt"
  # Без терминала и без --yes — отказ, префикс цел.
  expect_fail 'требует подтверждения' tflex17-install --reset-prefix --prereqs "$ZIP_PRE" "$MSI" </dev/null
  [ -f "$PFX/drive_c/users/notes.txt" ] || fail "префикс изменён без подтверждения"
  tflex17-install --reset-prefix --yes --prereqs "$ZIP_PRE" "$MSI" >"$HOME/out" 2>&1 ||
    fail "сброс не удался: $(cat "$HOME/out")"
  local backups=("$PFX".bak-*)
  [ "${#backups[@]}" = 1 ] || fail "резервных копий: ${#backups[@]}"
  [ -d "${backups[0]}" ] || fail "нет резервной копии префикса"
  [ "$(cat "${backups[0]}/drive_c/users/notes.txt")" = "user data" ] || fail "данные старого префикса потеряны"
  [ ! -e "$PFX/drive_c/users/notes.txt" ] || fail "новый префикс не чистый"
  assert_count 2 '[wineboot]'
}

t_interrupted_init() {
  fresh
  mkdir -p "$PFX/.tflex17" "$PFX/drive_c"
  printf 'WINE REGISTRY Version 2\n#arch=win64\n' >"$PFX/system.reg"
  : >"$PFX/.tflex17/prefix.creating"
  install_ok
  grep -q 'прошлая инициализация префикса не завершилась' "$HOME/install.out" || fail "нет предупреждения"
  [ -f "$PFX/.tflex17/prefix.ok" ] || fail "нет отметки prefix.ok"
  [ ! -e "$PFX/.tflex17/prefix.creating" ] || fail "осталась отметка prefix.creating"
}

t_adopted_prefix() {
  fresh
  mkdir -p "$PFX/drive_c"
  printf 'WINE REGISTRY Version 2\n#arch=win64\n' >"$PFX/system.reg"
  install_ok
  grep -q 'создан не T-FLEX-Nix' "$HOME/install.out" || fail "нет предупреждения о чужом префиксе"
  assert_count 0 '[wineboot]'
}

t_wineboot_failure() {
  fresh
  MOCK_WINEBOOT_FAIL=1 expect_fail 'wineboot не смог создать префикс' tflex17-install --prereqs "$ZIP_PRE" "$MSI"
  [ -f "$PFX/.tflex17/prefix.creating" ] || fail "нет отметки незавершённой инициализации"
  MOCK_WINEBOOT_ARCH=win32 expect_fail 'не стал 64-битным' tflex17-deps --prefix-only
}

t_lock() {
  fresh
  install_ok
  # Блокировку держит процесс, который сам завершится через 5 секунд
  # (дочерний sleep наследует дескриптор, поэтому kill flock её не снял бы).
  flock "$PFX/.tflex17/lock" sleep 5 &
  local holder=$!
  sleep 0.5
  expect_fail 'уже работает другая команда' tflex17-install "$MSI"
  expect_fail 'идёт установка' tflex17
  wait "$holder"
  tflex17 || fail "запуск после снятия блокировки не удался"
}

t_installer_failure() {
  fresh
  expect_fail 'неустранимая ошибка установки' tflex17-install --prereqs "$ZIP_PRE" "$FX/downloads dir/broken.msi"
  assert_count 0 'file=ado-32.reg'
  [ ! -e "$PFX/.tflex17/steps/ado-reg.done" ] || fail "шаги после установки выполнены после ошибки"
}

t_winetricks_failure() {
  fresh
  MOCK_WINETRICKS_FAIL=vcrun2019 expect_fail 'winetricks vcrun2019 завершился с ошибкой' \
    tflex17-install --prereqs "$ZIP_PRE" "$MSI"
  [ ! -e "$PFX/.tflex17/steps/winetricks.done" ] || fail "неудачный шаг отмечен выполненным"
  install_ok
  [ -f "$PFX/.tflex17/steps/winetricks.done" ] || fail "шаг не выполнен после исправления"
}

# Без сети шрифт Tahoma не ставится, но установка не прерывается, а шаг
# повторяется при следующем tflex17-deps.
t_tahoma_failure() {
  fresh
  MOCK_WINETRICKS_FAIL=tahoma tflex17-install --prereqs "$ZIP_PRE" "$MSI" >"$HOME/install.out" 2>&1 ||
    fail "установка прервана из-за шрифта: $(tail -n 5 "$HOME/install.out")"
  grep -q 'winetricks tahoma завершился с ошибкой' "$HOME/install.out" || fail "нет предупреждения о шрифте"
  [ ! -e "$PFX/.tflex17/steps/tahoma.done" ] || fail "неудачный шаг tahoma отмечен выполненным"
  [ -f "$PFX/.tflex17/steps/vcredist.done" ] || fail "шаги после tahoma не выполнены"
  # Не через «list | grep -q»: grep -q закрывает канал, deps получает
  # SIGPIPE, а pipefail считает сценарий проваленным при найденной строке.
  list="$(tflex17-deps --list)"
  grep -qE 'tahoma +не выполнен' <<<"$list" || fail "tahoma не в списке невыполненных: $list"
  tflex17-deps >/dev/null 2>&1 || fail "повтор tflex17-deps не удался"
  [ -f "$PFX/.tflex17/steps/tahoma.done" ] || fail "tahoma не выполнен при повторе"
}

t_module_installer() {
  # Модули и библиотеки ставятся той же командой; без T-FLEX CAD — понятная ошибка.
  fresh
  msi "$HOME/T-FLEX Gears 17.msi" ""
  expect_fail 'TFlexCad.exe .* не найден' tflex17-install --prereqs "$ZIP_PRE" "$HOME/T-FLEX Gears 17.msi"
  install_ok
  tflex17-install "$HOME/T-FLEX Gears 17.msi" >/dev/null 2>&1 || fail "модуль не установился поверх T-FLEX CAD"
}

t_several_products() {
  fresh
  install_ok
  tflex17-install "$FX/downloads dir/T-FLEX CAD Учебная Версия 17.msi" >/dev/null 2>&1
  : >"$MOCK_LOG"
  local out rc=0
  out="$(tflex17 2>&1)" || rc=$?
  [ "$rc" != 0 ] || fail "несколько редакций запустились: $out"
  grep -qF 'несколько T-FLEX CAD' <<<"$out" || fail "нет текста о нескольких: $out"
  grep -qF 'ни один не запущен' <<<"$out" || fail "нет «ни один не запущен»: $out"
  ! grep -q 'найдено несколько установок' <<<"$out" || fail "старый текст: $out"
  ! grep -qF 'run TFlexCad.exe' "$MOCK_LOG" || fail "TFlexCad.exe запущен: $(cat "$MOCK_LOG")"
  : >"$MOCK_LOG"
  tflex17 --edition student || fail "учебная редакция не запустилась"
  grep -q 'Учебная Версия 17/Program' "$MOCK_LOG" || fail "выбран не учебный exe: $(cat "$MOCK_LOG")"
  : >"$MOCK_LOG"
  TFLEX_EXE="$PFX/drive_c/Program Files/T-FLEX CAD Учебная Версия 17/Program/TFlexCad.exe" tflex17 ||
    fail "TFLEX_EXE не учтён"
  grep -q 'Учебная Версия 17/Program' "$MOCK_LOG" || fail "TFLEX_EXE не учтён"
  : >"$MOCK_LOG"
  TFLEX_EDITION=student tflex17 || fail "TFLEX_EDITION=student не выбрал учебную редакцию"
  grep -q 'Учебная Версия 17/Program' "$MOCK_LOG" || fail "TFLEX_EDITION=student не выбрал учебную редакцию"
}

t_version_conflict() {
  fresh
  : >"$MOCK_LOG"
  local out rc=0
  out="$(tflex17 --version 18 2>&1)" || rc=$?
  [ "$rc" = 2 ] || fail "rc=$rc, ожидался 2: $out"
  grep -qF 'конфликт версии' <<<"$out" || fail "нет конфликта: $out"
  grep -qF 'имя команды задаёт 17, а флаг --version задаёт 18' <<<"$out" || fail "текст конфликта: $out"
  [ "$(count 'wine')" = 0 ] || fail "wine вызывался: $(cat "$MOCK_LOG")"
}

t_missing_edition() {
  fresh
  install_ok
  : >"$MOCK_LOG"
  local out rc=0
  out="$(tflex --version 17 --edition student 2>&1)" || rc=$?
  [ "$rc" = 1 ] || fail "rc=$rc, ожидался 1: $out"
  grep -qF 'Другую версию и редакцию не запускаю' <<<"$out" || fail "нет отказа: $out"
  [ "$(count 'wine')" = 0 ] || fail "wine вызывался: $(cat "$MOCK_LOG")"
  ! grep -qF 'run TFlexCad.exe' "$MOCK_LOG" || fail "exe запущен"
}

t_lying_directory() {
  fresh
  install_ok
  local lie="$PFX/drive_c/Program Files/T-FLEX CAD Учебная Версия 17/Program"
  mkdir -p "$lie"
  printf 'MOCK-TFLEXCAD\n' >"$lie/TFlexCad.exe"
  cat >>"$PFX/system.reg" <<'EOF'

[Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{MOCK-LIE-18}] 1
"DisplayName"="T-FLEX CAD Учебная Версия 18"
"DisplayVersion"="18.0.60.0"
"InstallLocation"="C:\\Program Files\\T-FLEX CAD Учебная Версия 17\\"
[Software\\Top Systems\\T-FLEX CAD ST 18\\Rus] 1
"SetupDirectory"="C:\\Program Files\\T-FLEX CAD Учебная Версия 17\\"
"SetupProductName"="T-FLEX CAD Учебная Версия 18"
"SetupProductVersion"="18.0.60.0"
EOF
  : >"$MOCK_LOG"
  tflex --version 18 --edition student || fail "лживый каталог не выбран как 18 student"
  grep -q 'Учебная Версия 17/Program' "$MOCK_LOG" || fail "запущен не каталог с идентичностью 18: $(cat "$MOCK_LOG")"
  : >"$MOCK_LOG"
  tflex17 || fail "tflex17 не запустил коммерческую 17"
  grep -q 'Program Files/T-FLEX CAD 17/Program' "$MOCK_LOG" || fail "tflex17 запустил не коммерческую 17: $(cat "$MOCK_LOG")"
  ! grep -q 'Учебная Версия 17/Program' "$MOCK_LOG" || fail "tflex17 запустил каталог с именем учебной 17"
}

t_only_major_18() {
  fresh
  msi "$HOME/only18.msi" "T-FLEX CAD Учебная Версия 18"
  tflex17-install --prereqs "$ZIP_PRE" "$HOME/only18.msi" >"$HOME/install.out" 2>&1 ||
    fail "установка 18 не удалась: $(cat "$HOME/install.out")"
  : >"$MOCK_LOG"
  local out rc=0
  out="$(tflex 2>&1)" || rc=$?
  [ "$rc" = 1 ] || fail "tflex при одной 18: rc=$rc: $out"
  grep -qF 'не запускаю' <<<"$out" || fail "tflex не отказался: $out"
  rc=0
  out="$(tflex17 2>&1)" || rc=$?
  [ "$rc" = 1 ] || fail "tflex17 при одной 18: rc=$rc: $out"
  [ "$(count 'wine')" = 0 ] || fail "wine вызывался: $(cat "$MOCK_LOG")"
  tflex18 || fail "tflex18 не запустил единственную 18"
  grep -q 'Учебная Версия 18/Program' "$MOCK_LOG" || fail "tflex18 запустил не 18: $(cat "$MOCK_LOG")"
}

t_progid_unparsed() {
  fresh
  install_ok
  printf '%s\n' \
    '' \
    '[Software\\Classes\\TFLEX.Document\\shell\\open\\command] 1' \
    '@="rundll32.exe missing"' \
    >>"$PFX/system.reg"
  : >"$MOCK_LOG"
  (cd "$FX/docs dir" && tflex17 "My Drawing.grb") || fail "открытие файла не удалось"
  ! grep -qF '[/ProgIDOpen]' "$MOCK_LOG" || fail "неразобранная команда всё же открыта через ProgID: $(cat "$MOCK_LOG")"
  grep -qF 'My Drawing.grb' "$MOCK_LOG" || fail "файл не передан аргументом: $(cat "$MOCK_LOG")"
}

t_solver_publish_failure() {
  fresh
  install_ok
  local prog ini before stub
  prog="$PFX/drive_c/Program Files/T-FLEX CAD 17/Program"
  ini="$prog/TFAnalysis.ini"
  printf 'engine\n' >"$prog/FEMEngine.exe"
  printf 'proxy-bytes\n' >"$HOME/FEMProxy.exe"
  write_ini "$ini" $'[CONFIGURATION]\r\nBase=2\r\nKeep=сохранить\r\n[SETTINGS]\r\nRegistryName0=T-FLEX FEA 17\\Rus\r\n'
  stub="$HOME/stubbin"
  mkdir -p "$stub"
  real_iconv="$(command -v iconv)"
  cat >"$stub/iconv" <<EOF
#!/bin/sh
prev=
for a in "\$@"; do
  if [ "\$prev" = "-f" ] && [ "\$a" = "UTF-8" ]; then
    exit 1
  fi
  prev=\$a
done
exec ${real_iconv} "\$@"
EOF
  chmod 755 "$stub/iconv"
  before="$(sha256sum "$ini" | awk '{print $1}')"
  PATH="$stub:$PATH" TFLEX_FEMPROXY="$HOME/FEMProxy.exe" tflex17 || fail "сбой записи ini остановил запуск"
  [ "$before" = "$(sha256sum "$ini" | awk '{print $1}')" ] || fail "сбой iconv опубликовал ini"
  [ ! -e "$ini.bak-tflex" ] || fail "сбой iconv создал bak"
  [ -z "$(find "$prog" -name '.tfanalysis.*' -print -quit)" ] || fail "остался временный ini"

  printf 'old-proxy\n' >"$prog/FEMProxy.exe"
  printf 'new-proxy\n' >"$HOME/FEMProxy.exe"
  real_cp="$(command -v cp)"
  cat >"$stub/cp" <<EOF
#!/bin/sh
for a in "\$@"; do
  base=\${a##*/}
  case "\$base" in
    .FEMProxy.*) exit 1 ;;
  esac
done
exec ${real_cp} "\$@"
EOF
  chmod 755 "$stub/cp"
  before="$(sha256sum "$ini" | awk '{print $1}')"
  PATH="$stub:$PATH" TFLEX_CP="$stub/cp" TFLEX_FEMPROXY="$HOME/FEMProxy.exe" tflex17 || fail "сбой копии прокси остановил запуск"
  cmp -s "$prog/FEMProxy.exe" <(printf 'old-proxy\n') || fail "сбой cp затёр FEMProxy.exe"
  [ "$before" = "$(sha256sum "$ini" | awk '{print $1}')" ] || fail "сбой cp всё же переписал ini"
  ! read_ini "$ini" | grep -q 'SolverPath=' || fail "SolverPath записан после сбоя копии"
  [ -z "$(find "$prog" -name '.FEMProxy.*' -print -quit)" ] || fail "осталась временная копия прокси"
}

t_progid_foreign() {
  fresh
  install_ok
  printf '%s\n' \
    '' \
    '[Software\\Classes\\TFLEX.Document\\shell\\open\\command] 1' \
    '@="\"C:\\Program Files\\Other CAD\\Program\\TFlexCad.exe\" \"%1\""' \
    >>"$PFX/system.reg"
  : >"$MOCK_LOG"
  (cd "$FX/docs dir" && tflex17 "My Drawing.grb") || fail "открытие файла не удалось"
  ! grep -qF '[/ProgIDOpen]' "$MOCK_LOG" || fail "чужой ProgID всё же вызван: $(cat "$MOCK_LOG")"
  grep -qF "run TFlexCad.exe PWD=$PFX/drive_c/Program Files/T-FLEX CAD 17/Program" "$MOCK_LOG" ||
    fail "файл открыт не выбранным exe: $(cat "$MOCK_LOG")"
  grep -qF 'My Drawing.grb' "$MOCK_LOG" || fail "файл не передан аргументом"
}

t_doctor_missing_pair() {
  fresh
  install_ok
  : >"$MOCK_LOG"
  local out rc=0
  out="$(tflex17-doctor --version 18 --edition student 2>&1)" || rc=$?
  [ "$rc" = 1 ] || fail "doctor rc=$rc: $out"
  grep -qF '[FAIL]' <<<"$out" || fail "нет [FAIL]: $out"
  grep -qF 'не найден T-FLEX CAD 18 редакции student' <<<"$out" || fail "нет текста: $out"
  ! grep -qF 'run TFlexCad.exe' "$MOCK_LOG" || fail "doctor запустил exe: $(cat "$MOCK_LOG")"
  ! grep -qF '[reg] [query]' "$MOCK_LOG" || fail "doctor вызвал wine reg query: $(cat "$MOCK_LOG")"
}

t_prefix_paths() {
  fresh
  expect_fail 'абсолютным путём' env TFLEX_WINEPREFIX=relative/prefix tflex17-install --prereqs "$ZIP_PRE" "$MSI"
  expect_fail '/nix/store' env TFLEX_WINEPREFIX=/nix/store/abc-prefix tflex17-doctor
  expect_fail 'корень' env TFLEX_WINEPREFIX=/ tflex17
  echo file >"$HOME/a file"
  expect_fail 'не Wine-префикс' env TFLEX_WINEPREFIX="$HOME/a file" tflex17-install --prereqs "$ZIP_PRE" "$MSI"
  # XDG_DATA_HOME и пробелы в пути префикса.
  export XDG_DATA_HOME="$HOME/my data"
  install_ok
  [ -f "$HOME/my data/tflex17/prefix/system.reg" ] || fail "XDG_DATA_HOME не учтён"
}

t_wine_passthrough() {
  fresh
  expect_fail 'не готов' tflex17-winecfg
  expect_fail 'не готов' tflex17-wine regedit
  install_ok
  : >"$MOCK_LOG"
  tflex17-winecfg
  tflex17-wine uninstaller --list
  grep -qF 'wine [winecfg]' "$MOCK_LOG" || fail "winecfg не запущен"
  grep -qF 'wine [uninstaller] [--list]' "$MOCK_LOG" || fail "tflex17-wine не передал аргументы"
  tflex17-wine wineserver -w
  grep -qF 'wineserver [-w]' "$MOCK_LOG" || fail "tflex17-wine wineserver не вызвал wineserver напрямую"
}

t_doctor() {
  fresh
  expect_fail 'префикса нет' tflex17-doctor
  install_ok
  local out rc=0
  out="$(tflex17-doctor 2>&1)" || rc=$?
  grep -q '64-битный Wine-префикс' <<<"$out" || fail "doctor: $out"
  grep -q 'найден: .*TFlexCad.exe' <<<"$out" || fail "doctor не нашёл программу: $out"
  grep -q 'реестр: T-FLEX CAD 17 17.0.0.0' <<<"$out" || fail "doctor не прочитал реестр: $out"
  grep -q 'все компоненты поддержки установлены' <<<"$out" || fail "doctor: $out"
  # В песочнице нет дисплея — это ошибка графики, код 1.
  [ "$rc" = 1 ] || fail "doctor без дисплея: rc=$rc"
  grep -q 'DISPLAY не задан' <<<"$out" || fail "doctor не сообщил об отсутствии дисплея"
  # Настройка профиля 18 и журнал запуска: doctor отделяет настройку от
  # фактического запуска и не заявляет отрисовку по ActiveDevice.
  local user cfg18 tmpd
  user=${USER:-$(id -un)}
  cfg18="$PFX/drive_c/users/$user/AppData/Local/Top Systems/T-FLEX CAD ST 18/Rus/Profiles/[Current]/Configuration/configuration.xml"
  mkdir -p "$(dirname -- "$cfg18")"
  printf '%s\n' '<Settings><RenderOptions><RenderOptions ActiveDevice="0" MSAA="8"/></RenderOptions></Settings>' >"$cfg18"
  tmpd="$PFX/drive_c/users/$user/AppData/Local/Temp"
  mkdir -p "$tmpd"
  printf "2026-01-01 00:00:00.000 [0.1]: ERROR: Can't load C:\\\\test\\\\RenderDeviceGL3 library\n" >"$tmpd/tflexcad-18.0.60.0_test.log"
  out="$(tflex17-doctor 2>&1)" || rc=$?
  grep -q 'настройка ActiveDevice=0 (GL1)' <<<"$out" || fail "doctor не пометил ActiveDevice как настройку: $out"
  grep -q 'RenderDeviceGL3 не инициализировался' <<<"$out" || fail "doctor не прочитал ошибку GL3 из журнала: $out"
  ! grep -q 'все 3D-окна отрисовываются' <<<"$out" || fail "doctor заявляет отрисовку по ActiveDevice"
  printf '%s\n' '<Settings><RenderOptions><RenderOptions MSAA="8"/></RenderOptions></Settings>' >"$cfg18"
  out="$(tflex17-doctor 2>&1)" || rc=$?
  ! grep -q 'настройка ActiveDevice=0 (GL1)' <<<"$out" || fail "doctor назвал GL1 профиль без ActiveDevice: $out"
  grep -q 'ActiveDevice не распознан' <<<"$out" || fail "doctor не сообщил о нераспознанном ActiveDevice: $out"
  printf '%s\n' '<Settings><RenderOptions><RenderOptions ActiveDevice="0" MSAA="8"/></RenderOptions></Settings>' >"$cfg18"
  # doctor ничего не меняет.
  local before
  before="$(snapshot "$HOME/.local")"
  tflex17-doctor >/dev/null 2>&1 || :
  [ "$(snapshot "$HOME/.local")" = "$before" ] || fail "doctor изменил файлы"
}

# UTF-16LE с одной меткой BOM. Аргумент — текст без BOM.
write_ini() {
  local dest=$1 body=$2
  mkdir -p "$(dirname -- "$dest")"
  printf '\377\376' >"$dest"
  printf '%s' "$body" | iconv -f UTF-8 -t UTF-16LE >>"$dest"
}

read_ini() {
  iconv -f UTF-16 -t UTF-8 -- "$1" | sed '1s/^\xef\xbb\xbf//'
}

t_wpf_solver() {
  fresh
  install_ok
  local prog ini before adds
  prog="$PFX/drive_c/Program Files/T-FLEX CAD 17/Program"
  ini="$prog/TFAnalysis.ini"
  printf 'proxy-bytes\n' >"$HOME/FEMProxy.exe"
  write_ini "$ini" $'[CONFIGURATION]\r\nBase=2\r\nKeep=сохранить\r\n[SETTINGS]\r\nRegistryName0=T-FLEX FEA 17\\Rus\r\n'
  : >"$MOCK_LOG"
  TFLEX_FEMPROXY="$HOME/FEMProxy.exe" tflex17 || fail "запуск с прокси не удался"
  [ ! -f "$prog/FEMEngine.exe" ] || fail "FEMEngine.exe появился без установки модуля"
  [ ! -f "$prog/FEMProxy.exe" ] || fail "FEMProxy.exe скопирован без модуля анализа"
  # Модуля анализа нет: ini не тронут, ключ WPF записан один раз.
  grep -q 'Keep=сохранить' <<<"$(read_ini "$ini")" || fail "ini изменён без FEMEngine.exe"
  ! grep -q 'SolverPath=' <<<"$(read_ini "$ini")" || fail "SolverPath записан без FEMEngine.exe"
  adds="$(grep -cF 'Avalon.Graphics /v DisableHWAcceleration /t REG_DWORD /d 1' "$PFX/user.reg" || true)"
  [ "$adds" = 1 ] || fail "DisableHWAcceleration записан $adds раз, ожидался 1"
  before="$(stat -c '%i %y' "$ini")"
  TFLEX_FEMPROXY="$HOME/FEMProxy.exe" tflex17 || fail "повторный запуск не удался"
  [ "$before" = "$(stat -c '%i %y' "$ini")" ] || fail "повторный запуск переписал ini без модуля анализа"
  adds="$(grep -cF 'Avalon.Graphics /v DisableHWAcceleration /t REG_DWORD /d 1' "$PFX/user.reg" || true)"
  [ "$adds" = 1 ] || fail "повторный запуск снова записал DisableHWAcceleration ($adds)"

  printf 'engine\n' >"$prog/FEMEngine.exe"
  TFLEX_FEMPROXY="$HOME/FEMProxy.exe" tflex17 || fail "запуск с FEMEngine не удался"
  [ -f "$prog/FEMProxy.exe" ] || fail "FEMProxy.exe не скопирован"
  cmp -s "$HOME/FEMProxy.exe" "$prog/FEMProxy.exe" || fail "скопирован не тот FEMProxy.exe"
  read_ini "$ini" | grep -q 'SolverPath=.*FEMProxy\.exe' || fail "SolverPath не указывает на FEMProxy.exe: $(read_ini "$ini")"
  read_ini "$ini" | grep -q 'Keep=сохранить' || fail "кириллица или чужая строка ini потеряна: $(read_ini "$ini")"
  read_ini "$ini" | grep -q 'Base=2' || fail "секция CONFIGURATION потеряна"
  read_ini "$ini" | grep -qF 'RegistryName0=T-FLEX FEA 17\Rus' || fail "RegistryName0 потерян"
  [ -f "$ini.bak-tflex" ] || fail "нет отката TFAnalysis.ini.bak-tflex"
  before="$(sha256sum "$ini" | awk '{print $1}')"
  TFLEX_FEMPROXY="$HOME/FEMProxy.exe" tflex17 || fail "повтор с тем же SolverPath не удался"
  [ "$before" = "$(sha256sum "$ini" | awk '{print $1}')" ] || fail "совпадающий SolverPath переписал ini"

  TFLEX_SOLVER=native TFLEX_FEMPROXY="$HOME/FEMProxy.exe" tflex17 || fail "откат native не удался"
  ! read_ini "$ini" | grep -q 'SolverPath=' || fail "native не убрал SolverPath: $(read_ini "$ini")"
  read_ini "$ini" | grep -q 'Keep=сохранить' || fail "native потерял чужую строку"
  [ -f "$prog/FEMEngine.exe" ] || fail "native затронул FEMEngine.exe"

  expect_fail 'TFLEX_WPF_HW' env TFLEX_WPF_HW=maybe tflex17
  expect_fail 'TFLEX_SOLVER' env TFLEX_SOLVER=maybe tflex17
  expect_fail 'TFLEX_FEM_LIMITS' env TFLEX_FEM_LIMITS=4096:3072:2048 tflex17
  expect_fail 'TFLEX_FEM_LIMITS' env TFLEX_FEM_LIMITS=1:2:0 tflex17
  expect_fail 'TFLEX_FEM_LIMITS' env TFLEX_FEM_LIMITS=bogus tflex17
  expect_fail 'TFLEX_FEM_RESERVE' env TFLEX_FEM_RESERVE=bad tflex17
  TFLEX_FEM_LIMITS=off tflex17
  TFLEX_FEM_LIMITS=2048:3072:1024 tflex17
  : >"$PFX/user.reg"
  printf 'reg add HKEY_CURRENT_USER\\Software\\Microsoft\\Avalon.Graphics /v DisableHWAcceleration /t REG_DWORD /d 1 /f\n' >>"$PFX/user.reg"
  TFLEX_WPF_HW=1 tflex17 || fail "TFLEX_WPF_HW=1 не запустился"
  grep -qF 'reg delete HKEY_CURRENT_USER\Software\Microsoft\Avalon.Graphics /v DisableHWAcceleration /f' "$PFX/user.reg" ||
    fail "TFLEX_WPF_HW=1 не удалил DisableHWAcceleration"
}

# ------------------------------------------------------------ запуск

make_fixtures
for t in $(declare -F | awk '{print $3}' | grep '^t_'); do
  run "$t"
done

echo
echo "пройдено: $passed, не пройдено: ${#failed[@]}"
[ "${#failed[@]}" -eq 0 ] || {
  echo "не пройдены: ${failed[*]}"
  exit 1
}
