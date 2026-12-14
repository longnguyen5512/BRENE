#!/bin/bash
# shellcheck disable=SC2154
MODDIR=${0%/*}
KSU_BIN=/data/adb/ksud
KSU_MODULES_DIR=/data/adb/modules
SUSFS_BIN=/data/adb/ksu/bin/susfs
PERSISTENT_DIR=/data/adb/brene
DEST_BIN_DIR=/data/adb/ksu/bin
CUSTOM_ROM_NAMES="lineage|infinity|evolution|crdroid|mistos|axion|pixelos|rising|lunaris|halcyon|havoc|alphadroid|bliss|calyx|derpfest|graphene|lmodroid|lumine|matrixx|clover|yaap|aospa|omni|nikgapps|libremobileos|chaldea"

# Load utils
[[ -e "${MODDIR}/utils.sh" ]] && source "${MODDIR}/utils.sh"
# Load config
[[ -e "${PERSISTENT_DIR}/config.sh" ]] && source "${PERSISTENT_DIR}/config.sh"

if [[ "$1" == "whiteouts" ]]; then
	apply_vfs_whiteouts
	exit 0
fi

# Apply early-boot stealth before waiting on emulated storage so apps
# launched right after unlock cannot race getpriority or /data/system/neozygisk.
if [[ -e "/data/system/neozygisk" ]]; then
	brene_sus_path "/data/system/neozygisk"
	brene_sus_path_loop "/data/system/neozygisk"
fi
apply_priority_uid_filter

until [[ -e "/storage/emulated/0/Android" ]]; do sleep 0.3; done

## System Property Spoofing
# Spoof System Properties
if [[ "${config_spoof_system_properties}" == "1" ]]; then
	spoof_system_properties

	# set after vold settles so the encrypted transition still reaches vendor init triggers
	if_prop_exits_resetprop_n "ro.crypto.state" "encrypted"
fi
# OS/Vendor Security Patch Level are spoofed once in post-fs-data.sh, before
# zygote forks and caches Build.VERSION.SECURITY_PATCH. Re-running
# spoof_os/vendor_security_patch_level_property() here used to redo it after
# boot with BRENE's own independent rolling-date guess, which can disagree
# with AlwaysStrong/tricky_store's post-fs-data write (synced with its
# security_patch.txt for TEE attestation) if that module also owns the
# property. The result was a live-property vs Build.* mismatch Duck Detector
# flags under System Properties ("ro.build.version.security_patch <>
# Build.VERSION.SECURITY_PATCH"), with no benefit: nothing re-reads this
# property later the way ro.crypto.state's vendor init triggers do above.
# See PIXEL5_MODULE_UPDATE_NOTES.md section 1 and CLAUDE.md "No spoofing
# overlap" (AlwaysStrong owns attestation-facing properties).

# Remove "..5.u.S"
TARGET="..5.u.S"
TARGET1="/storage/emulated/0/${TARGET}"
TARGET2="/storage/emulated/0/Android/data/${TARGET}"
TARGET3="/storage/emulated/0/Android/media/${TARGET}"
TARGET4="/storage/emulated/0/Android/obb/${TARGET}"
rm -rf "${TARGET1}" "${TARGET2}" "${TARGET3}" "${TARGET4}"
setsid inotifyd "${MODDIR}/inotify.sh" /storage/emulated/0:n </dev/null >/dev/null 2>&1 &

# Hide KernelSU directories
if [[ "${config_hide_ksu_directories}" == "1" ]]; then
	sh "${MODDIR}/remove_ksu_directory.sh"
	setsid inotifyd "${MODDIR}/remove_ksu_directory.sh" /storage/emulated/0/Android/data:n </dev/null >/dev/null 2>&1 &
	setsid inotifyd "${MODDIR}/remove_ksu_directory.sh" /storage/emulated/0/Android/media:n </dev/null >/dev/null 2>&1 &
	setsid inotifyd "${MODDIR}/remove_ksu_directory.sh" /storage/emulated/0/Android/obb:n </dev/null >/dev/null 2>&1 &
fi

# Remove suspicious directories in /sdcard/Android/[data | media | obb]
if [[ -e "${PERSISTENT_DIR}/remove_sus_dir_sdcard_android_data_media_obb.txt" ]]; then
	sh "${MODDIR}/remove_sus_dir.sh"
	setsid inotifyd "${MODDIR}/remove_sus_dir.sh" /storage/emulated/0/Android/data:n </dev/null >/dev/null 2>&1 &
	setsid inotifyd "${MODDIR}/remove_sus_dir.sh" /storage/emulated/0/Android/media:n </dev/null >/dev/null 2>&1 &
	setsid inotifyd "${MODDIR}/remove_sus_dir.sh" /storage/emulated/0/Android/obb:n </dev/null >/dev/null 2>&1 &
fi

## For paths that are frequently modified, we can add them via 'add_sus_path_loop' ##
## Be reminded that without HMA's vold app data enabled, added sus_paths are still vulnerable to zwc exploit, so in this case users also have to add its underlying path as well ##

# Paths Hiding

# Hide Custom Recovery
if [[ "${config_hide_custom_recovery}" == "1" ]]; then
	if [[ "${config_brene_logs}" == "1" ]]; then
		{
			echo ""
			echo "####################"
			echo "Hide Custom Recovery"
			echo "####################"
		} >> "${PERSISTENT_DIR}/logs.txt"
	fi

	[[ -e "/storage/emulated/0/Fox" ]] && brene_sus_path_loop "/storage/emulated/0/Fox"
	[[ -e "/storage/emulated/0/TWRP" ]] && brene_sus_path_loop "/storage/emulated/0/TWRP"
	[[ -e "/data/recovery" ]] && brene_sus_path_loop "/data/recovery"
	[[ -e "/vendor/bin/install-recovery.sh" ]] && brene_sus_path_loop "/vendor/bin/install-recovery.sh"
	[[ -e "/system/bin/install-recovery.sh" ]] && brene_sus_path_loop "/system/bin/install-recovery.sh"
fi

# Hide non-standard /sdcard paths
if [[ "${config_paths_hiding__non_standard_sdcard}" == "1" ]]; then
	if [[ "${config_brene_logs}" == "1" ]]; then
		{
			echo ""
			echo "###############################"
			echo "Hide non-standard /sdcard paths"
			echo "###############################"
		} >> "${PERSISTENT_DIR}/logs.txt"
	fi

	EXCEPTIONS_FILE="${PERSISTENT_DIR}/hide_non_standard_sdcard_paths_exceptions.txt"
	STANDARD_PATHS="Alarms Android Audiobooks DCIM Documents Download Movies Music Notifications Pictures Podcasts Recordings Ringtones"

	for i in /storage/emulated/0/*; do
		pass=0
		for x in ${STANDARD_PATHS}; do
			if [[ "/storage/emulated/0/${x}" == "${i}" ]]; then
				pass=1
				break
			fi
		done

		[[ "${pass}" == "1" ]] && continue

		is_excluded() {
			[ -f "${EXCEPTIONS_FILE}" ] || return 1

			local target="$1"
			local line

			while IFS= read -r line || [ -n "$line" ]; do
				# Skip empty lines or comments
				[[ -z "${line// /}" || "${line// /}" == "#"* ]] && continue

				# shellcheck disable=SC2254
				case "$target" in
					$line)
						return 0
						;;
				esac
			done < "$EXCEPTIONS_FILE"

			return 1
		}

		name=$(basename "${i}")
		if is_excluded "$name"; then
			continue
		fi

		brene_sus_path_loop "${i}"
	done
fi

# Hide non-standard /sdcard/Android paths
if [[ "${config_paths_hiding__non_standard_sdcard_android}" == "1" ]]; then
	if [[ "${config_brene_logs}" == "1" ]]; then
		{
			echo ""
			echo "#######################################"
			echo "Hide non-standard /sdcard/Android paths"
			echo "#######################################"
		} >> "${PERSISTENT_DIR}/logs.txt"
	fi

	STANDARD_PATHS="data media obb"
	for i in /storage/emulated/0/Android/*; do
		pass=0
		for x in ${STANDARD_PATHS}; do
			if [[ "/storage/emulated/0/Android/${x}" == "${i}" ]]; then
				pass=1
				break
			fi
		done

		[[ "${pass}" == "1" ]] && continue

		brene_sus_path_loop "${i}"
	done
fi

# /data/local/tmp
if [[ "${config_paths_hiding__data_local_tmp}" == "1" ]]; then
	if [[ "${config_brene_logs}" == "1" ]]; then
		{
			echo ""
			echo "###############"
			echo "/data/local/tmp"
			echo "###############"
		} >> "${PERSISTENT_DIR}/logs.txt"
	fi

	for i in /data/local/tmp/*; do
		[ -e "${i}" ] || continue

		EXCEPTIONS_FILE="${PERSISTENT_DIR}/hide_data_local_tmp_exceptions.txt"
		name=$(basename "${i}")

		is_excluded() {
			[ -f "${EXCEPTIONS_FILE}" ] || return 1

			local target="$1"
			local line

			while IFS= read -r line || [ -n "$line" ]; do
				# Skip empty lines or comments
				[[ -z "${line// /}" || "${line// /}" == "#"* ]] && continue

				# shellcheck disable=SC2254
				case "$target" in
					$line)
						return 0
						;;
				esac
			done < "$EXCEPTIONS_FILE"

			return 1
		}

		if is_excluded "$name"; then
			continue
		fi

		brene_sus_path_loop "${i}"
	done
fi

# Load custom_sus_map.txt
if [[ -e "${PERSISTENT_DIR}/custom_sus_map.txt" ]]; then
	while IFS= read -r i; do
		# Skip empty lines or comments
		[[ -z "${i// /}" || "${i// /}" == "#"* ]] && continue

		brene_sus_map "${i}"
	done < "${PERSISTENT_DIR}/custom_sus_map.txt"
fi

# Load custom_sus_path.txt
if [[ -e "${PERSISTENT_DIR}/custom_sus_path.txt" ]]; then
	while IFS= read -r i; do
		# Skip empty lines or comments
		[[ -z "${i// /}" || "${i// /}" == "#"* ]] && continue

		brene_sus_path "${i}"
	done < "${PERSISTENT_DIR}/custom_sus_path.txt"
fi

# Load custom_sus_path_loop.txt
if [[ -e "${PERSISTENT_DIR}/custom_sus_path_loop.txt" ]]; then
	while IFS= read -r i; do
		# Skip empty lines or comments
		[[ -z "${i// /}" || "${i// /}" == "#"* ]] && continue

		brene_sus_path_loop "${i}"
	done < "${PERSISTENT_DIR}/custom_sus_path_loop.txt"
fi

# Load custom_kernel_umount.txt
if [[ -e "${PERSISTENT_DIR}/custom_kernel_umount.txt" ]]; then
	while IFS= read -r i; do
		# Skip empty lines or comments
		[[ -z "${i// /}" || "${i// /}" == "#"* ]] && continue

		brene_kernel_umount "${i}"
	done < "${PERSISTENT_DIR}/custom_kernel_umount.txt"
fi

# Load custom_open_redirect.txt
if [[ -e "${PERSISTENT_DIR}/custom_open_redirect.txt" ]]; then
	while read -r path new_path uid_scheme; do
		# Skip empty lines or comments
		[[ -z "${path}" || "${path}" == "#"* ]] && continue

		brene_open_redirect "${path}" "${new_path}" "${uid_scheme}"
	done < "${PERSISTENT_DIR}/custom_open_redirect.txt"
fi

# Load custom_sus_path_uid_filter.txt
if [[ -e "${PERSISTENT_DIR}/custom_sus_path_uid_filter.txt" ]]; then
	while IFS= read -r i; do
		# Skip empty lines or comments
		[[ -z "${i// /}" || "${i// /}" == "#"* ]] && continue

		${SUSFS_BIN} set_sus_path_uid_filter "${i}"
	done < "${PERSISTENT_DIR}/custom_sus_path_uid_filter.txt"
fi

#### Hide the mmapped real file from various maps in /proc/self/, effective only for processes that are marked umounted with uid >= 10000 ####
## - *Please note that it is better to do it in boot-completed starge
##   Since some target path may be mounted by ksu, and make sure the
##   target path has the same dev number as the one in global mnt ns,
##   otherwise the sus map flag won't be seen on the umounted proocess.
## - *Besides, if the source files get umounted and stay only in like zygote's memory maps,
##   then it will not work as well since sus_map checks for real file's inode.
## - To debug the namespace issue, users can do this in a root shell:
##   1. Find the pid and uid of a opened umounted app by running
##      ps -enf | grep myapp
##   2. cat /proc/<pid_of_myapp>/maps | grep "<added/sus_map/path>"'
##   3. In other root shell, run
##      cat /proc/1/mountinfo | grep "<added/sus_map/path>"'
##   4. Finally compare the dev number with both output and see if they are consistent,
##      if so, then it should be working, but if not, then the added sus_map path
##      is probably not working, and you have to find out which mnt ns the dev number
##      from step 2 belongs to, and add the path from that mnt ns:
##         busybox nsenter -t <pid_of_mnt_ns_the_target_dev_number_belongs_to> -m ksu_susfs add_sus_map <target_path>
## Hide some zygisk modules ##
# brene_sus_map /data/adb/modules/my_module/zygisk/arm64-v8a.so

#### Adding sus mounts to umount list via built-in KernelSU kernel umount (not via add_try_umount from old susfs) ####
# cat <<EOF >/dev/null
# ## Don't forget to notify KernelSU that all ksu modules all mounted and ready ##
# /data/adb/ksu/bin/ksud kernel notify-module-mounted

# ## This is just an example to add the sus mounts to kernel umount ##
# if [ ! -f "/data/adb/susfs_no_auto_add_kernel_umount" ]; then
# 	cat /proc/1/mountinfo | grep -E "^2[0-9]{9,} .*$|KSU" | awk '{print $5}' | while read -r LINE; do /data/adb/ksu/bin/ksud kernel umount add --flags 2 "${LINE}" 2>/dev/null; done
# fi
# EOF

# Cached single-pass filesystem scan for all hiding passes below (cleaned on exit).
# Read-only /system+/system_ext+/vendor+/product list is persisted across boots
# keyed by ROM build stamp so normal reboots skip scanning 15k+ immutable files.
_SCAN_DIR="${PERSISTENT_DIR}/.boot_scan_$$"
_SYS_CACHE="${PERSISTENT_DIR}/.sys_list.cache"
_SYS_STAMP_FILE="${PERSISTENT_DIR}/.sys_list.fp"
_MOD_SIG=$(ls -1 /data/adb/modules/*/module.prop /data/adb/modules/*/disable 2>/dev/null | cksum | awk '{print $1":"$2}')
_SYS_STAMP="$(resetprop ro.build.version.incremental):$(resetprop ro.build.date.utc):${_MOD_SIG}"
SYS_LIST="${_SYS_CACHE}"
DATA_TOP_LIST="${_SCAN_DIR}/data_top.list"
DATA_CACHE_LIST="${_SCAN_DIR}/data_cache.list"
mkdir -p "${_SCAN_DIR}"
trap 'rm -rf "${_SCAN_DIR}"' EXIT

_need_sys=0
_need_data_top=0
_need_data_cache=0
[[ "${config_hide_framework_res_apk}" == "1" || "${config_hide_gapps}" == "1" || "${config_hide_custom_rom_paths}" == "1" || "${config_hide_custom_rom_paths_2}" == "1" || "${config_hide_lineage_strings}" == "1" ]] && _need_sys=1
[[ "${config_hide_gapps}" == "1" || "${config_hide_custom_rom_paths}" == "1" ]] && _need_data_top=1
[[ "${config_hide_gapps}" == "1" || "${config_hide_custom_rom_paths_2}" == "1" ]] && _need_data_cache=1

_scan_pids=""
_sys_refreshed=0
if [[ "${_need_sys}" == "1" ]]; then
	if [[ ! -s "${_SYS_CACHE}" || "$(cat "${_SYS_STAMP_FILE}" 2>/dev/null)" != "${_SYS_STAMP}" ]]; then
		_sys_refreshed=1
		find /system /system_ext /vendor /product 2>/dev/null > "${_SCAN_DIR}/sys.tmp" &
		_scan_pids="${_scan_pids} $!"
	fi
fi
if [[ "${_need_data_top}" == "1" ]]; then
	find /data -maxdepth 1 2>/dev/null > "${DATA_TOP_LIST}" &
	_scan_pids="${_scan_pids} $!"
fi
if [[ "${_need_data_cache}" == "1" ]]; then
	find /data/misc /data/dalvik-cache /data/resource-cache 2>/dev/null > "${DATA_CACHE_LIST}" &
	_scan_pids="${_scan_pids} $!"
fi
# Wait ONLY for scan jobs — never bare `wait` (inotifyd daemons are background children too)
[[ -n "${_scan_pids}" ]] && wait ${_scan_pids}
if [[ "${_sys_refreshed}" == "1" && -s "${_SCAN_DIR}/sys.tmp" ]]; then
	mv -f "${_SCAN_DIR}/sys.tmp" "${_SYS_CACHE}"
	printf '%s\n' "${_SYS_STAMP}" > "${_SYS_STAMP_FILE}"
	rm -f "${PERSISTENT_DIR}/.lineage_rc.cache" "${PERSISTENT_DIR}/.lineage_rc.fp"
fi

# Hide framework-res.apk
if [[ "${config_hide_framework_res_apk}" == "1" ]]; then
	grep -iE '^/system/.*framework-res\.apk$' "${SYS_LIST}" | while read -r path; do
		brene_sus_map "${path}"
	done
fi

PROP_DUMP=""
if [[ "${config_rom_props}" == "1" || "${config_pif_props}" == "1" ]]; then
	PROP_DUMP=$(resetprop 2>/dev/null)
fi

# Remove Custom ROM Properties
if [[ "${config_rom_props}" == "1" ]]; then
	printf '%s\n' "${PROP_DUMP}" | grep -iE "${CUSTOM_ROM_NAMES}" | awk -F'[][]' '{print $2}' | while read -r prop; do
		resetprop -d "${prop}"
	done

	resetprop -d "ro.modversion"
	resetprop -d "sys.lineage_settings_system_version"
	if_prop_exits_resetprop_n "ro.build.host" "abfarm-us-west1-c-0001"

	# Replace Generic System identifiers with device values
	if_prop_exits_resetprop_n "ro.product.system.brand" "google"
	if_prop_exits_resetprop_n "ro.product.system.device" "redfin"
	if_prop_exits_resetprop_n "ro.product.system.manufacturer" "Google"
	if_prop_exits_resetprop_n "ro.product.system.model" "Pixel 5"
	if_prop_exits_resetprop_n "ro.product.system.name" "redfin"
fi

# Remove Play Integrity Fix Properties
if [[ "${config_pif_props}" == "1" ]]; then
	printf '%s\n' "${PROP_DUMP}" | grep -iE "pihook|pixelprops|spoof" | awk -F'[][]' '{print $2}' | while read -r prop; do
		resetprop -d -p "${prop}"
	done
fi

# Reclaim prop_area holes left by property deletions without --force
if [[ -x "${MODDIR}/tools/resetprop-rs" ]] && "${MODDIR}/tools/resetprop-rs" --version >/dev/null 2>&1; then
	"${MODDIR}/tools/resetprop-rs" --compact 2>/dev/null || resetprop -c 2>/dev/null || true
else
	resetprop -c 2>/dev/null || true
fi
# Fix /data/local/tmp Inconsistencies
if [[ "${config_fix_data_local_tmp_inconsistencies}" == "1" ]]; then
	target_folder="/data/local/tmp"

	mkdir -p "${target_folder}"
	chmod 0771 "${target_folder}"
	chown shell:shell "${target_folder}"
	chcon u:object_r:shell_data_file:s0 "${target_folder}"
	# add_sus_kstat_statically </path/of/file_or_directory> <ino> <dev> <nlink> <size> <atime> <atime_nsec> <mtime> <mtime_nsec> <ctime> <ctime_nsec> <blocks> <blksize>
	# ino -> %i, dev -> %d, nlink -> %h, atime -> %X, mtime -> %Y, ctime -> %Z, size -> %s, blocks -> %b, blksize -> %B
	# Example: stat -c %i <path>
	${SUSFS_BIN} add_sus_kstat_statically "${target_folder}" '100' 'default' 'default' '4096' 'default' 'default' 'default' 'default' 'default' 'default' '8' '4096'
fi

# Spoof /system/etc/hosts
if [[ "${config_spoof_hosts}" == "1" ]]; then
	path=/system/etc/hosts
	file_name=$(basename "${path}")
	fake_file_path="${PERSISTENT_DIR}/fake_files/${file_name}"

	[[ ! -f "${fake_file_path}" ]] && {
		cat <<- EOF > "${fake_file_path}"
			127.0.0.1       localhost
			::1             ip6-localhost

		EOF
	}

	brene_open_redirect "${path}" "${fake_file_path}" '3'

	# add_sus_kstat_statically </path/of/file_or_directory> <ino> <dev> <nlink> <size> <atime> <atime_nsec> <mtime> <mtime_nsec> <ctime> <ctime_nsec> <blocks> <blksize>
	# ino -> %i, dev -> %d, nlink -> %h, atime -> %X, mtime -> %Y, ctime -> %Z, size -> %s, blocks -> %b, blksize -> %B
	# Example: stat -c %i <path>
	${SUSFS_BIN} add_sus_kstat_statically "${path}" '100' 'default' 'default' '56' 'default' 'default' 'default' 'default' 'default' 'default' '1' '4096'
fi

# Hide /system/addon.d
if [[ "${config_hide_addon_d}" == "1" ]]; then
	brene_sus_map "/system/addon.d"
	brene_sus_path_loop "/system/addon.d"
fi

# Hide Gapps
if [[ "${config_hide_gapps}" == "1" ]]; then
	keyword="gapps"

	grep -hiE "/[^/]*${keyword}[^/]*$" "${SYS_LIST}" "${DATA_TOP_LIST}" "${DATA_CACHE_LIST}" | while read -r path; do
		brene_sus_map "${path}"
		brene_sus_path_loop "${path}"
	done
fi

# Hide /dev/socket/adbd from non-root apps via SUSFS & apply per-app @jdwp-control allowlist
brene_sus_path "/dev/socket/adbd"
brene_sus_path_loop "/dev/socket/adbd"
apply_usb_debug_allow_apps

# Hide Custom ROM Paths
if [[ "${config_hide_custom_rom_paths}" == "1" ]]; then
	grep -iE "/[^/]*(${CUSTOM_ROM_NAMES})[^/]*$" "${SYS_LIST}" | while read -r path; do
		brene_sus_map "${path}"
		case "${path}" in
			# Keep framework/overlay APKs openable for AppZygote and system apps (e.g. OmniJaws) openable by their own UID
			*/framework/*|*/overlay/*|*-res.apk|*/app/*|*/priv-app/*) ;;
			*) brene_sus_path_loop "${path}" ;;
		esac
	done

	grep -iE "/[^/]*(${CUSTOM_ROM_NAMES})[^/]*$" "${DATA_TOP_LIST}" | while read -r path; do
		brene_sus_map "${path}"
		brene_sus_path_loop "${path}"
	done
fi

# Hide Custom ROM Paths (Extended)
if [[ "${config_hide_custom_rom_paths_2}" == "1" ]]; then
	grep -iE "/[^/]*(${CUSTOM_ROM_NAMES})[^/]*$" "${DATA_CACHE_LIST}" | while read -r path; do
		brene_sus_map "${path}"
		case "${path}" in
			*platform-res*|*/framework/*|/data/resource-cache/*|*overlay*|*idmap*) ;;
			*) brene_sus_path_loop "${path}" ;;
		esac
	done

	# Scrub remaining ROM/aosp_redfin/overlay maps from /proc/<pid>/maps (sus_map only, never sus_path on overlays)
	grep -hiE '/[^/]*(aosp_redfin|org\.aosp|AxSandbox|AxThemeStore|PixelParts|AppLocker|BatteryStatsViewer|GameSpace)[^/]*$' "${SYS_LIST}" "${DATA_CACHE_LIST}" | grep -vE '^/data/(misc|dalvik-cache)/' | while read -r path; do
		brene_sus_map "${path}"
	done

	# Hide readable SELinux policy/context & ROM-specific sysconfig/permission files from uid >= 10000
	for rom_meta_file in \
		/system_ext/etc/selinux/system_ext_sepolicy.cil \
		/system_ext/etc/selinux/system_ext_service_contexts \
		/system_ext/etc/selinux/system_ext_file_contexts \
		/vendor/etc/selinux/vendor_service_contexts \
		/vendor/etc/selinux/plat_pub_versioned.cil \
		/system_ext/etc/permissions/privapp-permissions-axthemestore.xml \
		/system_ext/etc/permissions/privapp-permissions-axsandbox.xml \
		/product/etc/permissions/privapp-permissions-pixelparts.xml \
		/product/etc/sysconfig/initial-package-stopped-states-aosp.xml \
		/product/etc/sysconfig/preinstalled-packages-platform-aosp-product.xml; do
		[[ -e "${rom_meta_file}" ]] && brene_sus_path_loop "${rom_meta_file}"
	done
fi

# Hide Suspicious PTYs
if [[ "${config_hide_suspicious_pty}" == "1" ]]; then
	if [[ "${config_brene_logs}" == "1" ]]; then
		{
			echo ""
			echo "####################"
			echo "Hide Suspicious PTYs"
			echo "####################"
		} >> "${PERSISTENT_DIR}/logs.txt"
	fi

	for i in $(seq 0 5); do
		brene_sus_path_loop "/dev/pts/${i}"
	done
fi

# Developer Options
if [[ "${config_developer_options}" == "1" ]]; then
	settings put global development_settings_enabled 1
elif [[ "${config_developer_options}" == "0" ]]; then
	settings put global development_settings_enabled 0
fi

# USB Debugging
if [[ "${config_usb_debugging}" == "1" ]]; then
	settings put global adb_enabled 1
elif [[ "${config_usb_debugging}" == "0" ]]; then
	settings put global adb_enabled 0
fi

# Wireless Debugging
if [[ "${config_wireless_debugging}" == "1" ]]; then
	settings put global adb_wifi_enabled 1
elif [[ "${config_wireless_debugging}" == "0" ]]; then
	settings put global adb_wifi_enabled 0
fi

# Disable Child Process Restrictions
if [[ "${config_disable_child_process_restrictions}" == "1" ]]; then
	resetprop -n persist.sys.fflag.override.settings_enable_monitor_phantom_procs false
fi

# Hide OEM unlocking toggle
if [[ "${config_hide_oem_unlocking_toggle}" == "1" ]]; then
	if_prop_exits_resetprop_n "ro.oem_unlock_supported" "0"
fi

# Spoof /system/lib64/libstagefright.so
if [[ "${config_spoof_libstagefright}" == "1" ]]; then
	path=/system/lib64/libstagefright.so
	file_name=$(basename "${path}")
	fake_file_path="${PERSISTENT_DIR}/fake_files/${file_name}"

	[[ ! -f "${fake_file_path}" ]] && {
		touch "${fake_file_path}"
	}

	brene_open_redirect "${path}" "${fake_file_path}" '3'
fi

# Hide LineageOS Strings
if [[ "${config_hide_lineage_strings}" == "1" ]]; then
	grep -iE '(sepolicy\.cil|file_contexts)$' "${SYS_LIST}" | tee "${PERSISTENT_DIR}/.sepolicy_files" | while read -r path; do
		file_name=$(basename "${path}")
		fake_file_path="${PERSISTENT_DIR}/fake_files/${file_name}"

		[[ ! -f "${fake_file_path}" ]] && {
			touch "${fake_file_path}"
		}

		brene_open_redirect "${path}" "${fake_file_path}" '3'
	done

	_RC_CACHE="${PERSISTENT_DIR}/.lineage_rc.cache"
	_RC_STAMP_FILE="${PERSISTENT_DIR}/.lineage_rc.fp"
	if [[ ! -f "${_RC_CACHE}" || "$(cat "${_RC_STAMP_FILE}" 2>/dev/null)" != "${_SYS_STAMP}" ]]; then
		grep -iE '\.rc$' "${SYS_LIST}" | tr '\n' '\0' | xargs -0 grep -il "lineage" 2>/dev/null > "${_RC_CACHE}.tmp"
		mv -f "${_RC_CACHE}.tmp" "${_RC_CACHE}"
		printf '%s\n' "${_SYS_STAMP}" > "${_RC_STAMP_FILE}"
	fi
	while read -r path; do
		[ -n "${path}" ] || continue
		file_name=$(basename "${path}")
		fake_file_path="${PERSISTENT_DIR}/fake_files/${file_name}"

		[[ ! -f "${fake_file_path}" ]] && {
			touch "${fake_file_path}"
		}

		brene_open_redirect "${path}" "${fake_file_path}" '3'
	done < "${_RC_CACHE}"

	path=/system_ext/etc/permissions/Updater.xml
	file_name=$(basename "${path}")
	fake_file_path="${PERSISTENT_DIR}/fake_files/${file_name}"
	[[ ! -f "${fake_file_path}" ]] && touch "${fake_file_path}"
	brene_open_redirect "${path}" "${fake_file_path}" '3'
fi

# Hide Vector Injection (Xposed Framework)
if [[ "${config_hide_vector_injection}" == "1" ]]; then
	for i in /data/adb/modules/zygisk_vector/zygisk/*; do
		[ -e "${i}" ] || continue

		brene_sus_map "${i}"
	done
	# Unmount Vector's dex2oat bind-mounts from app mount namespaces by default
	brene_kernel_umount "/apex/com.android.art/bin/dex2oat32"
	brene_kernel_umount "/apex/com.android.art/bin/dex2oat64"
fi

apply_vfs_whiteouts
setsid sh "${MODDIR}/prop_watch.sh" </dev/null >/dev/null 2>&1 &

update_config_date
update_module_description "Active ✅"

if [[ "${config_brene_logs}" == "1" ]]; then
	echo "✅ post-boot.sh" >> "${PERSISTENT_DIR}/log.txt"
fi
