# Диагностика окружения T-FLEX CAD: tflex-doctor (совместимое имя —
# tflex17-doctor).
#
# Только чтение: ничего не создаёт и не меняет. wineserver не запускается
# (иначе Wine мог бы обновить префикс). wine --version остаётся.
# Код выхода 1 — найдены ошибки, 0 — ошибок нет (предупреждения не считаются).

tflex_usage() {
  cat <<EOF
Использование: $TFLEX_CMD [--version 17|18] [--edition student|commercial]

Проверяет Wine, префикс, установленный T-FLEX CAD, графику, журналы
запусков и службу лицензий. --version — старшая версия продукта T-FLEX CAD
(17 или 18), а не версия пакета 0.1.0. --edition — student или commercial.
Без версии и без редакции проверяются все продукты в префиксе. Имя
tflex17-doctor само по себе не ограничивает проверку семнадцатой версией.

Переменные: TFLEX_WINEPREFIX, TFLEX_VERSION, TFLEX_EDITION, TFLEX_EXE.
EOF
}

tflex_parse_product_args "$@"

# Запрос версии или редакции сужает отчёт. Пустой запрос — обзор всех продуктов.
doctor_filter=0
doctor_selected=0
if [ -n "${TFLEX_REQUEST_VERSION:-}" ] || [ -n "${TFLEX_REQUEST_EDITION:-}" ]; then
  doctor_filter=1
fi

errors=0
ok() { printf '  [ OK ] %s\n' "$*"; }
note() { printf '  [ -- ] %s\n' "$*"; }
warn() { printf '  [WARN] %s\n' "$*"; }
fail() {
  printf '  [FAIL] %s\n' "$*"
  errors=$((errors + 1))
}
section() { printf '\n%s\n' "$*"; }

# DisableHWAcceleration=1 в user.reg: журнал mock «reg add/delete» (последняя
# операция побеждает) или dword Wine. wine reg query не вызывается.
tflex_doctor_wpf_disabled() {
  local line norm in_key=0 effective="" chunk
  [ -f "$PREFIX/user.reg" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    case "$line" in
      'reg delete HKEY_CURRENT_USER\Software\Microsoft\Avalon.Graphics /v DisableHWAcceleration /f')
        effective=0
        ;;
      'reg add HKEY_CURRENT_USER\Software\Microsoft\Avalon.Graphics /v DisableHWAcceleration /t REG_DWORD /d '*)
        chunk=${line#*' /d '}
        chunk=${chunk%% *}
        if [ "$chunk" = 1 ]; then
          effective=1
        else
          effective=0
        fi
        ;;
    esac
    norm=${line//\\\\/|}
    case "$norm" in
      '[Software|Microsoft|Avalon.Graphics]'*)
        in_key=1
        ;;
      '['*)
        in_key=0
        ;;
      '"DisableHWAcceleration"=dword:'*)
        [ "$in_key" = 1 ] || continue
        chunk=${line#*=dword:}
        chunk=${chunk%%[^0-9A-Fa-f]*}
        if [ -n "$chunk" ] && [ $((16#$chunk)) -eq 1 ]; then
          effective=1
        else
          effective=0
        fi
        ;;
    esac
  done <"$PREFIX/user.reg"
  [ "$effective" = 1 ]
}

# Настройка ActiveDevice одного configuration.xml. Код 1 — файла нет.
tflex_doctor_report_cfg() {
  local cfg=$1 profile
  [ -f "$cfg" ] || return 1
  profile="${cfg#*/Top Systems/}"
  profile="${profile%/Profiles/*}"
  if grep -q 'ActiveDevice="1"' "$cfg"; then
    warn "профиль «$profile»: настройка ActiveDevice=1 (GL3). Для 18 tflex17 по умолчанию ставит GL1: для обновления кадра в GL3 используйте TFLEX_RENDER=threads с поддержкой EGL. Отрисовка не проверялась"
  elif grep -q 'ActiveDevice="0"' "$cfg"; then
    ok "профиль «$profile»: настройка ActiveDevice=0 (GL1). Это конфигурация, отрисовка не проверялась"
  else
    warn "профиль «$profile»: ActiveDevice не распознан (нет явного 0 или 1). Это не GL1. Отрисовка не проверялась"
  fi
}

tflex_init

printf 'T-FLEX-Nix %s — диагностика\n' "$TFLEX_NIX_VERSION"

section "Wine"
wine_version=""
if wine_version="$(wine --version 2>/dev/null)"; then
  ok "Wine: $wine_version ($TFLEX_WINE_PACKAGE)"
else
  fail "wine --version не работает ($TFLEX_WINE_PACKAGE)"
fi
# В Wine 11.7–11.13 переписанный msxml3 возвращает из setNamedItem NULL,
# и ToolkitPro в T-FLEX CAD падает при запуске (пустое окно и предложение
# отправить отчёт об ошибке). Исправлено в 11.14.
case "$wine_version" in
  wine-11.[7-9] | wine-11.[7-9][!0-9]* | wine-11.1[0-3] | wine-11.1[0-3][!0-9]*)
    fail "$wine_version: с msxml3 Wine 11.7–11.13 T-FLEX CAD падает при запуске; нужен Wine 11.14 или новее (NixOS: programs.tflex17.winePackage, Fedora: пакет wine из репозитория)"
    ;;
esac
note "winetricks: $(winetricks --version 2>/dev/null | head -n 1)"
note "WINEDEBUG=$WINEDEBUG WINEDLLOVERRIDES=$WINEDLLOVERRIDES"

section "Wine-префикс"
note "путь: $PREFIX"
state="$(tflex_prefix_state)"
case "$state" in
  win64) ok "64-битный Wine-префикс" ;;
  missing | empty) fail "префикса нет — установите программу: tflex17-install «T-FLEX CAD 17.msi»" ;;
  win32) fail "32-битный префикс — T-FLEX CAD 17 в нём не работает. $(tflex_reset_hint)" ;;
  broken) fail "префикс повреждён (нет drive_c или признака разрядности). $(tflex_reset_hint)" ;;
  *) fail "по этому пути не Wine-префикс ($state); проверьте TFLEX_WINEPREFIX" ;;
