#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#移除luci-app-attendedsysupgrade
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "/attendedsysupgrade/d" {} +
#修改默认主题
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" {} +
#修改immortalwrt.lan关联IP
find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/10.0.0.1/g" {} +

#修改系统版本显示：仅保留第一段，并自定义为 ImmortalWRT SNAPSHOT 26.341.31641
find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(L\.isObject(boardinfo\.release) ? boardinfo\.release\.description + ' \/ ' : '') + (luciversion || '')/L.isObject(boardinfo.release) ? boardinfo.release.description : ''/g" {} +
sed -i "s/DISTRIB_DESCRIPTION=.*/DISTRIB_DESCRIPTION='ImmortalWRT SNAPSHOT 26.341.31641'/" ./package/base-files/files/etc/openwrt_release
find ./include/ ./package/base-files/ -type f -name "version.mk" -exec sed -i "s/VERSION_NUMBER:=\$(if \$(VERSION_NUMBER),\$(VERSION_NUMBER),SNAPSHOT)/VERSION_NUMBER:=SNAPSHOT 26.341.31641/g" {} +

#修改默认WIFI账号密码及国家代码为China
WIFI_UC="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
ROUTER_TOOL="./package/emortal/luci-app-router-tool/root/etc/config/router-tool"
for file in "$ROUTER_TOOL" "$WIFI_UC"; do
	[ -f "$file" ] && sed -i "s/ssid '.*'/ssid '$WRT_SSID'/g; s/key '.*'/key '$WRT_WORD'/g" "$file"
done
# 强制设置无线国家代码为 CN (China)
[ -f "$WIFI_UC" ] && sed -i "s/country='.*'/country='CN'/g; s/country = '.*'/country = 'CN'/g" "$WIFI_UC"
find ./package/kernel/mac80211/ ./package/network/config/wifi-scripts/ -type f -exec sed -i "s/country='00'/country='CN'/g; s/country=00/country=CN/g" {} +
find ./package/ -type f \( -name "*mtwifi*" -o -name "*wireless*" \) -exec sed -i "s/CountryCode=US/CountryCode=CN/g; s/CountryRegion=.*/CountryRegion=1/g; s/CountryRegionABand=.*/CountryRegionABand=0/g" {} + 2>/dev/null
CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址为10.0.0.1
sed -i "s/192\.168\.[0-9]*\.[0-9]*/10.0.0.1/g" $CFG_FILE
#修改默认主机名为S20P
sed -i "s/hostname='.*'/hostname='S20P'/g" $CFG_FILE

#配置文件修改
echo "CONFIG_PACKAGE_luci=y" >> ./.config
echo "CONFIG_LUCI_LANG_zh_Hans=y" >> ./.config
echo "CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME-config=y" >> ./.config

#引入私有扩展配置
if [ -f "$GITHUB_WORKSPACE/Config/PRIVATE.txt" ]; then
	echo "Applying private configurations from PRIVATE.txt..."
	cat $GITHUB_WORKSPACE/Config/PRIVATE.txt >> ./.config
fi

#手动调整的插件
if [ -n "$WRT_PACKAGE" ]; then
	echo -e "$WRT_PACKAGE" >> ./.config
fi

#高通平台调整
DTS_PATH="./target/linux/qualcommax/dts/"
if [[ "${WRT_TARGET^^}" == *"QUALCOMMAX"* ]]; then
	#无WIFI配置调整Q6大小
	if [[ "$WRT_WIFI" == "WIFI-NO" ]]; then
		find $DTS_PATH -type f ! -iname '*nowifi*' -exec sed -i 's/ipq\(6018\|8074\).dtsi/ipq\1-nowifi.dtsi/g' {} +
		echo "qualcommax set up nowifi successfully!"
	fi
fi

# 彻底禁止编译易哈希校验失败的 shadowsocks-rust 组件
sed -i '/shadowsocks-rust/d; /Shadowsocks_Rust/d' ./.config
echo "CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Client=n" >> ./.config
echo "CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Server=n" >> ./.config
# 首次开机自动配置：切换国内高速源 + 修复 NTFS/FAT 自动挂载中文乱码 + 设置共享编码
mkdir -p ./package/base-files/files/etc/uci-defaults
cat << 'EOF' > ./package/base-files/files/etc/uci-defaults/99-custom-init
#!/bin/sh

# 1. 替换软件源为国内浙大镜像站（完整支持 snapshots 快照源）
if [ -f /etc/apk/repositories.d/distfeeds.list ]; then
    sed -i 's|https://downloads.immortalwrt.org|https://mirrors.zju.edu.cn/immortalwrt|g' /etc/apk/repositories.d/distfeeds.list
fi
if [ -f /etc/opkg/distfeeds.conf ]; then
    sed -i 's|https://downloads.immortalwrt.org|https://mirrors.zju.edu.cn/immortalwrt|g' /etc/opkg/distfeeds.conf
fi
# 2. 修复 automount 热插拔自动挂载脚本：强制 NTFS 和 FAT32 默认开启 iocharset=utf8
for f in /etc/hotplug.d/block/*mount*; do
    if [ -f "$f" ]; then
        sed -i 's/-t ntfs /-t ntfs -o iocharset=utf8 /g' "$f"
        sed -i 's/-t ntfs3 /-t ntfs3 -o nls=utf8,force /g' "$f"
        sed -i 's/-t vfat /-t vfat -o iocharset=utf8 /g' "$f"
    fi
done

# 3. 同步设置全局 fstab 匿名自动挂载默认编码
uci set fstab.@global[0].anon_mount='1'
uci commit fstab

# 4. 确保 Samba4 / ksmbd 共享全局使用 UTF-8 编码
if [ -f /etc/samba/smb.conf.template ]; then
    grep -q "unix charset" /etc/samba/smb.conf.template || sed -i '/\[global\]/a \\tunix charset = UTF-8\n\tdos charset = CP936' /etc/samba/smb.conf.template
fi

exit 0
EOF
chmod +x ./package/base-files/files/etc/uci-defaults/99-custom-init

