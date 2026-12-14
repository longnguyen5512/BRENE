#!/system/bin/sh
# BRENE prop_watch.sh:
# 1. Keeps read-only FDs open on open_redirect target + fake files so Linux VFS
#    never evicts their struct inode across drop_caches / days of uptime.
# 2. Event-driven zero-polling watcher using resetprop-rs --wait (blocks in futex)
#    to nuke re-appearing Lineage props and keep ADB runtime props spoofed.

MODDIR=${0%/*}
PERSISTENT_DIR=/data/adb/brene
LOG="${PERSISTENT_DIR}/prop_watch.log"
PIDF="${PERSISTENT_DIR}/prop_watch.pid"
PIN_PIDF="${PERSISTENT_DIR}/pin_holder.pid"
RP="${MODDIR}/tools/resetprop-rs"
KSU_RP=/data/adb/ksu/bin/resetprop
SUSFS_BIN=/data/adb/ksu/bin/susfs
[ -x "$SUSFS_BIN" ] || SUSFS_BIN=/data/adb/ksu/bin/ksu_susfs
BB=/data/adb/ksu/bin/busybox
FAKE_DIR="${PERSISTENT_DIR}/fake_files"
[ -f "$RP" ] && chmod 755 "$RP" 2>/dev/null

if [ -f "$PIDF" ]; then
	OLD=$(cat "$PIDF" 2>/dev/null)
	if [ -n "$OLD" ] && [ "$OLD" != "$$" ] && kill -0 "$OLD" 2>/dev/null \
		&& tr '\0' ' ' < "/proc/$OLD/cmdline" 2>/dev/null | grep -q "prop_watch.sh"; then
		exit 0
	fi
fi
echo $$ > "$PIDF"

pkill -f "${MODDIR}/tools/resetprop-rs --wait" 2>/dev/null || true
[ -f "$PIN_PIDF" ] && kill "$(cat "$PIN_PIDF" 2>/dev/null)" 2>/dev/null || true
trap 'rm -f "$PIDF"; [ -f "$PIN_PIDF" ] && kill "$(cat "$PIN_PIDF" 2>/dev/null)" 2>/dev/null; rm -f "$PIN_PIDF"; pkill -f "${MODDIR}/tools/resetprop-rs --wait" 2>/dev/null; exit 0' INT TERM EXIT

mkdir -p "$FAKE_DIR"
set --
pinned=0
_SEPOL_LIST=""
if [ -s "${PERSISTENT_DIR}/.sepolicy_files" ]; then
	_SEPOL_LIST=$(cat "${PERSISTENT_DIR}/.sepolicy_files" 2>/dev/null)
else
	_SEPOL_LIST=$(find /system /system_ext /vendor /product \( -iname '*sepolicy.cil' -o -iname '*file_contexts' \) 2>/dev/null)
fi
for f in /system_ext/etc/permissions/Updater.xml $_SEPOL_LIST; do
	[ -f "$f" ] || continue
	dst="$FAKE_DIR/$(basename "$f")"
	[ -f "$dst" ] || : > "$dst"
	$BB chmod --reference="$f" "$dst" 2>/dev/null || chmod 0644 "$dst"
	$BB chown --reference="$f" "$dst" 2>/dev/null || chown 0:0 "$dst"
	$BB chcon --reference="$f" "$dst" 2>/dev/null || true
	set -- "$@" "$f" "$dst"
done

if [ $# -gt 0 ]; then
	$BB tail -n 0 -f "$@" </dev/null >/dev/null 2>&1 &
	PIN_PID=$!
	echo "$PIN_PID" > "$PIN_PIDF"
	sleep 0.2
	for f in /system_ext/etc/permissions/Updater.xml $_SEPOL_LIST; do
		[ -f "$f" ] || continue
		dst="$FAKE_DIR/$(basename "$f")"
		$SUSFS_BIN add_open_redirect "$f" "$dst" 3 >/dev/null 2>&1 && pinned=$((pinned + 1))
	done
	echo "$(date '+%m-%d %H:%M:%S') pinned & open_redirected $pinned files (holder pid=$PIN_PID)" >> "$LOG"
fi

RP_OK=0
[ -x "$RP" ] && "$RP" --version >/dev/null 2>&1 && RP_OK=1

nuke_prop() {
	p="$1"
	if [ "$RP_OK" = "1" ]; then
		"$RP" --nuke "$p" >/dev/null 2>&1 \
			|| "$RP" --hexpatch-delete "$p" >/dev/null 2>&1 \
			|| $KSU_RP -d "$p" >/dev/null 2>&1
	else
		$KSU_RP -d "$p" >/dev/null 2>&1
	fi
}

sweep_lineage_props() {
	changed=0
	for p in $(getprop | sed -n 's/^\[\([^]]*\)\]: .*/\1/p' | grep -iE 'lineage|adb_root'); do
		case "$p" in init.svc.adb_root) continue ;; esac
		nuke_prop "$p" && echo "$(date '+%m-%d %H:%M:%S') nuke $p" >> "$LOG" && changed=1
	done
	if [ "$changed" = "1" ]; then
		if [ "$RP_OK" = "1" ]; then
			"$RP" --compact >/dev/null 2>&1 || true
		else
			$KSU_RP -c >/dev/null 2>&1 || true
		fi
	fi
	[ "$(wc -l < "$LOG" 2>/dev/null || echo 0)" -gt 300 ] && { tail -100 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"; }
}

