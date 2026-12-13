# T-FLEX-Nix

**T-FLEX CAD 17 и 18** («Топ Системы») на x86_64 Linux через Wine.
Флейк даёт команды установки и запуска, общий Wine-префикс, ярлыки меню
и диагностику. На NixOS тот же флейк подключает модуль `programs.tflex17`
и службу лицензий Sentinel HASP.

Дистрибутива T-FLEX в репозитории нет. Установщик и архив компонентов
скачайте сами с [tflex.ru/downloads](https://www.tflex.ru/downloads/).
Флейк их не скачивает и не кладёт в `/nix/store`.

Команды ставятся из Nix на любом x86_64 Linux. `install-fedora.sh` — тот
же набор команд для Fedora без Nix. Префикс в обоих случаях один:
`${XDG_DATA_HOME:-~/.local/share}/tflex17/prefix` (`TFLEX_WINEPREFIX`).

## Требования

- x86_64 Linux, графический сеанс X11. В Wayland окна Wine идут через XWayland.
- Wine WoW64. Версии 11.7–11.13 роняют T-FLEX при запуске (msxml3). Нужен
  Wine 11.14 или новее, либо выпуск старше 11.7. Флейк берёт
  `wineWow64Packages.stagingFull`, а в диапазоне 11.7–11.13 — `stableFull`.
- OpenGL. Модуль NixOS включает `hardware.graphics.enable`. Wine из Nix
  вне NixOS нужно отдать драйвер хоста (обычно через nixGL).
- Локаль `ru_RU.UTF-8`: от неё Wine берёт кодировку ANSI CP1251.
- Около 6 ГБ в домашнем каталоге на префикс и сеть на время winetricks.

## Что скачать

С [tflex.ru/downloads](https://www.tflex.ru/downloads/), раздел «T-FLEX CAD 17»:

- «T-FLEX CAD 17.zip» — коммерческая и ознакомительная версии;
- учебная «T-FLEX CAD Учебная Версия 17.msi» — после регистрации на
  [tflexcad.ru](https://www.tflexcad.ru/download/t-flex-cad-free/);
- «Компоненты поддержки T-FLEX PLM 17 (Linux)» —
  `Prerequisites_T-FLEX_Linux.zip` (около 500 МБ).

Для CAD 18 нужен установщик 18-й версии. Он ставится в тот же префикс.

## Установка команд

`nixos-rebuild switch`, `nix profile install` и `install-fedora.sh`
префикс не создают. CAD ставит `tflex17-install`, см. ниже.

### Любой дистрибутив: Nix

Нужен Nix с `nix-command` и `flakes`.

```sh
nix profile install github:Shturmill/T-FLEX-Nix
```

`~/.nix-profile/bin` должен быть в `PATH`. Разовый запуск без профиля:

```sh
nix run github:Shturmill/T-FLEX-Nix#install -- \
  --prereqs ~/Downloads/Prerequisites_T-FLEX_Linux.zip \
  ~/Downloads/"T-FLEX CAD 17.zip"
nix run github:Shturmill/T-FLEX-Nix
```

DPI по умолчанию (96 = 100 %, 144 = 150 %), на запуск перекрывается
`TFLEX_DPI`:

```nix
(inputs.tflex.lib.mkTflex17 pkgs { dpi = 144; })
```

### NixOS

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    tflex.url = "github:Shturmill/T-FLEX-Nix";
    tflex.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { nixpkgs, tflex, ... }: {
    nixosConfigurations.myhost = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ./configuration.nix
        tflex.nixosModules.default
        { programs.tflex17.enable = true; }
      ];
    };
  };
}
```

| Опция `programs.tflex17` | По умолчанию | Назначение |
| --- | --- | --- |
| `enable` | `false` | команды, ярлыки, тип `.grb`, `hardware.graphics.enable` |
| `winePackage` | Staging WoW64, при 11.7–11.13 — stable | сборка Wine |
| `dpi` | `null` | DPI Wine, 48–480; `null` — не менять префикс |
| `package` | из опций выше | итоговый пакет |

### Home Manager

```nix
home.packages = [ inputs.tflex.packages.x86_64-linux.default ];
```

Оверлей `tflex.overlays.default` даёт `pkgs.tflex17`. Без модуля NixOS
включите `hardware.graphics.enable`.

### Fedora без Nix

`install-fedora.sh` ставит пакеты Fedora (`dnf`, `sudo` только на это время)
и команды в `~/.local/bin`. На другом дистрибутиве скрипт останавливается.
Wine — `wine.x86_64` (WoW64). Выпуски 11.7–11.13 скрипт отвергает.
Локаль даёт `glibc-langpack-ru`. SELinux, общий конфиг Wine и конфиг
композитора скрипт не меняет. Повторный запуск префикс не пересоздаёт.

```sh
./install-fedora.sh
./install-fedora.sh --dpi 120
./install-fedora.sh --check
./install-fedora.sh --uninstall
sudo ./install-fedora.sh --with-hasp \
  --prereqs ~/Downloads/Prerequisites_T-FLEX_Linux.zip
