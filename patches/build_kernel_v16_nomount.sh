#!/bin/bash
# ==============================================================================
# BMW Perf Kernel Build Script v16 Complete (Full Linux 4.19 Port + SELinux + AOSP DT2W Toggle Fix + FinaSU / HyperSU + NoMount)
# Device: POCO F4 (munch) | Targets: HyperOS 4 / HyperOS & AOSP (Android 13–17)
# Root Engines: LyraVoid/FinaSU & HyperSU-Team/HyperSU
# ==============================================================================

set -e
trap 'echo "❌ [ERROR] Script failed on line $LINENO"; exit 1' ERR

if [ -z "$1" ]; then
    echo "[!] Error: No device specified."
    echo "Usage: $0 <device_name> [ksu_susfs|ksu_no_susfs|noroot|both|all] [hyperos|aosp|both]"
    exit 1
fi

DEVICE_NAME="$1"
DEFCONFIG="${DEVICE_NAME}_defconfig"

ROOT_MODE="${2:-ksu_susfs}"
ROOT_MODE=$(echo "$ROOT_MODE" | tr '[:upper:]' '[:lower:]')
case "$ROOT_MODE" in
    ksu_susfs|susfs|root|ksu|finasu|hypersu|true|1)
        ROOT_MODE="ksu_susfs"
        ;;
    ksu_no_susfs|nosusfs|no_susfs|ksunosusfs)
        ROOT_MODE="ksu_no_susfs"
        ;;
    noroot|clean|false|0)
        ROOT_MODE="noroot"
        ;;
    all)
        ROOT_MODE="all"
        ;;
    both)
        ROOT_MODE="both"
        ;;
    *)
        ROOT_MODE="ksu_susfs"
        ;;
esac

TARGET_OS="${3:-both}"
TARGET_OS=$(echo "$TARGET_OS" | tr '[:upper:]' '[:lower:]')
case "$TARGET_OS" in
    hyperos|miui) TARGET_OS="hyperos" ;;
    aosp) TARGET_OS="aosp" ;;
    *) TARGET_OS="both" ;;
esac

ROOT_ENGINE="${ROOT_ENGINE:-finasu}"
ROOT_ENGINE=$(echo "$ROOT_ENGINE" | tr '[:upper:]' '[:lower:]')
case "$ROOT_ENGINE" in
    hypersu|hyper) ROOT_ENGINE="hypersu" ;;
    *) ROOT_ENGINE="finasu" ;;
esac

FINASU_REF="${FINASU_REF:-master}"
HYPERSU_REF="${HYPERSU_REF:-main}"
NOROI_REF="${NOROI_REF:-main}"
FINASU_SETUP_URL="https://raw.githubusercontent.com/LyraVoid/FinaSU/${FINASU_REF}/kernel/setup.sh"
HYPERSU_SETUP_URL="https://raw.githubusercontent.com/HyperSU-Team/HyperSU/${HYPERSU_REF}/kernel/setup.sh"
NOROI_SETUP_URL="https://raw.githubusercontent.com/re-noroi/KernelSU/${NOROI_REF}/kernel/setup.sh"
HYPERSU_DEFAULT_SHA256="aaef52d74182a668b257065f27a53ecb3669047826c5090ed8102af6a7c3bcc4"

if [ "$ROOT_ENGINE" = "hypersu" ]; then
    ACTIVE_ENGINE_NAME="HyperSU"
    ACTIVE_ENGINE_REF="${HYPERSU_REF}"
    ACTIVE_SETUP_URL="${HYPERSU_SETUP_URL}"
    if [ -z "${FINASU_EXTRA_SHA256:-}" ]; then
        FINASU_EXTRA_SHA256="${HYPERSU_DEFAULT_SHA256}"
    else
        case ",${FINASU_EXTRA_SHA256}," in
            *",${HYPERSU_DEFAULT_SHA256},"*) ;;
            *) FINASU_EXTRA_SHA256="${FINASU_EXTRA_SHA256},${HYPERSU_DEFAULT_SHA256}" ;;
        esac
    fi
else
    ACTIVE_ENGINE_NAME="FinaSU"
    ACTIVE_ENGINE_REF="${FINASU_REF}"
    ACTIVE_SETUP_URL="${FINASU_SETUP_URL}"
fi

FINASU_CERT_SIZE="${FINASU_CERT_SIZE:-}"
FINASU_CERT_HASH="${FINASU_CERT_HASH:-}"
FINASU_EXTRA_SHA256="${FINASU_EXTRA_SHA256:-}"
KSU_PRESET_MANAGER_MASK="${KSU_PRESET_MANAGER_MASK:-0xff}"
ENABLE_NOMOUNT="${ENABLE_NOMOUNT:-0}"
NOMOUNT_REF="${NOMOUNT_REF:-master}"
NOMOUNT_SETUP_URL="https://raw.githubusercontent.com/maxsteeel/nomount/${NOMOUNT_REF}/kernel/setup.sh"

KERNEL_DIR="$(pwd)"
TOOLCHAIN_BIN="$HOME/zyc-clang/bin"

export PATH="${TOOLCHAIN_BIN}:${PATH}"
export ARCH="arm64"
export SUBARCH="arm64"
export CROSS_COMPILE="aarch64-linux-gnu-"
export CROSS_COMPILE_ARM32="arm-linux-gnueabi-"
export CCACHE_DIR="$HOME/.cache/ccache_mikernel"
export CCACHE_EXEC=$(command -v ccache)
export USE_CCACHE=1
export GIT_TERMINAL_PROMPT=0

TOTAL_CORES=$(nproc --all)

if [ -z "${SUSFS_VER:-}" ]; then
    SUSFS_VER=$(grep -rhPo '#define\s+SUSFS_VERSION\s+"\K[^"]+' include/linux/susfs*.h 2>/dev/null | head -n 1 || true)
    SUSFS_VER="${SUSFS_VER:-v2.3.0}"
fi

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🚀 BMW Perf Build Engine v16 Complete (Full Linux 4.19 Port + SELinux + AOSP DT2W Toggle Fix + ${ACTIVE_ENGINE_NAME}) Initiated!"
echo "   Device       : POCO F4 (munch / SM8250-AC)"
echo "   Root Engine  : ${ACTIVE_ENGINE_NAME} (${ACTIVE_ENGINE_REF})"
echo "   Root Mode    : ${ROOT_MODE}"
echo "   SuSFS Version: ${SUSFS_VER}"
echo "   Target Mode  : ${TARGET_OS}"
echo "   Manager Mask : ${KSU_PRESET_MANAGER_MASK}"
echo "   NoMount Mode : ${ENABLE_NOMOUNT} (ref: ${NOMOUNT_REF})"
echo "   System Cores : ${TOTAL_CORES}"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

# ------------------------------------------
# 1. Base Cleanup & Custom Defconfig Tunables
# ------------------------------------------
echo "[*] Cleaning previous temporary outputs..."
rm -rf out out_hyperos out_aosp anykernel anykernel_* BMW_Perf*.zip
find . -type f \( -name "dtbo.img" -o -name "Image" -o -name "Image.gz" \) -delete

cat >> "arch/arm64/configs/${DEFCONFIG}" << 'EOF'
CONFIG_PM_DEVFREQ=y
CONFIG_DEVFREQ_GOV_QCOM_ADRENO_TZ=y
CONFIG_DEVFREQ_GOV_QCOM_GPUBW_MON=y
CONFIG_QCOM_ADRENO_DEFAULT_GOVERNOR="msm-adreno-tz"
CONFIG_QCOM_KGSL=y
CONFIG_CPU_FREQ_GOV_EXTREME_PLUS=y
CONFIG_CPU_FREQ_GOV_SCHEDUTIL=y
CONFIG_CPU_FREQ_DEFAULT_GOV_EXTREME_PLUS=y
CONFIG_CPU_FREQ_DEFAULT_GOV="extreme+"
CONFIG_TCP_CONG_BBR=y
CONFIG_DEFAULT_BBR=y
CONFIG_DEFAULT_TCP_CONG="bbr"
CONFIG_NET_SCH_FQ=y
CONFIG_NET_SCH_FQ_CODEL=y
EOF

# ------------------------------------------
# 2. Helper Functions for Dynamic Kconfig Detection
# ------------------------------------------
KSU_KCONFIG=""

find_ksu_kconfig() {
    for candidate in \
        "drivers/kernelsu/Kconfig" \
        "KernelSU/kernel/Kconfig" \
        "FinaSU/kernel/Kconfig" \
        "HyperSU/kernel/Kconfig"; do
        if [ -f "$candidate" ]; then
            KSU_KCONFIG="$candidate"
            return 0
        fi
    done
    KSU_KCONFIG=""
    return 1
}

ksu_cfg_exists() {
    local sym="$1"
    if [ -n "$KSU_KCONFIG" ] && grep -qE "^[[:space:]]*(menu)?config[[:space:]]+${sym}([[:space:]]|$)" "$KSU_KCONFIG"; then
        return 0
    fi
    if [ -f "fs/Kconfig" ] && grep -qE "^[[:space:]]*(menu)?config[[:space:]]+${sym}([[:space:]]|$)" "fs/Kconfig"; then
        return 0
    fi
    return 1
}

cfg_enable_if_exists() {
    local cfg_file="$1"
    local sym="$2"
    if ksu_cfg_exists "$sym"; then
        scripts/config --file "$cfg_file" -e "$sym"
        echo "  [+] Enabled  CONFIG_${sym}"
    fi
}

cfg_disable_if_exists() {
    local cfg_file="$1"
    local sym="$2"
    if ksu_cfg_exists "$sym"; then
        scripts/config --file "$cfg_file" -d "$sym"
        echo "  [-] Disabled CONFIG_${sym}"
    fi
}

# ------------------------------------------
# 3. Root Engine Setup & Comprehensive Linux 4.19 Compatibility Patcher
# ------------------------------------------

patch_finasu_multi_manager() {
    local ksu_root=""
    for d in "drivers/kernelsu" "FinaSU/kernel" "HyperSU/kernel" "KernelSU/kernel"; do
        if [ -f "$d/manager/apk_sign.c" ] || [ -f "$d/apk_sign.c" ]; then
            ksu_root="$d"
            break
        fi
    done
    [ -n "$ksu_root" ] || return 0

    local apk_c="$ksu_root/manager/apk_sign.c"
    [ -f "$apk_c" ] || apk_c="$ksu_root/apk_sign.c"

    local manager_dir
    manager_dir="$(dirname "$apk_c")"
    echo "[*] Patching ${ACTIVE_ENGINE_NAME} multi-manager (apk_sign/throne_tracker/dynamic_manager)..."
    FINASU_APK_SIGN_C="$apk_c" \
    FINASU_THRONE_TRACKER_C="$manager_dir/throne_tracker.c" \
    FINASU_DYNAMIC_MANAGER_C="$manager_dir/dynamic_manager.c" \
    FINASU_EXTRA_SHA256="${FINASU_EXTRA_SHA256:-}" \
    FINASU_CERT_HASH="${FINASU_CERT_HASH:-}" \
    FINASU_CERT_SIZE="${FINASU_CERT_SIZE:-}" \
    python3 - << 'PYEOF'
import os, re

apk_c = os.path.realpath(os.environ.get("FINASU_APK_SIGN_C", ""))
if not apk_c or not os.path.isfile(apk_c):
    raise SystemExit(0)

s = open(apk_c, "r", encoding="utf-8", errors="ignore").read()
orig = s

cert_size_raw = os.environ.get("FINASU_CERT_SIZE", "").strip()
cert_hash_raw = os.environ.get("FINASU_CERT_HASH", "").strip().lower()
extra_raw = os.environ.get("FINASU_EXTRA_SHA256", "").strip()

cert_size_val = None
if cert_size_raw:
    try:
        cert_size_val = int(cert_size_raw, 0)
        if cert_size_val <= 0:
            cert_size_val = None
    except ValueError:
        cert_size_val = None

backup_hashes = [
    "aaef52d74182a668b257065f27a53ecb3669047826c5090ed8102af6a7c3bcc4",
    "b9ee6759de4794f954883458b722b97ae6527cb7709a051db9a2348c0eea1e42",
    "2d89b50aaf1db013c2b6738f973f48b62ea21a3a8d7216bfec3521065d448458",
    "d3469712b6214462764a1d8d3e5cbe1d6819a0b629791b9f4101867821f1df64",
    "79e590113c4c4c0c222978e413a5faa801666957b1212a328e46c00c69821bf7",
    "7e0c6d7278a3bb8e364e0fcba95afaf3666cf5ff3c245a3b63c8833bd0445cc4",
    "f415f4ed9435427e1fdf7f1fccd4dbc07b3d6b8751e4dbcec6f19671f427870b",
    "4359c171f32543394cbc23ef908c4bb94cad7c8087002ba164c8230948c21549",
    "cb4c3be2293943b82bd85c77a93c2317d34b99b8dc1b323b75ff8cebb4b2c2ba",
    "c371061b19d8c7d7d6133c6a9bafe198fa944e50c1b31c9d8daa8d7f1fc2d2d6",
]

user_hashes = [
    h.strip().lower()
    for h in re.split(r"[,\s]+", extra_raw)
    if re.fullmatch(r"[0-9a-fA-F]{64}", h.strip())
]

arr_m = re.search(r"(static\s+apk_sign_key_t\s+apk_sign_keys\[\]\s*=\s*\{)(.*?)(\n\};)", s, re.DOTALL)
if arr_m:
    prefix, body, suffix = arr_m.group(1), arr_m.group(2), arr_m.group(3)
    new_body = re.sub(
        r'(\{\s*0x[0-9a-fA-F]+,\s*"[0-9a-fA-F]{64}",\s*)0(\s*,\s*"[^"]+"\s*\})',
        r'\1APK_SIGN_FLAG_TRUSTED\2',
        body,
    )
    # v16: BakaSU shares the ReSukiSU certificate, Sukisu-nova shares the
    # SukiSU certificate, noroiSU/MidoriSU/HyperSU have their own. Rename the SukiSU
    # row and add the missing rows unconditionally (mask 0xff has no bits
    # left for them), otherwise the Image strings/gate never see these names.
    # MidoriSU cert verified from midori01/KernelSU release APK
    # (MidoriSU_2027.01.01_33858-release.apk): size 0x368.
    # HyperSU cert from HyperSU-Team/HyperSU kernel/manager/manager_sign.h:
    # EXPECTED_SIZE_HYPERSU 0x378 / EXPECTED_HASH_HYPERSU.
    # Official KernelSU (me.weishu.kernelsu, tiann/KernelSU): size 0x33b.
    new_body = new_body.replace('"SukiSU"', '"Sukisu-nova"')
    # Official KernelSU row already exists upstream (mask bit 0, 0x33b/c371...);
    # rename it to carry the package name instead of adding a duplicate cert row.
    new_body = new_body.replace('"KernelSU"', '"KernelSU (me.weishu.kernelsu)"')
    for _size, _hash, _name in [
        ("0x377", "d3469712b6214462764a1d8d3e5cbe1d6819a0b629791b9f4101867821f1df64", "BakaSU"),
        ("0x37c", "cb4c3be2293943b82bd85c77a93c2317d34b99b8dc1b323b75ff8cebb4b2c2ba", "noroiSU"),
        ("0x368", "b9ee6759de4794f954883458b722b97ae6527cb7709a051db9a2348c0eea1e42", "MidoriSU"),
        ("0x378", "aaef52d74182a668b257065f27a53ecb3669047826c5090ed8102af6a7c3bcc4", "HyperSU"),
    ]:
        if f'"{_name}"' not in new_body:
            new_body = new_body.rstrip() + f'\n    {{ {_size}, "{_hash}", APK_SIGN_FLAG_TRUSTED, "{_name}" }},'
    extra_entries = []
    if cert_size_val is not None and re.fullmatch(r"[0-9a-f]{64}", cert_hash_raw):
        extra_entries.append(
            f'    {{ 0x{cert_size_val:x}, "{cert_hash_raw}", APK_SIGN_FLAG_TRUSTED, "Engine_Matched" }},'
        )
    for idx, h in enumerate(user_hashes):
        extra_entries.append(
            f'    {{ 0, "{h}", APK_SIGN_FLAG_TRUSTED, "Engine_Extra_{idx}" }},'
        )
    if extra_entries and "Engine_Matched" not in new_body:
        new_body = new_body.rstrip() + "\n" + "\n".join(extra_entries)
    s = s[:arr_m.start()] + prefix + new_body + suffix + s[arr_m.end():]

all_match_hashes = []
for h in ([cert_hash_raw] + user_hashes + backup_hashes):
    if re.fullmatch(r"[0-9a-f]{64}", h) and h not in all_match_hashes:
        all_match_hashes.append(h)

if all_match_hashes and "finasu_matched_sha256_list" not in s:
    arr_str = ",\n    ".join(f'"{h}"' for h in all_match_hashes)
    helper_code = (
        "/* Matched FinaSU / HyperSU & backup manager SHA-256 list */\n"
        "static const char *const finasu_matched_sha256_list[] = {\n    " + arr_str + "\n};\n\n"
        "static bool finasu_is_matched_hash(const char *sha256_str)\n"
        "{\n"
        "    int idx;\n"
        "    if (!sha256_str)\n"
        "        return false;\n"
        "    for (idx = 0; idx < (int)ARRAY_SIZE(finasu_matched_sha256_list); idx++) {\n"
        "        if (strcasecmp(finasu_matched_sha256_list[idx], sha256_str) == 0)\n"
        "            return true;\n"
        "    }\n"
        "    return false;\n"
        "}\n\n"
    )
    cb_m = re.search(r"static\s+bool\s+check_block\s*\([^)]*\)\s*\{", s)
    if cb_m:
        s = s[:cb_m.start()] + helper_code + s[cb_m.start():]
        end_cb = re.search(r"(\n#endif\n\n    return false;\n\})", s)
        if end_cb:
            hook_code = (
                "\n\n    if (finasu_is_matched_hash(hash_str)) {\n"
                "        if (match) {\n"
                "            match->index = -1;\n"
                "            match->trusted = true;\n"
                "            match->preset = true;\n"
                "            match->dynamic = true;\n"
                "            match->size = certificate_size;\n"
                "            match->name = \"finasu_matched\";\n"
                "            strscpy(match->hash, hash_str, sizeof(match->hash));\n"
                "        }\n"
                "        return true;\n"
                "    }"
            )
            s = s[:end_cb.start()] + hook_code + s[end_cb.start():]

# --- BMW multi-manager fix -------------------------------------------------
# Upstream preset rows carry flags=0 (recognized, not auto-authorized) and
# match->preset = !match->trusted. The loop above flips every preset row to
# APK_SIGN_FLAG_TRUSTED, which alone makes throne_tracker crown *each* preset
# manager in scan order, overwriting the single manager_appid; the loser is
# never noted in the dynamic-manager table, so e.g. KernelSU-Next is not
# recognized while FinaSU is installed. Fix all three sides:
#   1. apk_sign.c: preset = (index != 0) so secondary managers stay preset
#      even though they are trusted.
#   2. throne_tracker.c: crown only index 0 (the engine's own manager);
#      every other matched manager goes through note_candidate_manager().
#   3. dynamic_manager.c: a trusted preset is exempt from grants_strict and
#      keeps trusted across dynamic_manager_set()/load(), which otherwise
#      recompute trusted from the userspace sign list alone.
def patch_exact(path, pairs, label):
    if not path or not os.path.isfile(path):
        raise SystemExit(f"[ERROR] multi-manager: {label} not found: {path}")
    text = open(path, "r", encoding="utf-8", errors="ignore").read()
    before = text
    for old_pat, new_pat in pairs:
        if new_pat in text:
            continue
        if old_pat not in text:
            raise SystemExit(f"[ERROR] multi-manager: pattern not found in {label}: {old_pat!r}")
        text = text.replace(old_pat, new_pat, 1)
    if text != before:
        open(path, "w", encoding="utf-8").write(text)
        print(f"  [+] multi-manager patched {label}")
    else:
        print(f"  [*] multi-manager already patched {label}")

# 1. apk_sign.c (in-memory s, written below)
if "match->preset = (i != 0);" not in s:
    if "match->preset = !match->trusted;" not in s:
        raise SystemExit("[ERROR] multi-manager: preset assignment not found in apk_sign.c")
    s = s.replace("match->preset = !match->trusted;",
                  "match->preset = (i != 0); /* BMW multi-manager: trusted presets stay preset */", 1)

# 2. throne_tracker.c
patch_exact(os.environ.get("FINASU_THRONE_TRACKER_C", ""), [
    ("if (matched && match.trusted && match.index >= 0) {",
     "if (matched && match.trusted && match.index == 0) { /* BMW multi-manager: crown primary only */"),
], "throne_tracker.c")

# 3. dynamic_manager.c
patch_exact(os.environ.get("FINASU_DYNAMIC_MANAGER_C", ""), [
    ("if (grants_strict && !app->granted)",
     "if (grants_strict && !app->granted && !app->preset) /* BMW multi-manager */"),
    ("""            app->trusted = sign != NULL;
            if (!sign)
                reset_compat(app);""",
     """            app->trusted = sign != NULL || app->preset; /* BMW multi-manager */
            if (app->preset && app->trusted)
                app->granted = true; /* BMW v16 auto-grant */
            if (!sign && !app->preset)
                reset_compat(app);"""),
    ("""            app->trusted = sign != NULL;
            reset_compat(app);""",
     """            app->trusted = sign != NULL || app->preset; /* BMW multi-manager */
            if (app->preset && app->trusted)
                app->granted = true; /* BMW v16 auto-grant */
            if (!app->preset)
                reset_compat(app);"""),
    # v16 auto-grant: a trusted preset noted by the scan is granted at once,
    # so secondary managers (KernelSU-Next, BakaSU, Sukisu-nova, noroiSU, MidoriSU, HyperSU...)
    # work without toggling "Set as Dynamic Manager" in the primary manager.
    ("""    if (strcmp(app->hash, match->hash) || strcmp(app->package, package)) {
        reset_compat(app);
        app->trusted = app->preset = false;
        strscpy(app->package, package, sizeof(app->package));
    }""",
     """    if (strcmp(app->hash, match->hash) || strcmp(app->package, package)) {
        reset_compat(app);
        app->trusted = app->preset = false;
        app->granted = false; /* BMW v16 auto-grant: re-earned below */
        strscpy(app->package, package, sizeof(app->package));
    }"""),
    ("""        trusted = match->trusted || sign != NULL;
        app->trusted = app->trusted || trusted;
    }""",
     """        trusted = match->trusted || sign != NULL;
        app->trusted = app->trusted || trusted;
    }
    if (match->preset && match->trusted) { /* BMW v16 auto-grant */
        if (!app->granted)
            pr_info("dynamic_manager: auto-granted dynamic manager appid=%u name=%s\\n",
                    appid, match->name ? match->name : "preset");
        app->granted = true;
    }"""),
    # userspace pushing a grant list must not revoke trusted presets
    ("""    hash_for_each (dynamic_manager_apps, bucket, app, node) {
        app->granted = false;
    }""",
     """    hash_for_each (dynamic_manager_apps, bucket, app, node) {
        app->granted = app->preset && app->trusted; /* BMW v16 auto-grant */
    }"""),
], "dynamic_manager.c")

if s != orig:
    open(apk_c, "w", encoding="utf-8").write(s)
    print(f"  [+] Updated {apk_c}: cert_size={cert_size_raw or 'auto'}, cert_hash={cert_hash_raw or 'none'}, total_hashes={len(all_match_hashes)}")
else:
    print("  [*] apk_sign.c already up to date.")
PYEOF
}

