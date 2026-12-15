# Устройство T-FLEX-Nix под Wine

Устройство Wine-префикса, обходов графики и решателя, памяти и
жизненного цикла процессов, а также ручная проверка на настоящем
дистрибутиве. Быстрый старт — в [README](../README.md), справочник
опций, команд и переменных — в [reference](reference.md).

## Инициализация префикса

1. Проверяются файлы и префикс до любых изменений.
2. Создаётся 64-битный префикс без Wine Mono.
3. Компоненты поддержки:

   | Шаг | Содержимое |
   | --- | --- |
   | `winetricks` | `dotnet48`, `vcrun2019`, `d3dcompiler_47`, `fontsmooth=rgb` |
   | `tahoma` | Tahoma с полужирным начертанием; без сети шаг пропускается |
   | `vcredist` | `vc_redist.x86.exe`, `vc_redist.x64.exe` |
   | `accessdb` | Microsoft Access Database Engine 2007 |
   | `tsc2` | TechSmith Screen Codec 2 |
   | `hasp-driver-reg` | `fake_hasp.reg` |

4. Официальный установщик T-FLEX.
5. После каждой установки — `system-files` (ADO/OLE DB) и `ado-reg`.
6. Из `TFlexCad.exe` извлекается иконка.

Выполненные шаги повторный запуск пропускает. Существующий префикс не
пересоздаётся. `--reset-prefix` переименовывает его в `prefix.bak-*`.
Чужой, 32-битный или повреждённый префикс даёт ошибку. Вторая установка
в тот же префикс блокируется.

## Графика и интерфейс

Лаунчер запускает CAD из его каталога и пишет
`USED_COMMON_3D_IMPORT_MULTIPROCESS=0`. Файл открывается через
`TFLEX.Document`, только если команда этого типа указывает на выбранный
exe. Иначе путь передаётся аргументом.

### Режимы 3D и обёртка EGL

`threads` пишет в профиль `ActiveDevice="1"` и `ShowThreads="false"`.
Документ лаунчер не меняет. Резьба применяется к новому сеансу. Обёртка
EGL на время вывода кадра включает буфер цвета и ограничивает
`GL_MAX_UNIFORM_BLOCK_SIZE` 64 КиБ: без этого GL3 в CAD 18 может застыть
после первого кадра, а второе окно — остаться чёрным. Для CAD 17 в
`threads`, `gl3` и `keep` действует только ограничение размера блока.

### Параметры Mesa и шрифты

- `force_compat_shaders=true`. Шейдеры T-FLEX объявлены как `#version 460`,
  но вызывают `texture2D()`. Без параметра Mesa оставляет 3D-окно синим.
  `TFLEX_MESA_OVERRIDE=1` задаёт `MESA_GL_VERSION_OVERRIDE=3.2`, как
  официальный скрипт; с современным Mesa это ломает GL3.
- `LC_CTYPE=ru_RU.UTF-8`. Иначе Wine берёт CP1252, и часть надписей
  становится кракозябрами. После смены локали завершите процессы префикса:
  `tflex17-wine wineserver -k`.
- Полужирная кириллица: `tflex17-deps --only tahoma`.

### WPF и ярлыки Wine

- WPF-попапы (чёрный прямоугольник вместо списка или подсказки) лаунчер
  обходит записью `HKCU\Software\Microsoft\Avalon.Graphics` /
  `DisableHWAcceleration=1`. 3D-вид на OpenGL это не затрагивает.
  `TFLEX_WPF_HW=1` удаляет значение.
- Ярлыки Wine (winemenubuilder) отключены.

### Масштаб XWayland

При дробном масштабе Wayland отключите масштабирование XWayland и задайте
DPI Wine: `programs.tflex17.dpi = 144` или `TFLEX_DPI=144`. В Hyprland это
`xwayland:force_zero_scaling = true`. Скрипты конфиг композитора не меняют.
Виртуальный стол: `TFLEX_VIRTUAL_DESKTOP=1920x1080 tflex17`.

В сеансе XRDP отключите XRandR:

```sh
tflex17-wine reg add 'HKCU\Software\Wine\X11 Driver' /v UseXRandR /d N /f
```

## Решатель T-FLEX Анализ

Под Wine `FEMEngine.exe` печатает оба порта, принимает read-соединение и
только потом делает `bind` write-порта. Этот `bind` завершается
`STATUS_ACCESS_DENIED` (`0xc0000022`), клиент повторно не подключается,
CAD показывает «Ошибка установки соединения с Решателем». `FEMEngine.exe`
не изменяется.

