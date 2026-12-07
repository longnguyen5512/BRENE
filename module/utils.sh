#!/bin/bash
# shellcheck disable=SC2154
PATH=/data/adb/ksu/bin:$PATH
MODDIR=${0%/*}
KSU_BIN=/data/adb/ksud
KSU_MODULES_DIR=/data/adb/modules
SUSFS_BIN=/data/adb/ksu/bin/susfs
PERSISTENT_DIR=/data/adb/brene
DEST_BIN_DIR=/data/adb/ksu/bin

## brene_clone_perm <file/or/dir/perm/to/be/changed> <file/or/dir/to/clone/from>
brene_clone_perm() {
	# Always use busybox to maintain consistency
	TO=$1
	FROM=$2

	if [[ -z "${TO}" ]] || [[ -z "${FROM}" ]]; then
		return 1
	fi

	set -- $(busybox stat -c "%a %U %G" "${FROM}")
	permission="$1"
	owner="$2"
	group="$3"

	busybox chmod "${permission}" "${TO}"
	busybox chown "${owner}":"${group}" "${TO}"
	busybox chcon --reference="${FROM}" "${TO}"
}

# susfs_list_full_file_access_for_third_party_apps() {
# 	local TARGET_PERMISSION="android.permission.MANAGE_EXTERNAL_STORAGE"
# 	pm list packages -3 | cut -d':' -f2 | while read -r PKGNAME; do
# 		if pm dump-package "${PKGNAME}" | grep -Eq "${TARGET_PERMISSION}"; then
# 			echo "susfs: package '${PKGNAME}' has '${TARGET_PERMISSION}' permission declared." | tee /dev/kmsg
# 		fi
# 	done
# }

resetprop_n() {
	resetprop -n "$1" "$2"
}

if_prop_exits_resetprop_n() {
	local PROP_NAME=$1
	local NEW_VALUE=$2
	local CURRENT_VALUE
	CURRENT_VALUE=$(resetprop "${PROP_NAME}")

	[[ -z "${CURRENT_VALUE}" ]] || [[ "${CURRENT_VALUE}" == "${NEW_VALUE}" ]] || resetprop_n "${PROP_NAME}" "${NEW_VALUE}"
}

# if_contains_resetprop_n() {
# 	local PROP_NAME=$1
#   local CONTAINS_VALUE=$2
#   local NEW_VALUE=$3

#   [[ "$(resetprop ${PROP_NAME})" = *"${CONTAINS_VALUE}"* ]] && resetprop -n "${PROP_NAME}" "${NEW_VALUE}"
# }

spoof_system_properties() {
	if_prop_exits_resetprop_n "ro.secure" "1"
	if_prop_exits_resetprop_n "ro.debuggable" "0"
	if_prop_exits_resetprop_n "ro.adb.secure" "1"
	if_prop_exits_resetprop_n "persist.sys.usb.config" "mtp"
	if_prop_exits_resetprop_n "ro.boot.verifiedbootstate" "green"
	if_prop_exits_resetprop_n "ro.boot.flash.locked" "1"
	if_prop_exits_resetprop_n "ro.boot.veritymode" "enforcing"
	if_prop_exits_resetprop_n "ro.boot.avb_version" "1.3"
	if_prop_exits_resetprop_n "ro.build.type" "user"
	if_prop_exits_resetprop_n "ro.build.tags" "release-keys"
	if_prop_exits_resetprop_n "ro.build.keys" "release-keys"
	if_prop_exits_resetprop_n "ro.allow.mock.location" "0"
	if_prop_exits_resetprop_n "ro.boot.warranty_bit" "0"
	if_prop_exits_resetprop_n "ro.warranty_bit" "0"
	if_prop_exits_resetprop_n "ro.force.debuggable" "0"
	if_prop_exits_resetprop_n "ro.secureboot.devicelock" "1"
	if_prop_exits_resetprop_n "ro.secureboot.lockstate" "locked"
	if_prop_exits_resetprop_n "ro.is_ever_orange" "0"
	if_prop_exits_resetprop_n "ro.bootmode" "normal"
	if_prop_exits_resetprop_n "vendor.boot.verifiedbootstate" "green"
	if_prop_exits_resetprop_n "ro.vendor.boot.warranty_bit" "0"
	if_prop_exits_resetprop_n "ro.vendor.warranty_bit" "0"
	if_prop_exits_resetprop_n "init.svc.adbd" "stopped"
	if_prop_exits_resetprop_n "init.svc_debug_pid.adbd" ""

	fingerprint_value=$(resetprop ro.build.fingerprint)
	new_fingerprint_value="${fingerprint_value//userdebug/user}"
	new_fingerprint_value="${new_fingerprint_value//test-keys/release-keys}"
	new_fingerprint_value="${new_fingerprint_value//eng/}"
	new_fingerprint_value="${new_fingerprint_value//crdroid/}"
	new_fingerprint_value="${new_fingerprint_value//lineage/}"
	new_fingerprint_value="${new_fingerprint_value//evolution/}"
	if_prop_exits_resetprop_n "ro.build.fingerprint" "${new_fingerprint_value}"

	# Realme
	if_prop_exits_resetprop_n "ro.boot.realme.lockstate" "1"
	if_prop_exits_resetprop_n "ro.boot.realmebootstate" "green"

	resetprop_n "ro.boot.vbmeta.size" "$(blockdev --getsize64 "/dev/block/by-name/vbmeta$(resetprop ro.boot.slot_suffix)")"
	resetprop_n "ro.boot.vbmeta.avb_version" "1.3"
	resetprop_n "ro.boot.vbmeta.hash_alg" "sha256"
	resetprop_n "ro.boot.vbmeta.device_state" "locked"
	resetprop_n "ro.boot.vbmeta.invalidate_on_error" "yes"
	resetprop_n "vendor.boot.vbmeta.device_state" "locked"

	## Delete some prop names for newer pixel device ##
	resetprop -d "ro.boot.verifiedbooterror"
	resetprop -d "ro.boot.verifyerrorpart"
	resetprop -d "vendor.boot.verifyerrorpart"
	resetprop -d "vendor.boot.verifiedbooterror"
	resetprop -d "crashrecovery.rescue_boot_count"

	resetprop -d "service.adb.root"
	resetprop -d "service.adb.tcp.port"

	# https://android.googlesource.com/platform/frameworks/base/+/bab174bf0883cbc5039a2860a1af706a56fe6ca0%5E%21/
	if [[ "$(resetprop ro.build.version.sdk)" -ge "36" ]]; then
		resetprop -d "sys.oem_unlock_allowed"
	else
		if_prop_exits_resetprop_n "sys.oem_unlock_allowed" "0"
	fi
}

spoof_os_security_patch_level_property() {
	if [[ "${CURRENT_DAY}" -ge 5 ]]; then
		if_prop_exits_resetprop_n "ro.build.version.security_patch" "${CURRENT_YEAR}-${CURRENT_MONTH}-01"
	else
		if [[ "${CURRENT_MONTH}" -ge 2 ]]; then
			if_prop_exits_resetprop_n "ro.build.version.security_patch" "${CURRENT_YEAR}-$(printf "%02d" "$((CURRENT_MONTH - 1))")-01"
		else
			if_prop_exits_resetprop_n "ro.build.version.security_patch" "$((CURRENT_YEAR - 1))-12-01"
		fi
	fi
}

spoof_vendor_security_patch_level_property() {
	if [[ "${CURRENT_DAY}" -ge 5 ]]; then
		if_prop_exits_resetprop_n "ro.vendor.build.security_patch" "${CURRENT_YEAR}-${CURRENT_MONTH}-05"
	else
		if [[ "${CURRENT_MONTH}" -ge 2 ]]; then
			if_prop_exits_resetprop_n "ro.vendor.build.security_patch" "${CURRENT_YEAR}-$(printf "%02d" "$((CURRENT_MONTH - 1))")-05"
		else
			if_prop_exits_resetprop_n "ro.vendor.build.security_patch" "$((CURRENT_YEAR - 1))-12-05"
		fi
	fi
}

update_config_date() {
	sed -i "s/^CURRENT_YEAR=.*/CURRENT_YEAR='$(busybox date +%Y)'/" ${PERSISTENT_DIR}/config.sh
	sed -i "s/^CURRENT_MONTH=.*/CURRENT_MONTH='$(busybox date +%m)'/" ${PERSISTENT_DIR}/config.sh
	sed -i "s/^CURRENT_DAY=.*/CURRENT_DAY='$(busybox date +%d)'/" ${PERSISTENT_DIR}/config.sh
}

