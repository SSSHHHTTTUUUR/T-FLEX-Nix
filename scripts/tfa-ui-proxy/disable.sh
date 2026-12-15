#!/usr/bin/env bash
# Откат прокси TFMesh.dll: удаляет прокси и возвращает TFMesh_real.dll на
# место TFMesh.dll с проверкой sha256 из tfa-ui-proxy.state.
set -euo pipefail
cd -- "$(dirname -- "$0")"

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
    die "не найден T-FLEX CAD 18 в $prefix"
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
      die "T-FLEX CAD уже запущен (PID $pid). Закройте его и повторите откат."
    fi
  done
}

prog_dir="$(resolve_prog_dir)"
state="$prog_dir/tfa-ui-proxy.state"
real="$prog_dir/TFMesh_real.dll"
dll="$prog_dir/TFMesh.dll"

[ -f "$real" ] || die "нет $real — прокси не установлен или оригинал уже возвращён"
check_not_running

if [ -f "$state" ]; then
  # shellcheck disable=SC1090
  . "$state"
  current_sha="$(sha256sum -- "$dll" | cut -d' ' -f1)"
  if [ -n "${proxy_sha256:-}" ] && [ "$current_sha" != "$proxy_sha256" ]; then
    die "TFMesh.dll изменён (sha256 $current_sha != $proxy_sha256); откат остановлен"
  fi
  expected="${original_sha256:-}"
else
  expected=""
  echo "предупреждение: нет $state, откатываю без сверки оригинала" >&2
fi

rm -f -- "$dll"
mv -- "$real" "$dll"

if [ -n "$expected" ]; then
  got="$(sha256sum -- "$dll" | cut -d' ' -f1)"
  if [ "$got" != "$expected" ]; then
    echo "ошибка: sha256 восстановленного TFMesh.dll ($got) не совпал с сохранённым ($expected)" >&2
    exit 1
  fi
fi

rm -f -- "$state" "$prog_dir/TFMesh.proxy.readme.txt"
echo "откат выполнен: $dll"
sha256sum -- "$dll"