./install-fedora.sh --uninstall-hasp
```

`--with-hasp` ставит Sentinel HASP из архива компонентов и не открывает
порт 1947. Учебной версии служба не нужна.

## Установка CAD

Команду запускает пользователь, не root:

```sh
tflex17-install --prereqs ~/Downloads/Prerequisites_T-FLEX_Linux.zip \
  ~/Downloads/"T-FLEX CAD 17.zip"
tflex17
tflex17 ~/Чертежи/Вал.grb
```

Окно Windows Installer нужно пройти до конца. Остальные шаги идут без
вопросов, 10–30 минут.

```sh
tflex17-install ~/Downloads/"T-FLEX CAD Учебная Версия 17.msi"
tflex17-install ~/Downloads/TFCAD_ST_17x64_PACK.zip
tflex17-install ~/Downloads/"T-FLEX Зубчатые передачи 17.msi"
```

```sh
tflex17-install [--prereqs ПУТЬ] [--skip-deps] [--quiet] [--main-only] [--reset-prefix [--yes]] УСТАНОВЩИК
```

`УСТАНОВЩИК` — `.zip`, `.msi` или `Setup.exe`. Формат определяется по
содержимому. Из архива ставится главный `.msi`, затем остальные продукты
(`--main-only` — только главный). В `Setup.exe` снимите флажок
«Компоненты поддержки». `--quiet` ставит MSI без окон и означает согласие
с лицензией T-FLEX. Без `--prereqs` архив ищется в `TFLEX_PREREQS`,
`~/Downloads` и `~/Загрузки`.

1. Проверяются файлы и префикс, до любых изменений.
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

17 и 18 ставятся рядом в один префикс. Профили реестра раздельные
(`… 17/Rus`, `… 18/Rus`), лицензирование общее. Второй префикс
(`TFLEX_WINEPREFIX`) нужен только для изоляции: у каждого свои компоненты
и около 6 ГБ. Для учебной 17 ярлык и `tflex17 --edition student` берут
`${XDG_DATA_HOME:-~/.local/share}/tflex17/student17`, если там есть
`system.reg`. Явный `TFLEX_WINEPREFIX` важнее.

## Запуск

`tflex`, `tflex17` и `tflex18` — один лаунчер. Рядом есть `tflex-install`,
`tflex-deps`, `tflex-doctor`, `tflex-winecfg`, `tflex-wine` и те же имена
с префиксом `tflex17`.

Мажор, по убыванию: `--version 17|18`, непустой `TFLEX_VERSION`, имя
команды (`tflex17` → 17, `tflex18` → 18). Имена `tflex` и `tflex-doctor`
мажор не задают. Два разных мажора — код 2, Wine не запускается. Если
мажор так и не задан, `tflex` и `tflex17` открывают 17.

Редакция: `--edition student|commercial` и непустой `TFLEX_EDITION`.
Имя команды редакцию не задаёт. Расхождение флага и переменной — код 2.
Пустая редакция — единственная установленная редакция этого мажора.
Нет совпадения или их несколько — код 1, другая пара не запускается.

Версия и редакция читаются из метаданных установки, не из имени каталога.
`TFLEX_EXE` ограничивает кандидата и не отменяет запрошенные версию и
редакцию. Настройки 3D, WPF и `SolverPath` пишутся только в профиль
выбранного exe.

Для 18 по умолчанию `RenderDeviceGL1` (`ActiveDevice=0`). Для 17 устройство
по умолчанию не меняется.

| `TFLEX_RENDER` | Эффект |
| --- | --- |
| `gl1` | GL1. Значение по умолчанию для 18 |
| `gl3` | только GL3 |
| `threads` | GL3 и косметическая резьба. Для 18 ещё обёртка EGL |
| `keep` | профиль не менять. Значение по умолчанию для 17 |

Резьба применяется к новому сеансу. Закройте CAD и откройте деталь заново:

```sh
TFLEX_RENDER=threads tflex18 --edition student "/путь/к/Винт.grs"
```

`threads` пишет в профиль `ActiveDevice="1"` и `ShowThreads="false"`.
Документ лаунчер не меняет. Обёртка EGL на время вывода кадра включает
буфер цвета и ограничивает `GL_MAX_UNIFORM_BLOCK_SIZE` 64 КиБ: без этого
GL3 в CAD 18 может застыть после первого кадра, а второе окно остаться
чёрным. Для CAD 17 в `threads`, `gl3` и `keep` действует только ограничение
размера блока.

Ярлыки меню:

- `T-FLEX CAD 17 — Учебная версия` — `TFLEX_VERSION=17 TFLEX_EDITION=student TFLEX_RENDER=threads`;
- `T-FLEX CAD 18 — Учебная версия` — то же с 18;
- скрытый `tflex17.desktop` (`NoDisplay=true`) — `tflex17` без версии и
  редакции, тип `application/x-tflex-grb`.

Установщик не пишет `mimeapps.list` и не вызывает `xdg-mime default`.
Класс окон — `tflexcad.exe`.

### Масштаб XWayland

При дробном масштабе Wayland отключите масштабирование XWayland и задайте
DPI Wine: `programs.tflex17.dpi = 144` или `TFLEX_DPI=144`. В Hyprland это
`xwayland:force_zero_scaling = true`. Скрипты конфиг композитора не меняют.
Виртуальный стол: `TFLEX_VIRTUAL_DESKTOP=1920x1080 tflex17`.

В сеансе XRDP отключите XRandR:

```sh
tflex17-wine reg add 'HKCU\Software\Wine\X11 Driver' /v UseXRandR /d N /f
```

## Графика и интерфейс

Лаунчер запускает CAD из его каталога и пишет
`USED_COMMON_3D_IMPORT_MULTIPROCESS=0`. Файл открывается через
`TFLEX.Document`, только если команда этого типа указывает на выбранный
exe. Иначе путь передаётся аргументом.

- `force_compat_shaders=true`. Шейдеры T-FLEX объявлены как `#version 460`,
  но вызывают `texture2D()`. Без параметра Mesa оставляет 3D-окно синим.
  `TFLEX_MESA_OVERRIDE=1` задаёт `MESA_GL_VERSION_OVERRIDE=3.2`, как
  официальный скрипт; с современным Mesa это ломает GL3.