esac

if [ "$state" = win64 ]; then
  if [ -f "$META/prefix.creating" ]; then
    fail "инициализация префикса не завершилась — повторите tflex17-install или tflex17-deps --prefix-only"
  elif [ -f "$META/prefix.ok" ]; then
    ok "создан: $(cat "$META/prefix.ok")"
  else
    warn "префикс создан не T-FLEX-Nix (нет $META/prefix.ok)"
  fi
  missing_steps=()
  for step in "${TFLEX_PRE_STEPS[@]}" "${TFLEX_POST_STEPS[@]}"; do
    tflex_step_done "$step" || missing_steps+=("$step")
  done
  if [ "${#missing_steps[@]}" -eq 0 ]; then
    ok "все компоненты поддержки установлены"
  else
    warn "не выполнены шаги: ${missing_steps[*]} (tflex17-deps --list)"
  fi
  if tflex_busy; then
    warn "сейчас идёт установка (блокировка $META/lock занята)"
  fi
  note "свободно на диске: $(df -h --output=avail -- "$PREFIX" | tail -n 1 | tr -d ' ')"
fi

section "T-FLEX CAD"
if [ "$state" = win64 ]; then
  if [ "$doctor_filter" = 1 ]; then
    if tflex_select_exe; then
      doctor_selected=1
      if [ -n "${TFLEX_PRODUCT_VERSION:-}" ]; then
        ok "найден: $TFLEX_EXE_FOUND — версия $TFLEX_PRODUCT_VERSION"
      else
        warn "найден: $TFLEX_EXE_FOUND — версия не определена (нет FileVersion и записи Uninstall); лаунчер не меняет устройство 3D"
      fi
    else
      fail "$TFLEX_SELECT_ERROR"
    fi
  else
    mapfile -t exes < <(tflex_find_exes)
    if [ "${#exes[@]}" -eq 0 ]; then
      fail "TFlexCad.exe не найден в Program Files префикса — tflex17-install «T-FLEX CAD 17.msi»"
    else
      for e in "${exes[@]}"; do
        # Версия — из метаданных (FileVersion, иначе запись Uninstall), а не
        # из имени каталога: по ней лаунчер выбирает устройство 3D.
        v=""
        if v="$(tflex_exe_version "$e")"; then :; else v=""; fi
        if [ -n "$v" ]; then
          ok "найден: $e — версия $v"
        else
          warn "найден: $e — версия не определена (нет FileVersion и записи Uninstall); лаунчер не меняет устройство 3D"
        fi
      done
    fi
  fi
  # Записи об установленных продуктах из реестра (Uninstall).
  # Сортировка по сырому имени, раскодирование — после, чтобы порядок не прыгал.
  while IFS= read -r reg_line; do
    [ -n "$reg_line" ] || continue
    note "реестр: $(tflex_unescape_reg "$reg_line")"
  done < <(awk '
    function flush() {
      if (uninstall && name ~ /T-FLEX/) printf "%s %s\n", name, ver
      name = ""; ver = ""
    }
    /^\[/ { flush(); uninstall = ($0 ~ /\\\\Uninstall\\\\/); next }
    /^"DisplayName"="/ { name = $0; sub(/^"DisplayName"="/, "", name); sub(/"$/, "", name) }
    /^"DisplayVersion"="/ { ver = $0; sub(/^"DisplayVersion"="/, "", ver); sub(/"$/, "", ver) }
    END { flush() }
  ' "$PREFIX/system.reg" | LC_ALL=C sort -u)
else
  note "пропущено: нет префикса"
fi

section "Графика"
note "сеанс: ${XDG_SESSION_TYPE:-неизвестно}; DISPLAY=${DISPLAY:-не задан}; WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-не задан}"
if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
  note "Hyprland: T-FLEX работает через XWayland; при дробном масштабе см. TFLEX_DPI и раздел «Масштаб XWayland» в docs/internals.md"
fi
if [ -z "${DISPLAY:-}" ]; then
  if [ -n "${WAYLAND_DISPLAY:-}" ]; then
    fail "DISPLAY не задан: XWayland не запущен или отключён в композиторе — Wine-окна T-FLEX работают через X11"
  else
    fail "DISPLAY не задан: нет графического сеанса"
  fi
elif xdpyinfo >/dev/null 2>&1; then
  ok "X-сервер $DISPLAY доступен"
else
  fail "X-сервер $DISPLAY недоступен"
fi
if [ -d /run/opengl-driver/lib ]; then
  ok "/run/opengl-driver есть (NixOS: hardware.graphics.enable)"
elif [ -e /etc/NIXOS ]; then
  warn "нет /run/opengl-driver: на NixOS включите hardware.graphics.enable (модуль programs.tflex17 включает сам)"
else
  note "вне NixOS каталога /run/opengl-driver нет: OpenGL берётся из системного Mesa"
fi
if [ -n "${DISPLAY:-}" ]; then
  if glx="$(glxinfo -B 2>/dev/null)"; then
    renderer="$(printf '%s\n' "$glx" | sed -n 's/^OpenGL renderer string: //p')"
    gl_version="$(printf '%s\n' "$glx" | sed -n 's/^OpenGL version string: //p')"
    case "$glx" in
      *"direct rendering: Yes"*) ok "OpenGL: $renderer ($gl_version)" ;;
      *) warn "OpenGL без прямого рендеринга: $renderer — 3D-окно T-FLEX будет медленным" ;;
    esac
    case "$renderer" in
      *llvmpipe* | *softpipe*) warn "программная отрисовка ($renderer): аппаратное ускорение не работает" ;;
    esac
  else
    fail "glxinfo не смог получить контекст OpenGL"
  fi
