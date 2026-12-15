#!/bin/sh
# nut-manager-exec-command.sh "<comando>" - esegue un comando istantaneo NUT (es. "test.battery.start")
# tramite upscmd, autenticato con l'utente dedicato "cmduser" (vedi nut-manager-apply.sh).
log() { logger -t nut-manager-exec-command "$1"; }

CMD="$1"
if [ -z "$CMD" ]; then
	echo "ERRORE: comando mancante"
	exit 1
fi

# vedi nut-manager-list-commands.sh per il motivo (libupsclient.so.6 mai bridgeata a /usr/lib).
export LD_LIBRARY_PATH="/usr/local/usr/lib:${LD_LIBRARY_PATH}"

UPS_NAME=$(uci -q get nut_manager.driver.name); UPS_NAME="${UPS_NAME:-ups}"
CMDPASS_FILE="/etc/nut/.cmdpass"
CMDPASS=""
[ -f "$CMDPASS_FILE" ] && CMDPASS=$(cat "$CMDPASS_FILE")
if [ -z "$CMDPASS" ]; then
	echo "ERRORE: credenziali del tab Comandi non ancora configurate (esegui prima Salva e Applica nella scheda Configurazione)"
	exit 1
fi

OUT=$(upscmd -u cmduser -p "$CMDPASS" "${UPS_NAME}@localhost" "$CMD" 2>&1)
RC=$?
log "comando '$CMD' su ${UPS_NAME}@localhost -> rc=$RC out=$OUT"
if [ -n "$OUT" ]; then
	echo "$OUT"
else
	[ "$RC" = "0" ] && echo "OK" || echo "ERRORE (rc=$RC)"
fi
exit $RC