- `LC_CTYPE=ru_RU.UTF-8`. Иначе Wine берёт CP1252, и часть надписей
  становится кракозябрами. После смены локали завершите процессы префикса:
  `tflex17-wine wineserver -k`.
- Полужирная кириллица: `tflex17-deps --only tahoma`.
- WPF-попапы (чёрный прямоугольник вместо списка или подсказки) лаунчер
  обходит записью `HKCU\Software\Microsoft\Avalon.Graphics` /
  `DisableHWAcceleration=1`. 3D-вид на OpenGL это не затрагивает.
  `TFLEX_WPF_HW=1` удаляет значение.
- Ярлыки Wine (winemenubuilder) отключены.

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

## Память

Повторный запуск без файла не стартует, если тот же пользователь уже
держит этот exe в этом префиксе. Второй экземпляр: `TFLEX_NEW_INSTANCE=1`.
Открытие через ProgID проверку пропускает. Из меню лаунчер может
предложить завершить процесс без окон и без открытых файлов проекта
(Zenity, pidfd, `xprop`). Несохранённые данные в памяти проверка не видит.

Если главное окно пропало, а процесс остался, наблюдатель посылает ему
SIGTERM. Отключение на запуск: `TFLEX_EXIT_WATCH=0`. В виртуальном столе
Wine наблюдение выключено. Журнал:
`~/.local/state/tflex17/logs/cad-exit-17.log` или `cad-exit-18.log`.