По умолчанию `TFLEX_SOLVER=proxy`. Лаунчер копирует `FEMProxy.exe` рядом
с `FEMEngine.exe` и пишет `SolverPath` в `TFAnalysis.ini`. Прокси слушает
оба порта клиента на `127.0.0.1` и подключается к write-порту решателя
после LISTEN. Лицензию и числа он не меняет. Откат:
`TFLEX_SOLVER=native` или файл `TFAnalysis.ini.bak-tflex`.
Свой прокси: `TFLEX_FEMPROXY=/путь/FEMProxy.exe`.

Журналы: `%TEMP%\fem-proxy.log`, `%TEMP%\fem-real.log`. Самопроверка:
`wine FEMProxy.exe --self-test`. Пакет Nix собирает прокси сам. Без него:

```sh
scripts/build-femproxy.sh ~/.local/share/tflex17/lib/FEMProxy.exe
```

## Интерфейс экспресс-анализа в CAD 18

T-FLEX CAD 18 не загружает `TFAnalysisUI.dll` — интерфейс
экспресс-анализа. Кнопка «Сетка» на ленте ничего не открывает. Каталог
`scripts/tfa-ui-proxy/` содержит прокси для `TFMesh.dll`: оригинальный
`TFMesh.dll` сохраняется рядом как `TFMesh_real.dll` и не патчится, прокси
загружает его синхронно, а `TFAnalysisUI.dll` — в главном GUI-потоке после
появления окна CAD.

Флейк и `install-fedora.sh` прокси не собирают и не устанавливают; он
применяется вручную к установленному CAD 18. Сборка, установка и откат:
`scripts/tfa-ui-proxy/build.sh`, `scripts/tfa-ui-proxy/enable.sh` и
`scripts/tfa-ui-proxy/disable.sh`, подробности —
[`scripts/tfa-ui-proxy/README.md`](../scripts/tfa-ui-proxy/README.md).

## Память и жизненный цикл процессов

### Повторный запуск и завершение

Повторный запуск без файла не стартует, если тот же пользователь уже
держит этот exe в этом префиксе. Второй экземпляр: `TFLEX_NEW_INSTANCE=1`.
Открытие через ProgID проверку пропускает. Из меню лаунчер может
предложить завершить процесс без окон и без открытых файлов проекта
(Zenity, pidfd, `xprop`). Несохранённые данные в памяти проверка не видит.

Если главное окно пропало, а процесс остался, наблюдатель посылает ему
SIGTERM. Отключить наблюдение: `TFLEX_EXIT_WATCH=0`. В виртуальном столе
Wine наблюдение выключено. Журнал:
`~/.local/state/tflex17/logs/cad-exit-17.log` или `cad-exit-18.log`.

### Память и systemd

В пользовательском сеансе systemd лаунчер запускает Wine в scope внутри
`app-tflex.slice` с `MemoryHigh=5G` и `MemoryMax=7G`.
`TFLEX_SCOPE=on` требует systemd, `off` отключает scope, `auto` —
значение по умолчанию. Юнит `oomd` установщик не пишет.

Каждый новый `FEMEngine.exe` получает свою защиту.
`TFLEX_FEM_LIMITS=3072:4096:2048` — пороги в МиБ: предупреждение,
остановка решателя, резерв доступной ОЗУ. `TFLEX_FEM_LIMITS=off` отключает
защиту. `TFLEX_FEM_RESERVE=auto` может продолжить расчёт на файловой
подкачке, если хватает swap внутри scope. `strict` требует свободную ОЗУ.
Явный `TFLEX_FEM_LIMITS` выбирает `strict`, пока `TFLEX_FEM_RESERVE` не
задан отдельно. Журнал: `fem-memory-17.log` или `fem-memory-18.log`
в `~/.local/state/tflex17/logs/`.

## Проверка на настоящем дистрибутиве

Проверки флейка и `tests/mocks` гоняют логику обёрток на фальшивом Wine.
Живой CAD они не запускают. Для VM-теста (`checks.x86_64-linux.vm`) нужен
KVM. Ручная проверка с настоящим дистрибутивом:

```sh
export TFLEX_WINEPREFIX=/tmp/tflex-test/prefix
nix run .#install -- --prereqs ~/Downloads/Prerequisites_T-FLEX_Linux.zip \
  ~/Downloads/"T-FLEX CAD 17.zip"
nix run .#doctor
nix run .#tflex17
```
