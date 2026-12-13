# Запуск T-FLEX CAD (tflex, tflex17 и tflex18 — одно тело) [файл.grb …]
#
# Повторяет официальный start-t-flex-cad-17.sh (Prerequisites_T-FLEX_Linux.zip),
# но без зашитых путей: префикс — TFLEX_WINEPREFIX, программа ищется в нём.

tflex_usage() {
  cat <<EOF
Использование: $TFLEX_CMD [--version 17|18] [--edition student|commercial] [--] [ФАЙЛ…]

Запускает T-FLEX CAD из Wine-префикса. Файлы (.grb и др.) открываются
через зарегистрированный тип документа T-FLEX, если его команда указывает
на выбранный exe. Если команда указывает на другой exe, файл передаётся
выбранной программе напрямую.

--version — старшая версия продукта T-FLEX CAD (17 или 18), а не версия
пакета 0.1.0. --edition — student или commercial. Пустая редакция значит
единственную установленную редакцию этого мажора, а не первую в списке.
Команды tflex и tflex17 без версии запрашивают 17; tflex18 запрашивает 18.
Нет запрошенной пары — другая версия и редакция не запускаются.

Переменные окружения:
  TFLEX_WINEPREFIX        префикс (по умолчанию ~/.local/share/tflex17/prefix)
  TFLEX_VERSION           17 или 18; с флагом и именем команды не должна расходиться
  TFLEX_EDITION           student или commercial, если не задан --edition
  TFLEX_EXE               явный путь к TFlexCad.exe; не отменяет пин версии
  TFLEX_DPI               DPI интерфейса Wine (48–480), например 144 = 150 %
  TFLEX_VIRTUAL_DESKTOP   запуск в виртуальном рабочем столе Wine, например 1920x1080
  TFLEX_MESA_OVERRIDE     1 — задать MESA_GL_VERSION_OVERRIDE=3.2, как официальный скрипт
  TFLEX_RENDER            устройство 3D: gl1 (по умолчанию для 18), gl3,
                          threads — GL3 с витками резьбы,
                          keep — не менять (по умолчанию для 17)
  TFLEX_WPF_HW            1 — не отключать аппаратное ускорение WPF
                          (по умолчанию 0: DisableHWAcceleration=1, только
                          если в префиксе ещё не так)
  TFLEX_SOLVER            proxy (по умолчанию) — FEMProxy.exe в SolverPath;
                          native — убрать обход и звать FEMEngine.exe
  TFLEX_FEM_LIMITS        предупреждение:остановка:резерв в МиБ (3072:4096:2048), off — отключить
  TFLEX_FEM_RESERVE       auto — учитывать swap-файл в scope, strict — только ОЗУ
  TFLEX_FEMPROXY          путь к собранному FEMProxy.exe
  TFLEX_EXIT_WATCH        0 — отключить завершение зависшего CAD после закрытия окна
  TFLEX_NEW_INSTANCE      1 — разрешить повторный запуск без файла
  TFLEX_SCOPE             auto (по умолчанию), on или off — изоляция в systemd
  TFLEX_WINEDEBUG         значение WINEDEBUG (по умолчанию fixme-all)
EOF
}

# Входим в scope до первого wine (включая wine reg и wine start).
# Повторный запуск скрипта сохраняет исходные аргументы и каталог.
if [ "${TFLEX_IN_SCOPE:-0}" != 1 ] && [ "${1:-}" != --help ] && [ "${1:-}" != -h ]; then
  case "${TFLEX_SCOPE:-auto}" in
    auto | on | off) ;;
    *) tflex_die_gui "TFLEX_SCOPE: auto, on или off" ;;
  esac
  if [ "${TFLEX_SCOPE:-auto}" = on ] ||
    { [ "${TFLEX_SCOPE:-auto}" = auto ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] &&
      command -v systemd-run >/dev/null && systemctl --user show -p Version >/dev/null 2>&1 &&
      systemd-run --help | grep -q -- '--expand-environment='; }; then
    exec systemd-run --user --scope --quiet --collect --expand-environment=no \
      --slice=app-tflex.slice -p MemoryHigh=5G -p MemoryMax=7G -- \
      env TFLEX_IN_SCOPE=1 "$0" "$@"
  fi
