#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
stage=${1:?нужен каталог для теста}
bash "$root/scripts/build-fem-memory.sh" "$stage"
cc -Wall -Wextra -Werror -UNDEBUG "$root/tests/fem-reserve.c" -o "$stage/reserve"
"$stage/reserve"
cc -Wall -Wextra -Werror -x c -o "$stage/wine" - <<'C'
#include <unistd.h>
static volatile char data[16 * 1024 * 1024];
int main(void)
{
    for (unsigned i = 0; i < sizeof data; i += 4096)
        data[i] = 1;
    usleep(500000);
    return 0;
}
C
export TFLEX_FEM_LOG="$stage/memory.log"
# Не посылать уведомления на рабочий стол во время проверки.
export PATH="$stage:$PATH"
ln -s "$(type -P true)" "$stage/notify-send"
run_engine() {
  TFLEX_FEM_LIMITS="$1" LD_PRELOAD="$stage/fem-memory.so" "$stage/wine" "$2"
}
run_engine 1:2:1 TFlexCad.exe
[ ! -e "$TFLEX_FEM_LOG" ]
# Высокий порог предупреждения не должен вызывать уведомление на старте.
run_engine 1048575:1048576:1 FEMEngine.exe
if grep -q ' warning ' "$TFLEX_FEM_LOG"; then exit 1; fi
run_engine 4:128:1 'C:\Program Files\T-FLEX\FEMEngine.exe'
grep -q ' warning ' "$TFLEX_FEM_LOG"
if grep -q ' limit ' "$TFLEX_FEM_LOG"; then exit 1; fi
rc=0
run_engine 4:8:1 FEMEngine.exe || rc=$?
[ "$rc" = 137 ]
# Сигнал и запись причины выполняются в отдельном процессе.
for ((i = 0; i < 50; i++)); do
  if grep -q ' limit ' "$TFLEX_FEM_LOG"; then break; fi
  sleep .02
done
grep -q ' limit ' "$TFLEX_FEM_LOG"
echo "ok   fem-memory"