fi
if [ "${TFLEX_MESA_OVERRIDE:-0}" = 1 ]; then
  note "MESA_GL_VERSION_OVERRIDE при запуске: ${MESA_GL_VERSION_OVERRIDE:-3.2} (TFLEX_MESA_OVERRIDE=1, как в официальном скрипте)"
else
  note "MESA_GL_VERSION_OVERRIDE при запуске: ${MESA_GL_VERSION_OVERRIDE:-не задаётся}"
fi
if [ -n "${TFLEX_RENDER:-}" ]; then
  note "устройство 3D: TFLEX_RENDER=$TFLEX_RENDER (явное переопределение)"
else
  note "устройство 3D: TFLEX_RENDER не задан; по умолчанию для 18 — GL1, для 17 и неизвестной версии — keep (профиль не меняется)"
fi
# Настройка профиля — не проверка отрисовки: ActiveDevice говорит, какое
# устройство выбрано, но не подтверждает, что 3D-окна действительно
# рисуются. Фактический запуск разбирается в отдельном разделе ниже.
if [ "$state" = win64 ]; then
  found18=""
  scan18=0
  if [ "$doctor_filter" = 0 ]; then
    scan18=1
  elif [ "$doctor_selected" = 1 ] && [ "${TFLEX_PRODUCT_MAJOR:-}" = 18 ]; then
    scan18=1
  fi
  if [ "$scan18" = 1 ] && [ "$doctor_filter" = 0 ]; then
    for cfg in "$PREFIX"/drive_c/users/*/AppData/Local/'Top Systems'/*18/*/'Profiles/[Current]'/Configuration/configuration.xml; do
      tflex_doctor_report_cfg "$cfg" || continue
      found18=1
    done
  elif [ "$scan18" = 1 ]; then
    doc_profiles="$PREFIX/drive_c/users/${USER:-$(id -un)}/AppData/Local/Top Systems"
    while IFS= read -r doc_profile || [ -n "$doc_profile" ]; do
      [ -n "$doc_profile" ] || continue
      cfg="$doc_profiles/$doc_profile/Profiles/[Current]/Configuration/configuration.xml"
      tflex_doctor_report_cfg "$cfg" || continue
      found18=1
    done <<<"${TFLEX_PROFILE_KEY:-}"
  fi
  if [ "$scan18" = 1 ]; then
    [ -n "$found18" ] || note "настройка 3D T-FLEX CAD 18 ещё не создана: tflex17 для 18 задаст GL1 при первом запуске"
  fi
