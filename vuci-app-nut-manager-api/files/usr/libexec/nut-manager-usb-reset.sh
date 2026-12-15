#!/bin/sh
# nut-manager-usb-reset.sh - forza un soft-disconnect/reconnect del device USB dell'UPS senza
# bisogno di scollegare fisicamente il cavo (richiesto dall'utente: il driver riello_usb a volte
# si blocca - bug noto e documentato anche a monte, https://github.com/networkupstools/nut/issues/2159
# - e un semplice "Apply & Restart NUT" (restart del servizio) non basta, serve l'equivalente di
# staccare/riattaccare il cavo USB, che l'utente ha confermato funzionare sempre a mano).
#
# Tecnica: individua il device USB per vendor:product (04b4:5500 = "USB to Serial", Cypress
# Semiconductor - il chip USB-seriale usato dal Riello, confermato dall'utente via SSH: path
# tipico /sys/bus/usb/devices/1-1, ma cerchiamo per vendor:product e non per path fisso, perche'
# la porta USB fisica puo' cambiare). Scrivere 0 poi 1 nel suo file sysfs "authorized" fa si'
# che il kernel tratti il device ESATTAMENTE come un disconnect+reconnect fisico - nessuna
# modifica a /etc/hotplug.d o ad altre directory delicate (vedi storia boot-lockout in project
# memory: li' la lezione imparata e' di non toccare directory di sistema usate dal boot; questo
# script invece agisce solo su un singolo file sysfs del device USB specifico, su richiesta
# manuale dell'utente, non durante il boot).

log() { logger -t nut-manager-usb-reset "$1"; }

RIELLO_VID="04b4"
RIELLO_PID="5500"
STATUS_FILE="/tmp/.nut-manager-retry-status"
RETRY_PIDFILE="/tmp/.nut-manager-retry.pid"

find_libexec() {
	for base in "" "/usr/local"; do
		[ -x "${base}/usr/libexec/$1" ] && echo "${base}/usr/libexec/$1" && return 0
	done
	return 1
}
find_initd() {
	for base in "" "/usr/local"; do
		[ -x "${base}/etc/init.d/$1" ] && echo "${base}/etc/init.d/$1" && return 0
	done
	return 1
}

find_riello_usb_path() {
	for d in /sys/bus/usb/devices/*; do
		[ -f "$d/idVendor" ] || continue
		[ -f "$d/idProduct" ] || continue
		v=$(cat "$d/idVendor" 2>/dev/null)
		p=$(cat "$d/idProduct" 2>/dev/null)
		if [ "$v" = "$RIELLO_VID" ] && [ "$p" = "$RIELLO_PID" ]; then
			echo "$d"
			return 0
		fi
	done
	return 1
}

USB_PATH=$(find_riello_usb_path)
if [ -z "$USB_PATH" ] || [ ! -w "$USB_PATH/authorized" ]; then
	echo "usb_reset_failed:0:0" > "$STATUS_FILE"
	log "ERRORE: dispositivo USB UPS (vendor:product ${RIELLO_VID}:${RIELLO_PID}) non trovato o file 'authorized' non scrivibile"
	echo "Dispositivo USB non trovato (vendor:product ${RIELLO_VID}:${RIELLO_PID}) - controlla che l'UPS sia collegato."
	exit 1
fi
log "dispositivo USB UPS trovato: $USB_PATH"

# se un ciclo di retry/apply precedente e' ancora vivo, fermiamolo prima - stessa logica di
# nut-manager-apply.sh, evita che due cicli si accavallino sui riavvii di nut-server
if [ -f "$RETRY_PIDFILE" ]; then
	OLDPID=$(cat "$RETRY_PIDFILE" 2>/dev/null)
	[ -n "$OLDPID" ] && kill "$OLDPID" 2>/dev/null
fi

echo "usb_resetting:0:0" > "$STATUS_FILE"

# ferma i servizi PRIMA di staccare il device, cosi' driver/libusb non restano con un handle
# aperto su un device che sta per sparire (evita stati ancora piu' confusi del semplice blocco
# che stiamo cercando di risolvere)
INITD_SERVER=$(find_initd "nut-server")
INITD_MONITOR=$(find_initd "nut-monitor")
[ -n "$INITD_MONITOR" ] && "$INITD_MONITOR" stop >/dev/null 2>&1
[ -n "$INITD_SERVER" ] && "$INITD_SERVER" stop >/dev/null 2>&1
log "servizi nut-server/nut-monitor fermati, procedo con il reset USB"

(
	echo 0 > "$USB_PATH/authorized" 2>/dev/null
	log "device deautorizzato (soft-disconnect)"
	sleep 2
	echo 1 > "$USB_PATH/authorized" 2>/dev/null
	log "device riautorizzato (soft-reconnect)"
	# tempo per la ri-enumerazione USB e la creazione del nodo /dev da parte del kernel/mdev,
	# prima che nut-manager-apply.sh (sotto) provi a far ripartire il driver
	sleep 5

	APPLY_SCRIPT=$(find_libexec "nut-manager-apply.sh")
	if [ -n "$APPLY_SCRIPT" ]; then
		log "reset USB completato, rilancio nut-manager-apply.sh"
		"$APPLY_SCRIPT" >/dev/null 2>&1
	else
		echo "usb_reset_failed:0:0" > "$STATUS_FILE"
		log "ERRORE: nut-manager-apply.sh non trovato, impossibile riavviare i servizi dopo il reset USB"
	fi
) >/dev/null 2>&1 &
disown 2>/dev/null

echo "Reset USB in corso: i servizi NUT verranno riavviati automaticamente a breve - segui lo stato nella scheda Stato."
exit 0
