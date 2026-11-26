#!/usr/bin/env bash
set -Eeuo pipefail

CI_DIR="${CI_DIR:-$PWD/ci}"
GIT_CLONE_RETRY_COUNT="${GIT_CLONE_RETRY_COUNT:-3}"

clone_with_retry() {
  local target_dir="$1"
  shift
  local attempt
  for ((attempt = 1; attempt <= GIT_CLONE_RETRY_COUNT; attempt++)); do
    rm -rf "$target_dir"
    if git clone "$@" "$target_dir"; then
      return 0
    fi
    if [ "$attempt" -lt "$GIT_CLONE_RETRY_COUNT" ]; then
      echo "git clone failed; retrying ($((attempt + 1))/$GIT_CLONE_RETRY_COUNT)..." >&2
      sleep $((attempt * 3))
    fi
  done
  echo "Error: git clone failed after $GIT_CLONE_RETRY_COUNT attempts" >&2
  return 1
}

git_sparse_clone() {
  local branch="$1"
  local repo_url="$2"
  shift 2
  local tmp_dir
  tmp_dir="$(mktemp -d)"
  clone_with_retry "$tmp_dir/repo" \
    --depth=1 --no-tags --branch "$branch" --single-branch --filter=blob:none --sparse "$repo_url"
  git -C "$tmp_dir/repo" sparse-checkout set "$@"
  for p in "$@"; do
    local dst="package/$(basename "$p")"
    rm -rf "$dst"
    mv "$tmp_dir/repo/$p" "$dst"
  done
  rm -rf "$tmp_dir"
}

echo "==> [1/7] Unlock 1.608GHz / 1.8GHz OPP in ipq6000-re-ss-01.dts"
DTS="target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6000-re-ss-01.dts"
test -f "$DTS"
sed -i '/opp-1608000000 {/,/};/ s/opp-supported-hw = <0x1>;/opp-supported-hw = <0xf>;/' "$DTS"
sed -i '/opp-1800000000 {/,/};/ s/opp-supported-hw = <0x1>;/opp-supported-hw = <0xf>;/' "$DTS"
grep -A2 -E 'opp-(1608000000|1800000000)' "$DTS"
test "$(grep -A2 -E 'opp-(1608000000|1800000000)' "$DTS" | grep -c 'opp-supported-hw = <0xf>;')" -eq 2

echo "==> [2/7] Keep default LAN IP 192.168.1.1 and customize hostname / build mark"
sed -i "s/hostname='.*'/hostname='LibWrt'/g" package/base-files/files/bin/config_generate
LUCI_SYS_JS="feeds/luci/modules/luci-mod-status/htdocs/luci-static/resources/view/status/include/10_system.js"
if [ -f "$LUCI_SYS_JS" ]; then
  BUILD_DATE="$(TZ=Asia/Shanghai date '+%Y-%m-%d %H:%M')"
  sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ dsr38-AX1800Pro-1G $BUILD_DATE')/g" "$LUCI_SYS_JS" || true
fi

echo "==> [3/7] Upgrade Golang toolchain in feeds to 1.27 (laipeng668/packages)"
rm -rf feeds/packages/lang/golang
git_sparse_clone master https://github.com/laipeng668/packages.git lang/golang
rm -rf feeds/packages/lang/golang
mv package/golang feeds/packages/lang/golang

echo "==> [4/7] Install sbwml/luci-app-mosdns v5 + mosdns 5.3.4-15 (30 patches)"
rm -rf feeds/packages/net/mosdns package/feeds/packages/mosdns package/mosdns package/luci-app-mosdns package/geo2txt
tmp_mos="$(mktemp -d)"
clone_with_retry "$tmp_mos/src" --depth=1 --no-tags --branch v5 --single-branch https://github.com/sbwml/luci-app-mosdns.git
mv "$tmp_mos/src/luci-app-mosdns" package/luci-app-mosdns
mv "$tmp_mos/src/geo2txt" package/geo2txt
rm -rf "$tmp_mos"
cp -a "$CI_DIR/packages/mosdns" package/mosdns

