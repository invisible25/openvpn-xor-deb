# Авторство, лицензии и исходный код

Репозиторий собирает чужие программы (OpenVPN, OpenVPN-GUI, OpenVPN for Android,
Tunnelblick) со своими патчами и раздаёт готовые пакеты. Все эти программы — под GPL
версии 2, поэтому и сборки, и наши изменения распространяются на её условиях. Ниже —
что здесь наше, что чужое и где взять исходный код любого выпуска.

## Наш код

- скрипты сборки и проверки: `build/`, `windows/`, `android/`, `mac/`, `router/`, `openwrt/`,
  `entware/`, `padavan/`, `.github/` — кроме названного ниже чужого кода;
- проверки scramble v2.1: `build/scramble2/`;
- свои патчи: `build/patches/*/50-*` (scramble v2.1, новые файлы `scramble2.c` и
  `scramble2.h` и врезки в файлы OpenVPN), `android/patches/*`, `mac/patches/*`.

Copyright (C) 2026 invisible25. Лицензия — GPL-2.0-only, текст в [LICENSE](LICENSE).

Наш код линкуется с OpenSSL, а OpenSSL 3 распространяется под Apache License 2.0,
несовместимой с GPLv2. OpenVPN Inc снимает это противоречие исключениями в файле
`COPYING` OpenVPN, но только для своего кода. Поэтому на наш код, включая изменения
файлов OpenVPN и OpenVPN for Android, мы выдаём те же исключения. Юридическую силу
имеет английский текст:

> In addition, as a special exception, the copyright holder gives
> permission to link the code of this program with the OpenSSL
> library (or with modified versions of OpenSSL that use the same
> license as OpenSSL), and distribute linked combinations including
> the two. You must obey the GNU General Public License in all
> respects for all of the code used other than OpenSSL.
>
> In addition, as a special exception, the copyright holder gives
> permission to link the code of this program to libraries (the
> "Libraries") licensed under the Apache License version 2.0 (this
> work and any linked library the "Combined Work") and copy and
> distribute the Combined Work without an obligation to license the
> Libraries under the GNU General Public License v2 (GPL-2.0) as
> required by Section 2 of the GPL-2.0, and without an obligation to
> refrain from imposing any additional restrictions in the Apache
> License version 2 that are not in the GPL-2.0, as required by
> Section 6 of the GPL-2.0. You must comply with the GPL-2.0 in all
> other respects for the Combined Work, including the obligation to
> provide source code.
>
> If you modify this program, you may extend these exceptions to your
> version, but you are not obligated to do so. If you do not wish to
> do so, delete these exception statements from your version.

Тот же текст в сокращённом виде стоит в заголовках `scramble2.c` и `scramble2.h`:
уведомление должно оставаться в самом файле, который уходит в розданные исходники.

## Чужой код

Изменённые файлы помечены самими патчами: каждый патч перечисляет файлы, которые он
меняет.

| Компонент | Откуда | Лицензия | Где закреплён |
|---|---|---|---|
| OpenVPN 2.6.24, 2.7.10 | подписанные тарболы [OpenVPN/openvpn](https://github.com/OpenVPN/openvpn/releases) | GPL-2.0 с исключениями для OpenSSL и Apache-2.0 (`COPYING` в тарболе) | `build/sources.lock`: `SHA256_*`, ключ подписи `OPENVPN_SIGNING_KEY` |
| XOR-патчи `02`–`06` (`scramble obfuscate`) | [Tunnelblick](https://github.com/Tunnelblick/Tunnelblick), `third_party/sources/openvpn/openvpn-<версия>/patches` | GPL-2.0 | `build/patches/<версия>/`, коммиты `PATCHES_FROM_*` в `build/sources.lock`. Не изменены; для 2.6.24 это патчи Tunnelblick к 2.6.23 |
| Windows: OpenVPN, OpenVPN-GUI, драйверы, OpenSSL и другие библиотеки | [OpenVPN/openvpn-build](https://github.com/OpenVPN/openvpn-build) с подмодулями, библиотеки через vcpkg | у каждого своя; тексты лицензий входят в MSI | `windows/sources.lock` |
| Android: OpenVPN for Android (ics-openvpn, Arne Schwabe) | форк [andruxaster/ics-openvpn-xor](https://github.com/andruxaster/ics-openvpn-xor) | GPL-2.0 с уточнениями автора о производных работах (`doc/LICENSE.txt`) | `android/sources.lock` |
| macOS: Tunnelblick | [Tunnelblick/Tunnelblick](https://github.com/Tunnelblick/Tunnelblick) | GPL-2.0 (`COPYING`) | `mac/sources.lock` |
| OpenWrt: основа рецепта и `openwrt/package/openvpn-xor/files/` (без правок) | [openwrt/packages](https://github.com/openwrt/packages), `net/openvpn` | GPL-2.0 | `STOCK_COMMIT` в `openwrt/sources.lock` |
| Entware: основа рецепта, `entware/openvpn/files/`, buildroot | [Entware/Entware](https://github.com/Entware/Entware), [Entware/entware-packages](https://github.com/Entware/entware-packages) | GPL-2.0 | `entware/toolchain/sources.lock` |
| Padavan: дерево прошивки и конфиги плат | [padavan-ng](https://gitlab.com/hadzhioglu/padavan-ng) | GPL-2.0; драйверы Wi-Fi в `trunk/proprietary` — MediaTek | `padavan/sources.lock` |

## Исходный код выпуска

Выпуск собирается из этого репозитория на его теге и из исходников, закреплённых
в lock-файлах; сторонние репозитории из таблицы публичны.

- Пакеты для серверов (`v*`): в релизе лежит архив `openvpn-xor-source-<тег>.tar.gz` (у
  выпусков после v2.1.2): репозиторий на теге и подписанные тарболы OpenVPN. Пакеты
  собираются из него командой `bash build/build-all.sh`.
- Роутеры (`openwrt-*`, `entware-*`, `padavan-*`): архив исходников лежит в том же релизе. У
  Padavan в нём всё дерево прошивки, у OpenWrt и Entware — этот репозиторий и тарбол
  OpenVPN: библиотеки пакеты берут из самой прошивки или Entware.
- Клиенты (`win-*`, `android-*`, `mac-*`): архив «Source code» этого репозитория на
  теге и коммиты из `windows/sources.lock`, `android/sources.lock`, `mac/sources.lock`.
  Если сторонний исходник станет недоступен, напишите в
  [issue](https://github.com/invisible25/openvpn-xor-deb/issues): пришлём копию того,
  из чего собран выпуск.

## Названия

OpenVPN — товарный знак OpenVPN Inc. Tunnelblick и OpenVPN for Android — названия
своих проектов. Этот проект с ними не связан, и они его не поддерживают.