update_module_description() {
	STATUS=$1
	SUSFS_KERNEL_FEATURES=10
	SUSFS_VARIANT=$(${SUSFS_BIN} show variant)
	SUSFS_VERSION=$(${SUSFS_BIN} show version)
	DESCRIPTION="Root hiding module for KernelSU with SUSFS support and more"
	SUSFS_KERNEL_FEATURES_ENABLED=$(${SUSFS_BIN} show enabled_features | wc -l)
	KERNEL_VERSION=$(cat /proc/version | awk '{print $3}' | grep -oE '^[0-9]+\.[0-9]+\.[0-9]+')

	if [[ "${SUSFS_VERSION}" == "v2"* ]]; then
		${KSU_BIN} module config set override.description "[Status: ${STATUS} | Kernel Version: ${KERNEL_VERSION} | SUSFS: ${SUSFS_VERSION} (${SUSFS_VARIANT}) | SUSFS Kernel Features: ${SUSFS_KERNEL_FEATURES_ENABLED}/${SUSFS_KERNEL_FEATURES} enabled] ${DESCRIPTION}"
	else
		STATUS="Not Working ❌"
		${KSU_BIN} module config set override.description "[Status: ${STATUS} | Kernel Version: ${KERNEL_VERSION} | SUSFS: ${SUSFS_VERSION} (${SUSFS_VARIANT}) | SUSFS Kernel Features: ${SUSFS_KERNEL_FEATURES_ENABLED}/${SUSFS_KERNEL_FEATURES} enabled] ${DESCRIPTION}"
	fi
}

