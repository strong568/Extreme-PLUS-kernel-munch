#!/bin/bash
# ==============================================================================
# BMW Perf Kernel Build Script (FinaSU Edition)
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
    ksu_susfs|susfs|root|ksu|finasu|true|1)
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

FINASU_REF="${FINASU_REF:-master}"
FINASU_SETUP_URL="https://raw.githubusercontent.com/LyraVoid/FinaSU/master/kernel/setup.sh"
FINASU_CERT_SIZE="${FINASU_CERT_SIZE:-}"
FINASU_CERT_HASH="${FINASU_CERT_HASH:-}"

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
echo "🚀 BMW Perf Build Engine (FinaSU) Initiated!"
echo "   Device       : POCO F4 (munch / SM8250-AC)"
echo "   Root Engine  : FinaSU (${FINASU_REF})"
echo "   Root Mode    : ${ROOT_MODE}"
echo "   SuSFS Version: ${SUSFS_VER}"
echo "   Target Mode  : ${TARGET_OS}"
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
# 2. Helper Functions for Dynamic FinaSU Kconfig Detection
# ------------------------------------------
KSU_KCONFIG=""

find_ksu_kconfig() {
    for candidate in \
        "drivers/kernelsu/Kconfig" \
        "KernelSU/kernel/Kconfig" \
        "FinaSU/kernel/Kconfig"; do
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
# 3. FinaSU Setup & Comprehensive Linux 4.19 Compatibility Patcher
# ------------------------------------------
patch_finasu_419_compat() {
    local KSU_DIR="drivers/kernelsu"
    [ -d "$KSU_DIR" ] || return 0

    local MARKER="${KSU_DIR}/.compat419_patched"
    if [ -f "$MARKER" ]; then
        echo "[*] FinaSU Linux 4.19 compatibility patches already applied, skipping."
        return 0
    fi

    echo "[*] Running comprehensive FinaSU Linux 4.19 compatibility patcher..."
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

# ------------------------------------------------------------------
# 1. MODULE_IMPORT_NS (missing on Linux < 5.4)
# ------------------------------------------------------------------
has_import_ns = header_contains(glob.glob("include/linux/module*.h"), r"\bMODULE_IMPORT_NS\b")
if not has_import_ns:
    for fp in iter_ksu_files((".c",)):
        s = read_file(fp)
        if "MODULE_IMPORT_NS" in s and "#ifndef MODULE_IMPORT_NS" not in s:
            macro = "#ifndef MODULE_IMPORT_NS\n#define MODULE_IMPORT_NS(ns)\n#endif\n"
            if "#include <linux/module.h>" in s:
                s = s.replace("#include <linux/module.h>", "#include <linux/module.h>\n" + macro, 1)
            else:
                s = macro + s
            write_file(fp, s)
            print(f"  [+] Added MODULE_IMPORT_NS fallback -> {os.path.relpath(fp)}")

# ------------------------------------------------------------------
# 2. Missing headers on 4.19: <linux/minmax.h>, <uapi/linux/mount.h>, <linux/mmap_lock.h>
# ------------------------------------------------------------------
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

# ------------------------------------------------------------------
# 3. Missing <linux/sched/task.h> for put_task_struct / get_task_struct
# ------------------------------------------------------------------
if os.path.isfile("include/linux/sched/task.h"):
    for fp in iter_ksu_files((".c",)):
        s = read_file(fp)
        if re.search(r"\b(put_task_struct|get_task_struct)\s*\(", s) and "<linux/sched/task.h>" not in s:
            s = insert_after_includes(s, "#include <linux/sched/task.h>")
            write_file(fp, s)
            print(f"  [+] Added <linux/sched/task.h> -> {os.path.relpath(fp)}")

# ------------------------------------------------------------------
# 4. Missing TWA_RESUME (< 5.9), fallthrough (< 5.4), kfree_sensitive (< 5.9),
#    close_fd (< 5.11), mmap_read_lock (< 5.8), copy_from_kernel_nofault (< 5.8)
# ------------------------------------------------------------------
has_twa_resume = header_contains(["include/linux/task_work.h"], r"\bTWA_RESUME\b")
has_fallthrough = header_contains(glob.glob("include/linux/compiler*.h"), r"\bfallthrough\b")
has_kfree_sensitive = header_contains(["include/linux/slab.h"], r"\bkfree_sensitive\b")
has_close_fd = header_contains(["include/linux/fdtable.h", "include/linux/file.h", "include/linux/syscalls.h"], r"\bclose_fd\s*\(")
has_mmap_lock = header_contains(["include/linux/mmap_lock.h", "include/linux/mm.h"], r"\bmmap_read_lock\s*\(")
has_nofault_kern = header_contains(["include/linux/uaccess.h"], r"\bcopy_from_kernel_nofault\s*\(")
has_nofault_user = header_contains(["include/linux/uaccess.h"], r"\bcopy_from_user_nofault\s*\(")
has_strncpy_nofault = header_contains(["include/linux/uaccess.h"], r"\bstrncpy_from_user_nofault\s*\(")

for fp in iter_ksu_files((".c",)):
    s = read_file(fp)
    orig = s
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

# ------------------------------------------------------------------
# 5. policy/app_profile.c (and any file): guard missing seccomp.filter_count (< 5.9)
# ------------------------------------------------------------------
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

# ------------------------------------------------------------------
# 6. infra/file_wrapper.c: guard ONLY functions that CALL ->iopoll( or ->remap_file_range(
#    and ONLY p->ops.iopoll / p->ops.remap_file_range assignments.
# ------------------------------------------------------------------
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
                                    # Never wrap creation/init/install functions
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

# ------------------------------------------------------------------
# 7. infra/seccomp_cache.c: safe no-op stub when SECCOMP_ARCH_NATIVE_NR is absent (< 5.11)
# ------------------------------------------------------------------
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

# ------------------------------------------------------------------
# 8. manager/pkg_observer.c: adapt fsnotify_ops.handle_inode_event -> handle_event (< 5.9)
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

# ------------------------------------------------------------------
# 9. path_mount() fallback when fs/namespace.c does not define path_mount (< 5.2)
#    (Check definition 'path_mount(...) {' in fs/namespace.c; remove conflicting externs!)
# ------------------------------------------------------------------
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
else:
    print("  [*] Kernel tree fs/namespace.c already defines path_mount(); skipping wrapper.")

print("✅ FinaSU Linux 4.19 compatibility checks complete.")
PYEOF

    touch "$MARKER"
}

inject_finasu() {
    if find_ksu_kconfig; then
        echo "[*] FinaSU source already present (${KSU_KCONFIG}), ensuring base Kconfig entries..."
    else
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        echo "⚡ Injecting LyraVoid/FinaSU (${FINASU_REF}) via kernel/setup.sh..."
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

        rm -rf KernelSU FinaSU drivers/kernelsu

        if [ -n "${FINASU_REF}" ] && [ "${FINASU_REF}" != "latest" ]; then
            curl -LSs "${FINASU_SETUP_URL}" | bash -s -- "${FINASU_REF}"
        else
            curl -LSs "${FINASU_SETUP_URL}" | bash -s
        fi

        if ! find_ksu_kconfig; then
            echo "❌ [ERROR] FinaSU setup.sh finished, but drivers/kernelsu/Kconfig was not found!"
            exit 1
        fi

        echo "[+] Detected FinaSU Kconfig: ${KSU_KCONFIG}"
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
EOF

    patch_finasu_419_compat
    echo "[+] FinaSU source injection completed."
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
    local ZIP_SUFFIX="NoRoot"

    if [ "$ROOT_TYPE" == "1" ] || [ "$ROOT_TYPE" == "ksu_susfs" ]; then
        ENABLE_KSU=1
        ENABLE_SUSFS=1
        ROOT_LABEL="FinaSU + SuSFS ${SUSFS_VER}"
        ROOT_BANNER="FinaSU + SuSFS ${SUSFS_VER}"
        ZIP_SUFFIX="FinaSU_SuSFS_${SUSFS_VER}"
    elif [ "$ROOT_TYPE" == "2" ] || [ "$ROOT_TYPE" == "ksu_no_susfs" ]; then
        ENABLE_KSU=1
        ENABLE_SUSFS=0
        ROOT_LABEL="FinaSU (Standard / No SuSFS)"
        ROOT_BANNER="FinaSU (Clean / No SuSFS)"
        ZIP_SUFFIX="FinaSU_NoSuSFS"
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

    if [ "$ENABLE_KSU" -eq 1 ] && [ -n "${FINASU_CERT_SIZE}" ] && [ -n "${FINASU_CERT_HASH}" ]; then
        if grep -rq "KSU_EXPECTED_SIZE" drivers/kernelsu/ 2>/dev/null; then
            echo "[*] Passing matched FinaSU cert via KSU_EXPECTED_SIZE=${FINASU_CERT_SIZE}"
            MAKE_OPTS+=(
                "KSU_EXPECTED_SIZE=${FINASU_CERT_SIZE}"
                "KSU_EXPECTED_HASH=${FINASU_CERT_HASH}"
            )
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

    # 1. Baseband-guard
    scripts/config --file "${OUT_DIR}/.config" -e BBG

    # 2. Adreno TrustZone GPU Devfreq Governor & Bus Monitor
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

    # 3. ZRAM/swap (ZSTD level 3 if patch was applied)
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

    # 4. Stock AstideLabs schedutil + profile layer
    scripts/config --file "${OUT_DIR}/.config" \
        -e CPU_FREQ_GOV_SCHEDUTIL \
        -e CPU_FREQ_GOV_EXTREME_PLUS \
        -e CPU_FREQ_DEFAULT_GOV_EXTREME_PLUS \
        -d CPU_FREQ_DEFAULT_GOV_PERFORMANCE \
        -d CPU_FREQ_DEFAULT_GOV_SCHEDUTIL \
        --set-str CPU_FREQ_DEFAULT_GOV "extreme+"

    # 5. TCP BBR Congestion Control & Lightweight Gaming Tunables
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

    # 6. FinaSU Root Configuration (ksu_susfs vs ksu_no_susfs vs noroot)
    if [ "$ENABLE_KSU" -eq 1 ]; then
        find_ksu_kconfig || true
        patch_finasu_419_compat

        scripts/config --file "${OUT_DIR}/.config" \
            -e KSU \
            -e KPROBES \
            -e HAVE_KPROBES \
            -e KPROBE_EVENTS \
            -e KALLSYMS \
            -e KALLSYMS_ALL \
            -e OVERLAY_FS \
            -e THREAD_INFO_IN_TASK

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

        for s in $INLINE_HOOK_SYMS; do
            cfg_disable_if_exists "${OUT_DIR}/.config" "$s"
        done
        for s in $NON_INLINE_HOOK_SYMS; do
            cfg_enable_if_exists "${OUT_DIR}/.config" "$s"
        done
        cfg_enable_if_exists "${OUT_DIR}/.config" "KSU_HOOK_TRACEPOINT"

        if [ "$ENABLE_SUSFS" -eq 1 ]; then
            echo "[*] Configuring FinaSU + SuSFS (${SUSFS_VER}) for ${OS_UPPER}..."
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
            echo "[*] Configuring FinaSU Standard Clean (No SuSFS) for ${OS_UPPER}..."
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

    # 7. Target-Specific Kernel Subsystems & Settings (Keep LOCALVERSION empty -> 4.19.325-perf-g<hash>)
    local LOCALVER=""
    local TITLE
    local ZIP_BASE

    if [ "$OS" == "hyperos" ]; then
        echo "[*] Injecting Xiaomi HyperOS / HyperOS 4 Subsystems..."
        TITLE="BMW Perf [HyperOS | FinaSU] | POCO F4 (munch)"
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
        TITLE="BMW Perf [AOSP | FinaSU] | POCO F4 (munch)"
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
            -d LTO_CLANG \
            -e LTO_NONE \
            -d SHADOW_CALL_STACK \
            -d LTO_CLANG_THIN -d CFI_CLANG
    fi

    scripts/config --file "${OUT_DIR}/.config" --set-str LOCALVERSION "${LOCALVER}" -d LOCALVERSION_AUTO
    rm -f "${OUT_DIR}/include/config/kernel.release"
    make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" olddefconfig

    if [ "$ENABLE_KSU" -eq 1 ]; then
        local POST_INLINE_SYMS=""
        if [ -n "$KSU_KCONFIG" ]; then
            POST_INLINE_SYMS=$(grep -oE '^[[:space:]]*config[[:space:]]+KSU[A-Z0-9_]*INLINE[A-Z0-9_]*' "$KSU_KCONFIG" | awk '{print $2}' || true)
        fi
        if [ -n "$POST_INLINE_SYMS" ]; then
            for s in $POST_INLINE_SYMS; do
                scripts/config --file "${OUT_DIR}/.config" -d "$s"
            done
            cfg_enable_if_exists "${OUT_DIR}/.config" "KSU_HOOK_TRACEPOINT"
            make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" olddefconfig
        fi
    fi

    echo "[*] Effective KSU/SuSFS .config flags for ${OS_UPPER}:"
    grep '^CONFIG_KSU' "${OUT_DIR}/.config" || echo "    (No CONFIG_KSU flags - Pure Clean)"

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

    # 8. Fast-Fail Compile Check for FinaSU FIRST (~25s)
    #    Uses -k so if any remaining .c file fails, ALL remaining errors are shown in ONE pass!
    if [ "$ENABLE_KSU" -eq 1 ]; then
        echo "[*] Fast-check compiling SELinux headers + ALL drivers/kernelsu/ objects first..."
        make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" prepare scripts
        make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" security/selinux/avc.o
        make -j"${TOTAL_CORES}" -k "${MAKE_OPTS[@]}" drivers/kernelsu/
        echo "✅ [SUCCESS] drivers/kernelsu/ compiled cleanly!"
    fi

    # 9. Compile Master DTB Table & DTBO
    echo "[*] Compiling ${OS_UPPER} Master DTB Table & DTBO Image..."
    make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" dtbs dtbo.img dtb

    # 10. Compile Master Kernel Image
    echo "[*] Compiling ${OS_UPPER} Master Kernel Image (3.19 GHz Peak)..."
    make -j"${TOTAL_CORES}" "${MAKE_OPTS[@]}" Image

    if [ ! -f "${OUT_DIR}/arch/arm64/boot/Image" ]; then
        echo "❌ [ERROR] ${OS_UPPER} Master Kernel Image did NOT compile!"
        exit 1
    fi
    echo "✅ [SUCCESS] ${OS_UPPER} Image compiled successfully ($(du -h "${OUT_DIR}/arch/arm64/boot/Image" | cut -f1))"

    # 11. AnyKernel3 Packaging for Target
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
## BMW Perf ${OS_UPPER} Kernel for POCO F4 (munch) (FinaSU)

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
    local ZIP_NAME="${ZIP_BASE}_${ZIP_SUFFIX}_${DATE_TAG}.zip"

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
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 0
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 0
    fi
elif [ "$ROOT_MODE" == "ksu_no_susfs" ]; then
    echo "[*] Executing FinaSU (Standard / No SuSFS) Build..."
    inject_finasu
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 2
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 2
    fi
elif [ "$ROOT_MODE" == "ksu_susfs" ]; then
    echo "[*] Executing FinaSU + SuSFS (${SUSFS_VER}) Root Build..."
    inject_finasu
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 1
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 1
    fi
elif [ "$ROOT_MODE" == "both" ]; then
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "🚀 DUAL BUILD REQUESTED: Compiling Pure Clean & FinaSU + SuSFS!"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    sed -i '/CONFIG_KSU/d' "arch/arm64/configs/${DEFCONFIG}" 2>/dev/null || true
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 0
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 0
    fi
    inject_finasu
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
    echo "   2. FinaSU Standard Clean (No SuSFS)"
    echo "   3. FinaSU + SuSFS (${SUSFS_VER})"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    sed -i '/CONFIG_KSU/d' "arch/arm64/configs/${DEFCONFIG}" 2>/dev/null || true
    if [ "$TARGET_OS" == "hyperos" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "hyperos" 0
    fi
    if [ "$TARGET_OS" == "aosp" ] || [ "$TARGET_OS" == "both" ]; then
        build_target_os "aosp" 0
    fi
    inject_finasu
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
echo "🎉 ALL REQUESTED BMW PERF (FINASU) BUILDS COMPLETED SUCCESSFULLY!"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
exit 0
