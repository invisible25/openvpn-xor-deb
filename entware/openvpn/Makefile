# OpenVPN с XOR и scramble v2.1 для Entware (Keenetic).
#
# Рецепт — последний OpenVPN 2.6.x самого Entware (коммит — в
# ../toolchain/sources.lock), чтобы пакет ставился поверх штатного и вёл себя так
# же: то же имя, файлы, зависимости и ключи configure. Отличия:
#  - исходник приходит уже пропатченным (../prepare.sh): buildroot накладывает
#    патчи с подгонкой, а наш 50-й обязан лечь без неё;
#  - оставлен один вариант, с OpenSSL: scramble v2.1 без него не работает;
#    поэтому же ключи configure записаны прямо, а не через Config.in;
#  - рядом с пакетом собирается test_scramble2 — проверка v2.1 на процессоре цели.
#
# Значения в @...@ подставляет ../prepare.sh. Файл — шаблон, сам он не собирается.

include $(TOPDIR)/rules.mk

PKG_NAME:=openvpn
PKG_VERSION:=@OVPN_VERSION@
PKG_RELEASE:=@IVPN_REVISION@

# Файл с этим именем кладёт в dl/ ../build-in-container.sh, скачивания нет. Адрес
# нужен buildroot, чтобы вообще проверить сумму; имя отличается от штатного, иначе
# при ошибке зеркала Entware подсунули бы исходник без патчей.
PKG_SOURCE:=openvpn-@OVPN_VERSION@-ivpn@IVPN_REVISION@.tar.gz
PKG_SOURCE_URL:=https://github.com/invisible25/openvpn-xor-deb
PKG_HASH:=@TARBALL_SHA256@

PKG_MAINTAINER:=

PKG_INSTALL:=1
# Обязательно: 50-й патч правит Makefile.am, и без пересоздания Makefile.in файл
# scramble2.c не попал бы в сборку.
PKG_FIXUP:=autoreconf
PKG_BUILD_PARALLEL:=1
PKG_BUILD_FLAGS:=gc-sections
PKG_LICENSE:=GPL-2.0
PKG_CPE_ID:=cpe:/a:openvpn:openvpn

include $(INCLUDE_DIR)/package.mk

define Package/openvpn-openssl
  TITLE:=Open source VPN solution using OpenSSL
  SECTION:=net
  CATEGORY:=Network
  URL:=http://openvpn.net
  SUBMENU:=VPN
  DEPENDS:=+libcap-ng +liblzo +liblz4 +libopenssl
  PROVIDES:=openvpn openvpn-crypto
endef

CONFIGURE_VARS += \
	IPROUTE=/opt/sbin/ip \
	NETSTAT=/opt/bin/netstat \
	IFCONFIG=/opt/sbin/ifconfig \
	ROUTE=/opt/sbin/route

# --disable-dco: DCO обходит код, в котором живут XOR и v2.1.
define Build/Configure
	$(call Build/Configure/Default, \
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

# test_scramble2.c приходит из src/ этого пакета. Флаги — те же, что у openvpn:
# проверять надо тот код, который компилятор делает для роутера. В пакет не входит.
define Build/Compile
	$(call Build/Compile/Default)
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_CPPFLAGS) -I$(STAGING_DIR)/opt/include \
		-I$(PKG_BUILD_DIR)/src/openvpn \
		-o $(PKG_BUILD_DIR)/test_scramble2 \
		$(PKG_BUILD_DIR)/test_scramble2.c $(PKG_BUILD_DIR)/src/openvpn/scramble2.c \
		$(TARGET_LDFLAGS) -L$(STAGING_DIR)/opt/lib \
		-Wl,-rpath-link=$(STAGING_DIR)/opt/lib:$(TOOLCHAIN_DIR)/lib -lcrypto
endef

define Package/openvpn-openssl/conffiles
/opt/etc/openvpn
/opt/etc/openvpn.user
endef

define Package/openvpn-openssl/install
	$(INSTALL_DIR) \
		$(1)/opt/sbin \
		$(1)/opt/etc/init.d \
		$(1)/opt/etc/openvpn \
		$(1)/opt/lib/upgrade/keep.d
	$(INSTALL_BIN) $(PKG_INSTALL_DIR)/opt/sbin/openvpn $(1)/opt/sbin/
	$(INSTALL_BIN) ./files/S20openvpn $(1)/opt/etc/init.d/
	$(INSTALL_DATA) ./files/openvpn.upgrade $(1)/opt/lib/upgrade/keep.d/openvpn
endef

$(eval $(call BuildPackage,openvpn-openssl))
