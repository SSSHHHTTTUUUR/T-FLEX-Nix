# Справочник T-FLEX-Nix

Полный справочник по опциям, командам, флагам, переменным и
лицензированию. Быстрый старт, диагностика и ограничения — в
[README](../README.md). Устройство префикса и обходов Wine — в
[internals](internals.md).

## Установка команд

`nixos-rebuild switch`, `nix profile install` и `install-fedora.sh`
префикс не создают. CAD ставит `tflex17-install`, см. раздел
«Установка CAD».

### Nix

Нужен Nix с `nix-command` и `flakes`.

```sh
nix profile install github:SSSHHHTTTUUUR/T-FLEX-Nix
```

`~/.nix-profile/bin` должен быть в `PATH`. Разовый запуск без профиля:

```sh
nix run github:SSSHHHTTTUUUR/T-FLEX-Nix#install -- \
  --prereqs ~/Downloads/Prerequisites_T-FLEX_Linux.zip \
  ~/Downloads/"T-FLEX CAD 17.zip"
nix run github:SSSHHHTTTUUUR/T-FLEX-Nix
```

DPI по умолчанию задаётся параметром `dpi` (96 = 100 %, 144 = 150 %);
на один запуск его переопределяет `TFLEX_DPI`:

```nix
(inputs.tflex.lib.mkTflex17 pkgs { dpi = 144; })
```

`dpi` — целое от 48 до 480 или `null` (не менять настройку префикса).
Оверлей `tflex.overlays.default` даёт `pkgs.tflex17`. Без модуля NixOS
включите `hardware.graphics.enable`.

### NixOS

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    tflex.url = "github:SSSHHHTTTUUUR/T-FLEX-Nix";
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

Флейк берёт `wineWow64Packages.stagingFull`, а в диапазоне 11.7–11.13 —
`stableFull`: версии 11.7–11.13 роняют T-FLEX при запуске (msxml3), нужен
Wine 11.14 или новее, либо версия до 11.7. Префикс, созданный одной
версией Wine, другая версия обновляет при первом запуске.

### Home Manager

```nix
home.packages = [ inputs.tflex.packages.x86_64-linux.default ];
```

### Fedora без Nix

`install-fedora.sh` ставит пакеты Fedora (`dnf`, `sudo` только на это
время) и команды в `~/.local/bin`. На другом дистрибутиве скрипт
останавливается. Wine — `wine.x86_64` (WoW64). Выпуски 11.7–11.13
скрипт отвергает. Локаль даёт `glibc-langpack-ru`. SELinux, общий
конфиг Wine и конфиг композитора скрипт не меняет. Повторный запуск
префикс не пересоздаёт.

| Флаг | Назначение |
| --- | --- |
| `--dpi ЧИСЛО` | DPI Wine по умолчанию (48–480), как `programs.tflex17.dpi` |
| `--edition student` | устарел и ничего не экспортирует; принимается, чтобы старый вызов не падал; редакцию задаёт ярлык (`TFLEX_EDITION`), не установщик |
| `--with-hasp` | поставить Sentinel HASP (aksusbd, hasplmd, udev) из `Prerequisites_T-FLEX_Linux.zip`; порт 1947 не открывается; учебной версии не нужен |
| `--prereqs ПУТЬ` | архив компонентов для `--with-hasp` |
| `--check` | только проверка, без установки и без записи |
| `--uninstall` | убрать команды, ярлыки и тип файлов; префикс оставить |
| `--uninstall-hasp` | остановить и убрать службу HASP, поставленную скриптом; `/var/hasplm` и `/etc/hasplm` не удаляются |
| `-h`, `--help` | справка |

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

| Флаг | Назначение |
| --- | --- |
| `--prereqs ПУТЬ` | `Prerequisites_T-FLEX_Linux.zip` или распакованный каталог (иначе `TFLEX_PREREQS`, затем `~/Downloads` и `~/Загрузки`) |
| `--skip-deps` | не устанавливать компоненты поддержки |
| `--quiet` | тихая установка MSI (`msiexec /qn`): без окон установщика; означает согласие с лицензионным соглашением T-FLEX |
| `--main-only` | из архива-пакета ставить только T-FLEX CAD |
| `--reset-prefix` | переименовать существующий префикс и начать с чистого (ничего не удаляется; спрашивает подтверждение) |
| `--yes` | подтвердить `--reset-prefix` без вопроса |
| `-h`, `--help` | справка |

