# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

include $(TOPDIR)/rules.mk

PKG_NAME:=tailscale
PKG_VERSION:=1.106.6
PKG_RELEASE:=1

# 预编译二进制：不拉源码、不编译
# 不设 PKG_SOURCE（留空即可），避免 buildroot 去下载名为 "none" 的文件
include $(INCLUDE_DIR)/package.mk

define Package/tailscale
	SECTION:=net
	CATEGORY:=Network
	SUBMENU:=VPN
	TITLE:=Tailscale (prebuilt aarch64 binary)
	URL:=https://tailscale.com
	MAINTAINER:=VIKINGYFY
	DEPENDS:=+kmod-tun +ca-bundle
endef

define Package/tailscale/description
	Tailscale is a zero config VPN built on WireGuard.
	This package ships the official prebuilt aarch64 static binary
	and is meant to be used together with luci-app-tailscale.
	No init script is installed; service is managed by luci-app-tailscale.
endef

# ===== 预编译二进制，跳过所有编译步骤 =====
define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
	@echo "tailscale: using prebuilt binary, nothing to compile"
endef

define Package/tailscale/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/usr/sbin/tailscaled $(1)/usr/sbin/tailscaled
	$(LN) tailscaled $(1)/usr/sbin/tailscale
endef

# 不自带 init / config：启停、UCI、防火墙全部由 luci-app-tailscale 接管
define Package/tailscale/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0

uci -q -X show network 2>/dev/null | sed -n 's/^\(network\.[^.]*\.ts_managed\)=.*/\1/p' | while read -r opt; do
	uci -q delete "$$opt"
done
uci -q commit network 2>/dev/null || :

for sid in tailscale_zone tailscale_fwd_ts_lan tailscale_fwd_lan_ts tailscale_fwd_ts_wan tailscale_fwd_wan_ts; do
	uci -q delete "firewall.$$sid"
done
uci -q commit firewall 2>/dev/null || :

exit 0
endef

define Package/tailscale/postrm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
rm -f /usr/sbin/tailscale
exit 0
endef

$(eval $(call BuildPackage,tailscale))