echo "==> [5/7] Install Passwall / Passwall2 / OpenClash / Nikki"
rm -rf feeds/packages/net/{chinadns-ng,dns2socks,geoview,hysteria,ipt2socks,microsocks,naiveproxy,shadow-tls,shadowsocks-rust,shadowsocksr-libev,simple-obfs,tcping,trojan-plus,tuic-client,v2ray-geodata,v2ray-plugin,xray-core,xray-plugin}
rm -rf feeds/luci/applications/{luci-app-passwall,luci-app-passwall2,luci-app-openclash}
rm -rf package/passwall-packages package/luci-app-passwall package/luci-app-passwall2 package/luci-app-openclash package/luci-app-nikki package/nikki package/mihomo-meta

clone_with_retry package/passwall-packages --depth=1 --no-tags --branch main --single-branch https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git
# Keep ImmortalWrt 25.12 sing-box (1.12.x) for HomeProxy compatibility and smartdns (48.4) for luci-app-smartdns
rm -rf package/passwall-packages/sing-box package/passwall-packages/smartdns

tmp_pw="$(mktemp -d)"
clone_with_retry "$tmp_pw/pw1" --depth=1 --no-tags --branch main --single-branch https://github.com/Openwrt-Passwall/openwrt-passwall.git
mv "$tmp_pw/pw1/luci-app-passwall" package/luci-app-passwall
clone_with_retry "$tmp_pw/pw2" --depth=1 --no-tags --branch main --single-branch https://github.com/Openwrt-Passwall/openwrt-passwall2.git
mv "$tmp_pw/pw2/luci-app-passwall2" package/luci-app-passwall2
rm -rf "$tmp_pw"

tmp_oc="$(mktemp -d)"
clone_with_retry "$tmp_oc/oc" --depth=1 --no-tags --branch master --single-branch https://github.com/vernesong/OpenClash.git
mv "$tmp_oc/oc/luci-app-openclash" package/luci-app-openclash
rm -rf "$tmp_oc"

tmp_nk="$(mktemp -d)"
clone_with_retry "$tmp_nk/nk" --depth=1 --no-tags --branch main --single-branch https://github.com/nikkinikki-org/OpenWrt-nikki.git
mv "$tmp_nk/nk/luci-app-nikki" package/luci-app-nikki
mv "$tmp_nk/nk/nikki" package/nikki
mv "$tmp_nk/nk/mihomo-meta" package/mihomo-meta
rm -rf "$tmp_nk"

echo "==> [6/7] Install OpenList2 & Partexp"
rm -rf package/luci-app-openlist2 package/openlist2 package/luci-app-partexp
tmp_ext="$(mktemp -d)"
clone_with_retry "$tmp_ext/ol2" --depth=1 --no-tags --branch main --single-branch https://github.com/sbwml/luci-app-openlist2.git
mv "$tmp_ext/ol2/luci-app-openlist2" package/luci-app-openlist2
mv "$tmp_ext/ol2/openlist2" package/openlist2
clone_with_retry "$tmp_ext/pe" --depth=1 --no-tags --branch main --single-branch https://github.com/sirpdboy/luci-app-partexp.git
mv "$tmp_ext/pe/luci-app-partexp" package/luci-app-partexp
rm -rf "$tmp_ext"

echo "==> [7/7] Stage rootfs overlay & refresh feed indexes"
rm -rf files
cp -a "$CI_DIR/files" files
chmod +x files/usr/sbin/tcpcong files/usr/bin/nss-status files/etc/uci-defaults/99-arthur-custom

# Remove broken feed symlinks before re-indexing
find package/feeds -xtype l -delete 2>/dev/null || true
./scripts/feeds update -i -a
./scripts/feeds install -a
