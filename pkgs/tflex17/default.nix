# Команды tflex17* — обёртки над Wine для установки и запуска T-FLEX CAD 17.
#
# В /nix/store лежат только неизменяемые части: скрипты, Wine, winetricks,
# ярлыки. Wine-префикс с установленным T-FLEX CAD — изменяемые данные
# пользователя, он создаётся при первой установке в
# ${XDG_DATA_HOME:-~/.local/share}/tflex17/prefix (или TFLEX_WINEPREFIX).
# Дистрибутив T-FLEX при сборке не нужен и не скачивается.
#
# Использование:
#   pkgs.callPackage ./pkgs/tflex17 { }
#   pkgs.callPackage ./pkgs/tflex17 { winePackage = pkgs.wineWowPackages.stagingFull; dpi = 144; }
{
  lib,
  callPackage,
  writeShellApplication,
  symlinkJoin,
  winetricks,
  glibcLocales,

  # Wine для префикса; по умолчанию — Wine Staging в режиме WoW64, кроме
  # версий с ошибкой msxml3 (см. ./wine.nix). Аргумент не называется
  # «wine»: callPackage подставил бы pkgs.wine.
  winePackage ? callPackage ./wine.nix { },
  # DPI интерфейса Wine по умолчанию (переменная TFLEX_DPI при запуске
  # главнее); null — не менять настройку префикса.
  dpi ? null,
  pkgsCross,
  runCommandCC,
  libglvnd,
}:

assert lib.assertMsg (
  dpi == null || (lib.isInt dpi && dpi >= 48 && dpi <= 480)
) "tflex17: dpi должен быть целым числом от 48 до 480";

let
  version = "0.1.0";

  wine = winePackage;
  deps = callPackage ./runtime-deps.nix { inherit wine winetricks; };

  # Локаль для LC_CTYPE Wine (см. tflex_init в scripts/lib.sh): в системном
  # архиве локалей NixOS обычно нет ru_RU.
  locales = glibcLocales.override {
    allLocales = false;
    locales = [
      "ru_RU.UTF-8/UTF-8"
      "en_US.UTF-8/UTF-8"
    ];
  };

  libText = builtins.readFile ../../scripts/lib.sh;

  # Обход сбоя второго порта FEMEngine.exe. Сборка MinGW: на Linux
  # бинарник не запускается, его копирует лаунчер в каталог программы.
  femproxy = pkgsCross.mingwW64.stdenv.mkDerivation {
    pname = "tflex-femproxy";
    version = "1";
    src = ../../scripts;
    sourceRoot = "scripts";
    dontConfigure = true;
    buildPhase = ''
      runHook preBuild
      $CC -O2 -Wall -Wextra -Werror -o FEMProxy.exe femproxy.c -lws2_32 -lshell32 -liphlpapi -Wl,--no-insert-timestamp
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      install -Dm755 FEMProxy.exe $out/FEMProxy.exe
      runHook postInstall
    '';
  };

  femMemory = runCommandCC "tflex-fem-memory" { } ''
    bash ${../../scripts}/build-fem-memory.sh "$out"
  '';

  gl3Present = runCommandCC "tflex-gl3-present" { buildInputs = [ libglvnd ]; } ''
    bash ${../../scripts}/build-gl3-present.sh "$out" "${lib.getLib libglvnd}/lib/libEGL.so.1"
  '';

  mkCommand =
    name: source:
    writeShellApplication {
      inherit name;
      runtimeInputs = deps.${source};
      # Хостовый PATH дописывается только к запуску самого T-FLEX и к
      # *-wine: через него Wine открывает ссылки в браузере хоста
      # (winebrowser → xdg-open). Свои программы в PATH стоят первыми.
      inheritPath = lib.elem name [
        "tflex"
        "tflex18"
        "tflex-wine"
        "tflex17"
        "tflex17-wine"
      ];
      runtimeEnv = {
        TFLEX_NIX_VERSION = version;
        TFLEX_WINE_PACKAGE = "${wine}";
        TFLEX_DEFAULT_DPI = if dpi == null then "" else toString dpi;
        TFLEX_LOCALE_ARCHIVE = "${locales}/lib/locale/locale-archive";
      }
      // lib.optionalAttrs (name == "tflex" || name == "tflex17" || name == "tflex18") {
        TFLEX_INSTANCE_CHECK = "${../../scripts/cad-instance.py}";
        TFLEX_FEM_GUARD_DEFAULT = "${femMemory}/fem-memory.so";
        TFLEX_GL3_DIR_DEFAULT = "${gl3Present}";
        TFLEX_FEMPROXY_DEFAULT = "${femproxy}/FEMProxy.exe";
      };
      text = libText + "\n" + builtins.readFile (../../scripts + "/${source}.sh");
    };

  # tflex — нейтральное имя; tflex17 и tflex18 — то же тело
  # scripts/tflex17.sh. Исходники общие, второго префикса нет.
  commandSources = {
    tflex = "tflex17";
    tflex-install = "tflex17-install";
    tflex-deps = "tflex17-deps";
    tflex-winecfg = "tflex17-winecfg";
    tflex-wine = "tflex17-wine";
    tflex-doctor = "tflex17-doctor";
    tflex17 = "tflex17";
    tflex18 = "tflex17";
    tflex17-install = "tflex17-install";
    tflex17-deps = "tflex17-deps";
    tflex17-winecfg = "tflex17-winecfg";
    tflex17-wine = "tflex17-wine";
    tflex17-doctor = "tflex17-doctor";
  };
  commandPaths = [
    "tflex"
    "tflex-install"
    "tflex-deps"
    "tflex-winecfg"
    "tflex-wine"
    "tflex-doctor"
    "tflex17"
    "tflex18"
    "tflex17-install"
    "tflex17-deps"
    "tflex17-winecfg"
    "tflex17-wine"
    "tflex17-doctor"
  ];
  commands = map (name: mkCommand name commandSources.${name}) commandPaths;
in
symlinkJoin {
  pname = "tflex17";
  inherit version;
  paths = commands;
  # Учебные пункты зовут tflex и сами задают версию и редакцию.
  # Шим tflex17.desktop зовёт tflex17: имя команды держит мажор 17,
  # даже если в сессии задан TFLEX_VERSION.
  postBuild = ''
    install -Dm644 ${./tflex17-mime.xml} "$out/share/mime/packages/tflex17.xml"
    install -d "$out/share/applications"
    for name in tflex17-student.desktop tflex18-student.desktop tflex17.desktop; do
      case "$name" in
        tflex17.desktop) cmd=tflex17 ;;
        *) cmd=tflex ;;
      esac
      sed "s|@TFLEX_EXEC@|$cmd|g" "${./desktops}/$name" > "$out/share/applications/$name"
      if grep -q '@TFLEX_EXEC@' "$out/share/applications/$name"; then
        echo "не подставился @TFLEX_EXEC@ в $name" >&2
        exit 1
      fi
    done
  '';

  passthru = {
    inherit wine winetricks dpi;
    commands = commandPaths;
  };

  meta = {
    description = "T-FLEX CAD 17 через Wine: установщик в изолированный префикс, запуск, диагностика (дистрибутив приносит пользователь)";
    homepage = "https://github.com/SSSHHHTTTUUUR/T-FLEX-Nix";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "tflex17";
  };
}