fi
dpi="${TFLEX_DPI:-$TFLEX_DEFAULT_DPI}"
note "DPI Wine: ${dpi:-как в префиксе}"
note "LC_CTYPE Wine: ${TFLEX_LC_CTYPE-ru_RU.UTF-8} (TFLEX_LC_CTYPE; ANSI-кодировка CP1251)"

# Чёрные выпадающие списки/подсказки — WPF-попапы, которые под Wine
# рисуются чёрными при аппаратном ускорении WPF. Это проверка настройки,
# а не отрисовки: попап нужно открыть в самой панели.
if [ "$state" = win64 ]; then
  case "${TFLEX_WPF_HW:-}" in
    1 | yes | on)
      note "WPF: TFLEX_WPF_HW=1 — аппаратное ускорение не отключается. Это настройка, не проверка попапов"
      ;;
    *)
      if tflex_doctor_wpf_disabled; then
        ok "WPF: настройка обнаружена (DisableHWAcceleration=1). Отрисовка попапов не проверялась"
      else
        warn "WPF: DisableHWAcceleration не равен 1 — возможны чёрные попапы; tflex17 выставит это один раз, если значение ещё не такое"
      fi
      ;;
  esac
  note "это настройка WPF, а не проверка отрисовки: откройте выпадающий список в панели"
fi

section "Фактический запуск (журналы T-FLEX)"
if [ "$state" = win64 ]; then
  # Журнал создаёт сам T-FLEX в AppData\Local\Temp префикса. Ошибка
  # инициализации GL3 — единственный надёжный признак того, что приложение
  # отрисовало через GL1; отсутствие ошибки не доказывает отрисовку.
  app_log=""
  if app_log="$(find "$PREFIX/drive_c/users" -type f -path '*/AppData/Local/Temp/tflexcad-*.log' -printf '%T@ %p\n' 2>/dev/null |
    LC_ALL=C sort -n | tail -n 1 | cut -d' ' -f2-)"; then :; else app_log=""; fi
  if [ -n "$app_log" ]; then
    note "последний журнал приложения: ${app_log##*/}"
    if grep -q "Can't load .*RenderDeviceGL3\|Can't initialize .*RenderDeviceGL3" "$app_log"; then
      note "в журнале RenderDeviceGL3 не инициализировался — T-FLEX отрисовал через GL1 (подтверждено журналом)"
    else
      note "ошибок инициализации GL3 в журнале нет; это не подтверждает, что все 3D-окна отрисовываются"
    fi
    note "журнал не проверяет второе 3D-окно и колесо мыши — после запуска tflex17 осмотрите оба окна"
  else
    note "журналов tflexcad-*.log нет: приложение ещё не запускалось в этом префиксе"
  fi
else
  note "пропущено: нет префикса"
fi