patch_finasu_419_compat() {
    local KSU_DIR="drivers/kernelsu"
    [ -d "$KSU_DIR" ] || return 0

    local MARKER="${KSU_DIR}/.compat419_patched"
    if [ -f "$MARKER" ]; then
        echo "[*] ${ACTIVE_ENGINE_NAME} Linux 4.19 compatibility patches already applied, skipping."
        return 0
    fi

    echo "[*] Running comprehensive ${ACTIVE_ENGINE_NAME} Linux 4.19 compatibility patcher..."
    python3 - << 'PYEOF'
import glob
import os
import re

KSU_DIR = os.path.realpath("drivers/kernelsu")

def read_file(path):
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        return f.read()

def write_file(path, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)

def header_contains(paths, pattern):
    rx = re.compile(pattern)
    for p in paths:
        if os.path.isfile(p) and rx.search(read_file(p)):
            return True
    return False

def iter_ksu_files(exts=(".c", ".h")):
    for root, _, files in os.walk(KSU_DIR):
        for fn in files:
            if fn.endswith(exts):
                yield os.path.join(root, fn)

def insert_after_includes(src, snippet):
    inc_matches = list(re.finditer(r"^#include\s+.*$", src, re.MULTILINE))
    pos = inc_matches[-1].end() if inc_matches else 0
    return src[:pos] + "\n" + snippet + "\n" + src[pos:]

has_import_ns = header_contains(glob.glob("include/linux/module*.h"), r"\bMODULE_IMPORT_NS\b")
if not has_import_ns:
    for fp in iter_ksu_files((".c", ".h")):
        s = read_file(fp)
        if "MODULE_IMPORT_NS" in s and "/* v14_419_module_import_ns */" not in s:
            s = re.sub(r"^\s*MODULE_IMPORT_NS\s*\([^)]*\)\s*;?\s*$", "/* MODULE_IMPORT_NS removed for 4.19 */", s, flags=re.MULTILINE)
            macro = "/* v14_419_module_import_ns */\n#ifdef MODULE_IMPORT_NS\n#undef MODULE_IMPORT_NS\n#endif\n#define MODULE_IMPORT_NS(ns) do {} while (0)\n"
            s = macro + s
            write_file(fp, s)
            print(f"  [+] Sanitized MODULE_IMPORT_NS for 4.19 -> {os.path.relpath(fp)}")

has_minmax_h = os.path.isfile("include/linux/minmax.h")
has_uapi_mount_h = os.path.isfile("include/uapi/linux/mount.h")
has_mmap_lock_h = os.path.isfile("include/linux/mmap_lock.h")

for fp in iter_ksu_files((".c", ".h")):
    s = read_file(fp)
    orig = s
    if not has_minmax_h and "<linux/minmax.h>" in s:
        s = s.replace("#include <linux/minmax.h>", "#include <linux/kernel.h>")
    if not has_uapi_mount_h and "<uapi/linux/mount.h>" in s:
        s = s.replace("#include <uapi/linux/mount.h>", "#include <linux/mount.h>")
    if not has_mmap_lock_h and "<linux/mmap_lock.h>" in s:
        s = s.replace("#include <linux/mmap_lock.h>", "#include <linux/mm.h>")
    if s != orig:
        write_file(fp, s)
        print(f"  [+] Fixed 4.19 header includes -> {os.path.relpath(fp)}")

has_sched_task_h = os.path.isfile("include/linux/sched/task.h")
has_sched_sig_h = os.path.isfile("include/linux/sched/signal.h")

for fp in iter_ksu_files((".c", ".h")):
    s = read_file(fp)
    adds = []
    if has_sched_task_h and re.search(r"\b(put_task_struct|get_task_struct|init_task|tasklist_lock)\b", s) and "<linux/sched/task.h>" not in s:
        adds.append("#include <linux/sched/task.h>")
    if has_sched_sig_h and re.search(r"\b(task_pgrp|task_session|for_each_process|do_each_thread|signal_pending)\b", s) and "<linux/sched/signal.h>" not in s:
        adds.append("#include <linux/sched/signal.h>")
    if adds:
        s = insert_after_includes(s, "\n".join(adds))
        write_file(fp, s)
        print(f"  [+] Added sched headers ({', '.join(adds)}) -> {os.path.relpath(fp)}")

has_twa_resume = header_contains(["include/linux/task_work.h"], r"\bTWA_RESUME\b")
has_fallthrough = header_contains(glob.glob("include/linux/compiler*.h"), r"\bfallthrough\b")
has_kfree_sensitive = header_contains(["include/linux/slab.h"], r"\bkfree_sensitive\b")
has_close_fd = header_contains(["include/linux/fdtable.h", "include/linux/file.h", "include/linux/syscalls.h"], r"\bclose_fd\s*\(")
has_mmap_lock = header_contains(["include/linux/mmap_lock.h", "include/linux/mm.h"], r"\bmmap_read_lock\s*\(")
has_nofault_kern = header_contains(["include/linux/uaccess.h"], r"\bcopy_from_kernel_nofault\s*\(")
has_nofault_user = header_contains(["include/linux/uaccess.h"], r"\bcopy_from_user_nofault\s*\(")
has_strncpy_nofault = header_contains(["include/linux/uaccess.h"], r"\bstrncpy_from_user_nofault\s*\(")

for fp in iter_ksu_files((".c", ".h")):
    s = read_file(fp)
    additions = []

    if not has_twa_resume and re.search(r"\bTWA_RESUME\b", s) and "#ifndef TWA_RESUME" not in s:
        additions.append("#ifndef TWA_RESUME\n#define TWA_RESUME true\n#endif")
    if not has_fallthrough and re.search(r"\bfallthrough\s*;", s) and "#ifndef fallthrough" not in s:
        additions.append("#ifndef fallthrough\n#define fallthrough do {} while (0)\n#endif")
    if not has_kfree_sensitive and re.search(r"\bkfree_sensitive\s*\(", s) and "#ifndef kfree_sensitive" not in s:
        additions.append("#ifndef kfree_sensitive\n#define kfree_sensitive(x) kzfree(x)\n#endif")
    if not has_close_fd and re.search(r"\bclose_fd\s*\(", s) and "ksu_compat419_close_fd" not in s:
        additions.append("#include <linux/syscalls.h>\n/* ksu_compat419_close_fd */\nstatic inline int close_fd(unsigned int fd) { return ksys_close(fd); }")
    if not has_mmap_lock and re.search(r"\bmmap_(read|write)_(lock|unlock)\s*\(", s) and "ksu_compat419_mmap_lock" not in s:
        additions.append(
            "/* ksu_compat419_mmap_lock */\n"
            "#include <linux/rwsem.h>\n"
            "static inline void mmap_read_lock(struct mm_struct *mm) { down_read(&mm->mmap_sem); }\n"
            "static inline void mmap_read_unlock(struct mm_struct *mm) { up_read(&mm->mmap_sem); }\n"
            "static inline void mmap_write_lock(struct mm_struct *mm) { down_write(&mm->mmap_sem); }\n"
            "static inline void mmap_write_unlock(struct mm_struct *mm) { up_write(&mm->mmap_sem); }"
        )
    if not has_nofault_kern and re.search(r"\bcopy_from_kernel_nofault\s*\(", s) and "ksu_compat419_nofault_kern" not in s:
        additions.append("/* ksu_compat419_nofault_kern */\nstatic inline long copy_from_kernel_nofault(void *dst, const void *src, size_t size) { return probe_kernel_read(dst, src, size); }")
    if not has_nofault_user and re.search(r"\bcopy_from_user_nofault\s*\(", s) and "ksu_compat419_nofault_user" not in s:
        additions.append("/* ksu_compat419_nofault_user */\nstatic inline long copy_from_user_nofault(void *dst, const void __user *src, size_t size) { return probe_user_read(dst, src, size); }")
    if not has_strncpy_nofault and re.search(r"\bstrncpy_from_user_nofault\s*\(", s) and "ksu_compat419_strncpy_nofault" not in s:
        additions.append("/* ksu_compat419_strncpy_nofault */\nstatic inline long strncpy_from_user_nofault(char *dst, const void __user *unsafe_addr, long count) { return strncpy_from_unsafe_user(dst, unsafe_addr, count); }")

    if additions:
        s = insert_after_includes(s, "\n".join(additions))
        write_file(fp, s)
        print(f"  [+] Added 4.19 API compat shims ({len(additions)}) -> {os.path.relpath(fp)}")

has_filter_count = header_contains(["include/linux/seccomp.h"], r"\bfilter_count\b")
if not has_filter_count:
    for fp in iter_ksu_files((".c",)):
        s = read_file(fp)
        if "seccomp.filter_count" in s and "/* 4.19 compat: no seccomp.filter_count */" not in s:
            s = re.sub(
                r"(^[ \t]*[^\n]*seccomp\.filter_count[^\n]*$)",
                r"#if 0 /* 4.19 compat: no seccomp.filter_count */\n\1\n#endif",
                s,
                flags=re.MULTILINE,
            )
            write_file(fp, s)
            print(f"  [+] Guarded seccomp.filter_count for 4.19 -> {os.path.relpath(fp)}")

fw_path = os.path.join(KSU_DIR, "infra", "file_wrapper.c")
if os.path.isfile(fw_path):
    has_iopoll = header_contains(["include/linux/fs.h"], r"\(\s*\*\s*iopoll\s*\)")
    has_remap = header_contains(["include/linux/fs.h"], r"\(\s*\*\s*remap_file_range\s*\)")
    missing_ops = []
    if not has_iopoll:
        missing_ops.append("iopoll")
    if not has_remap:
        missing_ops.append("remap_file_range")

    if missing_ops:
        s = read_file(fw_path)
        if "#include <linux/version.h>" not in s:
            s = "#include <linux/version.h>\n" + s
        if not header_contains(["include/linux/fs.h", "include/uapi/linux/fs.h"], r"\bREMAP_FILE_DEDUP\b") and "REMAP_FILE_DEDUP" in s:
            s = insert_after_includes(s, "#ifndef REMAP_FILE_DEDUP\n#define REMAP_FILE_DEDUP (1U << 0)\n#endif")

        def strip_c_comments_and_strings(src):
            out = list(src)
            i, n = 0, len(src)
            while i < n:
                if src[i:i+2] == "/*":
                    j = src.find("*/", i + 2)
                    j = n if j == -1 else j + 2
                    for k in range(i, j):
                        if out[k] != "\n":
                            out[k] = " "
                    i = j
                elif src[i:i+2] == "//":
                    j = src.find("\n", i + 2)
                    j = n if j == -1 else j
                    for k in range(i, j):
                        if out[k] != "\n":
                            out[k] = " "
                    i = j
                elif src[i] in ('"', "'"):
                    q = src[i]
                    out[i] = " "
                    i += 1
                    while i < n:
                        if src[i] == "\\" and i + 1 < n:
                            out[i] = " "
                            if out[i+1] != "\n":
                                out[i+1] = " "
                            i += 2
                            continue
                        ch = src[i]
                        if ch != "\n":
                            out[i] = " "
                        i += 1
                        if ch == q:
                            break
                else:
                    i += 1
            return "".join(out)

        def find_matching_brace(clean, open_pos):
            depth = 0
            for idx in range(open_pos, len(clean)):
                if clean[idx] == "{":
                    depth += 1
                elif clean[idx] == "}":
                    depth -= 1
                    if depth == 0:
                        return idx
            return -1

        def wrap_top_level_funcs(src, op_names):
            clean = strip_c_comments_and_strings(src)
            spans = []
            wrapped_names = []
            i, n = 0, len(clean)
            depth = 0
            while i < n:
                ch = clean[i]
                if ch == "{":
                    if depth == 0:
                        end_brace = find_matching_brace(clean, i)
                        if end_brace != -1:
                            body = clean[i:end_brace + 1]
                            if any(re.search(rf"->\s*{op}\s*\(", body) for op in op_names):
                                start = i - 1
                                while start > 0:
                                    if clean[start] in ("}", ";"):
                                        start += 1
                                        break
                                    if clean[start] == "\n":
                                        prev_nl = clean.rfind("\n", 0, start)
                                        prev_line = src[prev_nl + 1:start].lstrip()
                                        if prev_line.startswith("#"):
                                            start += 1
                                            break
                                    start -= 1
                                while start < i and src[start] in (" ", "\t", "\r", "\n"):
                                    start += 1
                                header = clean[start:i]
                                if "(" in header and ")" in header and not re.search(r"\b(struct|enum|union)\b\s+\w+\s*$", header.strip()):
                                    fn_m = re.search(r"([A-Za-z_][A-Za-z0-9_]*)\s*\(", header)
                                    fn_name = fn_m.group(1) if fn_m else "unknown"
                                    if not any(tok in fn_name for tok in ("create", "init", "install", "open")):
                                        spans.append((start, end_brace + 1))
                                        wrapped_names.append(fn_name)
                            i = end_brace + 1
                            continue
                    depth += 1
                elif ch == "}":
                    if depth > 0:
                        depth -= 1
                i += 1

            for st, en in reversed(spans):
                block = src[st:en]
                src = src[:st] + "#if 0 /* 4.19 compat: missing file_operations member */\n" + block + "\n#endif\n" + src[en:]
            return src, wrapped_names

        def wrap_member_assignments(src, op_names):
            count = 0
            for op in op_names:
                pat = re.compile(
                    rf"(^[ \t]*[A-Za-z0-9_>.-]+(?:\.|->){op}\s*=[^;]*;)",
                    re.MULTILINE,
                )
                def repl(m):
                    nonlocal count
                    count += 1
                    return f"#if 0 /* 4.19 compat: no .{op} */\n{m.group(1)}\n#endif"
                src = pat.sub(repl, src)
            return src, count

        s, wrapped_names = wrap_top_level_funcs(s, missing_ops)
        s, n_assigns = wrap_member_assignments(s, missing_ops)
        write_file(fw_path, s)
        print(f"  [+] Patched infra/file_wrapper.c for 4.19 (missing={missing_ops}, funcs={wrapped_names}, assigns={n_assigns})")

sc_path = os.path.join(KSU_DIR, "infra", "seccomp_cache.c")
has_seccomp_cache = header_contains(
    ["include/linux/seccomp.h", "arch/arm64/include/asm/seccomp.h", "arch/arm/include/asm/seccomp.h"],
    r"\bSECCOMP_ARCH_NATIVE_NR\b",
)
if os.path.isfile(sc_path) and not has_seccomp_cache:
    sc_src = read_file(sc_path)
    if "/* 4.19 compat: no seccomp action_cache */" not in sc_src:
        sc_hdr = os.path.join(KSU_DIR, "infra", "seccomp_cache.h")
        proto_src = read_file(sc_hdr) if os.path.isfile(sc_hdr) else sc_src
        protos = re.findall(
            r"^\s*(?:extern\s+)?(void|int|bool|long|ssize_t)\s+(ksu_[A-Za-z0-9_]+)\s*\(([^)]*)\)",
            proto_src,
            re.MULTILINE,
        )
        seen = set()
        stubs = [
            "/* 4.19 compat: no seccomp action_cache (Linux < 5.11) */",
            "#include <linux/version.h>",
            "#include <linux/seccomp.h>",
        ]
        if os.path.isfile(sc_hdr):
            stubs.append('#include "seccomp_cache.h"')
        stubs.append("")
        if not protos:
            protos = [
                ("void", "ksu_seccomp_clear_cache", "struct seccomp_filter *filter, int nr"),
                ("void", "ksu_seccomp_allow_cache", "struct seccomp_filter *filter, int nr"),
            ]
        for ret_t, fname, args in protos:
            if fname in seen:
                continue
            seen.add(fname)
            args_clean = " ".join(args.split())
            if ret_t == "void":
                body = ""
            elif ret_t == "bool":
                body = "\treturn false;\n"
            else:
                body = "\treturn 0;\n"
            stubs.append(f"{ret_t} {fname}({args_clean})\n{{\n{body}}}\n")
        write_file(sc_path, "\n".join(stubs))
        print(f"  [+] Replaced infra/seccomp_cache.c with safe 4.19 no-op stub ({', '.join(sorted(seen))})")

po_path = os.path.join(KSU_DIR, "manager", "pkg_observer.c")
has_handle_inode_event = header_contains(["include/linux/fsnotify_backend.h"], r"\(\s*\*\s*handle_inode_event\s*\)")
if os.path.isfile(po_path) and not has_handle_inode_event:
    po_src = read_file(po_path)
    if ".handle_inode_event" in po_src and "ksu_handle_event_compat419" not in po_src and ".handle_event" not in po_src:
        m = re.search(r"\.handle_inode_event\s*=\s*([A-Za-z0-9_]+)\s*,", po_src)
        if m:
            orig_fn = m.group(1)
            fn_sig = re.search(rf"\b{re.escape(orig_fn)}\s*\(([^)]*)\)", po_src, re.DOTALL)
            n_params = len([x for x in fn_sig.group(1).split(",") if x.strip()]) if fn_sig else 6
            has_obj_type_inode = header_contains(["include/linux/fsnotify_backend.h"], r"\bFSNOTIFY_OBJ_TYPE_INODE\b")
            mark_expr = "iter_info ? iter_info->marks[FSNOTIFY_OBJ_TYPE_INODE] : NULL" if has_obj_type_inode else "NULL"
            if n_params == 6:
                call_expr = f"{orig_fn}(mark, mask, (struct inode *)data, inode, file_name ? &fname : NULL, cookie)"
            else:
                call_expr = f"{orig_fn}(inode, mask, (struct inode *)data, file_name ? &fname : NULL, cookie)"
            adapter = f"""
/* 4.19 compat: fsnotify_ops uses handle_event instead of handle_inode_event */
#include <linux/dcache.h>
#include <linux/string.h>
static int ksu_handle_event_compat419(struct fsnotify_group *group,
\t\t\t\t      struct inode *inode, u32 mask,
\t\t\t\t      const void *data, int data_type,
\t\t\t\t      const unsigned char *file_name, u32 cookie,
\t\t\t\t      struct fsnotify_iter_info *iter_info)
{{
\tstruct qstr fname = QSTR_INIT(file_name ? (const char *)file_name : "",
\t\t\t\t      file_name ? strlen((const char *)file_name) : 0);
\tstruct fsnotify_mark *mark __maybe_unused = {mark_expr};
\treturn {call_expr};
}}
"""
            ops_m = re.search(r"static\s+const\s+struct\s+fsnotify_ops\b", po_src)
            if ops_m:
                po_src = po_src[:ops_m.start()] + adapter + "\n" + po_src[ops_m.start():]
                po_src = re.sub(
                    r"\.handle_inode_event\s*=\s*" + re.escape(orig_fn) + r"\s*,",
                    ".handle_event = ksu_handle_event_compat419,",
                    po_src,
                    count=1,
                )
                write_file(po_path, po_src)
                print(f"  [+] Adapted manager/pkg_observer.c handle_inode_event -> handle_event (4.19)")

has_path_mount = header_contains(["fs/namespace.c"], r"\bint\s+path_mount\s*\(")
if not has_path_mount:
    for fp in iter_ksu_files((".c",)):
        s = read_file(fp)
        has_call = bool(re.search(r"\bpath_mount\s*\(", s))
        has_def = bool(re.search(r"\bpath_mount\s*\([^)]*\)\s*\{", s, re.DOTALL))
        if has_call and not has_def:
            s = re.sub(r"^\s*(?:extern\s+)?int\s+path_mount\s*\([^;]*\);\s*$", "", s, flags=re.MULTILINE)
            helper = """
/* 4.19 compat: path_mount wrapper via ksys_mount */
#include <linux/uaccess.h>
#include <linux/syscalls.h>
static int path_mount(const char *dev_name, struct path *path,
\t\t      const char *type_page, unsigned long flags, void *data_page)
{
\tchar buf[384] = { 0 };
\tmm_segment_t old_fs;
\tchar *real_path;
\tint ret;

\treal_path = d_path(path, buf, sizeof(buf) - 1);
\tif (IS_ERR(real_path))
\t\treturn PTR_ERR(real_path);
\told_fs = get_fs();
\tset_fs(KERNEL_DS);
\tret = ksys_mount((char __user *)dev_name, (char __user *)real_path,
\t\t\t (char __user *)type_page, flags, (void __user *)data_page);
\tset_fs(old_fs);
\treturn ret;
}
"""
            s = insert_after_includes(s, helper)
            write_file(fp, s)
            print(f"  [+] Added path_mount 4.19 wrapper -> {os.path.relpath(fp)}")

has_path_umount = header_contains(["fs/namespace.c"], r"\bint\s+path_umount\s*\(")
if not has_path_umount and os.path.isfile("fs/namespace.c"):
    ns_src = read_file("fs/namespace.c")
    umount_backport = """
/* 4.19 compat: backport path_umount() for KernelSU / FinaSU / HyperSU */
static int ksu_can_umount(const struct path *path, int flags)
{
\tstruct mount *mnt = real_mount(path->mnt);

\tif (flags & ~(MNT_FORCE | MNT_DETACH | MNT_EXPIRE | UMOUNT_NOFOLLOW))
\t\treturn -EINVAL;
\tif (!may_mount())
\t\treturn -EPERM;
\tif (path->dentry != path->mnt->mnt_root)
\t\treturn -EINVAL;
\tif (!check_mnt(mnt))
\t\treturn -EINVAL;
\tif (mnt->mnt.mnt_flags & MNT_LOCKED)
\t\treturn -EINVAL;
\tif (flags & MNT_FORCE && !capable(CAP_SYS_ADMIN))
\t\treturn -EPERM;
\treturn 0;
}

int path_umount(struct path *path, int flags);
int path_umount(struct path *path, int flags)
{
\tstruct mount *mnt = real_mount(path->mnt);
\tint ret;

\tret = ksu_can_umount(path, flags);
\tif (!ret)
\t\tret = do_umount(mnt, flags);

\tdput(path->dentry);
\tmntput_no_expire(mnt);
\treturn ret;
}

"""
    anchor = re.search(
        r"^(?:int\s+ksys_umount\s*\([^\n;]*\)\s*\r?\n\{|SYSCALL_DEFINE2\s*\(\s*umount\b)",
        ns_src,
        re.MULTILINE,
    )
    if anchor:
        ns_src = ns_src[:anchor.start()] + umount_backport + ns_src[anchor.start():]
        write_file("fs/namespace.c", ns_src)
        print("  [+] Backported path_umount() into fs/namespace.c (4.19)")

has_seccomp_release = header_contains(["kernel/seccomp.c"], r"\bseccomp_filter_release\s*\(")
if not has_seccomp_release and os.path.isfile("kernel/seccomp.c"):
    sec_src = read_file("kernel/seccomp.c")
    if "ksu_compat419_seccomp_filter_release" not in sec_src:
        sec_shim = """
/* ksu_compat419_seccomp_filter_release: Linux < 5.11 uses put_seccomp_filter */
void seccomp_filter_release(struct task_struct *tsk);
void seccomp_filter_release(struct task_struct *tsk)
{
\tif (!tsk)
\t\treturn;
\tput_seccomp_filter(tsk);
#ifdef CONFIG_SECCOMP_FILTER
\ttsk->seccomp.filter = NULL;
#endif
}
"""
        sec_src = sec_src.rstrip() + "\n" + sec_shim
        write_file("kernel/seccomp.c", sec_src)
        print("  [+] Backported seccomp_filter_release() into kernel/seccomp.c (4.19)")

rw_path = "fs/read_write.c"
init_path = os.path.join(KSU_DIR, "core", "init.c")
if os.path.isfile(rw_path) and os.path.isfile(init_path):
    rw_src = read_file(rw_path)
    init_src = read_file(init_path)
    if (
        ("ksu_handle_sys_read" in rw_src or "ksu_is_init_rc_hook_enabled" in rw_src)
        and "ksu_compat419_nosusfs_read_hook" not in init_src
    ):
        nosusfs_stub = """
/* ksu_compat419_nosusfs_read_hook: satisfy fs/read_write.c hook when CONFIG_KSU_SUSFS=n */
#ifndef CONFIG_KSU_SUSFS
#include <linux/jump_label.h>
struct static_key_false __weak ksu_is_init_rc_hook_enabled = STATIC_KEY_FALSE_INIT;
int __weak ksu_handle_sys_read(unsigned int fd, char __user **buf_ptr, size_t *count_ptr);
int __weak ksu_handle_sys_read(unsigned int fd, char __user **buf_ptr, size_t *count_ptr)
{
\treturn 0;
}
#endif
"""
        init_src = init_src.rstrip() + "\n" + nosusfs_stub
        write_file(init_path, init_src)
        print("  [+] Added !CONFIG_KSU_SUSFS fallback for fs/read_write.c -> drivers/kernelsu/core/init.c")

exec_path = "fs/exec.c"
if os.path.isfile(exec_path):
    ex_src = read_file(exec_path)
    need_preinit_file = "ksu_setup_preinit_file" not in ex_src
    need_post_exec = "ksu_preinit_handle_post_execveat" not in ex_src
    if need_preinit_file or need_post_exec:
        preinit_hook_code = """
/* 4.19 compat: provide SUSFS Inline preinit hook sites in fs/exec.c */
#if defined(CONFIG_KSU) && defined(CONFIG_KSU_SUSFS) && defined(CONFIG_KSU_HOOK_SUSFS_INLINE)
#include <linux/fs.h>
struct filename;
extern void ksu_setup_preinit_file(struct file *file);
extern int ksu_preinit_handle_post_execveat(int fd, struct filename *filename,
\t\t\t\t\t\t   const char __user *const __user *argv,
\t\t\t\t\t\t   const char __user *const __user *envp,
\t\t\t\t\t\t   int flags);
static void __maybe_unused ksu_compat419_exec_hooks(int fd, struct filename *filename,
\t\t\t\t\t\t\t      struct file *file,
\t\t\t\t\t\t\t      const char __user *const __user *argv,
\t\t\t\t\t\t\t      const char __user *const __user *envp,
\t\t\t\t\t\t\t      int flags)
{
\tif (file)
\t\tksu_setup_preinit_file(file);
\tif (filename)
\t\t(void)ksu_preinit_handle_post_execveat(fd, filename, argv, envp, flags);
}
#endif
"""
        ex_src = insert_after_includes(ex_src, preinit_hook_code)
        m_exec = re.search(
            r"static\s+int\s+do_execveat_common\s*\([^)]*\)\s*\{",
            ex_src,
        )
        if m_exec:
            open_brace = m_exec.end() - 1
            depth = 0
            end_pos = -1
            for idx in range(open_brace, len(ex_src)):
                if ex_src[idx] == "{":
                    depth += 1
                elif ex_src[idx] == "}":
                    depth -= 1
                    if depth == 0:
                        end_pos = idx
                        break
            if end_pos != -1:
                body = ex_src[open_brace:end_pos]
                ret_m = re.search(r"^[ \t]*return\s+[A-Za-z0-9_]+\s*;", body, re.MULTILINE)
                if ret_m:
                    ins_at = open_brace + ret_m.start()
                    call_snippet = (
                        "#if defined(CONFIG_KSU) && defined(CONFIG_KSU_SUSFS) && defined(CONFIG_KSU_HOOK_SUSFS_INLINE)\n"
                        "\tksu_compat419_exec_hooks(fd, filename, NULL, argv, envp, flags);\n"
                        "#endif\n"
                    )
                    ex_src = ex_src[:ins_at] + call_snippet + ex_src[ins_at:]
        write_file(exec_path, ex_src)
        print("  [+] Added SUSFS Inline preinit hook sites -> fs/exec.c (4.19)")

has_selinux_policy_struct = header_contains(
    ["security/selinux/include/security.h", "security/selinux/ss/services.h"],
    r"\bstruct\s+selinux_policy\b",
)

if not has_selinux_policy_struct:
    sepolicy_h_419 = r"""#ifndef __KSU_H_SEPOLICY
#define __KSU_H_SEPOLICY

#include <linux/types.h>
#include "ss/policydb.h"
#include "ss/sidtab.h"

struct selinux_policy {
    struct policydb policydb;
    struct sidtab *sidtab;
    u32 latest_granting;
};

extern struct selinux_policy *backup_sepolicy;

struct selinux_policy *ksu_dup_sepolicy(struct selinux_policy *old_pol);
void ksu_destroy_sepolicy(struct selinux_policy *orig);

bool ksu_type(struct policydb *db, const char *name, const char *attr);
bool ksu_attribute(struct policydb *db, const char *name);
bool ksu_permissive(struct policydb *db, const char *type);
bool ksu_enforce(struct policydb *db, const char *type);
bool ksu_typeattribute(struct policydb *db, const char *type, const char *attr);
bool ksu_exists(struct policydb *db, const char *type);

int ksu_type_is_original(struct policydb *db, u32 policy_generation, u32 type_value);
bool ksu_set_original_types(struct policydb *db, struct policydb *orig_db, u32 policy_generation);
bool ksu_advance_original_types(struct policydb *db, struct policydb *old_db, u32 old_policy_generation,
                                u32 policy_generation);

bool ksu_allow(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm);
bool ksu_deny(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm);
bool ksu_auditallow(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm);
bool ksu_dontaudit(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm);

bool ksu_allowxperm(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *range);
bool ksu_auditallowxperm(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *range);
bool ksu_dontauditxperm(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *range);

bool ksu_type_transition(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *def,
                         const char *obj);
bool ksu_type_change(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *def);
bool ksu_type_member(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *def);

bool ksu_genfscon(struct policydb *db, const char *fs_name, const char *path, const char *ctx);

#endif
"""

    sepolicy_c_419 = r"""#include "security.h"
#include "ss/avtab.h"
#include "ss/constraint.h"
#include "ss/ebitmap.h"
#include "ss/hashtab.h"
#include "ss/policydb.h"
#include "ss/services.h"
#include "ss/symtab.h"
#include <linux/flex_array.h>
#include <linux/gfp.h>
#include <linux/printk.h>
#include <linux/slab.h>
#include <linux/string.h>
#include <linux/version.h>
#include <linux/vmalloc.h>

#include "sepolicy.h"
#include "klog.h"

#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION
extern int susfs_add_sus_avd_allowed_by_type(u32 s_type, u32 t_type, u32 type, u32 orig_avd_allowed);
extern int susfs_add_sus_type(const char *secctx, u32 type_value);
#endif

#define KSU_SUPPORT_ADD_TYPE

static struct avtab_node *get_avtab_node(struct policydb *db, struct avtab_key *key,
                                         struct avtab_extended_perms *xperms);
static bool is_redundant_avtab_node(struct avtab_node *node);
static bool remove_avtab_node(struct policydb *db, struct avtab_node *node);
static bool add_rule(struct policydb *db, const char *s, const char *t, const char *c, const char *p, int effect,
                     bool invert);
static bool add_rule_raw(struct policydb *db, struct type_datum *src, struct type_datum *tgt, struct class_datum *cls,
                         struct perm_datum *perm, int effect, bool invert);
static void add_xperm_rule_raw(struct policydb *db, struct type_datum *src, struct type_datum *tgt,
                               struct class_datum *cls, uint16_t low, uint16_t high, int effect, bool invert);
static bool add_xperm_rule(struct policydb *db, const char *s, const char *t, const char *c, const char *range,
                           int effect, bool invert);
static bool add_type_rule(struct policydb *db, const char *s, const char *t, const char *c, const char *d, int effect);
static bool add_filename_trans(struct policydb *db, const char *s, const char *t, const char *c, const char *d,
                               const char *o);
static bool add_genfscon(struct policydb *db, const char *fs_name, const char *path, const char *context);
static bool add_type(struct policydb *db, const char *type_name, bool attr);
static bool set_type_state(struct policydb *db, const char *type_name, bool permissive);
static void add_typeattribute_raw(struct policydb *db, struct type_datum *type, struct type_datum *attr);
static bool add_typeattribute(struct policydb *db, const char *type, const char *attr);

static const struct policydb *ksu_original_types_policy;
static u32 ksu_original_types_limit;
static u32 ksu_original_types_generation;

#define strip_av(effect, invert) ((effect == AVTAB_AUDITDENY) == !invert)

#define ksu_hash_for_each(node_ptr, n_slot, cur) \
    int i;                                       \
    for (i = 0; i < n_slot; ++i)                 \
        for (cur = node_ptr[i]; cur; cur = cur->next)

#define ksu_hashtab_for_each(htab, cur) ksu_hash_for_each((htab)->htable, (htab)->size, cur)
#define symtab_search(s, name) hashtab_search((s)->table, (void *)(name))
#define symtab_insert(s, name, datum) hashtab_insert((s)->table, name, datum)

static struct flex_array *ksu_flex_array_clone_grow(struct flex_array *old_fa, size_t elem_size,
                                                    unsigned int old_elems, unsigned int new_elems)
{
    struct flex_array *new_fa;
    unsigned int idx;

    new_fa = flex_array_alloc(elem_size, new_elems, GFP_KERNEL | __GFP_ZERO);
    if (!new_fa)
        return NULL;
    if (flex_array_prealloc(new_fa, 0, new_elems, GFP_KERNEL | __GFP_ZERO)) {
        flex_array_free(new_fa);
        return NULL;
    }
    if (old_fa) {
        for (idx = 0; idx < old_elems; idx++) {
            void *src = flex_array_get(old_fa, idx);
            if (src)
                flex_array_put(new_fa, idx, src, GFP_KERNEL);
        }
    }
    return new_fa;
}

static struct avtab_node *get_avtab_node(struct policydb *db, struct avtab_key *key,
                                         struct avtab_extended_perms *xperms)
{
    struct avtab_node *node;

    if (key->specified & AVTAB_XPERMS) {
        bool match = false;
        node = avtab_search_node(&db->te_avtab, key);
        while (node) {
            if ((node->datum.u.xperms->specified == xperms->specified) &&
                (node->datum.u.xperms->driver == xperms->driver)) {
                match = true;
                break;
            }
            node = avtab_search_node_next(node, key->specified);
        }
        if (!match)
            node = NULL;
    } else {
        node = avtab_search_node(&db->te_avtab, key);
    }

    if (!node) {
        struct avtab_datum avdatum = {};
        int grow_size;

        if (key->specified & AVTAB_XPERMS) {
            avdatum.u.xperms = xperms;
        } else {
            avdatum.u.data = key->specified == AVTAB_AUDITDENY ? ~0U : 0U;
        }
        node = avtab_insert_nonunique(&db->te_avtab, key, &avdatum);
        if (!node)
            return NULL;

        grow_size = sizeof(struct avtab_key) + sizeof(struct avtab_datum);
        if (key->specified & AVTAB_XPERMS) {
            grow_size += sizeof(avdatum.u.xperms->specified) + sizeof(avdatum.u.xperms->driver) +
                         sizeof(avdatum.u.xperms->perms.p);
        }
        db->len += grow_size;
    }

    return node;
}

static bool is_redundant_avtab_node(struct avtab_node *node)
{
    if (node->key.specified & AVTAB_XPERMS)
        return node->datum.u.xperms == NULL;
    if (!(node->key.specified & AVTAB_AV))
        return false;
    if (node->key.specified & AVTAB_AUDITDENY)
        return node->datum.u.data == ~0U;
    return node->datum.u.data == 0U;
}

static bool remove_avtab_node(struct policydb *db, struct avtab_node *node)
{
    int i;
    int ret;
    int shrink_size = sizeof(node->key.source_type) + sizeof(node->key.target_type) + sizeof(node->key.target_class) +
                      sizeof(node->key.specified);
    struct avtab removed = {};
    struct avtab_node *n;
    struct avtab_node *prev;
    struct avtab_node **head_ptr;
    struct avtab_node **rem_head;

    if (!db->te_avtab.htable)
        return false;

    ret = avtab_alloc(&removed, 1);
    if (ret < 0)
        return false;

    for (i = 0; i < db->te_avtab.nslot; i++) {
        head_ptr = flex_array_get(db->te_avtab.htable, i);
        if (!head_ptr)
            continue;
        prev = NULL;
        for (n = *head_ptr; n; prev = n, n = n->next) {
            if (n != node)
                continue;

            if (prev)
                prev->next = n->next;
            else
                *head_ptr = n->next;

            if (db->te_avtab.nel > 0)
                db->te_avtab.nel--;

            if (n->key.specified & AVTAB_XPERMS)
                shrink_size += sizeof(n->datum.u.xperms->specified) + sizeof(n->datum.u.xperms->driver) +
                               sizeof(n->datum.u.xperms->perms.p);
            else
                shrink_size += sizeof(n->datum.u.data);
            n->next = NULL;
            rem_head = removed.htable ? flex_array_get(removed.htable, 0) : NULL;
            if (rem_head) {
                *rem_head = n;
                removed.nel = 1;
            }
            avtab_destroy(&removed);
            if (db->len >= shrink_size)
                db->len -= shrink_size;
            return true;
        }
    }

    avtab_destroy(&removed);
    return false;
}

static bool add_rule(struct policydb *db, const char *s, const char *t, const char *c, const char *p, int effect,
                     bool invert)
{
    struct type_datum *src = NULL, *tgt = NULL;
    struct class_datum *cls = NULL;
    struct perm_datum *perm = NULL;

    if (s) {
        src = symtab_search(&db->p_types, s);
        if (src == NULL) {
            pr_info("source type %s does not exist\n", s);
            return false;
        }
    }

    if (t) {
        tgt = symtab_search(&db->p_types, t);
        if (tgt == NULL) {
            pr_info("target type %s does not exist\n", t);
            return false;
        }
    }

    if (c) {
        cls = symtab_search(&db->p_classes, c);
        if (cls == NULL) {
            pr_info("class %s does not exist\n", c);
            return false;
        }
    }

    if (p) {
        if (c == NULL) {
            pr_info("No class is specified, cannot add perm [%s]\n", p);
            return false;
        }

        perm = symtab_search(&cls->permissions, p);
        if (perm == NULL && cls->comdatum != NULL) {
            perm = symtab_search(&cls->comdatum->permissions, p);
        }
        if (perm == NULL) {
            pr_info("perm %s does not exist in class %s\n", p, c);
            return false;
        }
    }
    return add_rule_raw(db, src, tgt, cls, perm, effect, invert);
}

static bool add_rule_raw(struct policydb *db, struct type_datum *src, struct type_datum *tgt, struct class_datum *cls,
                         struct perm_datum *perm, int effect, bool invert)
{
    bool success = true;

    if (src == NULL) {
        struct hashtab_node *node;
        if (strip_av(effect, invert)) {
            ksu_hashtab_for_each(db->p_types.table, node)
            {
                success &= add_rule_raw(db, (struct type_datum *)node->datum, tgt, cls, perm, effect, invert);
            };
        } else {
            ksu_hashtab_for_each(db->p_types.table, node)
            {
                struct type_datum *type = (struct type_datum *)(node->datum);
                if (type->attribute) {
                    success &= add_rule_raw(db, type, tgt, cls, perm, effect, invert);
                }
            };
        }
    } else if (tgt == NULL) {
        struct hashtab_node *node;
        if (strip_av(effect, invert)) {
            ksu_hashtab_for_each(db->p_types.table, node)
            {
                success &= add_rule_raw(db, src, (struct type_datum *)node->datum, cls, perm, effect, invert);
            };
        } else {
            ksu_hashtab_for_each(db->p_types.table, node)
            {
                struct type_datum *type = (struct type_datum *)(node->datum);
                if (type->attribute) {
                    success &= add_rule_raw(db, src, type, cls, perm, effect, invert);
                }
            };
        }
    } else if (cls == NULL) {
        struct hashtab_node *node;
        ksu_hashtab_for_each(db->p_classes.table, node)
        {
            success &= add_rule_raw(db, src, tgt, (struct class_datum *)node->datum, perm, effect, invert);
        }
    } else {
        struct avtab_key key;
        struct avtab_node *node;

        key.source_type = src->value;
        key.target_type = tgt->value;
        key.target_class = cls->value;
        key.specified = effect;

        if (invert && effect != AVTAB_AUDITDENY) {
            node = avtab_search_node(&db->te_avtab, &key);
            if (!node)
                return true;
        } else {
            node = get_avtab_node(db, &key, NULL);
            if (!node)
                return false;
        }

#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION
        if (effect == AVTAB_ALLOWED)
            susfs_add_sus_avd_allowed_by_type(src->value, tgt->value, cls->value, node->datum.u.data);
#endif
        if (invert) {
            if (perm)
                node->datum.u.data &= ~(1U << (perm->value - 1));
            else
                node->datum.u.data = 0U;
        } else {
            if (perm)
                node->datum.u.data |= 1U << (perm->value - 1);
            else
                node->datum.u.data = ~0U;
        }
        if (is_redundant_avtab_node(node))
            return remove_avtab_node(db, node);
    }

    return success;
}

#define ioctl_driver(x) (x >> 8 & 0xFF)
#define ioctl_func(x) (x & 0xFF)

#define xperm_test(x, p) (1 & (p[x >> 5] >> (x & 0x1f)))
#define xperm_set(x, p) (p[x >> 5] |= (1 << (x & 0x1f)))
#define xperm_clear(x, p) (p[x >> 5] &= ~(1 << (x & 0x1f)))

static void add_xperm_rule_raw(struct policydb *db, struct type_datum *src, struct type_datum *tgt,
                               struct class_datum *cls, uint16_t low, uint16_t high, int effect, bool invert)
{
    if (src == NULL) {
        struct hashtab_node *node;
        ksu_hashtab_for_each(db->p_types.table, node)
        {
            struct type_datum *type = (struct type_datum *)(node->datum);
            if (type->attribute) {
                add_xperm_rule_raw(db, type, tgt, cls, low, high, effect, invert);
            }
        };
    } else if (tgt == NULL) {
        struct hashtab_node *node;
        ksu_hashtab_for_each(db->p_types.table, node)
        {
            struct type_datum *type = (struct type_datum *)(node->datum);
            if (type->attribute) {
                add_xperm_rule_raw(db, src, type, cls, low, high, effect, invert);
            }
        };
    } else if (cls == NULL) {
        struct hashtab_node *node;
        ksu_hashtab_for_each(db->p_classes.table, node)
        {
            add_xperm_rule_raw(db, src, tgt, (struct class_datum *)(node->datum), low, high, effect, invert);
        };
    } else {
        struct avtab_key key;
        struct avtab_datum *datum;
        struct avtab_node *node;
        struct avtab_extended_perms xperms;
        int i;

        key.source_type = src->value;
        key.target_type = tgt->value;
        key.target_class = cls->value;
        key.specified = effect;

        memset(&xperms, 0, sizeof(xperms));
        if (ioctl_driver(low) != ioctl_driver(high)) {
            xperms.specified = AVTAB_XPERMS_IOCTLDRIVER;
            xperms.driver = 0;
        } else {
            xperms.specified = AVTAB_XPERMS_IOCTLFUNCTION;
            xperms.driver = ioctl_driver(low);
        }
        if (xperms.specified == AVTAB_XPERMS_IOCTLDRIVER) {
            for (i = ioctl_driver(low); i <= ioctl_driver(high); ++i) {
                if (invert)
                    xperm_clear(i, xperms.perms.p);
                else
                    xperm_set(i, xperms.perms.p);
            }
        } else {
            for (i = ioctl_func(low); i <= ioctl_func(high); ++i) {
                if (invert)
                    xperm_clear(i, xperms.perms.p);
                else
                    xperm_set(i, xperms.perms.p);
            }
        }

        node = get_avtab_node(db, &key, &xperms);
        if (!node) {
            pr_warn("add_xperm_rule_raw cannot found node!\n");
            return;
        }
        datum = &node->datum;

        for (i = 0; i < ARRAY_SIZE(xperms.perms.p); i++)
            datum->u.xperms->perms.p[i] |= xperms.perms.p[i];
    }
}

static bool add_xperm_rule(struct policydb *db, const char *s, const char *t, const char *c, const char *range,
                           int effect, bool invert)
{
    struct type_datum *src = NULL, *tgt = NULL;
    struct class_datum *cls = NULL;
    u16 low, high;

    if (s) {
        src = symtab_search(&db->p_types, s);
        if (src == NULL) {
            pr_info("source type %s does not exist\n", s);
            return false;
        }
    }

    if (t) {
        tgt = symtab_search(&db->p_types, t);
        if (tgt == NULL) {
            pr_info("target type %s does not exist\n", t);
            return false;
        }
    }

    if (c) {
        cls = symtab_search(&db->p_classes, c);
        if (cls == NULL) {
            pr_info("class %s does not exist\n", c);
            return false;
        }
    }

    if (range) {
        if (strchr(range, '-')) {
            sscanf(range, "%hx-%hx", &low, &high);
        } else {
            sscanf(range, "%hx", &low);
            high = low;
        }
    } else {
        low = 0;
        high = 0xFFFF;
    }

    add_xperm_rule_raw(db, src, tgt, cls, low, high, effect, invert);
    return true;
}

static bool add_type_rule(struct policydb *db, const char *s, const char *t, const char *c, const char *d, int effect)
{
    struct type_datum *src, *tgt, *def;
    struct class_datum *cls;
    struct avtab_key key;
    struct avtab_node *node;

    src = symtab_search(&db->p_types, s);
    if (src == NULL) {
        pr_info("source type %s does not exist\n", s);
        return false;
    }
    tgt = symtab_search(&db->p_types, t);
    if (tgt == NULL) {
        pr_info("target type %s does not exist\n", t);
        return false;
    }
    cls = symtab_search(&db->p_classes, c);
    if (cls == NULL) {
        pr_info("class %s does not exist\n", c);
        return false;
    }
    def = symtab_search(&db->p_types, d);
    if (def == NULL) {
        pr_info("default type %s does not exist\n", d);
        return false;
    }

    key.source_type = src->value;
    key.target_type = tgt->value;
    key.target_class = cls->value;
    key.specified = effect;

    node = get_avtab_node(db, &key, NULL);
    if (!node)
        return false;
    node->datum.u.data = def->value;

    return true;
}

static bool add_filename_trans(struct policydb *db, const char *s, const char *t, const char *c, const char *d,
                               const char *o)
{
    struct type_datum *src, *tgt, *def;
    struct class_datum *cls;
    struct filename_trans key;
    struct filename_trans *new_key;
    struct filename_trans_datum *datum;
    int rc;

    if (!db->filename_trans)
        return false;

    src = symtab_search(&db->p_types, s);
    if (src == NULL) {
        pr_warn("source type %s does not exist\n", s);
        return false;
    }
    tgt = symtab_search(&db->p_types, t);
    if (tgt == NULL) {
        pr_warn("target type %s does not exist\n", t);
        return false;
    }
    cls = symtab_search(&db->p_classes, c);
    if (cls == NULL) {
        pr_warn("class %s does not exist\n", c);
        return false;
    }
    def = symtab_search(&db->p_types, d);
    if (def == NULL) {
        pr_warn("default type %s does not exist\n", d);
        return false;
    }

    key.stype = src->value;
    key.ttype = tgt->value;
    key.tclass = cls->value;
    key.name = (char *)o;

    datum = hashtab_search(db->filename_trans, &key);
    if (datum) {
        datum->otype = def->value;
        return true;
    }

    datum = kzalloc(sizeof(*datum), GFP_KERNEL);
    if (!datum)
        return false;

    new_key = kzalloc(sizeof(*new_key), GFP_KERNEL);
    if (!new_key) {
        kfree(datum);
        return false;
    }

    *new_key = key;
    new_key->name = kstrdup(o, GFP_KERNEL);
    if (!new_key->name) {
        kfree(new_key);
        kfree(datum);
        return false;
    }

    datum->otype = def->value;
    rc = hashtab_insert(db->filename_trans, new_key, datum);
    if (rc) {
        kfree(new_key->name);
        kfree(new_key);
        kfree(datum);
        return false;
    }

    db->len += sizeof(u32) * 4 + strlen(o) + sizeof(u32);
    return true;
}

static bool add_genfscon(struct policydb *db, const char *fs_name, const char *path, const char *context)
{
    return false;
}

static bool add_type(struct policydb *db, const char *type_name, bool attr)
{
    struct type_datum *type = symtab_search(&db->p_types, type_name);
    u32 old_nprim, value;
    char *key;
    struct flex_array *new_type_attr_map_array, *old_type_attr_map_array;
    struct flex_array *new_type_val_to_struct_array, *old_type_val_to_struct_array;
    struct flex_array *new_val_to_name_types, *old_val_to_name_types;
    struct ebitmap empty_eb;
    bool is_live_ss = (selinux_state.ss && db == &selinux_state.ss->policydb);
    unsigned long flags = 0;
    int i;

    if (type) {
        pr_warn("Type %s already exists\n", type_name);
        return true;
    }

    old_nprim = db->p_types.nprim;
    value = old_nprim + 1;
    type = (struct type_datum *)kzalloc(sizeof(struct type_datum), GFP_KERNEL);
    if (!type) {
        pr_err("add_type: alloc type_datum failed.\n");
        return false;
    }

    type->primary = 1;
    type->value = value;
    type->attribute = attr;

    key = kstrdup(type_name, GFP_KERNEL);
    if (!key) {
        pr_err("add_type: alloc key failed.\n");
        kfree(type);
        return false;
    }

    new_type_attr_map_array =
        ksu_flex_array_clone_grow(db->type_attr_map_array, sizeof(struct ebitmap), old_nprim, value);
    if (!new_type_attr_map_array) {
        pr_err("add_type: alloc type_attr_map_array failed\n");
        kfree(key);
        kfree(type);
        return false;
    }

    new_type_val_to_struct_array =
        ksu_flex_array_clone_grow(db->type_val_to_struct_array, sizeof(struct type_datum *), old_nprim, value);
    if (!new_type_val_to_struct_array) {
        pr_err("add_type: alloc type_val_to_struct_array failed\n");
        flex_array_free(new_type_attr_map_array);
        kfree(key);
        kfree(type);
        return false;
    }

    new_val_to_name_types =
        ksu_flex_array_clone_grow(db->sym_val_to_name[SYM_TYPES], sizeof(char *), old_nprim, value);
    if (!new_val_to_name_types) {
        pr_err("add_type: alloc val_to_name failed\n");
        flex_array_free(new_type_val_to_struct_array);
        flex_array_free(new_type_attr_map_array);
        kfree(key);
        kfree(type);
        return false;
    }

    ebitmap_init(&empty_eb);
    ebitmap_set_bit(&empty_eb, value - 1, 1);
    flex_array_put(new_type_attr_map_array, value - 1, &empty_eb, GFP_KERNEL);
    flex_array_put_ptr(new_type_val_to_struct_array, value - 1, type, GFP_KERNEL);
    flex_array_put_ptr(new_val_to_name_types, value - 1, key, GFP_KERNEL);

    if (is_live_ss)
        write_lock_irqsave(&selinux_state.ss->policy_rwlock, flags);

    if (symtab_insert(&db->p_types, key, type)) {
        if (is_live_ss)
            write_unlock_irqrestore(&selinux_state.ss->policy_rwlock, flags);
        pr_err("add_type: insert symtab failed.\n");
        kvfree(new_val_to_name_types);
        flex_array_free(new_type_val_to_struct_array);
        flex_array_free(new_type_attr_map_array);
        kfree(key);
        kfree(type);
        return false;
    }

    old_type_attr_map_array = db->type_attr_map_array;
    old_type_val_to_struct_array = db->type_val_to_struct_array;
    old_val_to_name_types = db->sym_val_to_name[SYM_TYPES];

    db->type_attr_map_array = new_type_attr_map_array;
    db->type_val_to_struct_array = new_type_val_to_struct_array;
    db->sym_val_to_name[SYM_TYPES] = new_val_to_name_types;
    db->p_types.nprim = value;

    for (i = 0; i < db->p_roles.nprim; ++i) {
        if (db->role_val_to_struct && db->role_val_to_struct[i])
            ebitmap_set_bit(&db->role_val_to_struct[i]->types, value - 1, 1);
    }

    if (is_live_ss)
        write_unlock_irqrestore(&selinux_state.ss->policy_rwlock, flags);

    if (old_type_attr_map_array)
        flex_array_free(old_type_attr_map_array);
    if (old_type_val_to_struct_array)
        flex_array_free(old_type_val_to_struct_array);
    if (old_val_to_name_types)
        flex_array_free(old_val_to_name_types);

#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION
    susfs_add_sus_type(type_name, type->value);
#endif
    return true;
}

static bool set_type_state(struct policydb *db, const char *type_name, bool permissive)
{
    struct type_datum *type;
    if (type_name == NULL) {
        struct hashtab_node *node;
        ksu_hashtab_for_each(db->p_types.table, node)
        {
            type = (struct type_datum *)(node->datum);
            if (ebitmap_set_bit(&db->permissive_map, type->value, permissive))
                pr_info("Could not set bit in permissive map\n");
        };
    } else {
        type = (struct type_datum *)symtab_search(&db->p_types, type_name);
        if (type == NULL) {
            pr_info("type %s does not exist\n", type_name);
            return false;
        }
        if (ebitmap_set_bit(&db->permissive_map, type->value, permissive)) {
            pr_info("Could not set bit in permissive map\n");
            return false;
        }
    }
    return true;
}

static void add_typeattribute_raw(struct policydb *db, struct type_datum *type, struct type_datum *attr)
{
    struct ebitmap *sattr = flex_array_get(db->type_attr_map_array, type->value - 1);
    struct hashtab_node *node;
    struct constraint_node *n;
    struct constraint_expr *e;

    if (sattr)
        ebitmap_set_bit(sattr, attr->value - 1, 1);

    ksu_hashtab_for_each(db->p_classes.table, node)
    {
        struct class_datum *cls = (struct class_datum *)(node->datum);
        for (n = cls->constraints; n; n = n->next) {
            for (e = n->expr; e; e = e->next) {
                if (e->expr_type == CEXPR_NAMES && ebitmap_get_bit(&e->type_names->types, attr->value - 1)) {
                    ebitmap_set_bit(&e->names, type->value - 1, 1);
                }
            }
        }
    };
}

static bool add_typeattribute(struct policydb *db, const char *type, const char *attr)
{
    struct type_datum *type_d = symtab_search(&db->p_types, type);
    struct type_datum *attr_d;

    if (type_d == NULL) {
        pr_info("type %s does not exist\n", type);
        return false;
    } else if (type_d->attribute) {
        pr_info("type %s is an attribute\n", attr);
        return false;
    }

    attr_d = symtab_search(&db->p_types, attr);
    if (attr_d == NULL) {
        pr_info("attribute %s does not exist\n", type);
        return false;
    } else if (!attr_d->attribute) {
        pr_info("type %s is not an attribute\n", attr);
        return false;
    }

    add_typeattribute_raw(db, type_d, attr_d);
    return true;
}

bool ksu_type(struct policydb *db, const char *name, const char *attr)
{
    return add_type(db, name, false) && add_typeattribute(db, name, attr);
}

bool ksu_attribute(struct policydb *db, const char *name)
{
    return add_type(db, name, true);
}

bool ksu_permissive(struct policydb *db, const char *type)
{
    return set_type_state(db, type, true);
}

bool ksu_enforce(struct policydb *db, const char *type)
{
    return set_type_state(db, type, false);
}

bool ksu_typeattribute(struct policydb *db, const char *type, const char *attr)
{
    return add_typeattribute(db, type, attr);
}

bool ksu_exists(struct policydb *db, const char *type)
{
    return symtab_search(&db->p_types, type) != NULL;
}

bool ksu_set_original_types(struct policydb *db, struct policydb *orig_db, u32 policy_generation)
{
    if (!db || !orig_db || !policy_generation || orig_db->p_types.nprim > db->p_types.nprim) {
        WRITE_ONCE(ksu_original_types_generation, 0);
        WRITE_ONCE(ksu_original_types_policy, NULL);
        WRITE_ONCE(ksu_original_types_limit, 0);
        return false;
    }

    WRITE_ONCE(ksu_original_types_limit, orig_db->p_types.nprim);
    WRITE_ONCE(ksu_original_types_generation, policy_generation);
    WRITE_ONCE(ksu_original_types_policy, db);
    return true;
}

bool ksu_advance_original_types(struct policydb *db, struct policydb *old_db, u32 old_policy_generation,
                                u32 policy_generation)
{
    u32 original_types_limit = READ_ONCE(ksu_original_types_limit);
    u32 original_types_generation = READ_ONCE(ksu_original_types_generation);

    if (!db || !old_db || !old_policy_generation || !policy_generation || !original_types_limit ||
        !original_types_generation || old_policy_generation != original_types_generation ||
        READ_ONCE(ksu_original_types_policy) != old_db || db->p_types.nprim < original_types_limit) {
        WRITE_ONCE(ksu_original_types_generation, 0);
        WRITE_ONCE(ksu_original_types_policy, NULL);
        WRITE_ONCE(ksu_original_types_limit, 0);
        return false;
    }

    WRITE_ONCE(ksu_original_types_generation, policy_generation);
    WRITE_ONCE(ksu_original_types_policy, db);
    return true;
}

int ksu_type_is_original(struct policydb *db, u32 policy_generation, u32 type_value)
{
    const struct policydb *original_types_policy = READ_ONCE(ksu_original_types_policy);
    u32 original_types_limit = READ_ONCE(ksu_original_types_limit);
    u32 original_types_generation = READ_ONCE(ksu_original_types_generation);

    if (!db || !policy_generation || original_types_policy != db || original_types_generation != policy_generation ||
        !original_types_limit || type_value > db->p_types.nprim)
        return -1;

    return type_value && type_value <= original_types_limit ? 1 : 0;
}

bool ksu_allow(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm)
{
    return add_rule(db, src, tgt, cls, perm, AVTAB_ALLOWED, false);
}

bool ksu_deny(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm)
{
    return add_rule(db, src, tgt, cls, perm, AVTAB_ALLOWED, true);
}

bool ksu_auditallow(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm)
{
    return add_rule(db, src, tgt, cls, perm, AVTAB_AUDITALLOW, false);
}

bool ksu_dontaudit(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm)
{
    return add_rule(db, src, tgt, cls, perm, AVTAB_AUDITDENY, true);
}

bool ksu_allowxperm(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *range)
{
    return add_xperm_rule(db, src, tgt, cls, range, AVTAB_XPERMS_ALLOWED, false);
}

bool ksu_auditallowxperm(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *range)
{
    return add_xperm_rule(db, src, tgt, cls, range, AVTAB_XPERMS_AUDITALLOW, false);
}

bool ksu_dontauditxperm(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *range)
{
    return add_xperm_rule(db, src, tgt, cls, range, AVTAB_XPERMS_DONTAUDIT, false);
}

bool ksu_type_transition(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *def,
                         const char *obj)
{
    if (obj) {
        return add_filename_trans(db, src, tgt, cls, def, obj);
    } else {
        return add_type_rule(db, src, tgt, cls, def, AVTAB_TRANSITION);
    }
}

bool ksu_type_change(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *def)
{
    return add_type_rule(db, src, tgt, cls, def, AVTAB_CHANGE);
}

bool ksu_type_member(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *def)
{
    return add_type_rule(db, src, tgt, cls, def, AVTAB_MEMBER);
}

bool ksu_genfscon(struct policydb *db, const char *fs_name, const char *path, const char *ctx)
{
    return add_genfscon(db, fs_name, path, ctx);
}

void ksu_destroy_sepolicy(struct selinux_policy *pol)
{
    if (!pol)
        return;
    policydb_destroy(&pol->policydb);
    kfree(pol);
}

struct selinux_policy *ksu_dup_sepolicy(struct selinux_policy *old_pol)
{
    return ERR_PTR(-EOPNOTSUPP);
}
"""

    rules_c_419 = r"""#include "linux/rcupdate.h"
#include "security.h"
#include <linux/uaccess.h>
#include <linux/types.h>
#include <linux/version.h>
#include <linux/lockdep.h>
#include <linux/mutex.h>
#include <linux/slab.h>
#include <linux/string.h>

#include "uapi/selinux.h"
#include "klog.h"
#include "selinux.h"
#include "sepolicy.h"
#include "ss/services.h"
#include "linux/lsm_audit.h"
#include "xfrm.h"

struct selinux_policy *backup_sepolicy = NULL;
static DEFINE_MUTEX(ksu_sepolicy_mutex);

#define ALL NULL

#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION
extern int susfs_add_sus_avd_allowed_by_type(u32 s_type, u32 t_type, u32 type, u32 orig_avd_allowed);
extern int susfs_add_sus_type(const char *secctx, u32 type_value);
#endif

extern int avc_ss_reset(struct selinux_avc *avc, u32 seqno);

static void reset_avc_cache(u32 seqno)
{
    struct selinux_avc *avc = selinux_state.avc;
    avc_ss_reset(avc, seqno);
    selnl_notify_policyload(seqno);
    selinux_status_update_policyload(&selinux_state, seqno);
    selinux_xfrm_notify_policyload();
}

static void ksu_apply_default_rules(struct policydb *db)
{
    ksu_type(db, KERNEL_SU_DOMAIN, "domain");
    ksu_permissive(db, KERNEL_SU_DOMAIN);
    ksu_typeattribute(db, KERNEL_SU_DOMAIN, "mlstrustedsubject");
    ksu_typeattribute(db, KERNEL_SU_DOMAIN, "netdomain");
    ksu_typeattribute(db, KERNEL_SU_DOMAIN, "bluetoothdomain");

    ksu_type(db, KERNEL_SU_FILE, "file_type");
    ksu_typeattribute(db, KERNEL_SU_FILE, "mlstrustedobject");
    ksu_allow(db, "domain", KERNEL_SU_FILE, ALL, ALL);

    ksu_allow(db, KERNEL_SU_DOMAIN, ALL, ALL, ALL);

    if (db->policyvers >= POLICYDB_VERSION_XPERMS_IOCTL) {
        ksu_allowxperm(db, KERNEL_SU_DOMAIN, ALL, "blk_file", ALL);
        ksu_allowxperm(db, KERNEL_SU_DOMAIN, ALL, "fifo_file", ALL);
        ksu_allowxperm(db, KERNEL_SU_DOMAIN, ALL, "chr_file", ALL);
        ksu_allowxperm(db, KERNEL_SU_DOMAIN, ALL, "file", ALL);
    }

    ksu_allow(db, "init", KERNEL_SU_DOMAIN, ALL, ALL);

    ksu_allow(db, "servicemanager", KERNEL_SU_DOMAIN, "dir", "search");
    ksu_allow(db, "servicemanager", KERNEL_SU_DOMAIN, "dir", "read");
    ksu_allow(db, "servicemanager", KERNEL_SU_DOMAIN, "file", "open");
    ksu_allow(db, "servicemanager", KERNEL_SU_DOMAIN, "file", "read");
    ksu_allow(db, "servicemanager", KERNEL_SU_DOMAIN, "process", "getattr");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "process", "sigchld");

    ksu_allow(db, "logd", KERNEL_SU_DOMAIN, "dir", "search");
    ksu_allow(db, "logd", KERNEL_SU_DOMAIN, "file", "read");
    ksu_allow(db, "logd", KERNEL_SU_DOMAIN, "file", "open");
    ksu_allow(db, "logd", KERNEL_SU_DOMAIN, "file", "getattr");

    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "fd", "use");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "fifo_file", "write");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "fifo_file", "read");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "fifo_file", "open");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "fifo_file", "getattr");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "unix_stream_socket", "read");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "unix_stream_socket", "write");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "unix_stream_socket", "connectto");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "unix_stream_socket", "getopt");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "unix_stream_socket", "getattr");

    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "memfd_file", "execute");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "memfd_file", "getattr");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "memfd_file", "map");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "memfd_file", "read");
    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "memfd_file", "write");

    ksu_allow(db, "hwservicemanager", KERNEL_SU_DOMAIN, "dir", "search");
    ksu_allow(db, "hwservicemanager", KERNEL_SU_DOMAIN, "file", "read");
    ksu_allow(db, "hwservicemanager", KERNEL_SU_DOMAIN, "file", "open");
    ksu_allow(db, "hwservicemanager", KERNEL_SU_DOMAIN, "process", "getattr");

    ksu_allow(db, "domain", KERNEL_SU_DOMAIN, "binder", ALL);
    ksu_allow(db, "logd", KERNEL_SU_DOMAIN, "process", "getattr");
    ksu_allow(db, "system_server", KERNEL_SU_DOMAIN, "process", "getpgid");
    ksu_allow(db, "system_server", KERNEL_SU_DOMAIN, "process", "sigkill");

#ifdef CONFIG_KSU_SUSFS
    ksu_allow(db, "zygote", "labeledfs", "filesystem", "unmount");
#endif
}

void apply_kernelsu_rules(void)
{
    struct selinux_ss *ss = selinux_state.ss;
    struct policydb *db;
    u32 new_seqno;

    if (!ss) {
        pr_err("selinux_state.ss is NULL!\n");
        return;
    }

    if (!getenforce()) {
        pr_info("SELinux permissive or disabled, apply rules!\n");
    }

    mutex_lock(&ksu_sepolicy_mutex);

    db = &ss->policydb;
    ksu_apply_default_rules(db);

    new_seqno = ss->latest_granting + 1;
    ss->latest_granting = new_seqno;

#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION
    reset_avc_cache(0);
#else
    reset_avc_cache(new_seqno);
#endif
#ifdef CONFIG_KSU_SUSFS
    susfs_set_batch_sid();
#endif

    mutex_unlock(&ksu_sepolicy_mutex);
}

#define KSU_SEPOLICY_MAX_BATCH_SIZE (8U * 1024U * 1024U)
#define KSU_SEPOLICY_MAX_ARGS 5

struct sepol_data {
    u32 cmd;
    u32 subcmd;
};

struct sepol_batch_cursor {
    const u8 *cur;
    const u8 *end;
};

static size_t sepol_remaining(const struct sepol_batch_cursor *cursor)
{
    return (size_t)(cursor->end - cursor->cur);
}

static int sepol_read_cmd_header(struct sepol_batch_cursor *cursor, struct sepol_data *header)
{
    if (sepol_remaining(cursor) < sizeof(*header))
        return -EINVAL;
    memcpy(header, cursor->cur, sizeof(*header));
    cursor->cur += sizeof(*header);
    return 0;
}

static int sepol_read_string(struct sepol_batch_cursor *cursor, const char **out)
{
    u32 len;
    const char *str;

    if (sepol_remaining(cursor) < sizeof(len))
        return -EINVAL;
    memcpy(&len, cursor->cur, sizeof(len));
    cursor->cur += sizeof(len);

    if (len >= sepol_remaining(cursor))
        return -EINVAL;

    str = (const char *)cursor->cur;
    if (memchr(str, '\0', len) != NULL || str[len] != '\0')
        return -EINVAL;

    cursor->cur += len + 1;
    if (len == 0) {
        *out = ALL;
        return 0;
    }

    *out = str;
    return 0;
}

static int sepol_require_not_all(const char *value, const char *name)
{
    if (value != ALL)
        return 0;
    pr_err("sepol: %s cannot be ALL.\n", name);
    return -EINVAL;
}

static int sepol_expected_argc(u32 cmd)
{
    switch (cmd) {
    case KSU_SEPOLICY_CMD_NORMAL_PERM:
        return 4;
    case KSU_SEPOLICY_CMD_XPERM:
        return 5;
    case KSU_SEPOLICY_CMD_TYPE_STATE:
        return 1;
    case KSU_SEPOLICY_CMD_TYPE:
    case KSU_SEPOLICY_CMD_TYPE_ATTR:
        return 2;
    case KSU_SEPOLICY_CMD_ATTR:
        return 1;
    case KSU_SEPOLICY_CMD_TYPE_TRANSITION:
        return 5;
    case KSU_SEPOLICY_CMD_TYPE_CHANGE:
        return 4;
    case KSU_SEPOLICY_CMD_GENFSCON:
        return 3;
    default:
        return -EINVAL;
    }
}

static int apply_one_sepolicy_cmd(struct policydb *db, const struct sepol_data *header, const char **args)
{
    bool success = false;
    int ret;

    switch (header->cmd) {
    case KSU_SEPOLICY_CMD_NORMAL_PERM:
        if (header->subcmd == KSU_SEPOLICY_SUBCMD_NORMAL_PERM_ALLOW)
            success = ksu_allow(db, args[0], args[1], args[2], args[3]);
        else if (header->subcmd == KSU_SEPOLICY_SUBCMD_NORMAL_PERM_DENY)
            success = ksu_deny(db, args[0], args[1], args[2], args[3]);
        else if (header->subcmd == KSU_SEPOLICY_SUBCMD_NORMAL_PERM_AUDITALLOW)
            success = ksu_auditallow(db, args[0], args[1], args[2], args[3]);
        else if (header->subcmd == KSU_SEPOLICY_SUBCMD_NORMAL_PERM_DONTAUDIT)
            success = ksu_dontaudit(db, args[0], args[1], args[2], args[3]);
        else
            pr_err("sepol: unknown subcmd: %d\n", header->subcmd);
        return success ? 0 : -EINVAL;

    case KSU_SEPOLICY_CMD_XPERM:
        ret = sepol_require_not_all(args[3], "operation");
        if (ret < 0)
            return ret;
        ret = sepol_require_not_all(args[4], "perm_set");
        if (ret < 0)
            return ret;

        if (header->subcmd == KSU_SEPOLICY_SUBCMD_XPERM_ALLOW)
            success = ksu_allowxperm(db, args[0], args[1], args[2], args[4]);
        else if (header->subcmd == KSU_SEPOLICY_SUBCMD_XPERM_AUDITALLOW)
            success = ksu_auditallowxperm(db, args[0], args[1], args[2], args[4]);
        else if (header->subcmd == KSU_SEPOLICY_SUBCMD_XPERM_DONTAUDIT)
            success = ksu_dontauditxperm(db, args[0], args[1], args[2], args[4]);
        else
            pr_err("sepol: unknown subcmd: %d\n", header->subcmd);
        return success ? 0 : -EINVAL;

    case KSU_SEPOLICY_CMD_TYPE_STATE:
        ret = sepol_require_not_all(args[0], "type");
        if (ret < 0)
            return ret;

        if (header->subcmd == KSU_SEPOLICY_SUBCMD_TYPE_STATE_PERMISSIVE)
            success = ksu_permissive(db, args[0]);
        else if (header->subcmd == KSU_SEPOLICY_SUBCMD_TYPE_STATE_ENFORCE)
            success = ksu_enforce(db, args[0]);
        else
            pr_err("sepol: unknown subcmd: %d\n", header->subcmd);
        return success ? 0 : -EINVAL;

    case KSU_SEPOLICY_CMD_TYPE:
    case KSU_SEPOLICY_CMD_TYPE_ATTR:
        ret = sepol_require_not_all(args[0], "type");
        if (ret < 0)
            return ret;
        ret = sepol_require_not_all(args[1], "attribute");
        if (ret < 0)
            return ret;

        if (header->cmd == KSU_SEPOLICY_CMD_TYPE)
            success = ksu_type(db, args[0], args[1]);
        else
            success = ksu_typeattribute(db, args[0], args[1]);
        if (!success) {
            pr_err("sepol: %d failed.\n", header->cmd);
            return -EINVAL;
        }
        return 0;

    case KSU_SEPOLICY_CMD_ATTR:
        ret = sepol_require_not_all(args[0], "attribute");
        if (ret < 0)
            return ret;
        if (!ksu_attribute(db, args[0])) {
            pr_err("sepol: %d failed.\n", header->cmd);
            return -EINVAL;
        }
        return 0;

    case KSU_SEPOLICY_CMD_TYPE_TRANSITION:
        ret = sepol_require_not_all(args[0], "src");
        if (ret < 0)
            return ret;
        ret = sepol_require_not_all(args[1], "tgt");
        if (ret < 0)
            return ret;
        ret = sepol_require_not_all(args[2], "cls");
        if (ret < 0)
            return ret;
        ret = sepol_require_not_all(args[3], "default_type");
        if (ret < 0)
            return ret;

        success = ksu_type_transition(db, args[0], args[1], args[2], args[3], args[4]);
        return success ? 0 : -EINVAL;

    case KSU_SEPOLICY_CMD_TYPE_CHANGE:
        ret = sepol_require_not_all(args[0], "src");
        if (ret < 0)
            return ret;
        ret = sepol_require_not_all(args[1], "tgt");
        if (ret < 0)
            return ret;
        ret = sepol_require_not_all(args[2], "cls");
        if (ret < 0)
            return ret;
        ret = sepol_require_not_all(args[3], "default_type");
        if (ret < 0)
            return ret;

        if (header->subcmd == KSU_SEPOLICY_SUBCMD_TYPE_CHANGE_CHANGE)
            success = ksu_type_change(db, args[0], args[1], args[2], args[3]);
        else if (header->subcmd == KSU_SEPOLICY_SUBCMD_TYPE_CHANGE_MEMBER)
            success = ksu_type_member(db, args[0], args[1], args[2], args[3]);
        else
            pr_err("sepol: unknown subcmd: %d\n", header->subcmd);
        return success ? 0 : -EINVAL;

    case KSU_SEPOLICY_CMD_GENFSCON:
        ret = sepol_require_not_all(args[0], "name");
        if (ret < 0)
            return ret;
        ret = sepol_require_not_all(args[1], "path");
        if (ret < 0)
            return ret;
        ret = sepol_require_not_all(args[2], "context");
        if (ret < 0)
            return ret;

        if (!ksu_genfscon(db, args[0], args[1], args[2])) {
            pr_err("sepol: %d failed.\n", header->cmd);
            return -EINVAL;
        }
        return 0;

    default:
        pr_err("sepol: unknown cmd: %d\n", header->cmd);
        return -EINVAL;
    }
}

int handle_sepolicy(void __user *user_data, u64 data_len)
{
    struct selinux_ss *ss = selinux_state.ss;
    struct policydb *db;
    struct sepol_batch_cursor cursor;
    u8 *payload;
    int ret;
    int success_cmd_count;
    u32 cmd_index;
    u32 new_seqno;

    if (!ss || !user_data || !data_len)
        return -EINVAL;

    if (data_len > KSU_SEPOLICY_MAX_BATCH_SIZE)
        return -E2BIG;

    payload = kvmalloc((size_t)data_len, GFP_KERNEL);
    if (!payload)
        return -ENOMEM;

    if (copy_from_user(payload, user_data, (size_t)data_len)) {
        ret = -EFAULT;
        goto out_free;
    }

    if (!getenforce())
        pr_info("SELinux permissive or disabled when handle policy!\n");

    mutex_lock(&ksu_sepolicy_mutex);

    db = &ss->policydb;
    cursor.cur = payload;
    cursor.end = payload + (size_t)data_len;

    ret = 0;
    success_cmd_count = 0;
    cmd_index = 0;
    while (cursor.cur < cursor.end) {
        struct sepol_data header;
        const char *args[KSU_SEPOLICY_MAX_ARGS] = { 0 };
        int expected_argc;
        u32 arg_index;

        ret = sepol_read_cmd_header(&cursor, &header);
        if (ret < 0) {
            pr_err("sepol: failed to read cmd header #%u.\n", cmd_index);
            goto out_unlock;
        }

        expected_argc = sepol_expected_argc(header.cmd);
        if (expected_argc < 0 || expected_argc > KSU_SEPOLICY_MAX_ARGS) {
            ret = -EINVAL;
            pr_err("sepol: invalid cmd header #%u.\n", cmd_index);
            goto out_unlock;
        }

        for (arg_index = 0; arg_index < (u32)expected_argc; arg_index++) {
            ret = sepol_read_string(&cursor, &args[arg_index]);
            if (ret < 0) {
                pr_err("sepol: failed to read cmd #%u arg #%u.\n", cmd_index, arg_index);
                goto out_unlock;
            }
        }

        ret = apply_one_sepolicy_cmd(db, &header, args);
        if (ret < 0)
            pr_err("sepol: cmd #%u failed, cmd=%u subcmd=%u.\n", cmd_index, header.cmd, header.subcmd);
        else
            success_cmd_count++;
        cmd_index++;
    }

    new_seqno = ss->latest_granting + 1;
    ss->latest_granting = new_seqno;
    ret = success_cmd_count;

#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION
    reset_avc_cache(0);
#else
    reset_avc_cache(new_seqno);
#endif
#ifdef CONFIG_KSU_SUSFS
    susfs_set_batch_sid();
#endif

out_unlock:
    mutex_unlock(&ksu_sepolicy_mutex);
out_free:
    kvfree(payload);
    return ret;
}
"""

    selinux_hide_c_419 = r"""#include "selinux_hide.h"
#include "selinux/sepolicy.h"
#include "selinux/selinux.h"
#include "klog.h"
#include "policy/feature.h"
#include <linux/init.h>
#include <linux/jump_label.h>
#include <linux/mm.h>
#include <linux/mutex.h>
#include <linux/printk.h>
#include <linux/slab.h>
#include <linux/types.h>

static DEFINE_MUTEX(selinux_hide_mutex);
bool ksu_selinux_hide_enabled __read_mostly = false;
bool ksu_selinux_hide_running __read_mostly = false;

#ifdef CONFIG_KSU_SUSFS
DEFINE_STATIC_KEY_FALSE(fake_status_initialize_key);
struct page *fake_status = NULL;

void initialize_fake_status(void)
{
}
#endif

static int selinux_hide_feature_get(u64 *value)
{
    *value = ksu_selinux_hide_enabled ? 1 : 0;
    return 0;
}

static int selinux_hide_feature_set(u64 value)
{
    bool enable = value != 0;
    mutex_lock(&selinux_hide_mutex);
    WRITE_ONCE(ksu_selinux_hide_running, enable);
    WRITE_ONCE(ksu_selinux_hide_enabled, enable);
    mutex_unlock(&selinux_hide_mutex);
    return 0;
}

static const struct ksu_feature_handler selinux_hide_handler = {
    .feature_id = KSU_FEATURE_SELINUX_HIDE,
    .name = "selinux_hide",
    .get_handler = selinux_hide_feature_get,
    .set_handler = selinux_hide_feature_set,
};

void ksu_selinux_hide_handle_second_stage(void)
{
#ifdef CONFIG_KSU_SUSFS
    static_key_disable(&fake_status_initialize_key.key);
#endif
}

void ksu_selinux_hide_handle_post_fs_data(void)
{
#ifdef CONFIG_KSU_SUSFS
    static_key_disable(&fake_status_initialize_key.key);
#endif
}

void __init ksu_selinux_hide_init(void)
{
    ksu_register_feature_handler(&selinux_hide_handler);
}

void __exit ksu_selinux_hide_exit(void)
{
    mutex_lock(&selinux_hide_mutex);
    WRITE_ONCE(ksu_selinux_hide_running, false);
    mutex_unlock(&selinux_hide_mutex);
    ksu_unregister_feature_handler(KSU_FEATURE_SELINUX_HIDE);
}

void ksu_selinux_hide_drop_backup_if_unused(void)
{
    mutex_lock(&selinux_hide_mutex);
    if (backup_sepolicy) {
        if (backup_sepolicy->sidtab) {
            sidtab_destroy(backup_sepolicy->sidtab);
            kfree(backup_sepolicy->sidtab);
        }
        ksu_destroy_sepolicy(backup_sepolicy);
        backup_sepolicy = NULL;
    }
    mutex_unlock(&selinux_hide_mutex);
}
"""

    write_file(os.path.join(KSU_DIR, "selinux", "sepolicy.h"), sepolicy_h_419)
    write_file(os.path.join(KSU_DIR, "selinux", "sepolicy.c"), sepolicy_c_419)
    write_file(os.path.join(KSU_DIR, "selinux", "rules.c"), rules_c_419)
    if os.path.isfile(os.path.join(KSU_DIR, "feature", "selinux_hide.c")):
        write_file(os.path.join(KSU_DIR, "feature", "selinux_hide.c"), selinux_hide_c_419)
    print("  [+] Ported selinux/{sepolicy.h,sepolicy.c,rules.c} & feature/selinux_hide.c to Linux 4.19!")

print("✅ Linux 4.19 compatibility checks complete.")
PYEOF

    touch "$MARKER"
}

