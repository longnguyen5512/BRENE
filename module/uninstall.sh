#!/bin/bash
# shellcheck disable=SC2154
MODDIR=${0%/*}
KSU_BIN=/data/adb/ksud
KSU_MODULES_DIR=/data/adb/modules
SUSFS_BIN=/data/adb/ksu/bin/susfs
PERSISTENT_DIR=/data/adb/brene
DEST_BIN_DIR=/data/adb/ksu/bin

[ -f "${PERSISTENT_DIR}/prop_watch.pid" ] && kill "$(cat "${PERSISTENT_DIR}/prop_watch.pid" 2>/dev/null)" 2>/dev/null || true
[ -f "${PERSISTENT_DIR}/pin_holder.pid" ] && kill "$(cat "${PERSISTENT_DIR}/pin_holder.pid" 2>/dev/null)" 2>/dev/null || true
pkill -f "${MODDIR}/tools/resetprop-rs --wait" 2>/dev/null || true

rm -rf "${PERSISTENT_DIR}"
rm -f "${SUSFS_BIN}"
rm -f "${DEST_BIN_DIR}/sus"
rm -f "${DEST_BIN_DIR}/ksu_susfs"
