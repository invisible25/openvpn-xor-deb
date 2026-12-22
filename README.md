# openvpn-xor-deb

OpenVPN с обфускацией трафика против распознавания по DPI: пакеты для серверов Debian и
Ubuntu, клиенты для Windows, Android и macOS, сборки для роутеров OpenWrt, Keenetic и Padavan. Одна сборка понимает три режима: обычный
OpenVPN, XOR Tunnelblick (`scramble obfuscate`) и свой `scramble v2.1`.

## Что скачать

| Что | Файл | Где |
|---|---|---|
| Сервер: Debian 12/13, Ubuntu 22.04/24.04/26.04 (amd64) | `.deb` под свою систему | [последний релиз `v*`](https://github.com/invisible25/openvpn-xor-deb/releases/latest), пошагово — [УСТАНОВКА.md](УСТАНОВКА.md) |
| Windows | MSI: amd64 почти всем, arm64 — ноутбукам на Snapdragon, x86 — 32-битной Windows | [релизы `win-*`](https://github.com/invisible25/openvpn-xor-deb/releases?q=win-&expanded=true) |
| Android | APK «Invisible VPN», ставится рядом с OpenVPN for Android | [релизы `android-*`](https://github.com/invisible25/openvpn-xor-deb/releases?q=android-&expanded=true) |
| macOS | DMG Tunnelblick | [релизы `mac-*`](https://github.com/invisible25/openvpn-xor-deb/releases?q=mac-&expanded=true) |
| OpenWrt 24.10 и 25.12 | `.ipk` или `.apk` под свою архитектуру | [релизы `openwrt-*`](https://github.com/invisible25/openvpn-xor-deb/releases?q=openwrt-&expanded=true), [инструкция](openwrt/УСТАНОВКА.md) |
| Keenetic с Entware | `.ipk` под свою архитектуру | [релизы `entware-*`](https://github.com/invisible25/openvpn-xor-deb/releases?q=entware-&expanded=true), [инструкция](entware/УСТАНОВКА.md) |
| Xiaomi 4A 100M, 4C, 4A Gigabit v1 с Padavan | прошивка `.trx` | [релизы `padavan-*`](https://github.com/invisible25/openvpn-xor-deb/releases?q=padavan-&expanded=true), [инструкция](padavan/README.md) |
| iPhone, iPad | своей сборки нет: Passepartout, только XOR | App Store |
| Linux-клиент | тот же `.deb`, что для сервера | релизы `v*` |

Каждый релиз содержит файл `SHA256SUMS*.txt` с контрольными суммами. Установщики
Windows и macOS не подписаны: что разрешить при первом запуске — в
[УСТАНОВКА.md](УСТАНОВКА.md#клиенты).

## Какой клиент какой режим понимает

Режим и ключ обязаны совпадать на сервере и у клиента.

| Клиент | Обычный OpenVPN | `scramble obfuscate` (XOR) | `scramble v2.1` |
|---|---|---|---|
| Наши сборки (`v*` 2.6.24, `win-*`, `android-*`, `mac-*`, `openwrt-*`, `entware-*`, `padavan-*`) | ✅ | ✅ | ✅ |
| Пакет `v*` с OpenVPN 2.7.10 | ✅ | ✅ | — |
| Tunnelblick, Passepartout и другие с XOR-патчем | ✅ | ✅ | — |
| OpenVPN Connect и обычный OpenVPN | ✅ | — | — |

## Пакет для серверов

Пакет — **тонкий overlay**: через `dpkg-divert` подменяет штатный `/usr/sbin/openvpn`
своим бинарём, оригинал сохраняет как `/usr/sbin/openvpn.distrib`. Зависит от штатного
`openvpn` и ставится **поверх** уже развёрнутого сервера (например, скриптом
[angristan/openvpn-install](https://github.com/angristan/openvpn-install)).

| OpenVPN \ система | scramble v2.1 | Debian 12 | Debian 13 | Ubuntu 22.04 | Ubuntu 24.04 | Ubuntu 26.04 |
|---|---|---|---|---|---|---|
| **2.6.24** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **2.7.10** | — | ✅ | ✅ | ✅ | ✅ | ✅ |

Обе версии понимают обычный OpenVPN и XOR. Версии — последние подписанные релизы веток;
XOR-патчи для 2.6.24 взяты от 2.6.23 (у Tunnelblick 2.6.24 ещё нет, патчи ложатся без
подгонки). Ubuntu — только LTS: промежуточные выпуски живут по 9 месяцев. Debian 11
не собирается: его поддержка закончилась в 2026-08.

Имя файла в релизе: `openvpn-xor_<версия>-<ревизия>-<цель>_amd64.deb`, цель — `deb12`, `deb13`,
`ubuntu22.04`, `ubuntu24.04`, `ubuntu26.04`. Внутри пакета версия вида `2.6.24-1~deb12`; GitHub
не принимает `~` в именах файлов, поэтому в имени файла вместо него дефис. Каждый пакет
собран в контейнере той же системы, поэтому зависимости точны (glibc, `libssl3` против
`libssl3t64`), и в CI же установлен поверх штатного openvpn, запущен и откачен.

### Установка
```bash
# взять файл под свою систему (см. таблицу), затем:
apt install ./openvpn-xor_2.6.24-1-deb12_amd64.deb
```
Включение обфускации и подробная пошаговая инструкция — в [УСТАНОВКА.md](УСТАНОВКА.md).

> **Важно:** `scramble` нужен с обеих сторон — клиент тоже должен быть с XOR-патчем
> (наши сборки для Windows, Android и macOS — в релизах `win-*`, `android-*`, `mac-*`; для XOR ещё
> Tunnelblick и другие клиенты с этим патчем). Обычный «OpenVPN Connect» не подойдёт.
> Режим `scramble v2.1` понимают только наши сборки, а на сервере — только пакет **2.6.24** (в 2.7.10 его нет).

### Откат
```bash
apt remove openvpn-xor   # вернёт штатный /usr/sbin/openvpn из .distrib
```

## Для разработчиков: сборка

Как вносить изменения, ставить теги и выпускать — [CONTRIBUTING.md](CONTRIBUTING.md).

Воспроизводимый харнесс — в [`build/`](build/): контейнеры целевых систем (Debian 12/13,
Ubuntu 22.04/24.04/26.04), XOR-патчи Tunnelblick, `--disable-dco`, `--enable-systemd`.
Матрица релиза собирается в CI (`.github/workflows/build.yml`). Нужен Docker.

```bash
bash build/build-all.sh                                   # все цели и версии из build/sources.lock
TARGETS=13 OVPNS_OVERRIDE=2.6.24 bash build/build-all.sh  # одна ячейка
```

Клиенты собираются только в CI: `windows.yml` (openvpn-build), `android.yml`
(ics-openvpn), `mac.yml` (Tunnelblick); подготовка дерева — `windows/prepare.sh`,
`android/prepare.sh`, `mac/prepare.sh`, закреплённые исходники — `*/sources.lock`.

Роутеры — тоже в CI: OpenWrt (`openwrt.yml`, [инструкция](openwrt/УСТАНОВКА.md)), Keenetic с
Entware (`entware.yml`, [инструкция](entware/УСТАНОВКА.md)) и прошивка Padavan для Xiaomi
(`padavan.yml`, [инструкция](padavan/README.md)). CI проверяет их под qemu, на самих
роутерах они ещё не проверены.

### Откуда берутся исходники

Раньше `fetch-sources.sh` скачивал тарболы и патчи из `main` репозитория Tunnelblick
по жёстко заданным версиям. Tunnelblick держит в `main` только последнюю версию
каждой ветки и удаляет предыдущие, поэтому сборка ломалась при каждом их обновлении
(404 на 2.6.20 и 2.7.4).

Теперь:

| Что | Откуда | Проверка |
|---|---|---|
| Тарболы OpenVPN | официальные релизы [OpenVPN/openvpn](https://github.com/OpenVPN/openvpn/releases) — старые не удаляются | SHA-256 из `build/sources.lock` **и** подпись OpenVPN |
| XOR-патчи 02..06 | лежат в `build/patches/<версия>/` прямо в репозитории | коммит Tunnelblick, из которого взяты, записан в `sources.lock` |
| Ключ подписи | `build/keys/openvpn-security.asc` | отпечаток основного ключа закреплён в `sources.lock` |

Любое расхождение останавливает сборку: неподтверждённый код openvpn потом встанет
на все серверы. Подпись сверяется с **основным** ключом
`F554 A368 7412 CFFE BDEF E0A3 12F5 F7B4 2F2B 01E7` (OpenVPN Security Mailing List),
а не с подключом — подключи OpenVPN ротирует.

Патч Tunnelblick `10-route-gateway-dhcp.diff` намеренно не применяется: он про
маршрутизацию через DHCP-шлюз на macOS и к обфускации отношения не имеет.

### scramble v2.1 (свой патч)

`build/patches/2.6.24/50-scramble-v2.1.diff` — обфускация `scramble v2.1 <ключ>`
(ChaCha20 / ChaCha20-Poly1305, защита от повтора, случайные размеры и интервалы).
Формат на проводе задают этот патч и общие векторы `build/scramble2/scramble-v2.1.json`;
эталонная реализация закрыта. Заменяет `scramble v2` и несовместима с ней: строку
`scramble v2` эта сборка отвергает.

Один бинарь понимает три режима, в том числе вперемешку в блоках `<connection>`: обычный
OpenVPN, `scramble obfuscate` (XOR Tunnelblick) и `scramble v2.1`.

Размеры и интервалы сервер сообщает клиентам сам. Меняются они на сервере:
`scramble-policy <пакет от> <пакет до> <паддинг до> <пинг от, %> <пинг до, %>`,
по умолчанию `500 1200 255 60 130`.

Патч ложится поверх XOR Tunnelblick (номера до 49 — его): ядро в отдельном файле
`src/openvpn/scramble2.c` (только OpenSSL и libc), остальное — узкие врезки в `socket.c`,
`forward.c`, `options.c`, `init.c`, `mtu.c`, `ssl.c`, `dco.c`.

Проверки сборки:
- `build/scramble2/test_scramble2.c` — ядро на общих векторах
  `build/scramble2/scramble-v2.1.json`, ещё раз — под ASan и UBSan. По тем же векторам
  проверяется эталонная реализация: при правке формата векторы меняются вместе с ней,
  иначе реализации разойдутся;
- `build/scramble2/loopback.sh` — настоящие сервер и клиент на 127.0.0.1: три режима по
  UDP и TCP, смешанный профиль, чужие клиенты без ответа, срок закрытия чужого TCP, ключ
  не попадает в журнал;
- `build/scramble2/tunnel.sh` — туннель с данными через узкий канал и обновление ключей
  (root, только на раннере);
- `build/scramble2/measure.py` — что видно снаружи: размеры рукопожатия, ритм пингов,
  ответы на зонды (там же).

Сервер и Linux-клиент — 2.6. Тот же патч берёт macOS-клиент: Tunnelblick ещё на 2.6.23, и
патч ложится на неё со смещениями. Android — свой порт на OpenVPN 2.8
(`android/patches/50-scramble-v2.1-openvpn28.diff`), `scramble2.c` и `scramble2.h` в нём
побайтно те же. Версии с v2.1 перечислены в `V21_OVPNS` (`build/sources.lock`):
для них CI требует метку v2.1 в бинаре, а `fetch-sources.sh` — сам патч.
`update-sources.sh` создаёт каталог новой версии только с патчами Tunnelblick —
`50-scramble-v2.1.diff` в него переносится руками (свои патчи накладываются без подгонки,
`--fuzz=0`, поэтому кривой перенос не соберётся).

Скорость: под потоком данных OpenVPN заходит в код отправки управляющих пакетов на
каждом пакете данных, поэтому там нельзя ничего тратить впустую — в 2.1.1 лишние
случайные числа стоили серверу почти половины скорости. `build/scramble2/tunnel.sh`
считает вызовы `RAND_bytes` сервера на пакет (`randcount.c`) и падает выше 0,2.

### Обновление до новых версий

```bash
bash build/update-sources.sh   # нужны curl, jq, gpg
git diff build/                # проверить, что изменилось
bash build/build-all.sh
```

Скрипт берёт последние подписанные версии веток из Tunnelblick, забирает их патчи
и пересчитывает контрольные суммы. Если в lock версия ветки новее, чем у Tunnelblick
(2.6.24 сейчас), она остаётся как есть вместе со своими патчами. Git-снапшоты Tunnelblick (вида `2.5_git_37160ee`)
пропускаются: у них нет подписи OpenVPN, а `_` недопустим в версии deb-пакета.

**Основной ключ подписи OpenVPN действует до 2027-02-07.** После продления OpenVPN
обновите его тем же `update-sources.sh`, иначе проверка подписей начнёт падать.

Контрольные суммы готовых пакетов — `SHA256SUMS.txt` в каждом релизе `v*`.

## Лицензия

GPL-2.0 ([LICENSE](LICENSE)) с исключениями для OpenSSL и Apache-2.0, как у OpenVPN.
Чей код, по какой лицензии и где исходный код выпуска — [NOTICE.md](NOTICE.md).

Проект не связан с OpenVPN Inc, Tunnelblick и OpenVPN for Android; «OpenVPN» —
товарный знак OpenVPN Inc.

## Безопасность и изменения

Об уязвимостях — закрыто, по [SECURITY.md](SECURITY.md), не в issue.
История выпусков — [CHANGELOG.md](CHANGELOG.md).
