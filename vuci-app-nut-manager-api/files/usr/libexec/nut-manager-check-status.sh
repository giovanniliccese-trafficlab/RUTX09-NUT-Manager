#!/bin/sh
CONFIG_PRESENT="false"
[ -f /etc/config/nut_manager ] && CONFIG_PRESENT="true"
DRIVER_SAVED=$(uci -q get nut_manager.driver.driver)

# Verifica nut-server e nut-upsmon (non piu' nut-client che non esiste)
PACKAGES_INSTALLED="false"
if opkg list-installed 2>/dev/null | grep -q "^nut-server " && \
   opkg list-installed 2>/dev/null | grep -q "^nut-upsmon "; then
	PACKAGES_INSTALLED="true"
fi

# Verifica libusb-compat4 (feed 24.10): senza questa libreria usbhid-ups fallisce
# con "Error loading shared library libusb-0.1.so.4"
LIBUSB_INSTALLED="false"
if opkg list-installed 2>/dev/null | grep -q "^libusb-compat4 " && \
   [ -f /usr/local/usr/lib/libusb-0.1.so.4 ]; then
	LIBUSB_INSTALLED="true"
fi

DRIVER_PKG_INSTALLED="false"
if [ -n "$DRIVER_SAVED" ]; then
	opkg list-installed 2>/dev/null | grep -q "^nut-driver-${DRIVER_SAVED} " && DRIVER_PKG_INSTALLED="true"
fi

# Vedi nut-manager-fix-acl.sh per la storia completa del bug (symlink /usr/share, mount overlay
# scoped su /usr/lib/lua/api/services - un bridge piu' ampio su tutta /usr/lib e' stato provato e
# REVERTITO perche' rompeva opkg remove/install - e necessita' di "ubus call session reload_acls").
# acl.d: bridge a symlink. path.d: nessun bridge necessario (uhttpd lo trova gia' da solo sotto
# dest-root). /usr/lib/lua/api/services: bridge a mount overlay. /etc/ld-musl-*.path: riga
# "/usr/local/usr/lib" aggiunta per risolvere le librerie condivise (es. libupsclient,
# libudev) di cui dipendono upsc/upscmd e il driver NUT stesso - senza, il driver muore in
# crash loop istantaneo (procd nasconde lo stderr, confermato lanciandolo a mano).
#
# BUG (rev.1.0.62, confermato dall'utente via SSH su un factory reset pulito): questo controllo
# cercava ancora il VECCHIO workdir "/overlay/root/upper/usr/lib/lua/api/services.work" (upperdir
# condiviso con l'overlay di sistema, difettoso - vedi BUG STORICO GRAVE in nut-manager-fix-acl.sh
# rev.1.0.61). Da quando bridge_dir() usa l'upperdir isolato "/overlay/nut-manager-bridge/...", il
# bridge risultava sempre montato correttamente (confermato: mount, symlink, fix_acl via WebUI
# tutti con esito positivo) ma la checklist mostrava comunque "Permissions bridge active" in
# rosso, perche' il pattern cercato non esisteva piu'. Allineato al nuovo percorso.
ACL_BRIDGE_MOUNTED="false"
LD_MUSL_PATH_FILE=$(ls /etc/ld-musl-*.path 2>/dev/null | head -n1)
if [ "$(readlink /usr/local/share/rpcd/acl.d/nut_manager.json 2>/dev/null)" = "/usr/local/usr/share/rpcd/acl.d/nut_manager.json" ] && \
   mount 2>/dev/null | grep -q "workdir=/overlay/nut-manager-bridge/usr/lib/lua/api/services.work" && \
   [ -f "/usr/lib/lua/api/services/function_nut_manager.lua" ] && \
   [ -n "$LD_MUSL_PATH_FILE" ] && grep -qxF "/usr/local/usr/lib" "$LD_MUSL_PATH_FILE" 2>/dev/null; then
	ACL_BRIDGE_MOUNTED="true"
fi

NUT_CONF_GENERATED="false"
[ -f /etc/nut/ups.conf ] && NUT_CONF_GENERATED="true"

SERVICE_RUNNING="false"
pgrep -f "upsd" >/dev/null 2>&1 && SERVICE_RUNNING="true"

# rev.1.0.72: durante i primi ~100s di uptime il provisioning automatico al boot (vedi
# nut-manager-acl-bridge) potrebbe essere ancora in corso (bridge ritardato a 90s + eventuale
# installazione pacchetti/avvio servizi) - in quella finestra "non ancora in esecuzione" non e'
# un errore reale ma solo "non ancora pronto". La WebUI usa questo flag per mostrare un
# messaggio informativo ("Avvio del servizio in corso...") invece di un avviso di errore.
UPTIME_S=$(cut -d. -f1 /proc/uptime 2>/dev/null); UPTIME_S="${UPTIME_S:-999}"
BOOT_STARTING="false"
if [ "$SERVICE_RUNNING" = "false" ] && [ -n "$DRIVER_SAVED" ] && [ "$UPTIME_S" -lt 100 ] 2>/dev/null; then
	BOOT_STARTING="true"
fi

# rev.1.0.73: nut-manager-apply.sh (dopo un click su "Apply & Restart NUT") puo' lanciare in
# background un ciclo di tentativi di riconnessione (per UPS come il Riello, vedi commenti li'),
# scrivendo il progresso in questo file come "stato:tentativo:totale" (es. "retrying:2:3").
# Lo esponiamo cosi' com'e': e' testo semplice senza virgolette/caratteri speciali, quindi e'
# sicuro incorporarlo direttamente nel JSON.
RETRY_STATUS="-"
[ -f /tmp/.nut-manager-retry-status ] && RETRY_STATUS=$(cat /tmp/.nut-manager-retry-status 2>/dev/null)
RETRY_STATUS="${RETRY_STATUS:--}"

printf '{"config_present": %s, "driver_saved": "%s", "packages_installed": %s, "libusb_installed": %s, "driver_pkg_installed": %s, "acl_bridge_mounted": %s, "nut_conf_generated": %s, "service_running": %s, "boot_starting": %s, "retry_status": "%s"}\n' \
	"$CONFIG_PRESENT" "$DRIVER_SAVED" "$PACKAGES_INSTALLED" "$LIBUSB_INSTALLED" "$DRIVER_PKG_INSTALLED" "$ACL_BRIDGE_MOUNTED" "$NUT_CONF_GENERATED" "$SERVICE_RUNNING" "$BOOT_STARTING" "$RETRY_STATUS"