Шаги установки, компоненты поддержки и защита префикса от повторной
установки описаны в [internals](internals.md#инициализация-префикса).

Для CAD 18 нужен установщик 18-й версии. 17 и 18 ставятся рядом в один
префикс. Профили реестра раздельные (`… 17/Rus`, `… 18/Rus`),
лицензирование общее. Второй префикс
(`TFLEX_WINEPREFIX`) нужен только для изоляции: у каждого свои компоненты
и около 6 ГБ. Для учебной 17 ярлык и `tflex17 --edition student` берут
`${XDG_DATA_HOME:-~/.local/share}/tflex17/student17`, если там есть
`system.reg`. Явный `TFLEX_WINEPREFIX` важнее.

## Команды

| Команда | Назначение |
| --- | --- |
| `tflex`, `tflex17`, `tflex18` | один лаунчер CAD |
| `tflex-install`, `tflex17-install` | установка CAD и компонентов поддержки |
| `tflex-deps`, `tflex17-deps` | компоненты поддержки и префикс |
| `tflex-doctor`, `tflex17-doctor` | диагностика |
| `tflex-winecfg`, `tflex17-winecfg` | `winecfg` в префиксе |
| `tflex-wine`, `tflex17-wine` | запуск Wine в префиксе |

`tflex17-deps` понимает `--prereqs ПУТЬ`, `--only ШАГИ`, `--force`,
`--list`, `--prefix-only`, `-h`/`--help`.

### Версия и редакция

Мажор задают `--version 17|18`, непустой `TFLEX_VERSION` и имя команды
(`tflex17` → 17, `tflex18` → 18). Если источников несколько, они должны
совпадать; расхождение — код 2, Wine не запускается. Имена `tflex` и
`tflex-doctor` мажор не задают. Если мажор так и не задан, `tflex` и
`tflex17` открывают 17.

Редакция: `--edition student|commercial` и непустой `TFLEX_EDITION`.
Имя команды редакцию не задаёт. Расхождение флага и переменной — код 2.
Пустая редакция — единственная установленная редакция этого мажора.
Нет совпадения или их несколько — код 1, другая пара не запускается.

Версия и редакция читаются из метаданных установки, не из имени каталога.
`TFLEX_EXE` ограничивает кандидата и не отменяет запрошенные версию и
редакцию. Настройки 3D, WPF и `SolverPath` пишутся только в профиль
выбранного exe.

### Режим 3D

Для 18 по умолчанию `RenderDeviceGL1` (`ActiveDevice=0`). Для 17
устройство по умолчанию не меняется.

| `TFLEX_RENDER` | Эффект |
| --- | --- |
| `gl1` | GL1. Значение по умолчанию для 18 |
| `gl3` | только GL3 |
| `threads` | GL3 и косметическая резьба. Для 18 ещё обёртка EGL |
| `keep` | профиль не менять. Значение по умолчанию для 17 |

Резьба применяется к новому сеансу. Закройте CAD и откройте деталь
заново:

```sh
TFLEX_RENDER=threads tflex18 --edition student "/путь/к/Винт.grs"
```

`threads` пишет в профиль `ActiveDevice="1"` и `ShowThreads="false"`.
Документ лаунчер не меняет. Обёртка EGL, буфер цвета и ограничение
`GL_MAX_UNIFORM_BLOCK_SIZE` описаны в
[internals](internals.md#режимы-3d-и-обёртка-egl).

### Ярлыки и тип файлов

Ярлыки меню:

- `T-FLEX CAD 17 — Учебная версия` — `TFLEX_VERSION=17 TFLEX_EDITION=student TFLEX_RENDER=threads`;
- `T-FLEX CAD 18 — Учебная версия` — то же с 18;
- скрытый `tflex17.desktop` (`NoDisplay=true`) — `tflex17` без версии и
  редакции, тип `application/x-tflex-grb`.

Установщик не пишет `mimeapps.list` и не вызывает `xdg-mime default`.
Класс окон — `tflexcad.exe`.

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

`tflex17-doctor` читает `user.reg` и `system.reg` и не запускает
wineserver. Журналы запусков: `~/.local/state/tflex17/logs/`.

## Лицензирование

| Вариант | Поддержка |
| --- | --- |
| Учебная версия | ключ не нужен |
| Ознакомительная | пробный режим включается в программе |
| Sentinel HASP (USB, программный, сетевой) | `services.tflex17-licensing.hasp`, экспериментально |
| Guardant | не реализовано |

CAD в Wine ходит на `http://localhost:1947`, поэтому HASP ставится на
хост. Проверки лицензий проект не меняет.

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
