#!/bin/sh
# nut-manager-send-webhook.sh "<url>" "<fields>" "<raw upsc>" "<id>" - invia un singolo webhook
# HTTP POST in JSON, con solo i campi scelti dall'utente e il nome di output scelto dall'utente.
# "<fields>" e' una stringa "chiave_nut=nome_output,chiave_nut2=nome_output2,...". Se "=nome_output"
# e' omesso, si usa la chiave NUT stessa come nome di output.
# "<id>" (opzionale, aggiunto per la colonna "Ultimo invio" della UI): se presente, a fine
# esecuzione scrive timestamp+esito in /var/run/nut-manager/last_send_<id>, letto poi da
# nut-manager-list-webhooks.sh. Il dispatcher invoca questo script in background (&), quindi
# l'esito va scritto QUI (unico posto che conosce davvero il codice di uscita reale), non nel
# dispatcher stesso.
log() { logger -t nut-manager-send-webhook "$1"; }

URL="$1"
FIELDS="$2"
RAW="$3"
ID="$4"
[ -z "$URL" ] && exit 1

get_val() {
	# $1 = nome variabile NUT (es. "battery.charge"), cerca "chiave: valore" in $RAW
	printf '%s\n' "$RAW" | awk -F': ' -v k="$1" '$1==k { sub(/^[^:]*: /,""); print; exit }'
}

json_escape() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

BODY="{"
FIRST=1
OLDIFS="$IFS"; IFS=','
for PAIR in $FIELDS; do
	[ -z "$PAIR" ] && continue
	NUTKEY="${PAIR%%=*}"
	OUTNAME="${PAIR#*=}"
	NUTKEY=$(printf '%s' "$NUTKEY" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
	[ -z "$NUTKEY" ] && continue
	if [ "$OUTNAME" = "$PAIR" ] || [ -z "$OUTNAME" ]; then OUTNAME="$NUTKEY"; fi
	OUTNAME=$(printf '%s' "$OUTNAME" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
	VAL=$(get_val "$NUTKEY")
	if [ "$FIRST" = "1" ]; then FIRST=0; else BODY="${BODY},"; fi
	BODY="${BODY}\"$(json_escape "$OUTNAME")\":\"$(json_escape "$VAL")\""
done
IFS="$OLDIFS"
BODY="${BODY}}"

if command -v curl >/dev/null 2>&1; then
	curl -s -m 10 -X POST -H "Content-Type: application/json" -d "$BODY" "$URL" >/dev/null 2>&1
	RC=$?
elif command -v wget >/dev/null 2>&1; then
	wget -q -T 10 --header="Content-Type: application/json" --post-data="$BODY" -O /dev/null "$URL" >/dev/null 2>&1
	RC=$?
else
	log "ERRORE: ne' curl ne' wget disponibili sul sistema"
	RC=1
fi

log "invio a $URL rc=$RC body=$BODY"

if [ -n "$ID" ]; then
	mkdir -p /var/run/nut-manager
	echo "$(date +%s)|$RC" > "/var/run/nut-manager/last_send_${ID}"
fi

exit $RC