inject_nomount() {
    if [ "${ENABLE_NOMOUNT}" != "1" ] && [ "${ENABLE_NOMOUNT}" != "true" ]; then
        return 0
    fi

    if [ -f "fs/nomount/Kconfig" ]; then
        echo "[*] NoMount source already present (fs/nomount/Kconfig), ensuring CONFIG_NOMOUNT=y..."
    else
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        echo "🌿 Injecting maxsteeel/nomount (${NOMOUNT_REF}) via kernel/setup.sh..."
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

        rm -rf fs/nomount nomount
        curl -LSs "${NOMOUNT_SETUP_URL}" | bash -s -- "${NOMOUNT_REF}"

        if [ ! -f "fs/nomount/Kconfig" ]; then
            echo "❌ [ERROR] NoMount setup.sh finished, but fs/nomount/Kconfig was not found!"
            exit 1
        fi
        echo "[+] Detected NoMount Kconfig: fs/nomount/Kconfig"
    fi

    # v16: tristate can land as =m / be dropped by olddefconfig, so the
    # IKCONFIG never showed CONFIG_NOMOUNT=y. Force bool + default y, and
    # make sure fs/Kconfig actually sources it and fs/Makefile builds it,
    # instead of trusting setup.sh to have wired both.
    if grep -q '^[[:space:]]*tristate' fs/nomount/Kconfig; then
        sed -i 's/^\([[:space:]]*\)tristate.*/\1bool "NoMount Path Redirection Subsystem"/' fs/nomount/Kconfig
    fi
    if ! grep -q 'source "fs/nomount/Kconfig"' fs/Kconfig; then
        echo 'source "fs/nomount/Kconfig"' >> fs/Kconfig
        echo "[+] Added fs/nomount/Kconfig source to fs/Kconfig"
    fi
    if ! grep -q 'nomount/' fs/Makefile; then
        echo 'obj-$(CONFIG_NOMOUNT) += nomount/' >> fs/Makefile
        echo "[+] Added nomount/ to fs/Makefile"
    fi
    sed -i '/^# CONFIG_NOMOUNT is not set/d; /^CONFIG_NOMOUNT=/d' "arch/arm64/configs/${DEFCONFIG}"
    echo 'CONFIG_NOMOUNT=y' >> "arch/arm64/configs/${DEFCONFIG}"
    echo "[+] NoMount source & defconfig entry ready."
}