hide_adbd_socket() {
	[ -e /dev/socket/adbd ] || return 0
	# add_sus_path marks the live inode immediately (ENOENT on stat/readdir);
	# add_sus_path_loop keeps re-applying it across zygote umount events.
	$SUSFS_BIN add_sus_path /dev/socket/adbd >/dev/null 2>&1 || true
	$SUSFS_BIN add_sus_path_loop /dev/socket/adbd >/dev/null 2>&1 || true
}

echo "$(date '+%m-%d %H:%M:%S') prop_watch start (rp_ok=$RP_OK) pid=$$" >> "$LOG"
sweep_lineage_props

watch_one() {
	target="$1"
	while true; do
		if [ "$RP_OK" = "1" ] && "$RP" --wait "$target" >/dev/null 2>&1; then
			nuke_prop "$target" && echo "$(date '+%m-%d %H:%M:%S') instant-nuke $target" >> "$LOG"
			sweep_lineage_props
		else
			sweep_lineage_props
			sleep 60
		fi
	done
}

watch_spoof() {
	target="$1"
	expected="$2"
	interval="${3:-15}"
	while true; do
		cur=$(getprop "$target" 2>/dev/null)
		if [ -n "$cur" ] && [ "$cur" != "$expected" ]; then
			$KSU_RP -n "$target" "$expected" >/dev/null 2>&1
			echo "$(date '+%m-%d %H:%M:%S') spoof $target=$expected (was $cur)" >> "$LOG"
		fi
		# Always re-ensure live /dev/socket/adbd inode is marked on adbd ticks
		[ "$target" = "init.svc.adbd" ] && hide_adbd_socket
		if [ "$RP_OK" = "1" ]; then
			"$RP" --wait "$target" >/dev/null 2>&1 || sleep "$interval"
		else
			sleep "$interval"
		fi
	done
}

watch_one sys.lineage_settings_system_version &
watch_one sys.lineage_settings_secure_version &
watch_one sys.lineage_settings_global_version &
hide_adbd_socket && [ -e /dev/socket/adbd ] && echo "$(date '+%m-%d %H:%M:%S') hid /dev/socket/adbd via sus_path+loop" >> "$LOG"
watch_spoof init.svc.adbd stopped 5 &
watch_spoof init.svc_debug_pid.adbd "" 15 &
watch_spoof persist.sys.usb.config mtp 15 &
wait
