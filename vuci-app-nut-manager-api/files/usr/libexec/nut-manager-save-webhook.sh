#!/bin/sh
# nut-manager-save-webhook.sh <id|-> <name> <url> <enabled> <trigger_mode> <interval_value> <interval_unit> <events> <fields> <signal_threshold> <datalimit_mb> <datalimit_period>
# <id|-> = "-" (o vuoto) per crearne uno nuovo, altrimenti l'id della sezione esistente da
# aggiornare. Eseguito via ubus file/exec (vedi exec_privileged in function_nut_manager.lua):
# ogni argomento arriva come elemento separato di argv, MAI passato per una shell - quindi
# spazi/virgolette dentro name/url/fields sono al sicuro, nessun rischio di injection.
# rev.1.0.75: ultimi 3 argomenti per i nuovi eventi "router" (SIGNAL_LOW/DATALIMIT) - vedi
# nut-manager-webhook-dispatch.sh. Opzionali: stringa vuota se l'evento non e' in uso.
log() { logger -t nut-manager-save-webhook "$1"; }

ID="$1"; NAME="$2"; URL="$3"; ENABLED="$4"; MODE="$5"; IVAL="$6"; IUNIT="$7"; EVENTS="$8"; FIELDS="$9"
SIGNAL_THRESHOLD="${10}"; DATALIMIT_MB="${11}"; DATALIMIT_PERIOD="${12}"

if [ -z "$NAME" ] || [ -z "$URL" ]; then
	echo "ERRORE: nome e URL sono obbligatori"
	exit 1
fi

if [ -z "$ID" ] || [ "$ID" = "-" ]; then
	ID=$(uci add nut_manager webhook)
	if [ -z "$ID" ]; then
		echo "ERRORE: creazione sezione webhook fallita"
		exit 1
	fi
fi

uci set "nut_manager.${ID}.name=$NAME"
uci set "nut_manager.${ID}.url=$URL"
uci set "nut_manager.${ID}.enabled=${ENABLED:-1}"
uci set "nut_manager.${ID}.trigger_mode=${MODE:-time}"
uci set "nut_manager.${ID}.interval_value=${IVAL:-15}"
uci set "nut_manager.${ID}.interval_unit=${IUNIT:-minutes}"
uci set "nut_manager.${ID}.events=$EVENTS"
uci set "nut_manager.${ID}.fields=$FIELDS"
uci set "nut_manager.${ID}.signal_threshold=${SIGNAL_THRESHOLD:-10}"
uci set "nut_manager.${ID}.datalimit_mb=${DATALIMIT_MB:-0}"
uci set "nut_manager.${ID}.datalimit_period=${DATALIMIT_PERIOD:-month}"
uci commit nut_manager

log "webhook salvato: $ID ($NAME)"
echo "$ID"
exit 0
