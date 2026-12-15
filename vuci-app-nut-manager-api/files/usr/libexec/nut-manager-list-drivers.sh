#!/bin/sh
# nut-manager-list-drivers.sh - lista driver NUT disponibili nel feed
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
"$SCRIPT_DIR/fix-opkg-feed.sh" >/dev/null 2>&1
opkg update >/tmp/nut-manager-list-drivers-update.log 2>&1
RAW=$(opkg list 2>/dev/null | grep -iE '^nut-driver' | awk '{print $1}' | sort -u)
if [ -z "$RAW" ]; then echo "[]"; exit 0; fi
printf '['
FIRST=1
echo "$RAW" | while IFS= read -r pkg; do
	[ -z "$pkg" ] && continue
	if [ "$FIRST" = "1" ]; then printf '"%s"' "$pkg"; FIRST=0
	else printf ',"%s"' "$pkg"; fi
done
printf ']\n'
