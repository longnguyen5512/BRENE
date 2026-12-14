# AGENTS.md

This file provides guidance to Antigravity and other AI coding agents when working with code in this repository.

## Overview

BRENE is a KernelSU module that installs the `susfs` userspace tool and uses it to hide root and custom-ROM traces and to spoof props. This checkout is the **`pixel5-fix`** branch, a fork of upstream `rrr333nnn333/BRENE` patched for the Pixel 5 (`redfin`, Android 17, kernel `../306kernels-redbull`). Remotes: `origin` is **upstream** and `fork` is `longnguyen5512/BRENE`. Push Pixel 5 work to `fork`. Upstream updates come in by rebasing `pixel5-fix`. **Before rebasing, read section 1 of `../pixel5-root-suite/PIXEL5_MODULE_UPDATE_NOTES.md`**, which lists every patch that must survive.

The repo has three parts:

1. **`module/`**: the installable module (shell). Zip the *contents* of `module/` to make the release (`BRENE-v*.zip` files at the repo root are git-ignored build outputs). Install with `ksud module risk disable && ksud module install BRENE.zip && ksud module risk enable`.
2. **`src/`**: the WebUI (React + Vite + Tailwind v4 + Material 3). `npm run build` writes to `module/webroot/` (`emptyOutDir`). The built bundle **is committed**, so run `npm run build` and commit `module/webroot/` after any `src/` change. Use `npm run dev` for a browser preview, where the `ksu` bridge is absent.
3. **`zygisk-src/`**: the BRENE-Zygisk hook that runs in `system_server`. `zygisk-src/build_zygisk.sh` builds it. The script compiles `java/com/brene/*.java` against `android-37.2` plus `stubs/` (hidden `IContentProvider` etc.), dexes **only** `com/brene` classes, embeds the dex into `jni/dex_bytes.h` (generated but committed), and links `module/zygisk/arm64-v8a.so` with NDK `27.2` clang++. The SDK/NDK paths are hardcoded. Keep `-static-libstdc++` and never add `-fvisibility=hidden`, which would hide `zygisk_module_entry`.

There are no tests. To verify on a device, read `/data/adb/brene/log.txt` and `logs.txt`, and run Duck Detector.

## Runtime architecture

- **Two config locations.** `module/config.sh` holds only the *defaults*. The live config is `/data/adb/brene/config.sh` (`PERSISTENT_DIR`). On install, `customize.sh` copies the defaults if the live file is missing, and otherwise appends only keys that are new. Changing a default therefore doesn't affect existing installs. The WebUI (`src/lib/brene.js`) edits the persistent file with `sed`. Per-feature list files (`custom_sus_path.txt`, `usb_debug_allow_apps.txt`, `priority_uid_filter_exceptions.txt`, …) also live in `/data/adb/brene/`. `customize.sh` creates them, and the WebUI (`writePersistentFile`) edits them.
- **Boot stages.** `post-fs-data.sh` runs first (SUSFS path/map hiding, uname, fake bootconfig). Next is `boot-completed.sh` (props, open_redirect fake files in `/data/adb/brene/fake_files/`, which `../vneid_persist` also relies on). It then backgrounds `post-boot.sh`, the largest script, which handles the Pixel 5 ROM hiding and prop fixes. `utils.sh` is sourced everywhere and holds the `brene_sus_*`, `resetprop_n`, and spoof helpers.
- **Zygisk ↔ shell bridge.** `sync_zygisk_state` in `utils.sh` writes `/data/system/brene_zygisk_state` (key=value lines: `hide_accessibility`, `usb_uids`, `acc_uids`; owner system, label `system_data_file`). `jni/main.cpp` reads that file. In `postServerSpecialize` it injects the embedded dex into `system_server` and installs `SettingsBinderProxy`, `ActivityBinderProxy` (strips `adb` from the `USB_STATE` broadcast), and `AccessibilityBinderProxy`. For app processes it uses `DLCLOSE_MODULE_LIBRARY` so nothing stays in apps. The proxies report `adb_enabled`, `adb_wifi_enabled`, and `development_settings_enabled` as `0` to the listed app UIDs. If you add a state key, update both `sync_zygisk_state` and `load_state_from_file`, and have the WebUI call `sync_zygisk_state` after toggling, as `updateConfig` does.
- **Kernel coupling.** `apply_usb_debug_allow_apps` writes UIDs to `/sys/module/unix/parameters/jdwp_allow_uids` and the port to `adb_tls_port`. Both parameters only exist in the patched `306kernels-redbull`. `apply_priority_uid_filter` drives SUSFS `priority_uid_filter`, excluding the packages listed in `priority_uid_filter_exceptions.txt`. Morphe Manager is in that list by default so `su_compat` works.

## Pixel 5 invariants (do not regress)

- Hot Install stays disabled in `customize.sh`. Never use `resetprop -c --force` (it hangs Android 17).
- Inside `config_hide_custom_rom_paths*`, paths matching `*/framework/*`, `*/overlay/*`, `*-res.apk`, `*platform-res*`, `*idmap*`, or `/data/resource-cache/*` get `brene_sus_map` only, **never** `brene_sus_path_loop`. Otherwise `app_zygote` crashes with a JNI FatalError.
- Don't rewrite `ro.build.fingerprint`, `ro.*.build.fingerprint`, or `ro.build.description`. They must match the framework's `Build.FINGERPRINT` (stock A14 `redfin`), or Duck Detector reports "Drift".
- Scripts have bash shebangs but run under KSU's busybox shell. Avoid process substitution `< <(...)` (use `set -- $(...)`).
- The `pixel5-fix` defaults are `config_usb_debugging=1` and `config_developer_options=1`, which keep ADB usable. `config_hide_vector_injection=1` is required for Vector/LSPosed.
