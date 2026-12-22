# Тулчейн Entware для одной архитектуры: buildroot на закреплённом коммите,
# собранные tools и toolchain, а также библиотеки, с которыми линкуется OpenVPN.
#
# Готовых образов с тулчейном у Entware нет (Entware/docker — только пустая
# система для сборки), а сборка с нуля — около часа на архитектуру. Поэтому
# тулчейн собирается один раз и хранится в ghcr.io, а сборка пакета занимает минуты.
#
# Debian 13 — на нём собирают сами авторы Entware (Entware/docker@9a714d4acd16).
# Тег с датой — для чтения, действует digest. Версии пакетов apt не закреплены:
# снимок Debian сменится, но собранный образ уже лежит в реестре под своим тегом.
FROM debian:trixie-20261218@sha256:db311a288aef4e4e0a3c2c1de9a948150774c7a16ac449fc117c899faff8902c

LABEL org.opencontainers.image.source="https://github.com/invisible25/openvpn-xor-deb" \
      org.opencontainers.image.description="Entware toolchain for OpenVPN with XOR and scramble v2.1" \
      org.opencontainers.image.licenses="GPL-2.0-only"

# Список — из Dockerfile Entware без того, что нужно только человеку или другим
# пакетам (mc, clang, qemu-utils, pip). Пакетов из PyPI намеренно нет: у Entware
# они ставятся без версий, а ни тулчейну, ни нашим библиотекам не нужны.
RUN export DEBIAN_FRONTEND=noninteractive \
 && apt-get update -qq \
 && apt-get install -y -qq \
      bzip2 build-essential ca-certificates curl file flex g++-multilib gawk \
      gcc-multilib gettext git libdw-dev libelf-dev libncurses-dev libssl-dev \
      patch perl python3 python3-pyelftools python3-setuptools rsync swig \
      unzip wget xz-utils zlib1g-dev zstd \
 && rm -rf /var/lib/apt/lists/* \
 && useradd -m -s /bin/bash me

ENV LANG=C.UTF-8
COPY sources.lock build.sh /toolchain/

# Buildroot отказывается работать от root.
USER me
WORKDIR /home/me
ARG ARCH
# Одной командой: удалённое в следующем слое всё равно осталось бы в образе.
RUN bash /toolchain/build.sh "$ARCH"

WORKDIR /home/me/Entware