inject_finasu() {
    if find_ksu_kconfig; then
        echo "[*] ${ACTIVE_ENGINE_NAME} source already present (${KSU_KCONFIG}), ensuring base Kconfig entries..."
    else
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        echo "⚡ Injecting ${ACTIVE_ENGINE_NAME} (${ACTIVE_ENGINE_REF}) via kernel/setup.sh..."
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

        rm -rf KernelSU FinaSU HyperSU drivers/kernelsu

        if [ -n "${ACTIVE_ENGINE_REF}" ] && [ "${ACTIVE_ENGINE_REF}" != "latest" ]; then
            curl -LSs "${ACTIVE_SETUP_URL}" | bash -s -- "${ACTIVE_ENGINE_REF}"
        else
            curl -LSs "${ACTIVE_SETUP_URL}" | bash -s
        fi

        if [ ! -d "drivers/kernelsu" ]; then
            for alt_dir in "FinaSU/kernel" "HyperSU/kernel" "KernelSU/kernel"; do
                if [ -d "$alt_dir" ]; then
                    ln -sfn "$PWD/$alt_dir" drivers/kernelsu
                    break
                fi
            done
        fi

        if ! find_ksu_kconfig; then
            echo "❌ [ERROR] ${ACTIVE_ENGINE_NAME} setup.sh finished, but Kconfig was not found!"
            exit 1
        fi

        echo "[+] Detected ${ACTIVE_ENGINE_NAME} Kconfig: ${KSU_KCONFIG}"
        echo "[*] Available KSU Kconfig symbols:"
        grep -oE '^[[:space:]]*(menu)?config[[:space:]]+KSU[A-Z0-9_]*' "${KSU_KCONFIG}" | awk '{print "    - " $2}' || true
    fi

    cat >> "arch/arm64/configs/${DEFCONFIG}" << 'EOF'
CONFIG_KSU=y
CONFIG_KPROBES=y
CONFIG_HAVE_KPROBES=y
CONFIG_KPROBE_EVENTS=y
CONFIG_KALLSYMS=y
CONFIG_KALLSYMS_ALL=y
CONFIG_OVERLAY_FS=y
CONFIG_THREAD_INFO_IN_TASK=y
CONFIG_KSU_MULTI_MANAGER_SUPPORT=y
EOF

    patch_finasu_419_compat
    patch_finasu_multi_manager
    echo "[+] ${ACTIVE_ENGINE_NAME} source injection completed."
}