section "Решатель T-FLEX Анализ"
if [ "$state" = win64 ]; then
  solver_exes=()
  if [ "$doctor_filter" = 1 ] && [ "$doctor_selected" != 1 ]; then
    note "запрошенный T-FLEX CAD не найден — TFAnalysis.ini других продуктов не проверяется"
  elif [ "$doctor_filter" = 1 ]; then
    solver_exes=("$TFLEX_EXE_FOUND")
  else
    mapfile -t solver_exes < <(tflex_find_exes)
    if [ "${#solver_exes[@]}" -eq 0 ]; then
      note "T-FLEX CAD не найден — проверять нечего"
    fi
  fi
  for exe in "${solver_exes[@]}"; do
    prog="${exe%/*}"
    note "продукт: $(tflex_product_of "$exe")"
    if [ ! -f "$prog/FEMEngine.exe" ]; then
      note "FEMEngine.exe нет — модуль «Анализ» не установлен (или недоступен в этой редакции)"
      continue
    fi
    ok "есть FEMEngine.exe"
    ini="$prog/TFAnalysis.ini"
    if [ -f "$ini" ]; then
      ok "есть TFAnalysis.ini"
      solver_path="$(tr -d '\000' <"$ini" | tr -d '\r' | sed -n 's/^SolverPath=//p' | head -n 1)"
      case "$solver_path" in
        *FEMProxy.exe)
          if [ -f "$prog/FEMProxy.exe" ]; then
            ok "SolverPath указывает на FEMProxy.exe. Это настройка обхода портов, расчёт не проверялся"
          else
            fail "SolverPath указывает на FEMProxy.exe, но файла нет — расчёт не запустится"
          fi
          ;;
        "" | *FEMEngine.exe)
          if [ "${TFLEX_SOLVER:-proxy}" = native ]; then
            note "SolverPath не задан или указывает на FEMEngine.exe: TFLEX_SOLVER=native, обход портов выключен"
          else
            warn "SolverPath не задан или указывает на FEMEngine.exe: под Wine возможен сбой второго порта (см. docs/internals.md, FEMProxy.exe)"
          fi
          ;;
        *)
          warn "SolverPath=$solver_path: нестандартный путь решателя, проверьте вручную"
          ;;
      esac
    else
      warn "нет TFAnalysis.ini — настройки решателя ещё не созданы"
    fi
    for f in TFlexSolverClient.dll mkl_rt.2.dll mkl_rt.dll libmumps-dto.dll libmumps-zto.dll; do
      [ -f "$prog/$f" ] || note "нет $f (набор зависит от версии/редакции)"
    done
    if [ -f "$prog/FEMProxy.exe" ] && [ ! -f "$prog/FEMEngine.exe" ]; then
      warn "FEMProxy.exe есть, а FEMEngine.exe нет — обход не сможет запустить настоящий решатель"
    fi
  done
  note "наличие файлов и SolverPath — только настройка; рабочий расчёт проверяется пробной задачей"
else
  note "пропущено: нет префикса"
fi

section "Лицензирование"
note "учебной версии ключ не нужен; коммерческой и ознакомительной — ключ Sentinel HASP или Guardant"
if (exec 3<>/dev/tcp/127.0.0.1/1947) 2>/dev/null; then
  ok "Sentinel HASP License Manager отвечает на 127.0.0.1:1947 (http://localhost:1947)"
else
  note "Sentinel HASP License Manager на 127.0.0.1:1947 не отвечает (нужен для ключей HASP: services.tflex17-licensing.hasp)"
fi

section "Процессы и журналы"
if pgrep -u "$(id -u)" -x wineserver >/dev/null; then
  note "запущены wineserver: $(pgrep -u "$(id -u)" -x wineserver | tr '\n' ' ')"
else
  note "wineserver не запущен"
fi
if [ -d "$TFLEX_STATE/logs" ]; then
  mapfile -t logs < <(find "$TFLEX_STATE/logs" -maxdepth 1 -type f -name '*.log' | LC_ALL=C sort)
  if [ "${#logs[@]}" -gt 0 ]; then
    note "последний журнал команд: ${logs[${#logs[@]} - 1]}"
  fi
fi

printf '\n'
if [ "$errors" -gt 0 ]; then
  printf 'Найдено ошибок: %s\n' "$errors"
  exit 1
fi
printf 'Ошибок не найдено.\n'