fi
unset TFLEX_IN_SCOPE

tflex_parse_product_args "$@"
if [ "${#TFLEX_CAD_ARGS[@]}" -eq 0 ]; then
  set --
else
  set -- "${TFLEX_CAD_ARGS[@]}"
fi

tflex_init

state="$(tflex_prefix_state)"
if [ "$state" != win64 ]; then
  tflex_die_gui "T-FLEX CAD 17 не установлен: нет готового Wine-префикса «$PREFIX» (состояние: $state). Установите программу: tflex17-install «/путь/к/T-FLEX CAD 17.msi»"
fi
if tflex_busy; then
  tflex_die_gui "В префиксе «$PREFIX» идёт установка (tflex17-install или tflex17-deps). Дождитесь её завершения."
fi
if ! tflex_select_exe; then
  tflex_die_gui "$TFLEX_SELECT_ERROR"
fi
exe="$TFLEX_EXE_FOUND"
instance="${TFLEX_INSTANCE_CHECK:-$TFLEX_DATA/tflex17/lib/cad-instance.py}"
# Открытие документа через ProgID может переиспользовать текущее окно.
if [ "$#" = 0 ] && [ "${TFLEX_NEW_INSTANCE:-0}" != 1 ]; then
  mapfile -t cad_pids < <(pgrep -u "$UID" -ix 'TFlexCad[.]exe')
  if (( ${#cad_pids[@]} )) && [ -f "$instance" ] && command -v python3 >/dev/null; then
    python3 -I "$instance" "$exe" "${cad_pids[@]}" || exit 1
  fi
fi
major="${TFLEX_PRODUCT_MAJOR:-}"
if [ -z "$major" ]; then
  tflex_warn "не удалось определить версию «$exe» (нет FileVersion и записи Uninstall) — устройство 3D не меняется; его можно выбрать явно: TFLEX_RENDER=gl1|gl3|threads|keep"
fi

# Официальный скрипт запуска задаёт MESA_GL_VERSION_OVERRIDE=3.2, но с
# современным Mesa (проверено на 26.1, radeonsi) при этом значении
# RenderDeviceGL3 не инициализируется — в журнале T-FLEX «Can't initialize
# RenderDeviceGL3». Поэтому только по запросу.
if [ "${TFLEX_MESA_OVERRIDE:-0}" = 1 ]; then
  export MESA_GL_VERSION_OVERRIDE="${MESA_GL_VERSION_OVERRIDE:-3.2}"
  export MESA_GLSL_VERSION_OVERRIDE="${MESA_GLSL_VERSION_OVERRIDE:-330}"
fi

# Шейдеры RenderDeviceGL3 (устройство 3D по умолчанию в T-FLEX CAD 17)
# объявлены как «#version 460», то есть core-профиль, но вызывают
# texture2D(), которой в нём нет. Драйверы Windows это прощают, Mesa — нет
# («no function with name 'texture2D'»): не компилируются шейдер вывода
# кадра и шейдер материалов, и 3D-окно остаётся залитым синим. Параметр
# driconf force_compat_shaders (переменная окружения с тем же именем)
# компилирует шейдеры в compatibility-профиле, где texture2D есть. На
# драйверы не из Mesa не влияет.
export force_compat_shaders="${force_compat_shaders:-true}"

# Профиль — только ключ, чей SetupDirectory покрывает выбранный exe.
# Нет ключа — не создаём configuration.xml и не пишем в чужой продукт.
product_keys=()
if [ -z "${TFLEX_PROFILE_KEY:-}" ]; then
  tflex_warn "нет ключа продукта для «$exe» (SetupDirectory) — настройки профиля не меняются"
else
  while IFS= read -r profile || [ -n "$profile" ]; do
    [ -n "$profile" ] || continue
    product_keys+=("$profile")
  done <<<"$TFLEX_PROFILE_KEY"
fi

# Устройство отрисовки 3D: RenderDeviceGL3 или RenderDeviceGL1. Задаётся
# атрибутом ActiveDevice (0 — GL1, 1 — GL3) в configuration.xml профиля.
# В режиме threads включаем GL3 и задаём ShowThreads="false" в профиле.
# На учебной 18.0.60.0 при true пропадают витки M4 и вариант шейдера THREAD.
# Нет файла (первый запуск) — создаётся минимальный, остальные настройки
# T-FLEX дополнит сам; запись атомарная, уже верное значение не
# переписывается.
#
# Версия 18 (проверено 18.0.60.0, Wine 11.23, Mesa 26.2, radeonsi):
# RenderDeviceGL3 под Wine рисует только первое 3D-окно — второй и
# последующие документы с 3D-видом остаются чёрными, а колесо мыши не
# доходит до 3D-окна, поэтому не работает масштаб. GL1 рисует все окна и
# принимает колесо. Поэтому для 18 по умолчанию GL1; для 17 — keep
# (профиль не меняется, прежнее поведение). TFLEX_RENDER=gl1|gl3|threads|keep
# переопределяет выбор версии.
render="${TFLEX_RENDER:-$(tflex_render_default "$major")}"
case "$render" in
  gl1) device=0 ;;
  gl3 | threads) device=1 ;;
  keep) device="" ;;
  *) tflex_die_gui "TFLEX_RENDER: gl1, gl3, threads или keep, сейчас «$render»" ;;
