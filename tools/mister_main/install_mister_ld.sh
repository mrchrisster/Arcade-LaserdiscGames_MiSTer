#!/bin/sh
# install_mister_ld.sh [-n name] [-s "section ..."] [MiSTer_LD binary]
# Installs MiSTer_LD beside stock /media/fat/MiSTer, sets main=MiSTer_LD in
# /media/fat/MiSTer.ini (default sections: "LaserdiscGames starridr firefox firefoxa"),
# and removes any legacy user-startup.sh chd_feeder daemon block so nothing runs
# in the background when playing other cores.
set -u

FAT=${FAT:-/media/fat}
NAME=MiSTer_LD
SECTIONS="LaserdiscGames LaserdiscCHD starridr firefox firefoxa"
while [ $# -gt 0 ]; do
	case "$1" in
		-n) NAME=$2; shift 2 ;;
		-s) SECTIONS=$2; shift 2 ;;
		*) break ;;
	esac
done
INI=$FAT/MiSTer.ini
STATE=$FAT/config/$NAME.state
STARTUP=$FAT/linux/user-startup.sh
DIR=$(cd "$(dirname "$0")" && pwd)
SRC=${1:-$DIR/$NAME}
[ $# -eq 0 ] && [ ! -f "$SRC" ] && [ -f "$FAT/$NAME" ] && SRC=$FAT/$NAME
STAMP=$(date +%Y%m%d_%H%M%S)

fail() { echo "$1"; exit 1; }

[ -f "$SRC" ] || fail "$SRC not found."
mkdir -p "$FAT/config" || fail "Can't make $FAT/config."

if ! cmp -s "$SRC" "$FAT/$NAME"; then
	cp "$SRC" "$FAT/$NAME.tmp.$$" && chmod 755 "$FAT/$NAME.tmp.$$" && mv "$FAT/$NAME.tmp.$$" "$FAT/$NAME" || fail "Can't copy $SRC to $FAT/$NAME."
	echo "Installed $FAT/$NAME."
else
	chmod 755 "$FAT/$NAME" 2>/dev/null
	echo "$FAT/$NAME is already up to date."
fi

# Remove legacy user-startup.sh chd_feeder daemon block (preserve all other entries)
if [ -f "$STARTUP" ] && grep -q "BEGIN LASERDISC CHD FEEDER" "$STARTUP"; then
	awk '
		/^# BEGIN LASERDISC CHD FEEDER$/ { skip=1; next }
		/^# END LASERDISC CHD FEEDER$/   { skip=0; next }
		!skip { print }
	' "$STARTUP" > "$STARTUP.ld_tmp" && mv "$STARTUP.ld_tmp" "$STARTUP" && chmod 755 "$STARTUP"
	echo "Removed legacy chd_feeder block from $STARTUP."
fi

NEW_INI=0
if [ ! -f "$INI" ]; then
	if [ -f "$FAT/MiSTer_example.ini" ]; then
		cp "$FAT/MiSTer_example.ini" "$INI" || fail "Can't make $INI."
	else
		: > "$INI" || fail "Can't make $INI."
	fi
	NEW_INI=1
fi

CRLF=0
grep -q "$(printf '\r')" "$INI" && CRLF=1

TMP=$INI.ld_tmp
ACTIONS=$INI.ld_actions
cp "$INI" "$TMP" || fail "Can't write next to $INI."
: > "$ACTIONS"
for SEC in $SECTIONS; do
	awk -v sec="$SEC" -v val="main=$NAME" -v crlf="$CRLF" -v acts="$ACTIONS" '
	function name(l,   i) {
		sub(/^[ \t]+/, "", l)
		i = index(l, "]")
		if (substr(l, 1, 1) == "[" && i > 2) return toupper(substr(l, 2, i - 2))
		return ""
	}
	function ismain(l) { return tolower(l) ~ /^[ \t]*main[ \t]*=/ }
	BEGIN { want = toupper(sec); ors = crlf ? "\r\n" : "\n" }
	{ sub(/\r$/, "") }
	NR == FNR {
		n = name($0)
		if (n != "") { in1 = (n == want); if (in1 && !first) first = FNR }
		else if (in1 && ismain($0)) has = 1
		last = $0
		next
	}
	{
		n = name($0)
		if (n != "") inside = (n == want)
		if (inside && n == "" && ismain($0)) {
			if ($0 != val) printf "replaced\t%s\t%s\n", sec, $0 >> acts
			printf "%s%s", val, ors
			next
		}
		printf "%s%s", $0, ors
		if (FNR == first && !has) { printf "%s%s", val, ors; printf "inserted\t%s\n", sec >> acts }
	}
	END {
		if (!first) {
			if (FNR > 0 && last != "") printf "%s", ors
			printf "[%s]%s%s%s", sec, ors, val, ors
			printf "created\t%s\n", sec >> acts
		}
	}' "$TMP" "$TMP" > "$TMP.out" || fail "Can't edit $INI."
	mv "$TMP.out" "$TMP"
done

if cmp -s "$TMP" "$INI" && [ $NEW_INI = 0 ]; then
	rm -f "$TMP" "$ACTIONS"
	echo "$INI already has main=$NAME in: $SECTIONS"
	sync
	exit 0
fi

if [ $NEW_INI = 1 ]; then
	BACKUP=none
else
	BACKUP=$INI.before_ld_$STAMP
	cp "$INI" "$BACKUP" || fail "Can't back up $INI."
fi
mv "$TMP" "$INI" || fail "Can't write $INI."
sync

{
	echo "backup	$BACKUP"
	echo "md5	$(md5sum "$INI" | cut -d ' ' -f 1)"
	cat "$ACTIONS"
} > "$STATE"
rm -f "$ACTIONS"

[ "$BACKUP" = none ] && echo "Made $INI." || echo "Backup: $BACKUP"
echo "Set main=$NAME in: $SECTIONS"
echo "Done! Stock /media/fat/MiSTer is untouched; no background daemon needed."
