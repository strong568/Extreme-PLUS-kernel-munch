#!/bin/bash
# ==============================================================================
# BMW Perf Kernel Build Script v14 (FinaSU Support Fix + AOSP DT2W Toggle Fix + NoMount)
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
echo "🚀 BMW Perf Build Engine v14 (FinaSU Fix + AOSP DT2W Toggle Fix + NoMount)"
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

    local MARKER="${KSU_DIR}/.compat419_patched"
    [ -f "$MARKER" ] && return 0

    echo "[*] Running FinaSU Linux 4.19 compatibility patcher (v14)..."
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

has_import_ns = header_contains(glob.glob("include/linux/module*.h"), r"\bMODULE_IMPORT_NS\b")
if not has_import_ns:
    for fp in iter_ksu_files((".c", ".h")):
        s = read_file(fp)
        if "MODULE_IMPORT_NS" in s and "/* v14_419_module_import_ns */" not in s:
            s = re.sub(r"^\s*MODULE_IMPORT_NS\s*\([^)]*\)\s*;?\s*$", "/* MODULE_IMPORT_NS removed for 4.19 */", s, flags=re.MULTILINE)
            macro = "/* v14_419_module_import_ns */\n#ifdef MODULE_IMPORT_NS\n#undef MODULE_IMPORT_NS\n#endif\n#define MODULE_IMPORT_NS(ns) do {} while (0)\n"
            s = macro + s
            write_file(fp, s)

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


# ------------------------------------------------------------------
# Guard seccomp_cache.c when SECCOMP_ARCH_NATIVE_NR is absent (< 5.11)
# ------------------------------------------------------------------
sc_path = os.path.join(KSU_DIR, "infra", "seccomp_cache.c")
has_seccomp_cache = header_contains(
    ["include/linux/seccomp.h", "arch/arm64/include/asm/seccomp.h", "arch/arm/include/asm/seccomp.h"],
    r"\bSECCOMP_ARCH_NATIVE_NR\b",
)
if os.path.isfile(sc_path) and not has_seccomp_cache:
    sc_src = read_file(sc_path)
    if "/* v14_419_seccomp_cache_stub */" not in sc_src:
        sc_hdr = os.path.join(KSU_DIR, "infra", "seccomp_cache.h")
        proto_src = read_file(sc_hdr) if os.path.isfile(sc_hdr) else sc_src
        protos = re.findall(
            r"^\s*(?:extern\s+)?(void|int|bool|long|ssize_t)\s+(ksu_[A-Za-z0-9_]+)\s*\(([^)]*)\)",
            proto_src,
            re.MULTILINE,
        )
        seen = set()
        stubs = [
            "/* v14_419_seccomp_cache_stub: no SECCOMP_ARCH_NATIVE_NR on Linux < 5.11 */",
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


# ------------------------------------------------------------------
# Adapt fsnotify_ops.handle_inode_event -> handle_event (< 5.9)
# ------------------------------------------------------------------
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
/* v14 4.19 compat: fsnotify_ops uses handle_event instead of handle_inode_event */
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

# ------------------------------------------------------------------
# Guard seccomp.filter_count (< 5.9)
# ------------------------------------------------------------------
if not header_contains(["include/linux/seccomp.h"], r"\bfilter_count\b"):
    for fp in iter_ksu_files((".c",)):
        s = read_file(fp)
        if "seccomp.filter_count" in s and "/* v14 4.19 compat: no seccomp.filter_count */" not in s:
            s = re.sub(
                r"(^[ \t]*[^\n]*seccomp\.filter_count[^\n]*$)",
                r"#if 0 /* v14 4.19 compat: no seccomp.filter_count */\n\1\n#endif",
                s,
                flags=re.MULTILINE,
            )
            write_file(fp, s)
            print(f"  [+] Guarded seccomp.filter_count for 4.19 -> {os.path.relpath(fp)}")

# ------------------------------------------------------------------
# Backport path_umount() into fs/namespace.c (< 5.9)
# ------------------------------------------------------------------
if not header_contains(["fs/namespace.c"], r"\bint\s+path_umount\s*\(") and os.path.isfile("fs/namespace.c"):
    ns_src = read_file("fs/namespace.c")
    if "ksu_can_umount" not in ns_src:
        umount_backport = """
/* v14 4.19 compat: backport path_umount() */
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

# ------------------------------------------------------------------
# Backport seccomp_filter_release() into kernel/seccomp.c (< 5.11)
# ------------------------------------------------------------------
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

print("  [+] v14 4.19 compatibility shims verified.")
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
    local ZIP_SUFFIX="v14_NoRoot"

    if [ "$ROOT_TYPE" == "1" ] || [ "$ROOT_TYPE" == "ksu_susfs" ]; then
        ENABLE_KSU=1
        ENABLE_SUSFS=1
        ROOT_BANNER="FinaSU + SuSFS ${SUSFS_VER}"
        ZIP_SUFFIX="v14_FinaSU_SuSFS_${SUSFS_VER}"
    elif [ "$ROOT_TYPE" == "2" ] || [ "$ROOT_TYPE" == "ksu_no_susfs" ]; then
        ENABLE_KSU=1
        ENABLE_SUSFS=0
        ROOT_BANNER="FinaSU (Clean / No SuSFS)"
        ZIP_SUFFIX="v14_FinaSU_NoSuSFS"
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
        echo "[*] Pre-sweep compiling drivers/kernelsu/ (-k) to catch remaining 4.19 errors early..."
        make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" prepare scripts
        make -j"${TOTAL_CORES}" -k "${MAKE_OPTS[@]}" drivers/kernelsu/ || true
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

echo "🎉 ALL v14 BUILDS COMPLETED SUCCESSFULLY!"
exit 0