esac
if [ -n "$device" ]; then
  profiles="$PREFIX/drive_c/users/${USER:-$(id -un)}/AppData/Local/Top Systems"
  for profile in "${product_keys[@]}"; do
    cfg="$profiles/$profile/Profiles/[Current]/Configuration/configuration.xml"
    if [ ! -f "$cfg" ]; then
      if ! tflex_config_create "$cfg" "$device" "$render"; then
        tflex_warn "не удалось создать «$cfg»"
      fi
    else
      rc=0
      tflex_config_set_device "$cfg" "$device" "$render" || rc=$?
      case "$rc" in
        0) ;;
        2) tflex_warn "в «$cfg» нет RenderOptions/ActiveDevice — устройство 3D не изменено" ;;
        *) tflex_warn "не удалось изменить «$cfg»" ;;
      esac
    fi
  done
fi

# Отключение многопроцессного импорта 3D-моделей — тоже из официального
# скрипта (там ключ зашит как «T-FLEX CAD 3D 17\Rus»).
for profile in "${product_keys[@]}"; do
  options_key="HKEY_CURRENT_USER\\Software\\Top Systems\\${profile//\//\\}\\Profiles\\[Current]\\Options"
  if ! wine reg add "$options_key" /v USED_COMMON_3D_IMPORT_MULTIPROCESS /t REG_DWORD /d 0 /f >/dev/null; then
    tflex_warn "не удалось записать USED_COMMON_3D_IMPORT_MULTIPROCESS в реестр ($profile)"
  fi
done

# Масштаб интерфейса. Под XWayland с отключённым масштабированием
# композитора (Hyprland: xwayland:force_zero_scaling) это единственный
# способ сделать окна Wine крупнее без размытия.
dpi="${TFLEX_DPI:-$TFLEX_DEFAULT_DPI}"
if [ -n "$dpi" ]; then
  case "$dpi" in
    *[!0-9]*) tflex_die_gui "TFLEX_DPI должен быть числом от 48 до 480, сейчас «$dpi»" ;;
  esac
  if [ "$dpi" -lt 48 ] || [ "$dpi" -gt 480 ]; then
    tflex_die_gui "TFLEX_DPI должен быть числом от 48 до 480, сейчас «$dpi»"
  fi
  if ! wine reg add 'HKEY_CURRENT_USER\Control Panel\Desktop' /v LogPixels /t REG_DWORD /d "$dpi" /f >/dev/null; then
    tflex_warn "не удалось задать DPI $dpi"
  fi
fi

