#!/bin/sh
# nut-manager-list-commands.sh - elenca i comandi istantanei disponibili per la UPS configurata,
# interrogando il driver via "upscmd -l" (scoperta dinamica, non lista statica/curata - scelta
# confermata dall'utente). Restituisce un array JSON di OGGETTI {name,description} sullo stdout.
# Non richiede autenticazione (upscmd -l e' una query informativa, non privilegiata).
#
# BUG (confermato dall'utente via UI): "upscmd -l" non stampa righe con il solo nome del
# comando, ma righe "<nome> - <descrizione>" (es. "beeper.disable - Description unavailable").
# La prima revisione di questo script passava l'INTERA riga come nome comando, che poi veniva
# rifiutata dal framework lato Lua ("Value can not contain `,',\" or space") non appena si
# provava a eseguirla. Qui estraiamo nome e descrizione separatamente: il nome (senza spazi,
# usato per eseguire il comando) e la descrizione (mostrata nella UI, puo' contenere spazi).

# "libupsclient.so.6" (da cui upscmd/upsc dipendono) vive sotto dest-root in
# /usr/local/usr/lib, mai bridgeato a /usr/lib (vedi nut-manager-fix-acl.sh, punto 3bis: un
# bridge piu' ampio su /usr/lib rompeva opkg remove/install). Diciamo al linker dinamico dove
# cercarla invece di toccare il filesystem.
export LD_LIBRARY_PATH="/usr/local/usr/lib:${LD_LIBRARY_PATH}"

UPS_NAME=$(uci -q get nut_manager.driver.name); UPS_NAME="${UPS_NAME:-ups}"

OUT=$(upscmd -l "${UPS_NAME}@localhost" 2>/dev/null)
if [ -z "$OUT" ]; then
	echo "[]"
	exit 0
fi

json_escape() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

printf '['
FIRST=1
# NB: la pipe in "while read" crea un subshell in busybox ash, ma tutto il corpo del loop
# (incluse le printf che costruiscono il JSON) gira nello STESSO subshell per l'intera durata
# del loop, quindi FIRST mantiene il suo valore tra una iterazione e l'altra correttamente.
printf '%s\n' "$OUT" | grep -v '^Instant commands' | while IFS= read -r line; do
	LINE=$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
	[ -z "$LINE" ] && continue
	# "${LINE%% - *}" toglie la sottostringa piu' lunga che inizia con " - " fino alla fine:
	# siccome il pattern deve iniziare dal primo " - " letterale per massimizzare cio' che
	# toglie, questo isola correttamente il nome del comando (senza spazi) anche se la
	# descrizione stessa contenesse un altro " - " piu' avanti nella riga.
	NAME="${LINE%% - *}"
	if [ "$NAME" = "$LINE" ]; then DESC=""; else DESC="${LINE#* - }"; fi
	[ -z "$NAME" ] && continue
	if [ "$FIRST" = "1" ]; then FIRST=0; else printf ','; fi
	printf '{"name":"%s","description":"%s"}' "$(json_escape "$NAME")" "$(json_escape "$DESC")"
done
printf ']\n'
