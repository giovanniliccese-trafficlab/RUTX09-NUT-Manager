#!/bin/sh
# nut-manager-toggle-webhook.sh <id> <enabled 0|1>
# Attiva/disattiva un webhook senza dover reinviare l'intero form (pulsante play/pausa diretto
# nell'elenco della UI). Scrive solo il campo "enabled", lascia intatti tutti gli altri.
log() { logger -t nut-manager-toggle-webhook "$1"; }

ID="$1"
ENABLED="$2"

if [ -z "$ID" ]; then
	echo "ERRORE: id mancante"
	exit 1
fi
case "$ENABLED" in
	0|1) : ;;
	*) echo "ERRORE: enabled deve essere 0 o 1"; exit 1 ;;
esac

uci set "nut_manager.${ID}.enabled=${ENABLED}"
uci commit nut_manager
log "webhook $ID impostato enabled=$ENABLED"
echo "OK"
exit 0