# Чёрные WPF-попапы (выпадающие списки, подсказки) в панелях T-FLEX —
# следствие аппаратного ускорения WPF через wined3d/d3d9. Отключаем только
# WPF-ускорение в префиксе и только если значение ещё не такое; 3D-вид
# использует OpenGL и не затрагивается. TFLEX_WPF_HW=1 снимает обход.
# Проверено на 18.0.60.0 / Wine 11.23.
tflex_wpf_configure

# Решатель T-FLEX Анализ под Wine не успевает открыть второй порт, пока
# клиент уже к нему подключается (bind → STATUS_ACCESS_DENIED). FEMProxy.exe
# слушает оба порта сразу и пересылает байты настоящему FEMEngine.exe.
# TFLEX_SOLVER=native возвращает прямой запуск. Нет FEMEngine.exe — пропуск.
tflex_analysis_configure "$exe" ||
  tflex_warn "обход решателя не применён, запуск продолжается"

# Пути документов снимаем до cd в каталог exe. Иначе относительный чертёж
# ищется уже в Program, ветка ProgID не выполняется, а файл уходит сырым именем.
files=()
for arg in "$@"; do
  if [ -f "$arg" ]; then
    files+=("$(realpath -- "$arg")")
  else
    files=()
    break
  fi
done

cd -- "${exe%/*}" || tflex_die_gui "нет доступа к каталогу «${exe%/*}»"

