#!/bin/sh
# fix-opkg-feed.sh - attiva/corregge il feed OpenWrt 24.10 (NUT 2.8.1 + libusb-compat4)
# e aggiunge l'alias architettura OpenWrt->RUTOS in /etc/opkg/customfeeds.conf
log() { logger -t nut-manager-fixfeed "$1"; }
CUSTOMFEEDS="/etc/opkg/customfeeds.conf"
FEED_NAME="openwrt_packages_new"
TARGET_BRANCH="24.10"
NEED_UPDATE=0

REAL_ARCH=""
[ -f /etc/openwrt_release ] && REAL_ARCH=$(grep '^DISTRIB_ARCH=' /etc/openwrt_release | cut -d"'" -f2)
[ -z "$REAL_ARCH" ] && REAL_ARCH="arm_cortex-a7_neon-vfpv4"

TARGET_URL="https://downloads.openwrt.org/releases/packages-${TARGET_BRANCH}/${REAL_ARCH}/packages/"
TARGET_LINE="src/gz ${FEED_NAME} ${TARGET_URL} [trusted=yes]"

if [ ! -f "$CUSTOMFEEDS" ]; then
	# Confermato su router dopo factory reset: questo file puo' non esistere affatto,
	# non e' garantito dal firmware. Lo creiamo invece di arrenderci.
	mkdir -p "$(dirname "$CUSTOMFEEDS")"
	: > "$CUSTOMFEEDS"
	log "$CUSTOMFEEDS non esisteva, creato vuoto"
fi

# Fix 1: punta il feed nominato a packages-24.10 per l'architettura reale del router
if grep -qE "^src/gz ${FEED_NAME} " "$CUSTOMFEEDS"; then
	if ! grep -qF "$TARGET_URL" "$CUSTOMFEEDS"; then
		sed -i -E "s#^src/gz ${FEED_NAME} .*#${TARGET_LINE}#" "$CUSTOMFEEDS"
		log "feed ${FEED_NAME} aggiornato a packages-${TARGET_BRANCH} (${REAL_ARCH})"
		NEED_UPDATE=1
	fi
else
	echo "$TARGET_LINE" >> "$CUSTOMFEEDS"
	log "feed ${FEED_NAME} aggiunto (packages-${TARGET_BRANCH}, ${REAL_ARCH})"
	NEED_UPDATE=1
fi

# Fix 2: alias architettura OpenWrt -> RUTOS (opkg di RUTOS non conosce
# arm_cortex-a7_neon-vfpv4 di suo, serve l'alias con la stessa priorita' di cortexa7hf-neon-vfpv4)
RUTOS_ARCH_PRIORITY=$(grep -hE '^arch cortexa7hf-neon-vfpv4 ' /etc/opkg/*.conf 2>/dev/null | head -n1 | awk '{print $NF}')
if [ -n "$RUTOS_ARCH_PRIORITY" ]; then
	if ! grep -qE "^arch ${REAL_ARCH} " "$CUSTOMFEEDS" 2>/dev/null; then
		echo "arch ${REAL_ARCH} ${RUTOS_ARCH_PRIORITY}" >> "$CUSTOMFEEDS"
		log "aggiunto alias architettura: ${REAL_ARCH} prio ${RUTOS_ARCH_PRIORITY}"
		NEED_UPDATE=1
	fi
else
	log "WARN: priorita' arch cortexa7hf-neon-vfpv4 non trovata, alias non aggiunto"
fi

[ "$NEED_UPDATE" = "1" ] && opkg update >/tmp/nut-manager-fixfeed.log 2>&1 && log "opkg update rilanciato"
exit 0
