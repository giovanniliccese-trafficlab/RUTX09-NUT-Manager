#!/bin/sh
# nut-manager-install.sh [driver-name]
# <driver-name> (opzionale) = nome BARE (es. "usbhid-ups"), prefisso "nut-driver-" aggiunto
# internamente. Pacchetti di BASE (feed OpenWrt 24.10, NUT 2.8.1), sempre installati
# indipendentemente dal driver: libusb-compat4, nut-common, nut-server, nut-upsmon, nut-upsc,
# nut-upscmd (non esiste nut-client, i componenti sono granulari). libusb-compat4 va installato
# PRIMA del driver, altrimenti usbhid-ups fallisce con "Error loading shared library
# libusb-0.1.so.4".
# nut-upscmd (tab "Comandi" del restyling UI): confermato via SSH che NON era tra i pacchetti
# gia' installati in precedenza (il binario "upscmd" risultava assente dall'intero filesystem,
# non un problema di dest-root/PATH come in altri casi - "which upsc" conferma infatti che
# /usr/local/usr/bin (dove finiscono i binari di questi pacchetti granulari) e' gia' sul PATH,
# quindi una volta installato "upscmd" sara' invocabile cosi' com'e', senza bisogno di altri
# bridge/symlink).
# rev.1.0.70: <driver-name> diventa OPZIONALE. Senza argomento, installa SOLO i pacchetti di
# base (usato dal boot automatico, che deve garantirli SEMPRE, scelto un driver o no - richiesta
# esplicita dell'utente: "la prima cosa che dovrebbe fare e' controllare la presenza del server
# nut e delle sue parti correlate"). Con argomento, installa anche il pacchetto driver specifico
# (comportamento invariato, usato dal bottone "Install"/dall'auto-install dopo il Save & Apply
# della WebUI). Non disinstalla MAI un pacchetto driver scelto in precedenza - richiesta
# esplicita dell'utente, gia' valida anche prima di questa modifica.
log() { logger -t nut-manager-install "$1"; }
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER_NAME="$1"
PKGS="libusb-compat4 nut-common nut-server nut-upsmon nut-upsc nut-upscmd"
if [ -n "$DRIVER_NAME" ]; then
	PKGS="$PKGS nut-driver-${DRIVER_NAME}"
else
	log "nessun driver specificato, installo solo i pacchetti di base"
fi
"$SCRIPT_DIR/fix-opkg-feed.sh"
opkg update >/tmp/nut-manager-install.log 2>&1
FAILED=0
for pkg in $PKGS; do
	if ! opkg list-installed 2>/dev/null | grep -q "^${pkg} "; then
		opkg install --force-depends --force-checksum "$pkg" >>/tmp/nut-manager-install.log 2>&1
		if [ $? -ne 0 ]; then log "fallito: $pkg"; FAILED=1
		else log "installato: $pkg"; fi
	else log "gia' installato: $pkg"; fi
done
exit $FAILED