В пользовательском сеансе systemd лаунчер запускает Wine в scope внутри
`app-tflex.slice` с `MemoryHigh=5G` и `MemoryMax=7G`.
`TFLEX_SCOPE=on` требует systemd, `off` отключает scope, `auto` —
значение по умолчанию. Юнит `oomd` установщик не пишет.

Каждый новый `FEMEngine.exe` получает свою защиту.
`TFLEX_FEM_LIMITS=3072:4096:2048` — пороги в МиБ: предупреждение, остановка
решателя, резерв доступной ОЗУ. `TFLEX_FEM_LIMITS=off` отключает защиту.
`TFLEX_FEM_RESERVE=auto` может продолжить расчёт на файловой подкачке,
если хватает swap внутри scope. `strict` требует свободную ОЗУ.
Явный `TFLEX_FEM_LIMITS` выбирает `strict`, пока `TFLEX_FEM_RESERVE` не
задан отдельно. Журнал: `fem-memory-17.log` или `fem-memory-18.log`
в `~/.local/state/tflex17/logs/`.

## Переменные

| Переменная | Назначение |
| --- | --- |
| `TFLEX_WINEPREFIX` | префикс; по умолчанию `${XDG_DATA_HOME:-~/.local/share}/tflex17/prefix` |
| `TFLEX_PREREQS` | `Prerequisites_T-FLEX_Linux.zip` или каталог |
| `TFLEX_VERSION` | `17` или `18`. Пустое значение версию не задаёт |
| `TFLEX_EDITION` | `student` или `commercial`. Пустое — единственная редакция мажора |
| `TFLEX_EXE` | явный `TFlexCad.exe` |
| `TFLEX_DPI` | DPI Wine на этот запуск, 48–480 |
| `TFLEX_VIRTUAL_DESKTOP` | виртуальный стол Wine, например `1920x1080` |
| `TFLEX_RENDER` | `gl1`, `gl3`, `threads`, `keep` |
| `TFLEX_WPF_HW` | `1` — оставить аппаратное ускорение WPF |
| `TFLEX_SOLVER` | `proxy` (по умолчанию) или `native` |
| `TFLEX_FEMPROXY` | свой `FEMProxy.exe` |
| `TFLEX_FEM_LIMITS` | `предупреждение:стоп:резерв` в МиБ, или `off` |
| `TFLEX_FEM_RESERVE` | `auto` или `strict` |
| `TFLEX_NEW_INSTANCE` | `1` — не отказываться от второго экземпляра |
| `TFLEX_EXIT_WATCH` | `0` — не завершать процесс после потери окна |
| `TFLEX_SCOPE` | `auto`, `on`, `off` |
| `TFLEX_LC_CTYPE` | `LC_CTYPE` Wine; пустое — не менять |
| `TFLEX_MESA_OVERRIDE` | `1` — `MESA_GL_VERSION_OVERRIDE=3.2` |
| `TFLEX_WINEDEBUG` | значение `WINEDEBUG`, по умолчанию `fixme-all` |
| `force_compat_shaders` | параметр Mesa, по умолчанию `true` |

## Диагностика

```sh
tflex17-doctor
tflex17-deps --list
tflex17-deps --only tahoma
tflex17-winecfg
tflex17-wine regedit
```

`tflex17-doctor` читает `user.reg` и `system.reg` и не запускает wineserver.
Журналы запусков: `~/.local/state/tflex17/logs/`.

| Симптом | Действие |
| --- | --- |
| 3D-окно синее | запускать через `tflex17`, чтобы был `force_compat_shaders=true` |
| Кадр 18 застыл или второе окно чёрное | `TFLEX_RENDER=threads`; запасной режим — `gl1` |
| Нет витков резьбы | закрыть CAD, затем `TFLEX_RENDER=threads` |
| Кракозябры | `tflex17-wine wineserver -k`, затем `tflex17` |
| Полужирный текст без кириллицы | `tflex17-deps --only tahoma` |
| Падение на Wine 11.7–11.13 | другая сборка, `programs.tflex17.winePackage` |
| Размытые окна | раздел «Масштаб XWayland» |
| Странные меню | `TFLEX_VIRTUAL_DESKTOP=2560x1440 tflex17` |
| Чёрные списки и подсказки | значение по умолчанию уже отключает HW WPF; `TFLEX_WPF_HW=1` возвращает его |
| Нет связи с решателем | `TFLEX_SOLVER=proxy` |
| Начать префикс заново | `tflex17-install --reset-prefix …` |

