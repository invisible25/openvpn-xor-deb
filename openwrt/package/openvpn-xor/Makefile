# openvpn-xor — OpenVPN с XOR Tunnelblick и scramble v2.1 вместо штатного openvpn-openssl.
#
# Основа — net/openvpn из openwrt/packages, ветка openwrt-24.10 (коммит — в
# openwrt/sources.lock, STOCK_COMMIT): те же init-скрипт, /etc/config/openvpn,
# hotplug и флаги configure. Поэтому пакет подхватывает готовые настройки и работает с
# luci-app-openvpn, который про него ничего не знает. Файлы files/ — копия без правок.
#
# Чем отличается от штатного:
#  - только OpenSSL: scramble v2.1 написан на его API (ChaCha20, HMAC);
#  - без DCO: обмен пакетами в ядре идёт мимо кода обфускации;
#  - исходник приходит уже пропатченным (openwrt/build.sh), каталога patches/ нет:
#    патчи берутся из build/patches/ — тех же, что стоят на нодах.
#
# Это свободное ПО под GNU General Public License v2, см. LICENSE.

include $(TOPDIR)/rules.mk

PKG_NAME:=openvpn-xor

# PKG_VERSION и PKG_RELEASE. Файл пишет openwrt/build.sh из build/sources.lock и
# openwrt/REVISION: версия, записанная здесь второй раз, однажды разошлась бы.
include ./version.mk

# PKG_SOURCE_URL намеренно нет: этого архива нет нигде в сети, он собран из
# проверенного тарбола и положен в dl/. Сумму сверяет in-sdk.sh — без адреса
# OpenWrt сам её не проверяет.
PKG_SOURCE:=$(PKG_NAME)-$(PKG_VERSION).tar.gz

PKG_MAINTAINER:=invisible25 <invisible25@users.noreply.github.com>

PKG_INSTALL:=1
# Обязателен: патч v2.1 добавляет scramble2.c в src/openvpn/Makefile.am.
PKG_FIXUP:=autoreconf
PKG_BUILD_PARALLEL:=1
PKG_BUILD_FLAGS:=gc-sections
PKG_LICENSE:=GPL-2.0
PKG_LICENSE_FILES:=COPYING
PKG_CPE_ID:=cpe:/a:openvpn:openvpn

include $(INCLUDE_DIR)/package.mk

define Package/openvpn-xor
  TITLE:=OpenVPN with XOR and scramble v2.1 (OpenSSL)
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=VPN
  URL:=https://github.com/invisible25/openvpn-xor-deb
  DEPENDS:=+kmod-tun +libcap-ng +liblzo +liblz4 +libopenssl
  PROVIDES:=openvpn openvpn-crypto
  CONFLICTS:=openvpn-openssl openvpn-mbedtls openvpn-wolfssl
endef

define Package/openvpn-xor/description
  OpenVPN client and server with Tunnelblick XOR obfuscation (scramble obfuscate)
  and scramble v2.1. Drop-in replacement for openvpn-openssl: same init script
  and /etc/config/openvpn. Plain OpenVPN connections work as usual.
endef

CONFIGURE_VARS += \
	IPROUTE=/sbin/ip \
	NETSTAT=/sbin/netstat

# Набор — как у штатного openvpn-openssl по умолчанию, кроме DCO. Без management:
# он не нужен ни init-скрипту, ни LuCI, а место на флеше 16 МБ на счету.
define Build/Configure
	$(call Build/Configure/Default, \
		--enable-small \
		--disable-selinux \
		--disable-systemd \
		--disable-plugins \
		--disable-debug \
		--disable-pkcs11 \
		--enable-lzo \
		--enable-lz4 \
		--disable-x509-alt-username \
		--disable-management \
		--enable-fragment \
		--disable-iproute2 \
		--enable-port-share \
		--disable-dco \
		--with-crypto-library=openssl \
		--with-openssl-engine=no \
	)
endef

# Проверка ядра v2.1 на процессоре цели. Собирается здесь, а не отдельным шагом,
# чтобы компилятор и флаги были ровно те же, что у пакета (MIPS16, оптимизация,
# hardening): ошибка кодогенерации с другими флагами не проявилась бы. Файл
# vectors/ подкладывает build.sh; в пакет ничего из этого не попадает.
# Каталог тулчейна в rpath-link — ради libatomic, который нужен libcrypto на MIPS и ARM.
define Build/Compile
	$(call Build/Compile/Default)
	$(if $(wildcard ./vectors/test_scramble2.c), \
		$(INSTALL_DIR) $(TOPDIR)/ivpn-vectors && \
		$(TARGET_CC) $(TARGET_CPPFLAGS) $(TARGET_CFLAGS) \
			-I$(STAGING_DIR)/usr/include -I$(PKG_BUILD_DIR)/src/openvpn \
			-o $(TOPDIR)/ivpn-vectors/test_scramble2 \
			./vectors/test_scramble2.c $(PKG_BUILD_DIR)/src/openvpn/scramble2.c \
			$(TARGET_LDFLAGS) -L$(STAGING_DIR)/usr/lib \
			-Wl$(comma)-rpath-link$(comma)$(STAGING_DIR)/usr/lib:$(TOOLCHAIN_DIR)/lib -lcrypto \
	)
endef

define Package/openvpn-xor/conffiles
/etc/config/openvpn
/etc/openvpn.user
endef

define Package/openvpn-xor/install
	$(INSTALL_DIR) \
		$(1)/usr/sbin \
		$(1)/usr/share/openvpn \
		$(1)/etc/init.d \
		$(1)/etc/config \
		$(1)/etc/openvpn \
		$(1)/lib/functions \
		$(1)/lib/upgrade/keep.d \
		$(1)/usr/libexec \
		$(1)/etc/hotplug.d/openvpn

	$(INSTALL_BIN) $(PKG_INSTALL_DIR)/usr/sbin/openvpn $(1)/usr/sbin/
	$(INSTALL_BIN) files/openvpn.init $(1)/etc/init.d/openvpn
	$(INSTALL_BIN) files/usr/libexec/openvpn-hotplug $(1)/usr/libexec/openvpn-hotplug
	$(INSTALL_DATA) files/lib/functions/openvpn.sh $(1)/lib/functions/openvpn.sh
	$(INSTALL_DATA) files/etc/hotplug.d/openvpn/01-user $(1)/etc/hotplug.d/openvpn/01-user
	$(INSTALL_DATA) files/etc/openvpn.user $(1)/etc/openvpn.user
	$(INSTALL_DATA) files/openvpn.options $(1)/usr/share/openvpn/openvpn.options
	$(INSTALL_CONF) files/openvpn.config $(1)/etc/config/openvpn
	$(INSTALL_DATA) files/openvpn.upgrade $(1)/lib/upgrade/keep.d/openvpn
endef

$(eval $(call BuildPackage,openvpn-xor))