# ------------------------------------------
# 4. Native FakeDreamer Adreno 650 Undervolt & Speed Bins (150MHz - 670MHz)
# ------------------------------------------
echo "[*] Applying Native FakeDreamer GPU Undervolt (150MHz - 670MHz) & Speed Bins..."
if [ -f "kona-v2-gpu.dtsi" ]; then
    cp -f kona-v2-gpu.dtsi arch/arm64/boot/dts/vendor/qcom/kona-v2-gpu.dtsi
    echo "[+] Copied FakeDreamer kona-v2-gpu.dtsi into kernel tree"
fi

cat > arch/arm64/boot/dts/vendor/qcom/kona-v2.1-gpu.dtsi << 'EOF'
&msm_gpu {
	qcom,chipid = <0x06050002>;
};
EOF
echo "[+] kona-v2.1-gpu.dtsi set to pure FakeDreamer chipid override"

# ------------------------------------------
# 5. Inject Governor (Stock schedutil + profile layer)
# ------------------------------------------
echo "[*] Injecting stock-schedutil-based governor into kernel/sched/..."
if [ -f "cpufreq_extreme_plus.c" ]; then
    cp -f cpufreq_extreme_plus.c kernel/sched/cpufreq_extreme_plus.c
    echo "[+] Copied cpufreq_extreme_plus.c to kernel/sched/"
