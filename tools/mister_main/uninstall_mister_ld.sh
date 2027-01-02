#!/bin/sh
# uninstall_mister_ld.sh [-n name]
# Undoes install_mister_ld.sh cleanly: restores MiSTer.ini from backup if unchanged,
# otherwise removes only the main=<name> lines it added, and removes /media/fat/<name>.
set -u

FAT=${FAT:-/media/fat}
NAME=MiSTer_LD
[ "${1:-}" = "-n" ] && NAME=$2
INI=$FAT/MiSTer.ini
STATE=$FAT/config/$NAME.state

fail() { echo "$1"; exit 1; }

[ -f "$STATE" ] || fail "$STATE not found: nothing to undo."
BACKUP=$(awk -F '\t' '$1 == "backup" { print $2 }' "$STATE")
MD5=$(awk -F '\t' '$1 == "md5" { print $2 }' "$STATE")

if [ ! -f "$INI" ]; then
	echo "$INI is gone already."
elif [ "$(md5sum "$INI" | cut -d ' ' -f 1)" = "$MD5" ]; then
	if [ "$BACKUP" = none ]; then
		rm -f "$INI" || fail "Can't remove $INI."
		echo "Removed $INI (there was none before the install)."
	else
		[ -f "$BACKUP" ] || fail "$BACKUP not found."
		cp "$BACKUP" "$INI" || fail "Can't restore $INI."
		echo "Restored $INI from $BACKUP."
	fi
else
	CRLF=0
	grep -q "$(printf '\r')" "$INI" && CRLF=1
	awk -F '\t' -v val="main=$NAME" -v crlf="$CRLF" '
	function name(l,   i) {
		sub(/^[ \t]+/, "", l)
		i = index(l, "]")
		if (substr(l, 1, 1) == "[" && i > 2) return toupper(substr(l, 2, i - 2))
		return ""
	}
	BEGIN { ors = crlf ? "\r\n" : "\n" }
	NR == FNR {
		s = toupper($2)
		if ($1 == "created") created[s] = 1
		if ($1 == "inserted") inserted[s] = 1
		if ($1 == "replaced") { nold[s]++; old[s, nold[s]] = $3 }
		next
	}
	{ sub(/\r$/, ""); line[++n] = $0 }
	END {
		cur = ""
		for (i = 1; i <= n; i++) {
			h = name(line[i])
			if (h != "") cur = h
			drop[i] = 0
			if (h == "" && cur != "" && line[i] == val) {
				if (created[cur] || inserted[cur]) drop[i] = 1
				else if (used[cur] < nold[cur]) line[i] = old[cur, ++used[cur]]
			}
			if (h != "" && created[h]) {
				only = 1
				for (j = i + 1; j <= n && name(line[j]) == ""; j++) if (line[j] != "" && line[j] != val) only = 0
				if (only) { drop[i] = 1; if (i > 1 && line[i - 1] == "") drop[i - 1] = 1 }
			}
		}
		for (i = 1; i <= n; i++) if (!drop[i]) printf "%s%s", line[i], ors
	}' "$STATE" "$INI" > "$INI.ld_tmp" || fail "Can't edit $INI."
	cp "$INI" "$INI.before_ld_uninstall_$(date +%Y%m%d_%H%M%S)" || fail "Can't back up $INI."
	mv "$INI.ld_tmp" "$INI" || fail "Can't write $INI."
	echo "$INI was changed since install: removed only the main=$NAME lines."
fi
sync

rm -f "$FAT/$NAME" "$STATE"
echo "Removed $FAT/$NAME."