brene_sus_path() {
	if ${SUSFS_BIN} add_sus_path "$1" && [[ "${config_brene_logs}" == "1" ]]; then
		echo "[sus_path]: $1" >> "${PERSISTENT_DIR}/logs.txt"
	fi
}
brene_sus_path_loop() {
	if ${SUSFS_BIN} add_sus_path_loop "$1" && [[ "${config_brene_logs}" == "1" ]]; then
		echo "[sus_path_loop]: $1" >> "${PERSISTENT_DIR}/logs.txt"
	fi
}
brene_sus_map() {
	if ${SUSFS_BIN} add_sus_map "$1" && [[ "${config_brene_logs}" == "1" ]]; then
		echo "[sus_map]: $1" >> "${PERSISTENT_DIR}/logs.txt"
	fi
}
brene_set_uname() {
	if ${SUSFS_BIN} set_uname "$1" "$2" && [[ "${config_brene_logs}" == "1" ]]; then
		echo "[set_uname]: $1 $2" >> "${PERSISTENT_DIR}/logs.txt"
	fi
}
brene_open_redirect() {
	brene_clone_perm "$2" "$1"
	if ${SUSFS_BIN} add_open_redirect "$1" "$2" "$3" && [[ "${config_brene_logs}" == "1" ]]; then
		echo "[open_redirect]: $1 $2 $3" >> "${PERSISTENT_DIR}/logs.txt"
	fi
}
brene_kernel_umount() {
	${KSU_BIN} kernel notify-module-mounted
	${KSU_BIN} kernel umount add -f 2 "$1" 2> /dev/null
}
resolve_pkg_list_to_uids() {
	local list_file="$1"
	[ -f "${list_file}" ] || return 0
	awk '
		NR==FNR {
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0)
			if ($0 != "" && substr($0, 1, 1) != "#") allow[$0] = 1
			next
		}
		($1 in allow) {
			u = int($2) % 100000
			if (u >= 10000 && !(u in seen)) {
				seen[u] = 1
				out = out (out ? "," : "") u
			}
		}
		END { print out }
	' "${list_file}" /data/system/packages.list 2>/dev/null
}

sync_zygisk_state() {
	local state_file="/data/system/brene_zygisk_state"
	local tmp_file="/data/system/.brene_zygisk_state.tmp"
	local hide_acc="0"
	local usb_uids=""
	local acc_uids=""

	if [ -f "${PERSISTENT_DIR}/config.sh" ] && grep -q '^config_hide_accessibility=1$' "${PERSISTENT_DIR}/config.sh" 2>/dev/null; then
		hide_acc="1"
	fi
	usb_uids=$(resolve_pkg_list_to_uids "${PERSISTENT_DIR}/usb_debug_allow_apps.txt")
	acc_uids=$(resolve_pkg_list_to_uids "${PERSISTENT_DIR}/accessibility_allow_apps.txt")

	{
		printf 'hide_accessibility=%s\n' "${hide_acc}"
		printf 'usb_uids=%s\n' "${usb_uids}"
		printf 'acc_uids=%s\n' "${acc_uids}"
	} > "${tmp_file}" 2>/dev/null || return 0

	chown 1000:1000 "${tmp_file}" 2>/dev/null || true
	chmod 0644 "${tmp_file}" 2>/dev/null || true
	chcon u:object_r:system_data_file:s0 "${tmp_file}" 2>/dev/null || true
	mv -f "${tmp_file}" "${state_file}" 2>/dev/null || rm -f "${tmp_file}"
}

