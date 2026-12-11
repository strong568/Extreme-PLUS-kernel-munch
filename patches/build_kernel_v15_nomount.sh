#!/bin/bash
# ==============================================================================
# BMW Perf Kernel Build Script v15 (Full Linux 4.19 FinaSU Port + SELinux + AOSP DT2W Toggle Fix + NoMount)
# Device: POCO F4 (munch) | Targets: HyperOS 4 / HyperOS & AOSP (Android 13–17)
# Root Engine: LyraVoid/FinaSU (https://github.com/LyraVoid/FinaSU)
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
    ksu_susfs|susfs|root|ksu|finasu|true|1) ROOT_MODE="ksu_susfs" ;;
    ksu_no_susfs|nosusfs|no_susfs|ksunosusfs) ROOT_MODE="ksu_no_susfs" ;;
    noroot|clean|false|0) ROOT_MODE="noroot" ;;
    all) ROOT_MODE="all" ;;
    both) ROOT_MODE="both" ;;
    *) ROOT_MODE="ksu_susfs" ;;
esac

TARGET_OS="${3:-both}"
TARGET_OS=$(echo "$TARGET_OS" | tr '[:upper:]' '[:lower:]')
case "$TARGET_OS" in
    hyperos|miui) TARGET_OS="hyperos" ;;
    aosp) TARGET_OS="aosp" ;;
    *) TARGET_OS="both" ;;
esac

FINASU_REF="${FINASU_REF:-master}"
NOROI_REF="${NOROI_REF:-main}"
FINASU_SETUP_URL="https://raw.githubusercontent.com/LyraVoid/FinaSU/${FINASU_REF}/kernel/setup.sh"
NOROI_SETUP_URL="https://raw.githubusercontent.com/re-noroi/KernelSU/${NOROI_REF}/kernel/setup.sh"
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
    SUSFS_VER="${SUSFS_VER:-v2.4.0}"
fi

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🚀 BMW Perf Build Engine v15 (Full Linux 4.19 FinaSU + SELinux + AOSP DT2W Fix + NoMount)"
echo "   Device       : POCO F4 (munch / SM8250-AC)"
echo "   Root Engine  : FinaSU (${FINASU_REF})"
echo "   Root Mode    : ${ROOT_MODE}"
echo "   SuSFS Version: ${SUSFS_VER}"
echo "   Target Mode  : ${TARGET_OS}"
echo "   NoMount Mode : ${ENABLE_NOMOUNT} (ref: ${NOMOUNT_REF})"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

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

KSU_KCONFIG=""