fi

if ! grep -q "cpufreq_extreme_plus.o" kernel/sched/Makefile; then
    echo 'obj-$(CONFIG_CPU_FREQ_GOV_EXTREME_PLUS) += cpufreq_extreme_plus.o' >> kernel/sched/Makefile
    echo "[+] Hooked cpufreq_extreme_plus.o into kernel/sched/Makefile"
fi

python3 -c '
path_kconfig = "drivers/cpufreq/Kconfig"
with open(path_kconfig, "r") as f:
    text = f.read()

gov_choice = """config CPU_FREQ_DEFAULT_GOV_EXTREME_PLUS
\tbool "perf"
\tdepends on SMP
\tselect CPU_FREQ_GOV_EXTREME_PLUS
\tselect CPU_FREQ_GOV_PERFORMANCE
\thelp
\t  Use the "perf" CPUFreq governor by default. It keeps the
\t  AstideLabs CAF/WALT schedutil algorithm and adds the profile
\t  ceiling to all three clusters.
"""

gov_def = """config CPU_FREQ_GOV_EXTREME_PLUS
\tbool "\x27perf\x27 cpufreq policy governor"
\tdepends on CPU_FREQ && SMP
\tselect CPU_FREQ_GOV_SCHEDUTIL
\tselect CPU_FREQ_GOV_ATTR_SET
\tselect IRQ_WORK
\thelp
\t  Stock AstideLabs CAF/WALT schedutil algorithm with a profile
\t  layer. Little, Gold and Prime all scale with stock schedutil;
\t  the selected profile only limits the maximum frequency.
"""

if "CPU_FREQ_GOV_EXTREME_PLUS" not in text:
    text = text.replace("config CPU_FREQ_DEFAULT_GOV_SCHEDUTIL", gov_choice + "\nconfig CPU_FREQ_DEFAULT_GOV_SCHEDUTIL")
    text = text.replace("config CPU_FREQ_GOV_SCHEDUTIL", gov_def + "\nconfig CPU_FREQ_GOV_SCHEDUTIL")
    with open(path_kconfig, "w") as f:
        f.write(text)
    print("✅ Injected governor definitions into drivers/cpufreq/Kconfig")
else:
    print("ℹ️ Governor already in drivers/cpufreq/Kconfig")
'

# ------------------------------------------
# 5b. ZRAM ZSTD level 3 (Optional if branch has apply-zram-zstd.py)
# ------------------------------------------
HAS_ZRAM_ZSTD_PATCH=0
if [ -f "apply-zram-zstd.py" ]; then
    echo "[*] Switching ZRAM to ZSTD level 3..."
    python3 apply-zram-zstd.py
    HAS_ZRAM_ZSTD_PATCH=1
else
    echo "ℹ️ apply-zram-zstd.py not found in patches; keeping stock ZRAM config."
fi

# ------------------------------------------
# 6. Apply Performance, EAS, Charging & VM Patches
# ------------------------------------------
if [ -f "apply-cpu-cap.py" ]; then
    echo "[*] Ensuring full-range 3.19 GHz Prime Core driver & DTS alignment..."
    python3 apply-cpu-cap.py 3187200
fi

if [ -f "apply-fastcharge-bypass.py" ]; then
    echo "[*] Applying safe PD/PPS Fast Charge & Thermal DTS Stepping patches..."
    python3 apply-fastcharge-bypass.py
fi

if [ -f "apply-bootloader-spoof.py" ]; then
    echo "[*] Applying bootloader spoofing kernel hooks..."
    python3 apply-bootloader-spoof.py . || true
fi

if [ -f "apply-eas-tuning.py" ]; then
    echo "[*] Applying EAS Energy Model & Capacity Margin Tuning..."
    python3 apply-eas-tuning.py arch/arm64/boot/dts/vendor/qcom/kona.dtsi || echo "⚠️ EAS tuning failed, continuing..."
fi

if [ -f "apply-vmscan-critical.py" ]; then
    echo "[*] Applying Critical Task Direct Reclaim Anti-Stutter Patch (Google ACK fix)..."
    python3 apply-vmscan-critical.py mm/vmscan.c || echo "⚠️ vmscan patch skipped"
fi

if [ -f "apply-millet-compat.py" ]; then
    echo "[*] Applying Xiaomi HyperOS 4 / MIUI Universal Millet Dual-ABI Compatibility Patch..."
    python3 apply-millet-compat.py . || echo "⚠️ Millet patch skipped"
fi

if [ -f "fs/susfs.c" ]; then
    echo "[*] Hardening fs/susfs.c against Clang -Wunused warnings..."
    python3 -c '
with open("fs/susfs.c", "r") as f:
    c = f.read()
c = c.replace("size_t copied_size = 0;", "size_t copied_size __maybe_unused = 0;")
c = c.replace("char *buf_ptr = NULL;", "char *buf_ptr __maybe_unused = NULL;")
c = c.replace("static int copy_config_to_buf", "static int __maybe_unused copy_config_to_buf")
with open("fs/susfs.c", "w") as f:
    f.write(c)
print("✅ Hardened fs/susfs.c with __maybe_unused annotations")
' || true
fi

if [ -f "fs/Makefile" ] && ! grep -q "CFLAGS_susfs.o" fs/Makefile; then
    echo "CFLAGS_susfs.o += -Wno-unused-variable -Wno-unused-function -Wno-unused-but-set-variable" >> fs/Makefile
    echo "[+] Added CFLAGS_susfs.o warning overrides to fs/Makefile"
fi

# ------------------------------------------
# 7. Clone AnyKernel3 Base Template
# ------------------------------------------
echo "[*] Cloning clean AnyKernel3 base template..."
rm -rf anykernel_template
if ! git clone --depth=1 https://github.com/re-noroi/anykernel3-test -b munch anykernel_template; then
    echo "[!] Fallback to osm0sis AnyKernel3..."
    git clone --depth=1 https://github.com/osm0sis/AnyKernel3 -b master anykernel_template