# В 17 включаем только ограничение буферов. Вывод кадра меняем только в 18.
unset TFLEX_GL3_LIMIT_ONLY
if { [ "$major" = 18 ] && [ "$render" = threads ]; } ||
  { [ "$major" = 17 ] && [ "$render" != gl1 ]; }; then
  egl_dir="${TFLEX_GL3_DIR:-${TFLEX_GL3_DIR_DEFAULT:-$TFLEX_DATA/tflex17/lib/gl3}}"
  if [[ "$egl_dir" = /* && "$egl_dir" != *:* && -f "$egl_dir/libEGL.so.1" ]]; then
    if [ "$major" = 17 ]; then
      export TFLEX_GL3_LIMIT_ONLY=1
    fi
    export LD_LIBRARY_PATH="$egl_dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  elif [ "$major" = 18 ]; then
    tflex_warn "нет поддержки обновления кадра GL3 в «$egl_dir» — вращение в режиме threads может не работать"
  fi
fi

# Защита наследуется и при запуске через ProgID. Включается внутри Wine
# только для FEMEngine.exe, в том числе при TFLEX_SOLVER=native.
if [[ "$major" = 17 || "$major" = 18 ]] && [ -f FEMEngine.exe ] && [ "${TFLEX_FEM_LIMITS:-}" != off ]; then
  if [ -z "${TFLEX_FEM_RESERVE:-}" ]; then
    if [ -n "${TFLEX_FEM_LIMITS:-}" ]; then
      export TFLEX_FEM_RESERVE=strict
    else
      export TFLEX_FEM_RESERVE=auto
    fi
  fi
  case "$TFLEX_FEM_RESERVE" in
    auto | strict) ;;
    *) tflex_die_gui "TFLEX_FEM_RESERVE: auto или strict" ;;
  esac
  export TFLEX_FEM_LIMITS="${TFLEX_FEM_LIMITS:-3072:4096:2048}"
  if [[ ! "$TFLEX_FEM_LIMITS" =~ ^([1-9][0-9]{0,6}):([1-9][0-9]{0,6}):([1-9][0-9]{0,6})$ ]] ||
    (( BASH_REMATCH[1] >= BASH_REMATCH[2] || BASH_REMATCH[2] > 1048576 || BASH_REMATCH[3] > 1048576 )); then
    tflex_die_gui "TFLEX_FEM_LIMITS: укажите предупреждение:остановка:резерв в МиБ (например 3072:4096:2048) или off"
  fi
  guard="${TFLEX_FEM_GUARD:-${TFLEX_FEM_GUARD_DEFAULT:-$TFLEX_DATA/tflex17/lib/fem-memory.so}}"
  if [[ "$guard" = /* && ! "$guard" =~ [[:space:]:] && -r "$guard" && -f "$guard" ]]; then
    mkdir -p -- "$TFLEX_STATE/logs"
    export TFLEX_FEM_LOG="$TFLEX_STATE/logs/fem-memory-$major.log"
    export LD_PRELOAD="$guard${LD_PRELOAD:+:$LD_PRELOAD}"
  else
    tflex_warn "защита памяти FEM недоступна: $guard"
  fi
fi

# Метка отделяет новый CAD от уже работающих программ того же префикса.
# Наблюдатель не нужен без X11 или внутри виртуального рабочего стола.
if [ "${TFLEX_EXIT_WATCH:-1}" = 1 ] && [ -n "${DISPLAY:-}" ] &&
  [ -z "${TFLEX_VIRTUAL_DESKTOP:-}" ] && [ -f "$instance" ] &&
  command -v python3 >/dev/null && command -v xprop >/dev/null &&
  xprop -root _NET_CLIENT_LIST 2>/dev/null | grep -q 'window id #'; then
  export TFLEX_LAUNCH_ID="$$-$RANDOM-$RANDOM"
  mkdir -p -- "$TFLEX_STATE/logs"
  env -u LD_PRELOAD -u LD_LIBRARY_PATH python3 -I "$instance" "$exe" --watch \
    </dev/null >>"$TFLEX_STATE/logs/cad-exit-$major.log" 2>&1 &
fi

# ProgIDOpen только если команда TFLEX.Document указывает на выбранный exe.
# Чужой exe или неразобранное значение — прямой аргумент этой программы.
# Нет команды — сначала ProgID, при ошибке прямой запуск.

if [ "$#" -gt 0 ] && [ "${#files[@]}" -eq "$#" ]; then
  winfiles=()
  for f in "${files[@]}"; do
    winfiles+=("$(tflex_winpath "$f")")
  done
  progid_rc=0
  progid_exe=$(tflex_progid_exe) || progid_rc=$?
  if [ "$progid_rc" = 0 ] && tflex_paths_equal "$progid_exe" "$exe"; then
    opened=1
    for w in "${winfiles[@]}"; do
      if ! wine start /ProgIDOpen TFLEX.Document "$w"; then
        opened=0
        break
      fi
    done
    if [ "$opened" = 1 ]; then
      exit 0
    fi
    tflex_warn "тип документа TFLEX.Document не зарегистрирован — передаю файлы TFlexCad.exe напрямую"
    set -- "${winfiles[@]}"
  elif [ "$progid_rc" = 0 ]; then
    tflex_warn "команда TFLEX.Document указывает на «$progid_exe», а не на выбранный exe — передаю файлы напрямую"
    set -- "${winfiles[@]}"
  elif [ "$progid_rc" = 2 ]; then
    tflex_warn "команда TFLEX.Document не разобрана — передаю файлы TFlexCad.exe напрямую"
    set -- "${winfiles[@]}"
  else
    opened=1
    for w in "${winfiles[@]}"; do
      if ! wine start /ProgIDOpen TFLEX.Document "$w"; then
        opened=0
        break
      fi
    done
    if [ "$opened" = 1 ]; then
      exit 0
    fi
    tflex_warn "тип документа TFLEX.Document не зарегистрирован — передаю файлы TFlexCad.exe напрямую"
    set -- "${winfiles[@]}"
  fi
fi

if [ -n "${TFLEX_VIRTUAL_DESKTOP:-}" ]; then
  if ! [[ "$TFLEX_VIRTUAL_DESKTOP" =~ ^[1-9][0-9]*x[1-9][0-9]*$ ]]; then
    tflex_die_gui "TFLEX_VIRTUAL_DESKTOP задаётся как ШИРИНАxВЫСОТА, например 1920x1080"
  fi
  # explorer запускает программу по Windows-пути.
  exec wine explorer "/desktop=TFLEX17,$TFLEX_VIRTUAL_DESKTOP" "$(tflex_winpath "$exe")" "$@"
fi
exec wine "$exe" "$@"
