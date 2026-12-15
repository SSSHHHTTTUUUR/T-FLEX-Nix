#!/usr/bin/env bash
# Установка прокси TFMesh.dll (загрузчик TFAnalysisUI.dll) в T-FLEX CAD 18.
# Оригинал переименовывается в TFMesh_real.dll; sha256 фиксируется в
# tfa-ui-proxy.state. Откат — disable.sh.
set -euo pipefail
cd -- "$(dirname -- "$0")"

script_dir="$PWD"
proxy="${TFLEX_PROXY_DLL:-$script_dir/build/TFMesh.dll}"
data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
prefix="${TFLEX_WINEPREFIX:-}"
if [ -z "$prefix" ]; then
  for candidate in "$data_home/tflex17/prefix" \
    "$(getent passwd "$(id -un)" | cut -d: -f6)/.local/share/tflex17/prefix"; do
    if [ -f "$candidate/system.reg" ]; then prefix="$candidate"; break; fi
  done
  [ -n "$prefix" ] || prefix="$data_home/tflex17/prefix"
fi

die() { echo "ошибка: $*" >&2; exit 1; }

resolve_prog_dir() {
  if [ -n "${TFLEX_PROGRAM_DIR:-}" ]; then
    printf '%s' "$TFLEX_PROGRAM_DIR"
    return
  fi
  local -a dirs=()
  local f
  while IFS= read -r -d '' f; do
    dirs+=("$(dirname -- "$f")")
  done < <(find "$prefix/drive_c/Program Files" -type f -path '*T-FLEX CAD*18*/Program/TFMesh.dll' -print0 2>/dev/null)
  if ((${#dirs[@]} == 1)); then
    printf '%s' "${dirs[0]}"
    return
  fi
  if ((${#dirs[@]} == 0)); then
    die "не найден T-FLEX CAD 18: $prefix/drive_c/Program Files/*T-FLEX CAD*18*/Program/TFMesh.dll"
  fi
  printf 'несколько установок T-FLEX CAD 18, задайте TFLEX_PROGRAM_DIR:\n' >&2
  printf '  %s\n' "${dirs[@]}" >&2
  exit 1
}

check_not_running() {
  local pid
  for pid in $(pgrep -x TFlexCad.exe 2>/dev/null || true); do
    if [ -r "/proc/$pid/environ" ] &&
      grep -Fqx "WINEPREFIX=$prefix" <(tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null); then
      die "T-FLEX CAD уже запущен (PID $pid). Закройте его и повторите установку."
    fi
  done
}

prog_dir="$(resolve_prog_dir)"
[ -d "$prog_dir" ] || die "нет каталога: $prog_dir"
[ -f "$prog_dir/TFlexCad.exe" ] || die "нет TFlexCad.exe в $prog_dir"
[ -f "$proxy" ] || die "нет собранного прокси: $proxy (сначала ./build.sh)"
[ -f "$prog_dir/TFMesh.dll" ] || die "нет TFMesh.dll в $prog_dir"
check_not_running

state="$prog_dir/tfa-ui-proxy.state"
real="$prog_dir/TFMesh_real.dll"
proxy_sha="$(sha256sum -- "$proxy" | cut -d' ' -f1)"
cur_sha="$(sha256sum -- "$prog_dir/TFMesh.dll" | cut -d' ' -f1)"

already=0
if [ -f "$real" ]; then
  [ -f "$state" ] || die "TFMesh_real.dll уже есть, но нет $state — состояние неизвестно, разберитесь вручную"
  # shellcheck disable=SC1090
  . "$state"
  [ "${original_sha256:-}" = "$(sha256sum -- "$real" | cut -d' ' -f1)" ] ||
    die "TFMesh_real.dll не совпадает с сохранённым оригиналом ($state)"
  [ "${proxy_sha256:-}" = "$cur_sha" ] ||
    die "TFMesh.dll изменён не нашим прокси ($state); установка остановлена"
  already=1
else
  # Свежая установка: проверяем, что TFMesh.dll — настоящий плагин T-FLEX 18.
  [ "$cur_sha" != "$proxy_sha" ] || die "TFMesh.dll уже является этим прокси, а TFMesh_real.dll нет — состояние неизвестно"
  [ "$(stat -c %s -- "$prog_dir/TFMesh.dll")" -gt 100000 ] || die "TFMesh.dll подозрительно мал"
  objdump -p "$prog_dir/TFMesh.dll" | grep -q 'DLL Name: TFlexKernel.dll' ||
    die "TFMesh.dll не похож на плагин T-FLEX (нет импорта TFlexKernel.dll)"
  objdump -p "$prog_dir/TFMesh.dll" | grep -q 'SimmetrixMeshGenerateCallback' ||
    die "у TFMesh.dll нет ожидаемого экспорта SimmetrixMeshGenerateCallback"
fi

restore_fresh() {
  if [ "$already" = 0 ] && [ -f "$real" ]; then
    rm -f -- "$prog_dir/TFMesh.dll" "$prog_dir/.TFMesh.dll.tmp"
    mv -- "$real" "$prog_dir/TFMesh.dll"
    echo "установка не удалась, оригинал возвращён" >&2
  fi
}
trap restore_fresh EXIT

if [ "$already" = 0 ]; then
  original_sha="$cur_sha"
  mv -- "$prog_dir/TFMesh.dll" "$real"
else
  original_sha="${original_sha256:-}"
fi

cp -- "$proxy" "$prog_dir/.TFMesh.dll.tmp"
mv -- "$prog_dir/.TFMesh.dll.tmp" "$prog_dir/TFMesh.dll"
[ "$(sha256sum -- "$prog_dir/TFMesh.dll" | cut -d' ' -f1)" = "$proxy_sha" ] ||
  die "sha256 установленного прокси не совпал"

{
  printf 'version=1\n'
  printf 'installed=%q\n' "$(date -Iseconds)"
  printf 'program_dir=%q\n' "$prog_dir"
  printf 'original=%q\n' "TFMesh_real.dll"
  printf 'original_sha256=%q\n' "$original_sha"
  printf 'proxy_sha256=%q\n' "$proxy_sha"
} >"$state"

cat >"$prog_dir/TFMesh.proxy.readme.txt" <<EOF
TFMesh.dll — прокси: загружает TFMesh_real.dll и TFAnalysisUI.dll
(UI экспресс-анализа T-FLEX CAD 18). Оригинал: TFMesh_real.dll.
Установка: $(date -Iseconds), sha256 прокси: $proxy_sha
Быстрый откат: $script_dir/disable.sh
Вручную: удалить TFMesh.dll и переименовать TFMesh_real.dll в TFMesh.dll.
EOF

trap - EXIT
echo "прокси установлен в: $prog_dir"
echo "оригинал: $real (sha256 $original_sha)"
echo "прокси:   $prog_dir/TFMesh.dll (sha256 $proxy_sha)"
echo "откат:    $script_dir/disable.sh"