fi
rm -rf anykernel_template/.git
find anykernel_template -type f -name "*.dreamless" -delete
rm -f anykernel_template/*.dreamless anykernel_template/*.img anykernel_template/*dtb*

patch_aosp_dt2w_focaltech() {
    local ts_dir="drivers/input/touchscreen/focaltech_3658u"
    [ -d "$ts_dir" ] || return 0

    echo "[*] v16 DT2W Fix: Patching FocalTech 3658u for AOSP toggle sync (C90-safe)..."
    python3 - << 'PYEOF'
import os, re

ts_dir = os.path.realpath("drivers/input/touchscreen/focaltech_3658u")

def sync_status_stmt(m):
    indent, stmt = m.group(1), m.group(2)
    if "gesture_mode" in stmt:
        return m.group(0)
    ptr = stmt.split("->", 1)[0]
    return (
        f"{indent}do {{ {stmt} "
        f"{ptr}->gesture_mode = ({ptr}->gesture_status & 0x01) ? ENABLE : DISABLE; "
        f"}} while (0);"
    )

cfg_h = os.path.join(ts_dir, "focaltech_config.h")
if os.path.isfile(cfg_h):
    s = open(cfg_h, "r", encoding="utf-8", errors="ignore").read()
    s2 = re.sub(r"(#define\s+FTS_GESTURE_EN\s+)0\b", r"\g<1>1", s)
    if s2 != s:
        open(cfg_h, "w", encoding="utf-8").write(s2)
        print("  [+] Enabled FTS_GESTURE_EN -> 1 in focaltech_config.h")

gest_c = os.path.join(ts_dir, "focaltech_gesture.c")
if os.path.isfile(gest_c):
    s = open(gest_c, "r", encoding="utf-8", errors="ignore").read()
    orig = s

    s, n_gest_status = re.subn(
        r"(^[ \t]*)((?:ts_data|fts_data)->gesture_status\s*(?:\|=|&=|\^=|=)\s*[^;\n]+;)",
        sync_status_stmt,
        s,
        flags=re.MULTILINE,
    )

    def patch_init_mode(m):
        indent, ptr = m.group(1), m.group(2)
        return f"{indent}do {{ {ptr}->gesture_mode = ENABLE; {ptr}->gesture_status |= 0x01; }} while (0);"

    s = re.sub(
        r"(^[ \t]*)((?:ts_data|fts_data))->gesture_mode\s*=\s*FTS_GESTURE_EN\s*;",
        patch_init_mode,
        s,
        flags=re.MULTILINE,
    )

    s = re.sub(
        r"(^[ \t]*)((?:ts_data|fts_data))->gesture_mode\s*=\s*(?:ENABLE|1)\s*;",
        r"\1do { /* v14_dt2w_on */ \2->gesture_mode = ENABLE; \2->gesture_status |= 0x01; } while (0);",
        s,
        flags=re.MULTILINE,
    )
    s = re.sub(
        r"(^[ \t]*)((?:ts_data|fts_data))->gesture_mode\s*=\s*(?:DISABLE|0)\s*;",
        r"\1do { /* v14_dt2w_off */ \2->gesture_mode = DISABLE; \2->gesture_status &= ~0x01; } while (0);",
        s,
        flags=re.MULTILINE,
    )

    def patch_store(m):
        head, body, tail = m.group(1), m.group(2), m.group(3)
        if "v14_store_force_sync" in body:
            return head + body + tail
        param_m = re.search(r"struct\s+fts_ts_data\s*\*\s*([A-Za-z_][A-Za-z0-9_]*)", head)
        ptr = param_m.group(1) if param_m else "ts_data"
        var_m = re.search(r"\bkstrto(?:u?int|u?ll)\s*\(\s*buf\s*,\s*\d+\s*,\s*&([A-Za-z_][A-Za-z0-9_]*)\s*\)", body)
        if var_m:
            vname = var_m.group(1)
            hook = (
                f"\n\t/* v14_store_force_sync */\n"
                f"\tif ({vname}) {{ {ptr}->gesture_mode = ENABLE; {ptr}->gesture_status |= 0x01; }} "
                f"else {{ {ptr}->gesture_mode = DISABLE; {ptr}->gesture_status &= ~0x01; }}\n"
            )
            body = body.replace(var_m.group(0) + ";", var_m.group(0) + ";" + hook, 1)
        return head + body + tail

    s = re.sub(
        r"(static\s+ssize_t\s+fts_gesture_mode_store\s*\([^)]*\)\s*\{)(.*?)(\n\})",
        patch_store,
        s,
        flags=re.DOTALL,
    )

    def patch_gesture_suspend(m):
        head, body, tail = m.group(1), m.group(2), m.group(3)
        if "v14_check_mode_before_suspend" in body:
            return head + body + tail
        param_m = re.search(r"struct\s+fts_ts_data\s*\*\s*([A-Za-z_][A-Za-z0-9_]*)", head)
        ptr = param_m.group(1) if param_m else "ts_data"
        lines = body.splitlines(True)
        insert_idx = 0
        decl_rx = re.compile(
            r"^[ \t]*(?:(?:const|static|volatile|register|unsigned|signed|long|short|struct|enum|union)\s+)*"
            r"(?:int|u8|u16|u32|u64|s8|s16|s32|s64|bool|char|void|size_t|ssize_t|struct\s+[A-Za-z0-9_]+)\b"
            r"[^;()]*;\s*(?:/\*.*?\*/|//.*)?$"
        )
        for idx, line in enumerate(lines):
            stripped = line.strip()
            if not stripped or stripped.startswith("/*") or stripped.startswith("//") or stripped.startswith("*"):
                insert_idx = idx + 1
                continue
            if decl_rx.match(line):
                insert_idx = idx + 1
                continue
            break

        guard = (
            "\t/* v14_check_mode_before_suspend (C90-safe) */\n"
            f"\tif ({ptr}->gesture_mode != ENABLE || !({ptr}->gesture_status & 0x01)) {{\n"
            "\t\tFTS_DEBUG(\"DT2W disabled by toggle, skip gesture suspend\");\n"
            "\t\treturn -1;\n"
            "\t}\n"
        )
        lines.insert(insert_idx, guard)
        return head + "".join(lines) + tail

    s = re.sub(
        r"(int\s+fts_gesture_suspend\s*\([^)]*\)\s*\{)(.*?)(\n\})",
        patch_gesture_suspend,
        s,
        flags=re.DOTALL,
    )

    if s != orig:
        open(gest_c, "w", encoding="utf-8").write(s)
        print(f"  [+] Patched focaltech_gesture.c (status_sync={n_gest_status})")

core_c = os.path.join(ts_dir, "focaltech_core.c")
if os.path.isfile(core_c):
    s = open(core_c, "r", encoding="utf-8", errors="ignore").read()
    orig = s

    s, n_core_cond = re.subn(
        r"\b(ts_data|fts_data)->gesture_mode\s*&&\s*!\1->poweroff_on_sleep\b",
        r"(\1->gesture_mode == ENABLE && (\1->gesture_status & 0x01))",
        s,
    )

    s, n_core_status = re.subn(
        r"(^[ \t]*)((?:ts_data|fts_data)->gesture_status\s*(?:\|=|&=|\^=|=)\s*[^;\n]+;)",
        sync_status_stmt,
        s,
        flags=re.MULTILINE,
    )

    if s != orig:
        open(core_c, "w", encoding="utf-8").write(s)
        print(f"  [+] Patched focaltech_core.c (poweroff_cond={n_core_cond}, status_sync={n_core_status})")
PYEOF
}

