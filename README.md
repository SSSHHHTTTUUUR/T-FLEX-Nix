# T-FLEX-Nix

**T-FLEX CAD 17 и 18** («Топ Системы») на x86_64 Linux через Wine.
Флейк даёт команды установки и запуска, общий Wine-префикс, ярлыки меню
и диагностику. На NixOS тот же флейк подключает модуль `programs.tflex17`
и службу лицензий Sentinel HASP.

Дистрибутива T-FLEX в репозитории нет. Установщик и архив компонентов
скачайте сами с [tflex.ru/downloads](https://www.tflex.ru/downloads/).
Флейк их не скачивает и не кладёт в `/nix/store`. Команды ставятся из Nix
на любом x86_64 Linux, `install-fedora.sh` — тот же набор команд для
Fedora без Nix. Префикс в обоих случаях один:
`${XDG_DATA_HOME:-~/.local/share}/tflex17/prefix` (`TFLEX_WINEPREFIX`).

## Требования

- x86_64 Linux, сеанс X11; в Wayland окна Wine идут через XWayland.
- Wine WoW64 11.14+ или до 11.7: 11.7–11.13 роняют T-FLEX при запуске
  (msxml3). Выбор сборки — в [`docs/reference.md`](docs/reference.md#nixos).
- OpenGL. Модуль NixOS включает `hardware.graphics.enable`; Wine из Nix
  вне NixOS нужно отдать драйвер хоста (обычно через nixGL).
- Локаль `ru_RU.UTF-8` (Wine берёт ANSI CP1251) и около 6 ГБ в домашнем
  каталоге на префикс; на время winetricks нужна сеть.

## Что скачать

С [tflex.ru/downloads](https://www.tflex.ru/downloads/), раздел
«T-FLEX CAD 17»:

- «T-FLEX CAD 17.zip» — коммерческая и ознакомительная версии;
- учебная «T-FLEX CAD Учебная Версия 17.msi» — после регистрации на
  [tflexcad.ru](https://www.tflexcad.ru/download/t-flex-cad-free/);
- «Компоненты поддержки T-FLEX PLM 17 (Linux)» —
  `Prerequisites_T-FLEX_Linux.zip` (около 500 МБ).

## Установка команд

`nixos-rebuild switch`, `nix profile install` и `install-fedora.sh`
префикс не создают: CAD ставит `tflex17-install`. Все опции модуля и
флаги скриптов — в [`docs/reference.md`](docs/reference.md).

### Nix

Нужен Nix с `nix-command` и `flakes`. Разовый запуск без профиля — в
[`docs/reference.md`](docs/reference.md#nix).

```sh
nix profile install github:SSSHHHTTTUUUR/T-FLEX-Nix
```

### NixOS

Подключите `tflex.nixosModules.default` и включите модуль; флейк и опции —
в [`docs/reference.md`](docs/reference.md#nixos).

```nix
{ programs.tflex17.enable = true; }
```

### Home Manager

```nix
home.packages = [ inputs.tflex.packages.x86_64-linux.default ];
```

### Fedora без Nix

```sh
./install-fedora.sh
```

Скрипт ставит пакеты Fedora и команды в `~/.local/bin`; флаги и
подробности — в [`docs/reference.md`](docs/reference.md#fedora-без-nix).

## Установка и запуск CAD

Команду запускает пользователь, не root:

```sh
tflex17-install --prereqs ~/Downloads/Prerequisites_T-FLEX_Linux.zip \
  ~/Downloads/"T-FLEX CAD 17.zip"
tflex17
tflex17 ~/Чертежи/Вал.grb
tflex18
```

17 и 18 ставятся в один префикс: профили реестра раздельные,
лицензирование общее. Пример резьбы для CAD 18:
`TFLEX_RENDER=threads tflex18 --edition student "/путь/к/Винт.grs"`.

Флаги установщика, выбор версии и редакции, переменные и
лицензирование — в [`docs/reference.md`](docs/reference.md#установка-cad).

## Диагностика

Диагностика: `tflex17-doctor`. Журналы: `~/.local/state/tflex17/logs/`.

| Симптом | Действие |
| --- | --- |
| 3D-окно синее | запускать через `tflex17`, чтобы был `force_compat_shaders=true` |
| Кадр 18 застыл или второе окно чёрное | `TFLEX_RENDER=threads`; запасной режим — `gl1` |
| Нет витков резьбы | закрыть CAD, затем `TFLEX_RENDER=threads` |
| Кракозябры | `tflex17-wine wineserver -k`, затем `tflex17` |
| Полужирный текст без кириллицы | `tflex17-deps --only tahoma` |
| Падение на Wine 11.7–11.13 | другая сборка, `programs.tflex17.winePackage` |
| Размытые окна | раздел [«Масштаб XWayland»](docs/internals.md#масштаб-xwayland) |
| Странные меню | `TFLEX_VIRTUAL_DESKTOP=2560x1440 tflex17` |
| Чёрные списки и подсказки | значение по умолчанию уже отключает HW WPF; `TFLEX_WPF_HW=1` возвращает его |
| Нет связи с решателем | `TFLEX_SOLVER=proxy` |
| Кнопка «Сетка» в CAD 18 ничего не открывает | `scripts/tfa-ui-proxy` |
| Существующая сетка в CAD 18 не перестраивается через «Изменить» / повторную «Сетку» | ПКМ по сетке → «Пересоздать» (или удалить и создать заново) |
| Начать префикс заново | `tflex17-install --reset-prefix …` |

Подробности обходов Wine — в [`docs/internals.md`](docs/internals.md).

## Ограничения

- Официальная инструкция — Wine Staging 10.9; здесь Wine 11, кроме 11.7–11.13.
- Первая установка качает `vcrun2019` и `d3dcompiler_47`: офлайн-кэш в
  архиве компонентов устарел.
- Отсутствующая пара «мажор + редакция» не подменяется другой.
  T-FLEX DOCs не поддерживается.
- Файл, пересохранённый в 18, версия 17 не открывает.
- Нативный Wayland и GLX для обёртки EGL не проверялись.
- В T-FLEX CAD 18.0.60.0 при редактировании уже построенной сетки через
  ленту «Сетка» или контекстное меню «Изменить» ползунок экспресс-качества
  не сбрасывает групповой флаг актуальности, и `ActualizeMesh` молча
  пропускает перестроение. Обход: ПКМ по узлу сетки → «Пересоздать» →
  сдвинуть ползунок → «Применить»; либо удалить узел сетки и создать
  заново.

## Документация

[`docs/reference.md`](docs/reference.md) — опции, флаги, команды,
переменные и лицензирование. [`docs/internals.md`](docs/internals.md) —
префикс, графика, обходы и память. Прокси CAD 18 —
[`scripts/tfa-ui-proxy/README.md`](scripts/tfa-ui-proxy/README.md).

## Удаление

Команды из Nix: уберите модуль или `nix profile remove`. С Fedora:
`./install-fedora.sh --uninstall`, службу HASP (если ставил скрипт) —
`--uninstall-hasp`.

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

Ручная проверка — в [`docs/internals.md`](docs/internals.md).

## Источники

- [tflex.ru/downloads](https://www.tflex.ru/downloads/): установка CAD 17
  в Wine, активация ключей T-FLEX PLM, `Prerequisites_T-FLEX_Linux.zip`;
- [tflexcad.ru](https://www.tflexcad.ru/download/t-flex-cad-free/):
  учебная версия и инструкция по Wine;
- [1C-Nix](https://github.com/SSSHHHTTTUUUR/1C-Nix) — архитектурный образец.

## Лицензия

Код — MIT (`LICENSE`). T-FLEX CAD, компоненты поддержки и Sentinel LDK
принадлежат своим правообладателям. Не публикуйте их и собранные из них
пакеты в публичных бинарных кэшах.