## Лицензирование

| Вариант | Поддержка |
| --- | --- |
| Учебная версия | ключ не нужен |
| Ознакомительная | пробный режим включается в программе |
| Sentinel HASP (USB, программный, сетевой) | `services.tflex17-licensing.hasp`, экспериментально |
| Guardant | не реализовано |

CAD в Wine ходит на `http://localhost:1947`, поэтому HASP ставится на хост.
Проверки лицензий проект не меняет.

```sh
nix store add --mode flat ~/Downloads/Prerequisites_T-FLEX_Linux.zip
nix hash file ~/Downloads/Prerequisites_T-FLEX_Linux.zip
```

```nix
{ pkgs, inputs, ... }:
{
  nixpkgs.config.allowUnfree = true;
  services.tflex17-licensing.hasp = {
    enable = true;
    prerequisites = inputs.tflex.lib.requirePrerequisites pkgs {
      hash = "sha256-…";
    };
    # openFirewall = true; # этот компьютер раздаёт сетевую лицензию
  };
}
```

Admin Control Center: `http://localhost:1947`. Программный ключ
активируется там (C2V → ActivateLicense@TopSystems.ru → Apply V2C).
Сетевой сервер: Configuration → Access to Remote License Managers.
В CAD: «? → Активировать лицензию… → Параметры поиска ключа».

На Fedora ту же службу ставит `install-fedora.sh --with-hasp`.

## Ограничения

- Официальная инструкция написана для Wine Staging 10.9. Здесь Wine 11,
  кроме диапазона 11.7–11.13.
- Первая установка качает `vcrun2019` и `d3dcompiler_47`: офлайн-кэш в
  архиве компонентов устарел.
- Отсутствующая пара «мажор + редакция» не подменяется другой.
  T-FLEX DOCs не поддерживается.
- Файл, пересохранённый в 18, версия 17 не открывает.
- Нативный Wayland и GLX для обёртки EGL не проверялись.

## Удаление

Команды из Nix: уберите модуль или выполните `nix profile remove`.
Команды с Fedora: `./install-fedora.sh --uninstall` и, если службу ставил
этот скрипт, `--uninstall-hasp`.

Префикс и ключи HASP удаляются отдельно:

```sh
rm -rf ~/.local/share/tflex17 ~/.local/state/tflex17 ~/.cache/tflex17
rm -f ~/.local/share/icons/hicolor/*/apps/tflex17.png \
      ~/.local/share/icons/hicolor/*/apps/tflex17-student.png \
      ~/.local/share/icons/hicolor/*/apps/tflex18-student.png
```

`/etc/hasplm` и `/var/hasplm` тоже только вручную.

## Разработка

```sh
nix flake check -L
nix build .#checks.x86_64-linux.scenarios -L
nix develop
bash tests/run-local.sh
```

Проверки флейка и `tests/mocks` гоняют логику обёрток на фальшивом Wine.
Живой CAD они не запускают. VM-тест (`checks.x86_64-linux.vm`) нужен KVM.

### Проверка на настоящем дистрибутиве

```sh
export TFLEX_WINEPREFIX=/tmp/tflex-test/prefix
nix run .#install -- --prereqs ~/Downloads/Prerequisites_T-FLEX_Linux.zip \
  ~/Downloads/"T-FLEX CAD 17.zip"
nix run .#doctor
nix run .#tflex17
```

## Источники

- [tflex.ru/downloads](https://www.tflex.ru/downloads/): порядок установки T-FLEX CAD 17
  в Wine, активация ключей T-FLEX PLM, `Prerequisites_T-FLEX_Linux.zip`;
- [tflexcad.ru](https://www.tflexcad.ru/download/t-flex-cad-free/):
  учебная версия и инструкция по Wine;
- [1C-Nix](https://github.com/Shturmill/1C-Nix) — архитектурный образец.

## Лицензия

Код — MIT (`LICENSE`). T-FLEX CAD, компоненты поддержки и Sentinel LDK
принадлежат своим правообладателям. Не публикуйте их и собранные из них
пакеты в публичных бинарных кэшах.