# ==============================================================================
# MODULAR BUILD FUNCTION (HyperOS vs AOSP)
# ==============================================================================
build_target_os() {
    local OS="$1"
    local ROOT_TYPE="${2:-0}"
    local OS_UPPER=$(echo "$OS" | tr '[:lower:]' '[:upper:]')
    local ENABLE_KSU=0
    local ENABLE_SUSFS=0
    local ROOT_LABEL="Pure Clean Base"
    local ROOT_BANNER="Pure Clean Base (No Root)"
    local ZIP_SUFFIX="v16_NoRoot"

    if [ "$ROOT_TYPE" == "1" ] || [ "$ROOT_TYPE" == "ksu_susfs" ]; then
        ENABLE_KSU=1
        ENABLE_SUSFS=1
        ROOT_LABEL="${ACTIVE_ENGINE_NAME} + SuSFS ${SUSFS_VER}"
        ROOT_BANNER="${ACTIVE_ENGINE_NAME} + SuSFS ${SUSFS_VER}"
        ZIP_SUFFIX="v16_${ACTIVE_ENGINE_NAME}_SuSFS_${SUSFS_VER}"
    elif [ "$ROOT_TYPE" == "2" ] || [ "$ROOT_TYPE" == "ksu_no_susfs" ]; then
        ENABLE_KSU=1
        ENABLE_SUSFS=0
        ROOT_LABEL="${ACTIVE_ENGINE_NAME} (Standard / No SuSFS)"
        ROOT_BANNER="${ACTIVE_ENGINE_NAME} (Clean / No SuSFS)"
        ZIP_SUFFIX="v16_${ACTIVE_ENGINE_NAME}_NoSuSFS"
    fi

    local OUT_DIR="${KERNEL_DIR}/out_${OS}"
    local MAKE_OPTS=(
        O="${OUT_DIR}"
        ARCH="${ARCH}"
        SUBARCH="${SUBARCH}"
        LLVM=1
        LLVM_IAS=1
        CC="ccache clang"
        HOSTCC="ccache clang"
        CROSS_COMPILE="${CROSS_COMPILE}"
        CROSS_COMPILE_ARM32="${CROSS_COMPILE_ARM32}"
    )

    if [ "$ENABLE_KSU" -eq 1 ]; then
        MAKE_OPTS+=("KSU_PRESET_MANAGER_MASK=${KSU_PRESET_MANAGER_MASK}")
        if [ -n "${FINASU_CERT_HASH}" ]; then
            case ",${FINASU_EXTRA_SHA256}," in
                *",${FINASU_CERT_HASH},"*) ;;
                *)
                    if [ -n "${FINASU_EXTRA_SHA256}" ]; then
                        FINASU_EXTRA_SHA256="${FINASU_EXTRA_SHA256},${FINASU_CERT_HASH}"
                    else
                        FINASU_EXTRA_SHA256="${FINASU_CERT_HASH}"
                    fi
                    export FINASU_EXTRA_SHA256
                    ;;
            esac
        fi
        if [ "${FINASU_SINGLE_MANAGER_ONLY:-0}" = "1" ] && [ -n "${FINASU_CERT_SIZE}" ] && [ -n "${FINASU_CERT_HASH}" ]; then
            if grep -rq "KSU_EXPECTED_SIZE" drivers/kernelsu/ 2>/dev/null; then
                echo "[*] Single-manager strict mode: passing KSU_EXPECTED_SIZE=${FINASU_CERT_SIZE}"
                MAKE_OPTS+=(
                    "KSU_EXPECTED_SIZE=${FINASU_CERT_SIZE}"
                    "KSU_EXPECTED_HASH=${FINASU_CERT_HASH}"
                )
            fi
        fi
    fi

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "🔨 Starting Kernel Compilation for ${DEVICE_NAME} (Target: ${OS_UPPER} | ${ROOT_LABEL})"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    rm -rf "${OUT_DIR}"
    mkdir -p "${OUT_DIR}"

    echo "[*] Generating Defconfig (${DEFCONFIG}) for ${OS_UPPER}..."
    make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" "${DEFCONFIG}"

    scripts/config --file "${OUT_DIR}/.config" -e BBG
    if [ "${ENABLE_NOMOUNT}" = "1" ] || [ "${ENABLE_NOMOUNT}" = "true" ]; then
        if [ -f "fs/nomount/Kconfig" ]; then
            scripts/config --file "${OUT_DIR}/.config" -e NOMOUNT
            echo "  [+] Enabled  CONFIG_NOMOUNT=y"
        fi
    else
        scripts/config --file "${OUT_DIR}/.config" -d NOMOUNT 2>/dev/null || true
    fi

    scripts/config --file "${OUT_DIR}/.config" \
        -e PM_DEVFREQ \
        -e DEVFREQ_GOV_SIMPLE_ONDEMAND \
        -e DEVFREQ_GOV_PERFORMANCE \
        -e DEVFREQ_GOV_POWERSAVE \
        -e DEVFREQ_GOV_USERSPACE \
        -e DEVFREQ_GOV_PASSIVE \
        -e DEVFREQ_GOV_QCOM_ADRENO_TZ \
        -e DEVFREQ_GOV_QCOM_GPUBW_MON \
        -e QCOM_KGSL \
        -e QCOM_KGSL_IOMMU \
        --set-str QCOM_ADRENO_DEFAULT_GOVERNOR "msm-adreno-tz"

    if [ "$HAS_ZRAM_ZSTD_PATCH" -eq 1 ]; then
        scripts/config --file "${OUT_DIR}/.config" \
            -e ZRAM \
            -e CRYPTO_ZSTD \
            -e ZSTD_COMMON \
            -e ZSTD_COMPRESS \
            -e ZSTD_DECOMPRESS \
            -e ZRAM_DEF_COMP_ZSTD \
            -d ZRAM_DEF_COMP_LZO \
            -d ZRAM_DEF_COMP_LZORLE \
            -d ZRAM_DEF_COMP_LZ4 \
            -d ZRAM_DEF_COMP_LZ4HC \
            -d ZRAM_DEF_COMP_842
    fi

    scripts/config --file "${OUT_DIR}/.config" \
        -e CPU_FREQ_GOV_SCHEDUTIL \
        -e CPU_FREQ_GOV_EXTREME_PLUS \
        -e CPU_FREQ_DEFAULT_GOV_EXTREME_PLUS \
        -d CPU_FREQ_DEFAULT_GOV_PERFORMANCE \
        -d CPU_FREQ_DEFAULT_GOV_SCHEDUTIL \
        --set-str CPU_FREQ_DEFAULT_GOV "extreme+"

    scripts/config --file "${OUT_DIR}/.config" \
        -e TCP_CONG_BBR \
        -e DEFAULT_BBR \
        --set-str DEFAULT_TCP_CONG "bbr" \
        -e NET_SCH_FQ \
        -e NET_SCH_FQ_CODEL \
        -d TASK_IO_ACCOUNTING \
        -d BLK_DEV_IO_TRACE \
        -d SCHEDSTATS \
        -d PROVE_LOCKING \
        -d LOCKDEP \
        -d LOCK_STAT \
        -d DEBUG_KMEMLEAK \
        -d DEBUG_PREEMPT

    if [ "$ENABLE_KSU" -eq 1 ]; then
        find_ksu_kconfig || true
        patch_finasu_419_compat
        patch_finasu_multi_manager

        scripts/config --file "${OUT_DIR}/.config" \
            -e KSU \
            -e KPROBES \
            -e HAVE_KPROBES \
            -e KPROBE_EVENTS \
            -e KALLSYMS \
            -e KALLSYMS_ALL \
            -e OVERLAY_FS \
            -e THREAD_INFO_IN_TASK \
            -e KSU_MULTI_MANAGER_SUPPORT

        for mgr_sym in KSU_MULTI_MANAGER_SUPPORT KSU_DYNAMIC_MANAGER KSU_DYNAMIC_MANAGER_SUPPORT; do
            cfg_enable_if_exists "${OUT_DIR}/.config" "$mgr_sym"
        done
        for dis_sym in KSU_DEBUG KSU_DISABLE_MANAGER KSU_DISABLE_POLICY; do
            cfg_disable_if_exists "${OUT_DIR}/.config" "$dis_sym"
        done

        local INLINE_HOOK_SYMS=""
        local NON_INLINE_HOOK_SYMS=""
        if [ -n "$KSU_KCONFIG" ]; then
            INLINE_HOOK_SYMS=$(grep -oE '^[[:space:]]*config[[:space:]]+KSU[A-Z0-9_]*INLINE[A-Z0-9_]*' "$KSU_KCONFIG" | awk '{print $2}' || true)
            NON_INLINE_HOOK_SYMS=$(grep -oE '^[[:space:]]*config[[:space:]]+KSU[A-Z0-9_]*(TRACEPOINT|KPROBES|MANUAL)[A-Z0-9_]*' "$KSU_KCONFIG" | grep -v 'INLINE' | awk '{print $2}' || true)
        fi

        if [ "$ENABLE_SUSFS" -eq 1 ] && ksu_cfg_exists "KSU_HOOK_SUSFS_INLINE"; then
            for s in $NON_INLINE_HOOK_SYMS; do
                cfg_disable_if_exists "${OUT_DIR}/.config" "$s"
            done
            cfg_disable_if_exists "${OUT_DIR}/.config" "KSU_HOOK_TRACEPOINT"
            for s in $INLINE_HOOK_SYMS; do
                cfg_enable_if_exists "${OUT_DIR}/.config" "$s"
            done
            cfg_enable_if_exists "${OUT_DIR}/.config" "KSU_HOOK_SUSFS_INLINE"
        else
            for s in $INLINE_HOOK_SYMS; do
                cfg_disable_if_exists "${OUT_DIR}/.config" "$s"
            done
            for s in $NON_INLINE_HOOK_SYMS; do
                cfg_enable_if_exists "${OUT_DIR}/.config" "$s"
            done
            cfg_enable_if_exists "${OUT_DIR}/.config" "KSU_HOOK_TRACEPOINT"
        fi

        if [ "$ENABLE_SUSFS" -eq 1 ]; then
            echo "[*] Configuring ${ACTIVE_ENGINE_NAME} + SuSFS (${SUSFS_VER}) for ${OS_UPPER}..."
            cfg_enable_if_exists "${OUT_DIR}/.config" "KSU_SUSFS"

            for sus_sym in \
                KSU_SUSFS_SUS_PATH \
                KSU_SUSFS_SUS_MOUNT \
                KSU_SUSFS_AUTO_ADD_SUS_KSU_DEFAULT_MOUNT \
                KSU_SUSFS_AUTO_ADD_SUS_BIND_MOUNT \
                KSU_SUSFS_SUS_KSTAT \
                KSU_SUSFS_TRY_UMOUNT \
                KSU_SUSFS_AUTO_ADD_TRY_UMOUNT_FOR_BIND_MOUNT \
                KSU_SUSFS_SPOOF_UNAME \
                KSU_SUSFS_ENABLE_LOG \
                KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
                KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
                KSU_SUSFS_OPEN_REDIRECT \
                KSU_SUSFS_SUS_MAP; do
                cfg_enable_if_exists "${OUT_DIR}/.config" "$sus_sym"
            done
        else
            echo "[*] Configuring ${ACTIVE_ENGINE_NAME} Standard Clean (No SuSFS) for ${OS_UPPER}..."
            cfg_disable_if_exists "${OUT_DIR}/.config" "KSU_SUSFS"
            for sus_sym in \
                KSU_SUSFS_SUS_PATH \
                KSU_SUSFS_SUS_MOUNT \
                KSU_SUSFS_AUTO_ADD_SUS_KSU_DEFAULT_MOUNT \
                KSU_SUSFS_AUTO_ADD_SUS_BIND_MOUNT \
                KSU_SUSFS_SUS_KSTAT \
                KSU_SUSFS_TRY_UMOUNT \
                KSU_SUSFS_AUTO_ADD_TRY_UMOUNT_FOR_BIND_MOUNT \
                KSU_SUSFS_SPOOF_UNAME \
                KSU_SUSFS_ENABLE_LOG \
                KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
                KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
                KSU_SUSFS_OPEN_REDIRECT \
                KSU_SUSFS_SUS_MAP; do
                cfg_disable_if_exists "${OUT_DIR}/.config" "$sus_sym"
            done
        fi
    else
        echo "[*] Disabling embedded KSU for Pure Clean Kernel (${OS_UPPER})..."
        scripts/config --file "${OUT_DIR}/.config" \
            -d KSU \
            -d KSU_SUSFS \
            -d KSU_HOOK_TRACEPOINT \
            -d KSU_HOOK_SUSFS_INLINE \
            -d KSU_TRACEPOINT_HOOK \
            -d KSU_MANUAL_HOOK \
            -d KSU_MULTI_MANAGER_SUPPORT
        sed -i '/CONFIG_KSU/d' "${OUT_DIR}/.config" 2>/dev/null || true
    fi

    local LOCALVER=""
    local TITLE
    local ZIP_BASE

    if [ "$OS" == "hyperos" ]; then
        echo "[*] Injecting Xiaomi HyperOS / HyperOS 4 Subsystems..."
        TITLE="BMW Perf [HyperOS | ${ACTIVE_ENGINE_NAME}] | POCO F4 (munch)"
        ZIP_BASE="BMW_Perf_HyperOS"

        scripts/config --file "${OUT_DIR}/.config" \
            --set-str STATIC_USERMODEHELPER_PATH /system/bin/micd \
            -e PERF_CRITICAL_RT_TASK \
            -e SF_BINDER \
            -e OVERLAY_FS \
            -e MIGT \
            -e MIGT_ENERGY_MODEL \
            -e MIHW \
            -e PACKAGE_RUNTIME_INFO \
            -e BINDER_OPT \
            -e KPERFEVENTS \
            -e PERF_HUMANTASK \
            -d LTO_CLANG \
            -e LTO_NONE \
            -d SHADOW_CALL_STACK \
            -e XIAOMI_MIUI \
            -d MI_MEMORY_SYSFS \
            -e TASK_DELAY_ACCT \
            -e MIUI_ZRAM_MEMORY_TRACKING \
            -e PERF_HELPER \
            -e BOOTUP_RECLAIM \
            -e MI_RECLAIM \
            -e RTMM \
            -e MILLET_CGROUP \
            -e MILLET_SIG \
            -e MILLET_BINDER \
            -e MILLET_PKG \
            -e MILLET_BINDER_GKI \
            -e MILLET_CORE \
            -e MILLET_HS \
            -e BINDER_PRIO \
            -d REKERNEL \
            -d REKERNEL_NETWORK \
            -d LTO_CLANG_THIN -d CFI_CLANG
    else
        echo "[*] Injecting Clean AOSP Subsystems (Android 16 & 17 Tested & Verified)..."
        patch_aosp_dt2w_focaltech
        TITLE="BMW Perf [AOSP | ${ACTIVE_ENGINE_NAME}] | POCO F4 (munch)"
        ZIP_BASE="BMW_Perf_AOSP"

        scripts/config --file "${OUT_DIR}/.config" \
            --set-str STATIC_USERMODEHELPER_PATH "" \
            -d XIAOMI_MIUI \
            -d MIGT \
            -d MIGT_ENERGY_MODEL \
            -d MIHW \
            -d SF_BINDER \
            -d RTMM \
            -d BOOTUP_RECLAIM \
            -d MI_RECLAIM \
            -d PERF_HELPER \
            -d PERF_HUMANTASK \
            -d PERF_CRITICAL_RT_TASK \
            -d MILLET_CGROUP \
            -d MILLET_SIG \
            -d MILLET_BINDER \
            -d MILLET_PKG \
            -d MILLET_BINDER_GKI \
            -d MILLET_CORE \
            -d MILLET_HS \
            -d BINDER_PRIO \
            -d PACKAGE_RUNTIME_INFO \
            -d BINDER_OPT \
            -d MIUI_ZRAM_MEMORY_TRACKING \
            -d MI_MEMORY_SYSFS \
            -e OVERLAY_FS \
            -e REKERNEL \
            -e REKERNEL_NETWORK \
            -e INPUT_TOUCHSCREEN \
            -e TOUCHSCREEN_XIAOMI_TOUCHFEATURE \
            -e TOUCHSCREEN_COMMON \
            -d LTO_CLANG \
            -e LTO_NONE \
            -d SHADOW_CALL_STACK \
            -d LTO_CLANG_THIN -d CFI_CLANG

        echo "[*] Preserving Touchscreen DT2W / Gesture / Wakeup configs for AOSP (conflict-safe)..."
        TS_DT2W_SYMS=$(grep -rhoE '^[[:space:]]*(menu)?config[[:space:]]+(TOUCHSCREEN|XIAOMI_TOUCH)[A-Z0-9_]*(GESTURE|WAKE|TAP|DT2W|FOD|FEATURE)[A-Z0-9_]*' drivers/input/touchscreen/ 2>/dev/null | grep -vE 'FOCALTECH_3658U|FOCALTECH_TOUCH|FTS_DIRECTORY' | awk '{print $2}' | sort -u || true)
        for ts_sym in $TS_DT2W_SYMS; do
            scripts/config --file "${OUT_DIR}/.config" -e "$ts_sym"
            echo "  [+] Enabled  CONFIG_${ts_sym}"
        done
    fi

    scripts/config --file "${OUT_DIR}/.config" --set-str LOCALVERSION "${LOCALVER}" -d LOCALVERSION_AUTO
    rm -f "${OUT_DIR}/include/config/kernel.release"
    make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" olddefconfig

    if [ "$OS" == "aosp" ] && [ -n "${TS_DT2W_SYMS:-}" ]; then
        for ts_sym in $TS_DT2W_SYMS; do
            scripts/config --file "${OUT_DIR}/.config" -e "$ts_sym"
        done
        make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" olddefconfig
        echo "[*] Effective AOSP Touchscreen / DT2W .config flags:"
        grep -E '^CONFIG_(TOUCHSCREEN|XIAOMI_TOUCH)' "${OUT_DIR}/.config" || true
    fi

    if [ "$ENABLE_KSU" -eq 1 ]; then
        local POST_INLINE_SYMS=""
        if [ -n "$KSU_KCONFIG" ]; then
            POST_INLINE_SYMS=$(grep -oE '^[[:space:]]*config[[:space:]]+KSU[A-Z0-9_]*INLINE[A-Z0-9_]*' "$KSU_KCONFIG" | awk '{print $2}' || true)
        fi
        if [ "$ENABLE_SUSFS" -eq 1 ] && ksu_cfg_exists "KSU_HOOK_SUSFS_INLINE"; then
            cfg_disable_if_exists "${OUT_DIR}/.config" "KSU_HOOK_TRACEPOINT"
            for s in $POST_INLINE_SYMS; do
                cfg_enable_if_exists "${OUT_DIR}/.config" "$s"
            done
            cfg_enable_if_exists "${OUT_DIR}/.config" "KSU_HOOK_SUSFS_INLINE"
            make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" olddefconfig
        elif [ -n "$POST_INLINE_SYMS" ]; then
            for s in $POST_INLINE_SYMS; do
                scripts/config --file "${OUT_DIR}/.config" -d "$s"
            done
            cfg_enable_if_exists "${OUT_DIR}/.config" "KSU_HOOK_TRACEPOINT"
            make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" olddefconfig
        fi
    fi

    echo "[*] Effective KSU/SuSFS .config flags for ${OS_UPPER}:"
    grep '^CONFIG_KSU' "${OUT_DIR}/.config" || echo "    (No CONFIG_KSU flags - Pure Clean)"

    if [ "${ENABLE_NOMOUNT}" = "1" ] || [ "${ENABLE_NOMOUNT}" = "true" ]; then
        if ! grep -q '^CONFIG_NOMOUNT=y' "${OUT_DIR}/.config"; then
            echo "[*] CONFIG_NOMOUNT missing after olddefconfig, re-enabling..."
            inject_nomount
            scripts/config --file "${OUT_DIR}/.config" -e NOMOUNT -e IKCONFIG -e IKCONFIG_PROC
            make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" olddefconfig
        fi
        grep -E '^CONFIG_(NOMOUNT|IKCONFIG)=' "${OUT_DIR}/.config" || true
        if ! grep -q '^CONFIG_NOMOUNT=y' "${OUT_DIR}/.config"; then
            echo "❌ [ERROR] enable_nomount=true but CONFIG_NOMOUNT=y is not in .config"
            exit 1
        fi
        echo "  [+] CONFIG_NOMOUNT=y confirmed in .config"
    fi

    if [ "$HAS_ZRAM_ZSTD_PATCH" -eq 1 ]; then
        if ! grep -q '^CONFIG_ZRAM=y' "${OUT_DIR}/.config" ||
           ! grep -q '^CONFIG_CRYPTO_ZSTD=y' "${OUT_DIR}/.config" ||
           ! grep -q '^CONFIG_ZSTD_COMPRESS=y' "${OUT_DIR}/.config" ||
           ! grep -q '^CONFIG_ZSTD_DECOMPRESS=y' "${OUT_DIR}/.config" ||
           ! grep -q '^CONFIG_ZRAM_DEF_COMP_ZSTD=y' "${OUT_DIR}/.config"; then
            echo "❌ [ERROR] ZSTD ZRAM support was not enabled."
            grep '^CONFIG_\(CRYPTO_ZSTD\|ZSTD_\|ZRAM_DEF_COMP\)' "${OUT_DIR}/.config" || true
            exit 1
        fi
    fi

    if ! grep -q '^CONFIG_CPU_FREQ_GOV_EXTREME_PLUS=y' "${OUT_DIR}/.config" ||
       ! grep -q '^CONFIG_CPU_FREQ_DEFAULT_GOV_EXTREME_PLUS=y' "${OUT_DIR}/.config"; then
        echo "❌ [ERROR] Governor is not configured as the active default on boot."
        grep '^CONFIG_CPU_FREQ_DEFAULT_GOV' "${OUT_DIR}/.config" || true
        exit 1
    fi

    if [ "$ENABLE_KSU" -eq 1 ]; then
        echo "[*] Fast-check compiling SELinux headers + fs/namespace.o + fs/read_write.o + kernel/seccomp.o + ALL drivers/kernelsu/ objects first..."
        make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" prepare scripts
        make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" security/selinux/avc.o fs/exec.o fs/namespace.o fs/read_write.o kernel/seccomp.o
        make -j"${TOTAL_CORES}" -k "${MAKE_OPTS[@]}" drivers/kernelsu/
        echo "✅ [SUCCESS] drivers/kernelsu/ compiled cleanly!"
    fi

    echo "[*] Compiling ${OS_UPPER} Master DTB Table & DTBO Image..."
    make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" dtbs dtbo.img dtb

    echo "[*] Compiling ${OS_UPPER} Master Kernel Image (3.19 GHz Peak)..."
    make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" Image

    if [ ! -f "${OUT_DIR}/arch/arm64/boot/Image" ]; then
        echo "❌ [ERROR] ${OS_UPPER} Master Kernel Image did NOT compile!"
        exit 1
    fi
    echo "✅ [SUCCESS] ${OS_UPPER} Image compiled successfully ($(du -h "${OUT_DIR}/arch/arm64/boot/Image" | cut -f1))"

    local AK_DIR="${KERNEL_DIR}/anykernel_${OS}"
    rm -rf "${AK_DIR}"
    cp -r anykernel_template "${AK_DIR}"
    find "${AK_DIR}" -type f -name "*.dreamless" -delete
    rm -f "${AK_DIR}"/*.dreamless "${AK_DIR}"/*.img "${AK_DIR}"/dtb*

    cp "${OUT_DIR}/arch/arm64/boot/Image" "${AK_DIR}/Image"
    if [ -f "${OUT_DIR}/arch/arm64/boot/dtb" ]; then
        cp "${OUT_DIR}/arch/arm64/boot/dtb" "${AK_DIR}/dtb"
    elif [ -f "${OUT_DIR}/arch/arm64/boot/dtb.img" ]; then
        cp "${OUT_DIR}/arch/arm64/boot/dtb.img" "${AK_DIR}/dtb"
    else
        cat ${OUT_DIR}/arch/arm64/boot/dts/vendor/qcom/*.dtb > "${AK_DIR}/dtb"
    fi

    cat > "${AK_DIR}/anykernel.sh" << EOF
### AnyKernel3 Ramdisk Mod Script
## BMW Perf ${OS_UPPER} Kernel for POCO F4 (munch) (${ACTIVE_ENGINE_NAME})

properties() { '
kernel.string=${TITLE}
do.devicecheck=0
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=munch
device.name2=munchin
device.name3=POCO F4
device.name4=22021211RG
device.name5=22021211RI
supported.versions=13-17
'; }

if [ -e /dev/block/bootdevice/by-name/boot ] || [ -e /dev/block/bootdevice/by-name/boot_a ]; then
    BOOT_BLOCK=/dev/block/bootdevice/by-name/boot;
    VENDOR_BOOT_BLOCK=/dev/block/bootdevice/by-name/vendor_boot;
elif [ -e /dev/block/by-name/boot ] || [ -e /dev/block/by-name/boot_a ]; then
    BOOT_BLOCK=/dev/block/by-name/boot;
    VENDOR_BOOT_BLOCK=/dev/block/bootdevice/by-name/vendor_boot;
else
    BOOT_BLOCK=boot;
    VENDOR_BOOT_BLOCK=vendor_boot;
fi

BLOCK=\$BOOT_BLOCK;
block=\$BOOT_BLOCK;
IS_SLOT_DEVICE=auto;
is_slot_device=1;
RAMDISK_COMPRESSION=auto;
ramdisk_compression=auto;
PATCH_VBMETA_FLAG=auto;
patch_vbmeta_flag=0;
NO_BLOCK_DISPLAY=1;
no_block_display=1;

. tools/ak3-core.sh;

ui_print " ";
ui_print " ══════════════════════════════════════════════";
ui_print "  🏎️  EDITION : BMW Perf (${OS_UPPER})          ";
ui_print "  📱  DEVICE  : POCO F4 (munch) | ${OS_UPPER}  ";
ui_print "  ⚡  CLOCK   : 3.19 GHz Peak                  ";
ui_print "  🛡️  ROOT    : ${ROOT_BANNER} ";
ui_print " ══════════════════════════════════════════════";
ui_print " ";
sleep 1;

ui_print "  [1/4] ⚡ Extracting & Analyzing Boot Partition...";
sleep 1;
dump_boot;
ui_print "  [1/4] 🚀 Flashing BMW Perf 3.19 GHz Kernel Image...";
write_boot;
ui_print "  [1/4] ✅ Boot Image Applied Flawlessly!";
ui_print " ";
sleep 1;

ui_print "  [2/4] 📦 Analyzing Vendor Boot Partition...";
sleep 1;
BLOCK=\$VENDOR_BOOT_BLOCK;
block=\$VENDOR_BOOT_BLOCK;
IS_SLOT_DEVICE=auto;
is_slot_device=1;
RAMDISK_COMPRESSION=auto;
ramdisk_compression=auto;
PATCH_VBMETA_FLAG=auto;
patch_vbmeta_flag=0;

reset_ak;
dump_boot;
ui_print "  [2/4] 🏎️ Writing Adreno 650 DTB...";
write_boot;
ui_print "  [2/4] ✅ DTB Injected!";
ui_print " ";
sleep 1;

ui_print "  [3/4] 🛡️ Verifying Storage & Purging Conflicting Scripts...";
sleep 1;
mount /data 2>/dev/null
if [ -d /data/adb ]; then
    ui_print "  [3/4] 🧹 Auto-purging conflicting legacy scripts from /data/adb...";
    rm -f /data/adb/service.d/00-perf.sh
    rm -f /data/adb/post-fs-data.d/00-perf-props.sh
fi
ui_print "  [3/4] ✅ Subsystems Clean & Verified!";
ui_print " ";
sleep 1;

ui_print "  [4/4] ✨ Preserving OEM Display Calibrations & Finalizing...";
sleep 1;
ui_print " ";
ui_print " ══════════════════════════════════════════════";
ui_print "  🎉 BMW Perf Kernel (${OS_UPPER}) Flashed!    ";
ui_print "  🛡️ Root Engine: ${ROOT_BANNER}              ";
ui_print "  🚀 Reboot and enjoy!                         ";
ui_print " ══════════════════════════════════════════════";
ui_print " ";
EOF

    local DATE_TAG="$(date +'%d%b%Y_%H%M')"
    local NM_TAG=""
    if [ "${ENABLE_NOMOUNT}" = "1" ] || [ "${ENABLE_NOMOUNT}" = "true" ]; then
        NM_TAG="_NoMount"
    fi
    local ZIP_NAME="${ZIP_BASE}_${ZIP_SUFFIX}${NM_TAG}_${DATE_TAG}.zip"

    (
        cd "${AK_DIR}"
        zip -r9 "../${ZIP_NAME}" ./* -x .gitignore out/ ./*.zip > /dev/null
    )

    echo "[+] =========================================================="
    echo "[+] SUCCESS! ${OS_UPPER} package ready: ${ZIP_NAME}"
    echo "[+] =========================================================="
}

# ==============================================================================
# EXECUTE REQUESTED TARGET BUILDS
# ==============================================================================
if [ "$ROOT_MODE" == "noroot" ]; then
    echo "[*] Executing Pure Clean Non-Root Build..."
    sed -i '/CONFIG_KSU/d' "arch/arm64/configs/${DEFCONFIG}" 2>/dev/null || true
    inject_nomount
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 0
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 0
    fi
elif [ "$ROOT_MODE" == "ksu_no_susfs" ]; then
    echo "[*] Executing ${ACTIVE_ENGINE_NAME} (Standard / No SuSFS) Build..."
    inject_finasu
    inject_nomount
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 2
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 2
    fi
elif [ "$ROOT_MODE" == "ksu_susfs" ]; then
    echo "[*] Executing ${ACTIVE_ENGINE_NAME} + SuSFS (${SUSFS_VER}) Root Build..."
    inject_finasu
    inject_nomount
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 1
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 1
    fi
elif [ "$ROOT_MODE" == "both" ]; then
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "🚀 DUAL BUILD REQUESTED: Compiling Pure Clean & ${ACTIVE_ENGINE_NAME} + SuSFS!"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    sed -i '/CONFIG_KSU/d' "arch/arm64/configs/${DEFCONFIG}" 2>/dev/null || true
    inject_nomount
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 0
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 0
    fi
    inject_finasu
    inject_nomount
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 1
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 1
    fi
elif [ "$ROOT_MODE" == "all" ]; then
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "🚀 COMPLETE SUITE REQUESTED: Compiling ALL 3 Root Variants!"
    echo "   1. Pure Clean Base (No Root)"
    echo "   2. ${ACTIVE_ENGINE_NAME} Standard Clean (No SuSFS)"
    echo "   3. ${ACTIVE_ENGINE_NAME} + SuSFS (${SUSFS_VER})"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    sed -i '/CONFIG_KSU/d' "arch/arm64/configs/${DEFCONFIG}" 2>/dev/null || true
    inject_nomount
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 0
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 0
    fi
    inject_finasu
    inject_nomount
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 2
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 2
    fi
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 1
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 1
    fi
fi

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🎉 ALL v16 COMPLETE BMW PERF (${ACTIVE_ENGINE_NAME}) BUILDS COMPLETED SUCCESSFULLY!"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
exit 0