apply_usb_debug_allow_apps() {
	sync_zygisk_state
	local param="/sys/module/unix/parameters/jdwp_allow_uids"
	local list_file="${PERSISTENT_DIR}/usb_debug_allow_apps.txt"
	local uids=""
	[ -w "${param}" ] || return 0
	uids=$(resolve_pkg_list_to_uids "${list_file}")
	printf '%s' "${uids}" > "${param}" 2>/dev/null || true

	local tls_param="/sys/module/unix/parameters/adb_tls_port"
	if [ -w "${tls_param}" ]; then
		local tls_port
		tls_port=$(getprop service.adb.tls.port 2>/dev/null)
		case "${tls_port}" in
			''|*[!0-9]*) tls_port=0 ;;
		esac
		printf '%s' "${tls_port}" > "${tls_param}" 2>/dev/null || true
	fi
}

# Build and apply susfs priority_uid_filter while excluding packages in priority_uid_filter_exceptions.txt
apply_priority_uid_filter() {
	local exc_file="${PERSISTENT_DIR}/priority_uid_filter_exceptions.txt"
	local cfg_file="${PERSISTENT_DIR}/config.sh"
	if [ ! -f "${exc_file}" ]; then
		: > "${exc_file}"
	fi
	[ -f "${cfg_file}" ] && . "${cfg_file}" 2>/dev/null || true

	local packages=""
	if [ "${config_hide_all_apps_with_uid_10000_and_above}" = "1" ]; then
		packages=$(awk '
			FILENAME == ARGV[1] { gsub(/\r/, ""); sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, ""); if ($0 != "" && $0 !~ /^#/) exc[$0]=1; next }
			$2 >= 10000 && !($1 in exc) { pkg = pkg (pkg ? "," : "") $1 }
			END { print pkg }
		' "${exc_file}" /data/system/packages.list 2>/dev/null)
	elif [ "${config_hide_third_party_apps}" = "1" ]; then
		packages=$(cmd package list packages -3 2>/dev/null | awk -F: '
			FILENAME == ARGV[1] { gsub(/\r/, ""); sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, ""); if ($0 != "" && $0 !~ /^#/) exc[$0]=1; next }
			!($2 in exc) { pkg = pkg (pkg ? "," : "") $2 }
			END { print pkg }
		' "${exc_file}" -)
	else
		return 0
	fi

	[ -n "${packages}" ] && "${SUSFS_BIN}" set_priority_uid_filter "${packages}"
}

# Per-UID VFS whiteouts over custom ROM paths via NoMount (nm) or Hybrid Mount (hybrid-mount vfs)
apply_vfs_whiteouts() {
	local vfs_cmd=""
	local nm hm
	for nm in /data/adb/modules/nomount/bin/nm /data/adb/ksu/bin/nm; do
		if [ -x "${nm}" ] && "${nm}" version >/dev/null 2>&1; then
			vfs_cmd="${nm}"
			break
		fi
	done
	if [ -z "${vfs_cmd}" ]; then
		for hm in /data/adb/modules/hybrid_mount/hybrid-mount /data/adb/ksu/bin/hybrid-mount; do
			if [ -x "${hm}" ] && "${hm}" vfs version >/dev/null 2>&1 && "${hm}" vfs rule list >/dev/null 2>&1; then
				vfs_cmd="${hm} vfs"
				break
			fi
		done
	fi
	[ -n "${vfs_cmd}" ] || return 0

	local list_file="${PERSISTENT_DIR}/vfs_whiteout_apps.txt"
	[ -f "${list_file}" ] || return 0

	local uids
	uids=$(resolve_pkg_list_to_uids "${list_file}")
	[ -n "${uids}" ] || return 0

	local expose
	expose=$(find /system /product /system_ext /vendor \
		\( -iname '*lineage*' -o -iname '*crdroid*' \) \
		-prune -print 2>/dev/null)
	[ -e /system/addon.d ] && expose="/system/addon.d
${expose}"

	local uid file
	for uid in $(printf '%s' "${uids}" | tr ',' ' '); do
		while IFS= read -r file; do
			[ -n "${file}" ] && ${vfs_cmd} rule add --whiteout "${file}" --uid "${uid}" >/dev/null 2>&1 || true
		done <<EOF
${expose}
EOF
	done
}