find_ksu_kconfig() {
    for candidate in \
        "drivers/kernelsu/Kconfig" \
        "FinaSU/kernel/Kconfig" \
        "KernelSU/kernel/Kconfig"; do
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

patch_finasu_multi_manager() {
    local ksu_root=""
    for d in "drivers/kernelsu" "FinaSU/kernel" "KernelSU/kernel"; do
        if [ -d "$d" ]; then
            ksu_root="$d"
            break
        fi
    done
    [ -n "$ksu_root" ] || return 0

    local apk_c=""
    for cand in "$ksu_root/manager/apk_sign.c" "$ksu_root/apk_sign.c"; do
        if [ -f "$cand" ]; then
            apk_c="$cand"
            break
        fi
    done
    [ -n "$apk_c" ] || {
        echo "  [!] Warning: apk_sign.c not found under $ksu_root"
        return 0
    }

    echo "[*] v14 Patching FinaSU signature/manager whitelist in ($apk_c)..."
    FINASU_APK_SIGN_C="$apk_c" \
    FINASU_EXTRA_SHA256="${FINASU_EXTRA_SHA256}" \
    FINASU_CERT_HASH="${FINASU_CERT_HASH}" \
    FINASU_CERT_SIZE="${FINASU_CERT_SIZE}" \
    python3 - << 'PYEOF'
import os, re

apk_c = os.path.realpath(os.environ.get("FINASU_APK_SIGN_C", ""))
if not apk_c or not os.path.isfile(apk_c):
    raise SystemExit(0)

s = open(apk_c, "r", encoding="utf-8", errors="ignore").read()
orig = s

arr_m = re.search(r"(static\s+(?:const\s+)?apk_sign_key_t\s+apk_sign_keys\[\]\s*=\s*\{)(.*?)(\n\};)", s, re.DOTALL)
if arr_m:
    prefix, body, suffix = arr_m.group(1), arr_m.group(2), arr_m.group(3)
    trusted_tok = "APK_SIGN_FLAG_TRUSTED" if "APK_SIGN_FLAG_TRUSTED" in s else "1"
    entry_rx = re.compile(
        r'(\{\s*[^,{}]+,\s*"[0-9a-fA-F]{64}"\s*,\s*)([A-Za-z0-9_]+)(\s*(?:,|\}))',
        re.DOTALL,
    )
    new_body = entry_rx.sub(rf'\g<1>{trusted_tok}\g<3>', body)
    s = s[:arr_m.start()] + prefix + new_body + suffix + s[arr_m.end():]

existing_in_file = set(h.lower() for h in re.findall(r'"([0-9a-fA-F]{64})"', s))

combined_extra = " ".join([
    os.environ.get("FINASU_CERT_HASH", "").strip(),
    os.environ.get("FINASU_EXTRA_SHA256", "").strip(),
])
user_hashes = [
    h.strip().lower()
    for h in re.split(r"[,\s]+", combined_extra)
    if re.fullmatch(r"[0-9a-fA-F]{64}", h.strip())
]

known_real_manager_hashes = [
    "b9ee6759de4794f954883458b722b97ae6527cb7709a051db9a2348c0eea1e42",
    "2d89b50aaf1db013c2b6738f973f48b62ea21a3a8d7216bfec3521065d448458",
    "d3469712b6214462764a1d8d3e5cbe1d6819a0b629791b9f4101867821f1df64",
    "79e590113c4c4c0c222978e413a5faa801666957b1212a328e46c00c69821bf7",
    "7e0c6d7278a3bb8e364e0fcba95afaf3666cf5ff3c245a3b63c8833bd0445cc4",
    "f415f4ed9435427e1fdf7f1fccd4dbc07b3d6b8751e4dbcec6f19671f427870b",
    "4359c171f32543394cbc23ef908c4bb94cad7c8087002ba164c8230948c21549",
    "cb4c3be2293943b82bd85c77a93c2317d34b99b8dc1b323b75ff8cebb4b2c2ba",
]

all_extra = []
for h in (user_hashes + known_real_manager_hashes):
    if re.fullmatch(r"[0-9a-f]{64}", h) and h not in existing_in_file and h not in all_extra:
        all_extra.append(h)

if all_extra and "finasu_v14_manager_hashes" not in s:
    arr_items = ",\n\t".join(f'"{h}"' for h in all_extra)
    helper_block = (
        "/* v14 multi-manager & FinaSU APK SHA-256 whitelist */\n"
        "static const char *const finasu_v14_manager_hashes[] = {\n\t" + arr_items + "\n};\n"
        "static bool finasu_v14_match_hash(const char *sha256_str)\n"
        "{\n"
        "\tsize_t i;\n"
        "\tif (!sha256_str)\n"
        "\t\treturn false;\n"
        "\tfor (i = 0; i < ARRAY_SIZE(finasu_v14_manager_hashes); i++) {\n"
        "\t\tif (!strcasecmp(sha256_str, finasu_v14_manager_hashes[i]))\n"
        "\t\t\treturn true;\n"
        "\t}\n"
        "\treturn false;\n"
        "}\n"
    )
    target_fn = re.search(r"static\s+(?:__always_inline\s+)?bool\s+check_block\s*\([^)]*\)\s*\{", s)
    if target_fn:
        idx = target_fn.start()
        s = s[:idx] + helper_block + "\n" + s[idx:]
        ret_m = re.search(r"(\n\s*return\s+false;\s*\n\}\s*\n\nstatic\s+(?:__always_inline\s+)?bool\s+check_v2_signature)", s)
        if ret_m:
            hook = (
                "\n\tif (finasu_v14_match_hash(hash_str)) {\n"
                "\t\tif (match) {\n"
                "\t\t\tmatch->index = -1;\n"
                "\t\t\tmatch->trusted = true;\n"
                "\t\t\tmatch->preset = false;\n"
                "\t\t\tmatch->dynamic = true;\n"
                "\t\t\tmatch->size = certificate_size;\n"
                "\t\t\tmatch->name = \"v14_finasu\";\n"
                "\t\t\tstrscpy(match->hash, hash_str, sizeof(match->hash));\n"
                "\t\t}\n"
                "\t\treturn true;\n"
                "\t}\n"
            )
            s = s[:ret_m.start()] + hook + s[ret_m.start():]

if s != orig:
    open(apk_c, "w", encoding="utf-8").write(s)
    print(f"  [+] v14 patched {apk_c} with {len(all_extra)} extra hashes (including FINASU_CERT_HASH if provided)")
else:
    print("  [*] apk_sign.c already patched or no matching block.")
PYEOF
}

patch_finasu_419_compat() {
    local KSU_DIR="drivers/kernelsu"
    [ -d "$KSU_DIR" ] || return 0

    local MARKER="${KSU_DIR}/.compat419_v15_patched"
    [ -f "$MARKER" ] && return 0

    echo "[*] Running FinaSU Linux 4.19 Complete Compatibility Patcher (v15)..."
    python3 - << 'PYEOF'
import glob, os, re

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

# 1. MODULE_IMPORT_NS (< 5.4)
if not header_contains(glob.glob("include/linux/module*.h"), r"\bMODULE_IMPORT_NS\b"):
    for fp in iter_ksu_files((".c", ".h")):
        s = read_file(fp)
        if "MODULE_IMPORT_NS" in s and "/* v15_419_module_import_ns */" not in s:
            s = re.sub(r"^\s*MODULE_IMPORT_NS\s*\([^)]*\)\s*;?\s*$", "/* MODULE_IMPORT_NS removed for 4.19 */", s, flags=re.MULTILINE)
            macro = "/* v15_419_module_import_ns */\n#ifdef MODULE_IMPORT_NS\n#undef MODULE_IMPORT_NS\n#endif\n#define MODULE_IMPORT_NS(ns) do {} while (0)\n"
            s = macro + s
            write_file(fp, s)

# 2. Missing headers on 4.19
if not os.path.isfile("include/linux/minmax.h"):
    for fp in iter_ksu_files((".c", ".h")):
        s = read_file(fp)
        if "<linux/minmax.h>" in s:
            write_file(fp, s.replace("#include <linux/minmax.h>", "#include <linux/kernel.h>"))

if not os.path.isfile("include/uapi/linux/mount.h"):
    for fp in iter_ksu_files((".c", ".h")):
        s = read_file(fp)
        if "<uapi/linux/mount.h>" in s:
            write_file(fp, s.replace("#include <uapi/linux/mount.h>", "#include <linux/mount.h>"))

if not os.path.isfile("include/linux/mmap_lock.h"):
    for fp in iter_ksu_files((".c", ".h")):
        s = read_file(fp)
        if "<linux/mmap_lock.h>" in s:
            write_file(fp, s.replace("#include <linux/mmap_lock.h>", "#include <linux/mm.h>"))

# 3. Missing <linux/sched/task.h> & <linux/sched/signal.h>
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

# 4. Missing TWA_RESUME (< 5.9), fallthrough (< 5.4), kfree_sensitive (< 5.9),
#    close_fd (< 5.11), mmap_read_lock (< 5.8), copy_from_kernel_nofault (< 5.8)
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
        print(f"  [+] Added 4.19 API shims ({len(additions)}) -> {os.path.relpath(fp)}")

# 5. Guard seccomp.filter_count (< 5.9)
if not header_contains(["include/linux/seccomp.h"], r"\bfilter_count\b"):
    for fp in iter_ksu_files((".c",)):
        s = read_file(fp)
        if "seccomp.filter_count" in s and "/* v15 4.19 compat: no seccomp.filter_count */" not in s:
            s = re.sub(
                r"(^[ \t]*[^\n]*seccomp\.filter_count[^\n]*$)",
                r"#if 0 /* v15 4.19 compat: no seccomp.filter_count */\n\1\n#endif",
                s,
                flags=re.MULTILINE,
            )
            write_file(fp, s)
            print(f"  [+] Guarded seccomp.filter_count -> {os.path.relpath(fp)}")

# 6. infra/file_wrapper.c: guard missing iopoll / remap_file_range / REMAP_FILE_DEDUP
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
            return src

        def wrap_member_assignments(src, op_names):
            for op in op_names:
                pat = re.compile(
                    rf"(^[ \t]*[A-Za-z0-9_>.-]+(?:\.|->){op}\s*=[^;]*;)",
                    re.MULTILINE,
                )
                src = pat.sub(rf"#if 0 /* 4.19 compat: no .{op} */\n\1\n#endif", src)
            return src

        s = wrap_top_level_funcs(s, missing_ops)
        s = wrap_member_assignments(s, missing_ops)
        write_file(fw_path, s)
        print(f"  [+] Patched infra/file_wrapper.c for 4.19 (missing={missing_ops})")

# 7. infra/seccomp_cache.c stub (< 5.11)
sc_path = os.path.join(KSU_DIR, "infra", "seccomp_cache.c")
has_seccomp_cache = header_contains(
    ["include/linux/seccomp.h", "arch/arm64/include/asm/seccomp.h", "arch/arm/include/asm/seccomp.h"],
    r"\bSECCOMP_ARCH_NATIVE_NR\b",
)
if os.path.isfile(sc_path) and not has_seccomp_cache:
    sc_src = read_file(sc_path)
    if "/* v15_419_seccomp_cache_stub */" not in sc_src:
        sc_hdr = os.path.join(KSU_DIR, "infra", "seccomp_cache.h")
        proto_src = read_file(sc_hdr) if os.path.isfile(sc_hdr) else sc_src
        protos = re.findall(
            r"^\s*(?:extern\s+)?(void|int|bool|long|ssize_t)\s+(ksu_[A-Za-z0-9_]+)\s*\(([^)]*)\)",
            proto_src,
            re.MULTILINE,
        )
        seen = set()
        stubs = [
            "/* v15_419_seccomp_cache_stub: no SECCOMP_ARCH_NATIVE_NR on Linux < 5.11 */",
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
        print(f"  [+] Stubbed infra/seccomp_cache.c for 4.19 ({', '.join(sorted(seen))})")

# 8. manager/pkg_observer.c: adapt handle_inode_event -> handle_event (< 5.9)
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
/* v15 4.19 compat: fsnotify_ops uses handle_event instead of handle_inode_event */
#include <linux/dcache.h>
#include <linux/string.h>
static int ksu_handle_event_compat419(struct fsnotify_group *group,
				      struct inode *inode, u32 mask,
				      const void *data, int data_type,
				      const unsigned char *file_name, u32 cookie,
				      struct fsnotify_iter_info *iter_info)
{{
	struct qstr fname = QSTR_INIT(file_name ? (const char *)file_name : "",
				      file_name ? strlen((const char *)file_name) : 0);
	struct fsnotify_mark *mark __maybe_unused = {mark_expr};
	return {call_expr};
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
                print("  [+] Adapted manager/pkg_observer.c handle_inode_event -> handle_event (4.19)")

# 9. path_mount() fallback when fs/namespace.c does not define path_mount (< 5.2)
if not header_contains(["fs/namespace.c"], r"\bint\s+path_mount\s*\("):
    for fp in iter_ksu_files((".c",)):
        s = read_file(fp)
        has_call = bool(re.search(r"\bpath_mount\s*\(", s))
        has_def = bool(re.search(r"\bpath_mount\s*\([^)]*\)\s*\{", s, re.DOTALL))
        if has_call and not has_def:
            s = re.sub(r"^\s*(?:extern\s+)?int\s+path_mount\s*\([^;]*\);\s*$", "", s, flags=re.MULTILINE)
            helper = """
/* v15 4.19 compat: path_mount wrapper via ksys_mount */
#include <linux/uaccess.h>
#include <linux/syscalls.h>
static int path_mount(const char *dev_name, struct path *path,
		      const char *type_page, unsigned long flags, void *data_page)
{
	char buf[384] = { 0 };
	mm_segment_t old_fs;
	char *real_path;
	int ret;

	real_path = d_path(path, buf, sizeof(buf) - 1);
	if (IS_ERR(real_path))
		return PTR_ERR(real_path);
	old_fs = get_fs();
	set_fs(KERNEL_DS);
	ret = ksys_mount((char __user *)dev_name, (char __user *)real_path,
			 (char __user *)type_page, flags, (void __user *)data_page);
	set_fs(old_fs);
	return ret;
}
"""
            s = insert_after_includes(s, helper)
            write_file(fp, s)
            print(f"  [+] Added path_mount 4.19 wrapper -> {os.path.relpath(fp)}")

# 9b. Backport path_umount() into fs/namespace.c (< 5.9)
if not header_contains(["fs/namespace.c"], r"\bint\s+path_umount\s*\(") and os.path.isfile("fs/namespace.c"):
    ns_src = read_file("fs/namespace.c")
    if "ksu_can_umount" not in ns_src:
        umount_backport = """
/* v15 4.19 compat: backport path_umount() */
static int ksu_can_umount(const struct path *path, int flags)
{
	struct mount *mnt = real_mount(path->mnt);

	if (flags & ~(MNT_FORCE | MNT_DETACH | MNT_EXPIRE | UMOUNT_NOFOLLOW))
		return -EINVAL;
	if (!may_mount())
		return -EPERM;
	if (path->dentry != path->mnt->mnt_root)
		return -EINVAL;
	if (!check_mnt(mnt))
		return -EINVAL;
	if (mnt->mnt.mnt_flags & MNT_LOCKED)
		return -EINVAL;
	if (flags & MNT_FORCE && !capable(CAP_SYS_ADMIN))
		return -EPERM;
	return 0;
}

int path_umount(struct path *path, int flags);
int path_umount(struct path *path, int flags)
{
	struct mount *mnt = real_mount(path->mnt);
	int ret;

	ret = ksu_can_umount(path, flags);
	if (!ret)
		ret = do_umount(mnt, flags);

	dput(path->dentry);
	mntput_no_expire(mnt);
	return ret;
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

# 9c. Backport seccomp_filter_release() into kernel/seccomp.c (< 5.11)
if not header_contains(["kernel/seccomp.c"], r"\bseccomp_filter_release\s*\(") and os.path.isfile("kernel/seccomp.c"):
    sec_src = read_file("kernel/seccomp.c")
    if "ksu_compat419_seccomp_filter_release" not in sec_src:
        sec_shim = """
/* ksu_compat419_seccomp_filter_release: Linux < 5.11 uses put_seccomp_filter */
void seccomp_filter_release(struct task_struct *tsk);
void seccomp_filter_release(struct task_struct *tsk)
{
	if (!tsk)
		return;
	put_seccomp_filter(tsk);
#ifdef CONFIG_SECCOMP_FILTER
	tsk->seccomp.filter = NULL;
#endif
}
"""
        write_file("kernel/seccomp.c", sec_src.rstrip() + "\n" + sec_shim)
        print("  [+] Backported seccomp_filter_release() into kernel/seccomp.c (4.19)")

# 9d. Fallback symbols for fs/read_write.c KSU hook when CONFIG_KSU_SUSFS=n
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
	return 0;
}
#endif
"""
        init_src = init_src.rstrip() + "\n" + nosusfs_stub
        write_file(init_path, init_src)
        print("  [+] Added !CONFIG_KSU_SUSFS fallback for fs/read_write.c -> drivers/kernelsu/core/init.c")

# 9e. SUSFS Inline preinit hook-site compat in fs/exec.c (4.19)
exec_path = "fs/exec.c"
if os.path.isfile(exec_path):
    ex_src = read_file(exec_path)
    need_preinit_file = "ksu_setup_preinit_file" not in ex_src
    need_post_exec = "ksu_preinit_handle_post_execveat" not in ex_src
    if (need_preinit_file or need_post_exec) and "ksu_compat419_exec_hooks" not in ex_src:
        preinit_hook_code = """
/* v15 4.19 compat: provide SUSFS Inline preinit hook sites in fs/exec.c */
#if defined(CONFIG_KSU) && defined(CONFIG_KSU_SUSFS) && defined(CONFIG_KSU_HOOK_SUSFS_INLINE)
#include <linux/fs.h>
struct filename;
extern void ksu_setup_preinit_file(struct file *file);
extern int ksu_preinit_handle_post_execveat(int fd, struct filename *filename,
						   const char __user *const __user *argv,
						   const char __user *const __user *envp,
						   int flags);
static void __maybe_unused ksu_compat419_exec_hooks(int fd, struct filename *filename,
							      struct file *file,
							      const char __user *const __user *argv,
							      const char __user *const __user *envp,
							      int flags)
{
	if (file)
		ksu_setup_preinit_file(file);
	if (filename)
		(void)ksu_preinit_handle_post_execveat(fd, filename, argv, envp, flags);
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

# 10. Full Linux 4.19 SELinux Port (selinux/sepolicy.h, selinux/sepolicy.c,
#     selinux/rules.c, feature/selinux_hide.c)
has_selinux_policy_struct = header_contains(
    ["security/selinux/include/security.h", "security/selinux/ss/services.h"],
    r"\bstruct\s+selinux_policy\b",
)

if not has_selinux_policy_struct:
    print("  [*] Linux 4.19 SELinux architecture detected (no struct selinux_policy); writing native 4.19 SELinux layer...")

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

// Operation on types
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

// Access vector rules
bool ksu_allow(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm);
bool ksu_deny(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm);
bool ksu_auditallow(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm);
bool ksu_dontaudit(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *perm);

// Extended permissions access vector rules
bool ksu_allowxperm(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *range);
bool ksu_auditallowxperm(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *range);
bool ksu_dontauditxperm(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *range);

// Type rules
bool ksu_type_transition(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *def,
                         const char *obj);
bool ksu_type_change(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *def);
bool ksu_type_member(struct policydb *db, const char *src, const char *tgt, const char *cls, const char *def);

// File system labeling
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
#include "klog.h" // IWYU pragma: keep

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
        if (src == NULL)
            return false;
    }

    if (t) {
        tgt = symtab_search(&db->p_types, t);
        if (tgt == NULL)
            return false;
    }

    if (c) {
        cls = symtab_search(&db->p_classes, c);
        if (cls == NULL)
            return false;
    }

    if (p) {
        if (c == NULL)
            return false;
        perm = symtab_search(&cls->permissions, p);
        if (perm == NULL && cls->comdatum != NULL)
            perm = symtab_search(&cls->comdatum->permissions, p);
        if (perm == NULL)
            return false;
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
                if (type->attribute)
                    success &= add_rule_raw(db, type, tgt, cls, perm, effect, invert);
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
                if (type->attribute)
                    success &= add_rule_raw(db, src, type, cls, perm, effect, invert);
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
            if (type->attribute)
                add_xperm_rule_raw(db, type, tgt, cls, low, high, effect, invert);
        };
    } else if (tgt == NULL) {
        struct hashtab_node *node;
        ksu_hashtab_for_each(db->p_types.table, node)
        {
            struct type_datum *type = (struct type_datum *)(node->datum);
            if (type->attribute)
                add_xperm_rule_raw(db, src, type, cls, low, high, effect, invert);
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
        if (!node)
            return;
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
        if (src == NULL)
            return false;
    }

    if (t) {
        tgt = symtab_search(&db->p_types, t);
        if (tgt == NULL)
            return false;
    }

    if (c) {
        cls = symtab_search(&db->p_classes, c);
        if (cls == NULL)
            return false;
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
    if (src == NULL)
        return false;
    tgt = symtab_search(&db->p_types, t);
    if (tgt == NULL)
        return false;
    cls = symtab_search(&db->p_classes, c);
    if (cls == NULL)
        return false;
    def = symtab_search(&db->p_types, d);
    if (def == NULL)
        return false;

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
    if (src == NULL)
        return false;
    tgt = symtab_search(&db->p_types, t);
    if (tgt == NULL)
        return false;
    cls = symtab_search(&db->p_classes, c);
    if (cls == NULL)
        return false;
    def = symtab_search(&db->p_types, d);
    if (def == NULL)
        return false;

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

    if (type)
        return true;

    old_nprim = db->p_types.nprim;
    value = old_nprim + 1;
    type = (struct type_datum *)kzalloc(sizeof(struct type_datum), GFP_KERNEL);
    if (!type)
        return false;

    type->primary = 1;
    type->value = value;
    type->attribute = attr;

    key = kstrdup(type_name, GFP_KERNEL);
    if (!key) {
        kfree(type);
        return false;
    }

    new_type_attr_map_array =
        ksu_flex_array_clone_grow(db->type_attr_map_array, sizeof(struct ebitmap), old_nprim, value);
    if (!new_type_attr_map_array) {
        kfree(key);
        kfree(type);
        return false;
    }

    new_type_val_to_struct_array =
        ksu_flex_array_clone_grow(db->type_val_to_struct_array, sizeof(struct type_datum *), old_nprim, value);
    if (!new_type_val_to_struct_array) {
        flex_array_free(new_type_attr_map_array);
        kfree(key);
        kfree(type);
        return false;
    }

    new_val_to_name_types =
        ksu_flex_array_clone_grow(db->sym_val_to_name[SYM_TYPES], sizeof(char *), old_nprim, value);
    if (!new_val_to_name_types) {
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
            ebitmap_set_bit(&db->permissive_map, type->value, permissive);
        };
    } else {
        type = (struct type_datum *)symtab_search(&db->p_types, type_name);
        if (type == NULL)
            return false;
        if (ebitmap_set_bit(&db->permissive_map, type->value, permissive))
            return false;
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

    if (type_d == NULL || type_d->attribute)
        return false;

    attr_d = symtab_search(&db->p_types, attr);
    if (attr_d == NULL || !attr_d->attribute)
        return false;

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
    if (obj)
        return add_filename_trans(db, src, tgt, cls, def, obj);
    else
        return add_type_rule(db, src, tgt, cls, def, AVTAB_TRANSITION);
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
#include "klog.h" // IWYU pragma: keep
#include "selinux.h"
#include "sepolicy.h"
#include "ss/services.h"
#include "linux/lsm_audit.h" // IWYU pragma: keep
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

    if (!ss)
        return;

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
        return success ? 0 : -EINVAL;

    case KSU_SEPOLICY_CMD_TYPE_STATE:
        ret = sepol_require_not_all(args[0], "type");
        if (ret < 0)
            return ret;

        if (header->subcmd == KSU_SEPOLICY_SUBCMD_TYPE_STATE_PERMISSIVE)
            success = ksu_permissive(db, args[0]);
        else if (header->subcmd == KSU_SEPOLICY_SUBCMD_TYPE_STATE_ENFORCE)
            success = ksu_enforce(db, args[0]);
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
        return success ? 0 : -EINVAL;

    case KSU_SEPOLICY_CMD_ATTR:
        ret = sepol_require_not_all(args[0], "attribute");
        if (ret < 0)
            return ret;
        return ksu_attribute(db, args[0]) ? 0 : -EINVAL;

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

        return ksu_genfscon(db, args[0], args[1], args[2]) ? 0 : -EINVAL;

    default:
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
        if (ret < 0)
            goto out_unlock;

        expected_argc = sepol_expected_argc(header.cmd);
        if (expected_argc < 0 || expected_argc > KSU_SEPOLICY_MAX_ARGS) {
            ret = -EINVAL;
            goto out_unlock;
        }

        for (arg_index = 0; arg_index < (u32)expected_argc; arg_index++) {
            ret = sepol_read_string(&cursor, &args[arg_index]);
            if (ret < 0)
                goto out_unlock;
        }

        ret = apply_one_sepolicy_cmd(db, &header, args);
        if (ret == 0)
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
#include "klog.h" // IWYU pragma: keep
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

print("  [+] v15 4.19 complete compatibility shims verified.")
PYEOF
    touch "$MARKER"
}

inject_nomount() {
    if [ "${ENABLE_NOMOUNT}" != "1" ] && [ "${ENABLE_NOMOUNT}" != "true" ]; then
        return 0
    fi
    if [ ! -f "fs/nomount/Kconfig" ]; then
        rm -rf fs/nomount nomount
        curl -LSs "${NOMOUNT_SETUP_URL}" | bash -s -- "${NOMOUNT_REF}"
    fi
    if ! grep -q '^CONFIG_NOMOUNT=y' "arch/arm64/configs/${DEFCONFIG}"; then
        echo 'CONFIG_NOMOUNT=y' >> "arch/arm64/configs/${DEFCONFIG}"
    fi
}

inject_finasu() {
    if ! find_ksu_kconfig; then
        rm -rf KernelSU FinaSU drivers/kernelsu
        curl -LSs "${FINASU_SETUP_URL}" | bash -s -- "${FINASU_REF}"
        find_ksu_kconfig || { echo "❌ [ERROR] FinaSU Kconfig not found!"; exit 1; }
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
}

if [ -f "kona-v2-gpu.dtsi" ]; then
    cp -f kona-v2-gpu.dtsi arch/arm64/boot/dts/vendor/qcom/kona-v2-gpu.dtsi
fi

cat > arch/arm64/boot/dts/vendor/qcom/kona-v2.1-gpu.dtsi << 'EOF'
&msm_gpu {
	qcom,chipid = <0x06050002>;
};
EOF

if [ -f "cpufreq_extreme_plus.c" ]; then
    cp -f cpufreq_extreme_plus.c kernel/sched/cpufreq_extreme_plus.c
fi

if ! grep -q "cpufreq_extreme_plus.o" kernel/sched/Makefile; then
    echo 'obj-$(CONFIG_CPU_FREQ_GOV_EXTREME_PLUS) += cpufreq_extreme_plus.o' >> kernel/sched/Makefile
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
\t  Use the "perf" CPUFreq governor by default.
"""

gov_def = """config CPU_FREQ_GOV_EXTREME_PLUS
\tbool "\x27perf\x27 cpufreq policy governor"
\tdepends on CPU_FREQ && SMP
\tselect CPU_FREQ_GOV_SCHEDUTIL
\tselect CPU_FREQ_GOV_ATTR_SET
\tselect IRQ_WORK
\thelp
\t  Stock schedutil algorithm with a profile ceiling layer.
"""

if "CPU_FREQ_GOV_EXTREME_PLUS" not in text:
    text = text.replace("config CPU_FREQ_DEFAULT_GOV_SCHEDUTIL", gov_choice + "\nconfig CPU_FREQ_DEFAULT_GOV_SCHEDUTIL")
    text = text.replace("config CPU_FREQ_GOV_SCHEDUTIL", gov_def + "\nconfig CPU_FREQ_GOV_SCHEDUTIL")
    with open(path_kconfig, "w") as f:
        f.write(text)
'

HAS_ZRAM_ZSTD_PATCH=0
if [ -f "apply-zram-zstd.py" ]; then
    python3 apply-zram-zstd.py
    HAS_ZRAM_ZSTD_PATCH=1
fi

[ -f "apply-cpu-cap.py" ] && python3 apply-cpu-cap.py 3187200
[ -f "apply-fastcharge-bypass.py" ] && python3 apply-fastcharge-bypass.py
[ -f "apply-bootloader-spoof.py" ] && (python3 apply-bootloader-spoof.py . || true)
[ -f "apply-eas-tuning.py" ] && (python3 apply-eas-tuning.py arch/arm64/boot/dts/vendor/qcom/kona.dtsi || true)
[ -f "apply-vmscan-critical.py" ] && (python3 apply-vmscan-critical.py mm/vmscan.c || true)
[ -f "apply-millet-compat.py" ] && (python3 apply-millet-compat.py . || true)

rm -rf anykernel_template
if ! git clone --depth=1 https://github.com/re-noroi/anykernel3-test -b munch anykernel_template; then
    git clone --depth=1 https://github.com/osm0sis/AnyKernel3 -b master anykernel_template
fi
rm -rf anykernel_template/.git
find anykernel_template -type f -name "*.dreamless" -delete
rm -f anykernel_template/*.dreamless anykernel_template/*.img anykernel_template/*dtb*

patch_aosp_dt2w_focaltech() {
    local ts_dir="drivers/input/touchscreen/focaltech_3658u"
    [ -d "$ts_dir" ] || return 0

    echo "[*] v14 Patching FocalTech 3658u DT2W so toggle OFF actually disables DT2W on AOSP..."
    python3 - << 'PYEOF'
import os, re

ts_dir = os.path.realpath("drivers/input/touchscreen/focaltech_3658u")

cfg_h = os.path.join(ts_dir, "focaltech_config.h")
if os.path.isfile(cfg_h):
    s = open(cfg_h, "r", encoding="utf-8", errors="ignore").read()
    s2 = re.sub(r"(#define\s+FTS_GESTURE_EN\s+)0\b", r"\g<1>1", s)
    if s2 != s:
        open(cfg_h, "w", encoding="utf-8").write(s2)

gest_c = os.path.join(ts_dir, "focaltech_gesture.c")
if os.path.isfile(gest_c):
    s = open(gest_c, "r", encoding="utf-8", errors="ignore").read()
    orig = s

    def patch_store(m):
        head, body, tail = m.group(1), m.group(2), m.group(3)
        if "v14_dt2w_toggle_fix" in body:
            return head + body + tail
        body = re.sub(
            r"ts_data->gesture_mode\s*=\s*ENABLE\s*;",
            "/* v14_dt2w_toggle_fix */\n\t\tts_data->gesture_mode = ENABLE;\n\t\tts_data->gesture_status |= 0x01;",
            body,
        )
        body = re.sub(
            r"ts_data->gesture_mode\s*=\s*DISABLE\s*;",
            "/* v14_dt2w_toggle_fix */\n\t\tts_data->gesture_mode = DISABLE;\n\t\tts_data->gesture_status &= ~0x01;",
            body,
        )
        return head + body + tail

    s = re.sub(
        r"(static\s+ssize_t\s+fts_gesture_mode_store\s*\([^)]*\)\s*\{)(.*?)(\n\})",
        patch_store,
        s,
        flags=re.DOTALL,
    )

    def patch_ioctl(m):
        blk = m.group(0)
        if "v14_ioctl_toggle_fix" in blk:
            return blk
        return re.sub(
            r"(ts_data->gesture_status\s*=\s*[^;]+;)",
            r"\1\n\t\t/* v14_ioctl_toggle_fix */\n\t\tts_data->gesture_mode = (ts_data->gesture_status & 0x01) ? ENABLE : DISABLE;",
            blk,
        )

    s = re.sub(
        r"case\s+(?:Touch_Doubletap_Mode|14)\s*:.*?break\s*;",
        patch_ioctl,
        s,
        flags=re.DOTALL,
    )

    def patch_gesture_suspend(m):
        head, body, tail = m.group(1), m.group(2), m.group(3)
        if "v14_check_mode_before_suspend" in body:
            return head + body + tail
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
            "\tif (!ts_data->gesture_mode || !(ts_data->gesture_status & 0x01)) {\n"
            "\t\tFTS_DEBUG(\"DT2W disabled by toggle, skip gesture suspend\");\n"
            "\t\treturn 0;\n"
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
        print("  [+] v14 patched focaltech_gesture.c: toggle OFF actually clears gesture_mode & skips suspend")

core_c = os.path.join(ts_dir, "focaltech_core.c")
if os.path.isfile(core_c):
    s = open(core_c, "r", encoding="utf-8", errors="ignore").read()
    orig = s
    s = re.sub(
        r"if\s*\(\s*ts_data->gesture_mode(?:\s*&&\s*!ts_data->poweroff_on_sleep)?\s*\)",
        "if (ts_data->gesture_mode == ENABLE)",
        s,
    )
    if s != orig:
        open(core_c, "w", encoding="utf-8").write(s)
        print("  [+] v14 patched focaltech_core.c: suspend checks gesture_mode == ENABLE")
PYEOF
}

build_target_os() {
    local OS="$1"
    local ROOT_TYPE="${2:-0}"
    local OS_UPPER=$(echo "$OS" | tr '[:lower:]' '[:upper:]')
    local ENABLE_KSU=0
    local ENABLE_SUSFS=0
    local ROOT_BANNER="Pure Clean Base (No Root)"
    local ZIP_SUFFIX="v15_NoRoot"

    if [ "$ROOT_TYPE" == "1" ] || [ "$ROOT_TYPE" == "ksu_susfs" ]; then
        ENABLE_KSU=1
        ENABLE_SUSFS=1
        ROOT_BANNER="FinaSU + SuSFS ${SUSFS_VER}"
        ZIP_SUFFIX="v15_FinaSU_SuSFS_${SUSFS_VER}"
    elif [ "$ROOT_TYPE" == "2" ] || [ "$ROOT_TYPE" == "ksu_no_susfs" ]; then
        ENABLE_KSU=1
        ENABLE_SUSFS=0
        ROOT_BANNER="FinaSU (Clean / No SuSFS)"
        ZIP_SUFFIX="v15_FinaSU_NoSuSFS"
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
        KSU_PRESET_MANAGER_MASK="${KSU_PRESET_MANAGER_MASK}"
    )

    if [ "$ENABLE_KSU" -eq 1 ] && [ -n "${FINASU_CERT_HASH}" ]; then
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

    rm -rf "${OUT_DIR}"
    mkdir -p "${OUT_DIR}"
    make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" "${DEFCONFIG}"

    scripts/config --file "${OUT_DIR}/.config" -e BBG
    if [ "${ENABLE_NOMOUNT}" = "1" ] || [ "${ENABLE_NOMOUNT}" = "true" ]; then
        [ -f "fs/nomount/Kconfig" ] && scripts/config --file "${OUT_DIR}/.config" -e NOMOUNT
    else
        scripts/config --file "${OUT_DIR}/.config" -d NOMOUNT 2>/dev/null || true
    fi

    if [ "$ENABLE_KSU" -eq 1 ]; then
        find_ksu_kconfig || true
        patch_finasu_419_compat
        patch_finasu_multi_manager

        scripts/config --file "${OUT_DIR}/.config" \
            -e KSU -e KPROBES -e HAVE_KPROBES -e KPROBE_EVENTS \
            -e KALLSYMS -e KALLSYMS_ALL -e OVERLAY_FS -e THREAD_INFO_IN_TASK \
            -e KSU_MULTI_MANAGER_SUPPORT

        for mgr_sym in KSU_MULTI_MANAGER_SUPPORT KSU_DYNAMIC_MANAGER KSU_DYNAMIC_MANAGER_SUPPORT; do
            cfg_enable_if_exists "${OUT_DIR}/.config" "$mgr_sym"
        done

        if [ "$ENABLE_SUSFS" -eq 1 ]; then
            cfg_enable_if_exists "${OUT_DIR}/.config" "KSU_SUSFS"
            for sus_sym in \
                KSU_SUSFS_SUS_PATH KSU_SUSFS_SUS_MOUNT KSU_SUSFS_AUTO_ADD_SUS_KSU_DEFAULT_MOUNT \
                KSU_SUSFS_AUTO_ADD_SUS_BIND_MOUNT KSU_SUSFS_SUS_KSTAT KSU_SUSFS_TRY_UMOUNT \
                KSU_SUSFS_AUTO_ADD_TRY_UMOUNT_FOR_BIND_MOUNT KSU_SUSFS_SPOOF_UNAME \
                KSU_SUSFS_ENABLE_LOG KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
                KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG KSU_SUSFS_OPEN_REDIRECT KSU_SUSFS_SUS_MAP; do
                cfg_enable_if_exists "${OUT_DIR}/.config" "$sus_sym"
            done
        else
            cfg_disable_if_exists "${OUT_DIR}/.config" "KSU_SUSFS"
        fi
    else
        scripts/config --file "${OUT_DIR}/.config" \
            -d KSU -d KSU_SUSFS -d KSU_MULTI_MANAGER_SUPPORT
        sed -i '/CONFIG_KSU/d' "${OUT_DIR}/.config" 2>/dev/null || true
    fi

    local ZIP_BASE
    if [ "$OS" == "hyperos" ]; then
        ZIP_BASE="BMW_Perf_HyperOS"
        scripts/config --file "${OUT_DIR}/.config" \
            --set-str STATIC_USERMODEHELPER_PATH /system/bin/micd \
            -e XIAOMI_MIUI -d LTO_CLANG -e LTO_NONE -d SHADOW_CALL_STACK
    else
        ZIP_BASE="BMW_Perf_AOSP"
        patch_aosp_dt2w_focaltech
        scripts/config --file "${OUT_DIR}/.config" \
            --set-str STATIC_USERMODEHELPER_PATH "" \
            -d XIAOMI_MIUI -e OVERLAY_FS -e INPUT_TOUCHSCREEN \
            -e TOUCHSCREEN_XIAOMI_TOUCHFEATURE -e TOUCHSCREEN_COMMON \
            -d LTO_CLANG -e LTO_NONE -d SHADOW_CALL_STACK
    fi

    scripts/config --file "${OUT_DIR}/.config" --set-str LOCALVERSION "" -d LOCALVERSION_AUTO
    rm -f "${OUT_DIR}/include/config/kernel.release"
    make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" olddefconfig
    if [ "$ENABLE_KSU" -eq 1 ]; then
        echo "[*] Generating SELinux flask.h/av_permissions.h & compiling drivers/kernelsu/ (-k) first..."
        make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" prepare scripts
        make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" security/selinux/avc.o fs/exec.o fs/namespace.o fs/read_write.o kernel/seccomp.o
        make -j"${TOTAL_CORES}" -k "${MAKE_OPTS[@]}" drivers/kernelsu/
        echo "✅ [SUCCESS] drivers/kernelsu/ compiled cleanly!"
    fi
    make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" dtbs dtbo.img dtb Image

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
    echo "[+] Built: ${ZIP_NAME} (${ROOT_BANNER})"
}

if [ "$ROOT_MODE" == "noroot" ]; then
    sed -i '/CONFIG_KSU/d' "arch/arm64/configs/${DEFCONFIG}" 2>/dev/null || true
    inject_nomount
    [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ] && build_target_os "hyperos" 0
    [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ] && build_target_os "aosp" 0
elif [ "$ROOT_MODE" == "ksu_no_susfs" ]; then
    inject_finasu
    inject_nomount
    [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ] && build_target_os "hyperos" 2
    [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ] && build_target_os "aosp" 2
elif [ "$ROOT_MODE" == "ksu_susfs" ]; then
    inject_finasu
    inject_nomount
    [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ] && build_target_os "hyperos" 1
    [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ] && build_target_os "aosp" 1
elif [ "$ROOT_MODE" == "both" ]; then
    sed -i '/CONFIG_KSU/d' "arch/arm64/configs/${DEFCONFIG}" 2>/dev/null || true
    inject_nomount
    [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ] && build_target_os "hyperos" 0
    [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ] && build_target_os "aosp" 0
    inject_finasu
    inject_nomount
    [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ] && build_target_os "hyperos" 1
    [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ] && build_target_os "aosp" 1
elif [ "$ROOT_MODE" == "all" ]; then
    sed -i '/CONFIG_KSU/d' "arch/arm64/configs/${DEFCONFIG}" 2>/dev/null || true
    inject_nomount
    [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ] && build_target_os "hyperos" 0
    [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ] && build_target_os "aosp" 0
    inject_finasu
    inject_nomount
    [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ] && build_target_os "hyperos" 2
    [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ] && build_target_os "aosp" 2
    [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ] && build_target_os "hyperos" 1
    [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ] && build_target_os "aosp" 1
fi

echo "🎉 ALL v15 BUILDS COMPLETED SUCCESSFULLY!"
exit 0
