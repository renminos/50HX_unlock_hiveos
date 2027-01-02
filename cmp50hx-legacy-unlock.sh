#!/usr/bin/env bash
# cmp50hx-legacy-unlock.sh - CMP 50HX kernel-driver SM/TPC unlock installer
# (multi-kernel HiveOS payload; does NOT change BIOS/UEFI boot, ESP or BootOrder).
#
# Two files are required in the same directory:
#   cmp50hx-legacy-unlock.sh      this launcher
#   cmp50hx-legacy-driver.tar.gz  payload (per-kernel Variant B modules, tools,
#                                 source)
#
# The launcher selects the module set matching `uname -r` and the NVIDIA driver
# version.  Supported in this release: 6.1.0-hiveos 6.10.0-hiveos 6.6.0-hiveos (driver 610.43.03).
set -euo pipefail

PROG="$(basename "${BASH_SOURCE[0]}")"
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF="$SELF_DIR/$(basename "${BASH_SOURCE[0]}")"
TAR_NAME="cmp50hx-legacy-driver.tar.gz"
TAR="$SELF_DIR/$TAR_NAME"
EXPECTED_TAR_SHA256="34c5cd6bd77d4a4f68c6fdbb082032d6dadcf2546794e83c19b12fc1ede13787"
TARGET_DRIVER="610.43.03"
SUPPORTED_KERNELS="6.1.0-hiveos 6.10.0-hiveos 6.6.0-hiveos"
RELEASE_VERSION="1.2.0"
STATE_FILE="${CMP50HX_LEGACY_STATE:-/root/cmp50hx-legacy-unlock-state.json}"
BACKUP_ROOT="${CMP50HX_LEGACY_BACKUP_ROOT:-/root/50hx-legacy-unlock-backup}"
WORK_ROOT="${CMP50HX_LEGACY_WORK_ROOT:-/var/lib/cmp50hx-legacy-unlock}"
WORK="$WORK_ROOT/payload-${EXPECTED_TAR_SHA256:0:12}"
CURRENT_KERNEL="$(uname -r)"
MODDIR="/lib/modules/$CURRENT_KERNEL/updates/dkms"

usage() {
    cat <<'EOF'
CMP 50HX kernel-driver SM/TPC 解锁安装器（多内核 HiveOS；不切 UEFI/不改启动项）

用法: sudo ./cmp50hx-legacy-unlock.sh <命令> [选项]

本包支持的内核: 6.1.0-hiveos 6.10.0-hiveos 6.6.0-hiveos（NVIDIA 610.43.03）。安装时按
`uname -r` 自动选择对应模块集；不支持的内核/驱动会被明确拒绝，不会写入
任何模块。

命令:
  install [--force] [--reboot]
        按当前内核从 payload 选择 Variant B 模块集并安装到
        /lib/modules/<内核>/updates/dkms/；先备份将被替换的原模块。不自动
        重启（除非给 --reboot）。下次整机重启时驱动自动执行 V67 开门 + TPC
        解锁，无需任何 UEFI/loader 或启动项改动。
  rollback [--backup DIR] [--reboot]
        从备份恢复安装前的原模块（默认使用状态文件记录的备份目录），需要
        整机重启才生效。
  status
        只读查看模块/状态/TPC 标记/PLM 门/矿工算力（不写 GPU）。
  verify [--no-expected] [--expected "BDF=SM,..."]
        验证 SM/TPC 解锁结果。244（BDF 02/03/04/81-85）默认使用 244 的预期图；
        其他 BDF 布局自动按本次启动 TPC 标记推导 SM 多重集并校验，也可用
        --expected 指定固定预期图。CUDA 枚举可能让 stockflow 驱动重新走一次
        GSP 初始化（该驱动既有行为），约需十余秒；日常查看请用 status。
  matrix [tpc_edit.py 参数...]
        运行只读 TPC 矩阵诊断；默认等价于 tpc_edit.py --all。
  help  显示本帮助。

说明:
  * 目标环境：NVIDIA 610.43.03 + CMP 50HX（10de:1e09）+ pearlfortune
    stockflow 驱动。内核支持列表：6.1.0-hiveos 6.10.0-hiveos 6.6.0-hiveos。
  * 模块集按内核分别构建：6.10.0-hiveos 含 5 个模块（244 实测）；6.1.0-hiveos 与
    6.6.0-hiveos 含 nvidia.ko（其余原厂模块保持不变）。
  * 本工具完全不修改 BIOS/UEFI、ESP 或 BootOrder；此前若在 ESP 上 stage
    过 UEFI loader，本工具也不会触碰。
  * 解锁是易失的：每次整机重启由驱动自动重新执行；不要用 S3 睡眠。
  * 安装后不要再用用户态 tpc_edit.py --apply 重复写（驱动已在开机时完成）；
    只读诊断可以照常使用。
  * 回滚后整机重启，原 stockflow 驱动加载，SM 回到未解锁状态。
EOF
}

die() { echo "[ERROR] $*" >&2; exit 1; }
info() { echo "[INFO] $*"; }

module_sha() { sha256sum "$1" | awk '{print $1}'; }

reboot_now() {
    sync
    if command -v systemctl >/dev/null 2>&1; then
        systemctl reboot
    else
        reboot
    fi
}

kernel_supported() {
    local k
    for k in $SUPPORTED_KERNELS; do
        [ "$k" = "${1:-$CURRENT_KERNEL}" ] && return 0
    done
    return 1
}

ensure_kernel_supported() {
    kernel_supported "$CURRENT_KERNEL" || \
        die "当前内核 $CURRENT_KERNEL 不在本包支持列表（$SUPPORTED_KERNELS；驱动 $TARGET_DRIVER）。本包只带已编译好模块的内核；其他内核/驱动需另行构建。"
}

payload_kernel_dir() { echo "$WORK/modules/$CURRENT_KERNEL"; }

payload_modules() {
    local d f
    d="$(payload_kernel_dir)"
    [ -d "$d" ] || return 0
    for f in "$d"/*.ko; do
        [ -f "$f" ] || continue
        basename "$f"
    done
}

known_stockflow_sha() {
    case "$1" in
        6.1.0-hiveos) echo "68b26d6d64c752b56713c9740cc38dc86b444fe3f760c9b53824257d8f279ad0" ;;
        6.10.0-hiveos) echo "a5646c0307a78c3ec1dd636d24abe784d6cee2c831f8caf378ae8ce20ed66da1" ;;
        6.6.0-hiveos) echo "d8193f383042a89b8c11da459b45c7804e4b6d029d2dbb249be2f3c2493b21e1" ;;
        *) echo "" ;;
    esac
}

ensure_payload() {
    [ "${#EXPECTED_TAR_SHA256}" -eq 64 ] || die "构建错误：脚本未嵌入 payload SHA-256。"
    [ -f "$TAR" ] || die "找不到 $TAR；请把 $PROG 和 $TAR_NAME 放在同一目录。"
    command -v sha256sum >/dev/null 2>&1 || die "缺少 sha256sum。"
    command -v tar >/dev/null 2>&1 || die "缺少 tar。"
    command -v python3 >/dev/null 2>&1 || die "缺少 python3。"
    local got
    got="$(sha256sum "$TAR" | awk '{print $1}')"
    [ "$got" = "$EXPECTED_TAR_SHA256" ] || \
        die "$TAR_NAME 的 SHA-256 不符（期望 $EXPECTED_TAR_SHA256，实际 $got）；文件可能未传完整或版本不匹配。"
    if [ ! -f "$WORK/.ready" ] || [ ! -d "$WORK/modules" ]; then
        mkdir -p "$WORK_ROOT"
        local tmp
        tmp="$(mktemp -d "$WORK_ROOT/extract.XXXXXX")"
        tar -xzf "$TAR" -C "$tmp" --strip-components=1
        rm -rf "$WORK"
        mv "$tmp" "$WORK"
        printf '%s\n' "$EXPECTED_TAR_SHA256" > "$WORK/.ready"
    fi
    ( cd "$WORK" && sha256sum -c SHA256SUMS.txt >/dev/null ) || die "payload 内部文件校验失败。"
}

read_state_backup() {
    [ -f "$STATE_FILE" ] || return 0
    python3 - "$STATE_FILE" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    print(d.get("backup_dir", ""))
except Exception:
    pass
PY
}

print_state_summary() {
    if [ ! -f "$STATE_FILE" ]; then
        echo "state file: none ($STATE_FILE)"
        return 0
    fi
    python3 - "$STATE_FILE" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception as exc:
    print("state file: unreadable (%s)" % exc)
    raise SystemExit(0)
for k in ("status", "installed_at", "rolled_back_at", "kernel", "driver_version",
          "payload_tar_sha256", "variantb_nvidia_ko_sha256", "backup_dir"):
    if k in d:
        print("%s: %s" % (k, d[k]))
if d.get("module_set"):
    print("module_set: %s" % " ".join(d["module_set"]))
PY
}

cmd_status() {
    ensure_payload
    echo "=== CMP 50HX kernel unlock - installed state ==="
    echo "release: $RELEASE_VERSION"
    echo "host kernel: $CURRENT_KERNEL"
    echo "supported kernels: $SUPPORTED_KERNELS (driver $TARGET_DRIVER)"
    if kernel_supported; then
        echo "payload module set: $(payload_modules | tr '\n' ' ')"
    else
        echo "payload module set: UNSUPPORTED KERNEL (no installation allowed)"
    fi
    echo "module dir: $MODDIR"
    local cur="$MODDIR/nvidia.ko"
    if [ -f "$cur" ]; then
        local sha
        sha="$(module_sha "$cur")"
        echo "installed nvidia.ko sha256: $sha"
        if kernel_supported && [ -f "$(payload_kernel_dir)/nvidia.ko" ] && \
           [ "$sha" = "$(module_sha "$(payload_kernel_dir)/nvidia.ko")" ]; then
            echo "Variant B driver: INSTALLED ($CURRENT_KERNEL)"
        else
            echo "Variant B driver: NOT installed (original, other, or kernel not supported)"
        fi
        echo "installed nvidia.ko version: $(modinfo -F version "$cur" 2>/dev/null || echo unknown)"
    else
        echo "installed nvidia.ko: MISSING ($cur)"
    fi
    print_state_summary
    echo "backup dirs:"
    if [ -d "$BACKUP_ROOT" ]; then
        ls -1d "$BACKUP_ROOT"/* 2>/dev/null | tail -5 | sed 's/^/  /' || true
    else
        echo "  (none)"
    fi
    echo "loaded nvidia modules:"
    grep '^nvidia' /proc/modules 2>/dev/null | awk '{printf "  %s %s refs=%s\n", $1, $3, $4}' || true
    echo
    python3 "$WORK/tools/cmp50hx_legacy_check.py" status
}

cmd_verify() {
    ensure_payload
    echo "host kernel: $CURRENT_KERNEL  (supported: $SUPPORTED_KERNELS; driver: $TARGET_DRIVER)"
    if kernel_supported && [ -f "$(payload_kernel_dir)/nvidia.ko" ]; then
        python3 "$WORK/tools/cmp50hx_legacy_check.py" verify \
            --variantb-sha "$(module_sha "$(payload_kernel_dir)/nvidia.ko")" "$@"
    else
        echo "[WARN] 当前内核 $CURRENT_KERNEL 不在本包支持列表；仅做通用验证，不校验已安装模块身份。"
        python3 "$WORK/tools/cmp50hx_legacy_check.py" verify "$@"
    fi
}

cmd_matrix() {
    ensure_payload
    if [ "$#" -eq 0 ]; then
        set -- --all
    fi
    python3 "$WORK/tools/tpc_edit.py" "$@"
}

cmd_install() {
    local force=0 reboot_flag=0
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --force) force=1 ;;
            --reboot) reboot_flag=1 ;;
            -h|--help) usage; exit 0 ;;
            *) die "install: 未知参数 $1" ;;
        esac
        shift
    done

    ensure_kernel_supported
    command -v depmod >/dev/null 2>&1 || die "缺少 depmod。"
    command -v modinfo >/dev/null 2>&1 || die "缺少 modinfo。"
    [ -d "$MODDIR" ] || die "找不到 $MODDIR；本机驱动目录布局不匹配（期望受支持的 HiveOS updates/dkms 布局）。"
    [ -f "$MODDIR/nvidia.ko" ] || die "找不到当前 $MODDIR/nvidia.ko。"

    ensure_payload

    local pkdir pmods p_nv p_ver p_verm m p_m_verm p_nv_sha
    pkdir="$(payload_kernel_dir)"
    [ -d "$pkdir" ] || die "payload 缺少 $CURRENT_KERNEL 的模块集（$pkdir）；支持: $SUPPORTED_KERNELS。"
    pmods="$(payload_modules)"
    [ -n "$pmods" ] || die "payload 的 $CURRENT_KERNEL 模块集为空。"
    p_nv="$pkdir/nvidia.ko"
    [ -f "$p_nv" ] || die "payload 缺少 $pkdir/nvidia.ko"
    p_ver="$(modinfo -F version "$p_nv" 2>/dev/null || true)"
    [ "$p_ver" = "$TARGET_DRIVER" ] || die "payload nvidia.ko 版本为 '$p_ver'，不是 $TARGET_DRIVER。"
    p_verm="$(modinfo -F vermagic "$p_nv" 2>/dev/null || true)"
    case "$p_verm" in
        "$CURRENT_KERNEL "*) ;;
        *) die "payload nvidia.ko vermagic 不匹配: $p_verm (want $CURRENT_KERNEL)" ;;
    esac
    for m in $pmods; do
        [ -f "$pkdir/$m" ] || die "payload 缺少 modules/$CURRENT_KERNEL/$m"
        p_m_verm="$(modinfo -F vermagic "$pkdir/$m" 2>/dev/null || true)"
        case "$p_m_verm" in
            "$CURRENT_KERNEL "*) ;;
            *) die "payload $m vermagic 不匹配: $p_m_verm (want $CURRENT_KERNEL)" ;;
        esac
    done
    p_nv_sha="$(module_sha "$p_nv")"

    local cur_nv cur_sha cur_ver
    cur_nv="$MODDIR/nvidia.ko"
    cur_sha="$(module_sha "$cur_nv")"
    cur_ver="$(modinfo -F version "$cur_nv" 2>/dev/null || true)"

    if [ "$cur_sha" = "$p_nv_sha" ]; then
        local bad=0
        for m in $pmods; do
            if [ ! -f "$MODDIR/$m" ] || [ "$(module_sha "$MODDIR/$m")" != "$(module_sha "$pkdir/$m")" ]; then
                bad=1
            fi
        done
        if [ "$bad" -eq 0 ]; then
            info "Variant B 驱动（$CURRENT_KERNEL）已经安装且模块哈希一致，无需重复安装。"
            print_state_summary
            if [ "$reboot_flag" -eq 1 ]; then
                info "按要求重启..."
                reboot_now
            else
                echo "下一步：整机重启后运行 'sudo $SELF status' 与 'sudo $SELF verify'。"
            fi
            exit 0
        fi
        info "nvidia.ko 已是 Variant B（$CURRENT_KERNEL），但模块集缺失或不一致；正在用 payload 补齐（不覆盖原始备份）。"
        for m in $pmods; do
            cp -f "$pkdir/$m" "$MODDIR/$m"
            chmod 644 "$MODDIR/$m"
            chown root:root "$MODDIR/$m" 2>/dev/null || true
        done
        depmod -a "$CURRENT_KERNEL"
        for m in $pmods; do
            [ -f "$MODDIR/$m" ] || die "修复后缺少 $MODDIR/$m"
            [ "$(module_sha "$MODDIR/$m")" = "$(module_sha "$pkdir/$m")" ] || \
                die "修复后校验失败: $MODDIR/$m"
        done
        info "Variant B 模块集已补齐，原始备份保持不变。"
        print_state_summary
        if [ "$reboot_flag" -eq 1 ]; then
            info "按要求重启..."
            reboot_now
        fi
        exit 0
    fi

    if [ "$cur_ver" != "$TARGET_DRIVER" ] && [ "$force" -ne 1 ]; then
        die "当前 nvidia.ko 版本为 '$cur_ver'，本 payload 只支持 $TARGET_DRIVER（--force 可强制，但不推荐）。"
    fi
    local known_stock
    known_stock="$(known_stockflow_sha "$CURRENT_KERNEL")"
    if { [ -z "$known_stock" ] || [ "$cur_sha" != "$known_stock" ]; } && \
       ! grep -aq 'CMP50_STOCKFLOW' "$cur_nv" && [ "$force" -ne 1 ]; then
        die "当前 nvidia.ko 不像 pearlfortune stockflow 驱动（哈希 $cur_sha）。本工具面向 stockflow 机器；如确认要替换请加 --force。"
    fi

    local ncmp=0 p
    for p in /sys/bus/pci/devices/*; do
        [ -f "$p/vendor" ] || continue
        if [ "$(cat "$p/vendor")" = "0x10de" ] && [ "$(cat "$p/device")" = "0x1e09" ]; then
            ncmp=$((ncmp + 1))
        fi
    done
    if [ "$ncmp" -eq 0 ] && [ "$force" -ne 1 ]; then
        die "没有发现 CMP 50HX (10de:1e09)；如确认要继续请加 --force。"
    fi
    info "检测到 $ncmp 张 CMP 50HX；当前 nvidia.ko: $cur_sha (version $cur_ver)；目标内核 $CURRENT_KERNEL"

    local ts bdir n=1
    ts="$(date +%Y%m%d-%H%M%S)"
    bdir="$BACKUP_ROOT/$ts"
    while [ -e "$bdir" ]; do
        bdir="$BACKUP_ROOT/$ts-$n"
        n=$((n + 1))
    done
    mkdir -p "$bdir/modules"
    for m in $pmods; do
        if [ -f "$MODDIR/$m" ]; then
            cp -a "$MODDIR/$m" "$bdir/modules/$m"
        fi
    done
    [ -f "$bdir/modules/nvidia.ko" ] || die "备份当前模块失败（缺少 nvidia.ko）。"
    printf '%s\n' "$CURRENT_KERNEL" > "$bdir/kernel.txt"
    ( cd "$bdir/modules" && sha256sum *.ko > SHA256SUMS.txt )
    modinfo "$cur_nv" > "$bdir/modinfo-nvidia.txt" 2>&1 || true
    info "已备份当前模块到 $bdir（$(echo $pmods | tr '\n' ' ')）"

    for m in $pmods; do
        cp -f "$pkdir/$m" "$MODDIR/$m"
        chmod 644 "$MODDIR/$m"
        chown root:root "$MODDIR/$m" 2>/dev/null || true
    done
    depmod -a "$CURRENT_KERNEL"
    info "已安装 Variant B 模块集（$CURRENT_KERNEL）并执行 depmod -a $CURRENT_KERNEL"

    for m in $pmods; do
        [ -f "$MODDIR/$m" ] || die "安装后缺少 $MODDIR/$m"
        [ "$(module_sha "$MODDIR/$m")" = "$(module_sha "$pkdir/$m")" ] || \
            die "安装后校验失败: $MODDIR/$m"
    done
    local resolved
    resolved="$(modinfo -n nvidia 2>/dev/null || true)"
    [ "$resolved" = "$MODDIR/nvidia.ko" ] || \
        info "注意: modinfo -n nvidia 指向 $resolved（期望 $MODDIR/nvidia.ko），请检查是否有更高优先级覆盖。"
    info "安装后模块哈希校验通过。"

    python3 - "$STATE_FILE" "$bdir" "$WORK" "$CURRENT_KERNEL" "$TARGET_DRIVER" "$EXPECTED_TAR_SHA256" "$RELEASE_VERSION" "$pkdir" <<'PY'
import datetime
import hashlib
import glob
import json
import os
import sys

state_path, backup_dir, work, kernel, driver, tar_sha, release, pkdir = sys.argv[1:9]


def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def hashes_dir(base, only=None):
    out = {}
    if not os.path.isdir(base):
        return out
    names = sorted(os.path.basename(p) for p in glob.glob(os.path.join(base, "*.ko")))
    for name in names:
        if only is not None and name not in only:
            continue
        p = os.path.join(base, name)
        if os.path.isfile(p):
            out[name] = sha(p)
    return out


mods = sorted(os.path.basename(p) for p in glob.glob(os.path.join(pkdir, "*.ko")))
state = {
    "tool": "cmp50hx-legacy-unlock",
    "release_version": release,
    "status": "installed",
    "installed_at": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
    "kernel": kernel,
    "driver_version": driver,
    "module_set": mods,
    "payload_tar_sha256": tar_sha,
    "variantb_nvidia_ko_sha256": sha(os.path.join(pkdir, "nvidia.ko")),
    "installed_module_sha256": hashes_dir(pkdir),
    "backup_dir": backup_dir,
    "backup_module_sha256": hashes_dir(os.path.join(backup_dir, "modules")),
    "note": "Volatile TPC unlock is re-applied automatically by the driver on every boot; no UEFI/BIOS changes.",
}
with open(state_path, "w", encoding="utf-8") as fh:
    json.dump(state, fh, indent=2)
    fh.write("\n")
print("state file: " + state_path)
PY

    echo
    echo "[OK] Variant B 安装完成（$CURRENT_KERNEL）。"
    echo "备份目录: $bdir"
    echo "下一步："
    echo "  1) 整机重启（或重新运行 install --reboot）。"
    echo "  2) 重启后运行："
    echo "       sudo $SELF status"
    echo "       sudo $SELF verify"
    echo "  回滚：sudo $SELF rollback --reboot"
    echo "  说明：本次安装未修改 BIOS/UEFI、ESP 或 BootOrder。"
    if [ "$reboot_flag" -eq 1 ]; then
        info "按要求重启..."
        reboot_now
    fi
}

cmd_rollback() {
    local backup="" reboot_flag=0
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --backup)
                [ "$#" -ge 2 ] || die "rollback: --backup 需要目录参数"
                backup="$2"
                shift
                ;;
            --reboot) reboot_flag=1 ;;
            -h|--help) usage; exit 0 ;;
            *) die "rollback: 未知参数 $1" ;;
        esac
        shift
    done

    command -v depmod >/dev/null 2>&1 || die "缺少 depmod。"
    [ -d "$MODDIR" ] || die "找不到 $MODDIR。"

    if [ -z "$backup" ]; then
        backup="$(read_state_backup)"
    fi
    [ -n "$backup" ] && [ -d "$backup/modules" ] || \
        die "找不到 rollback 备份目录；请用 --backup DIR 指定（通常在 $BACKUP_ROOT/<时间>/）。"
    if [ -f "$backup/kernel.txt" ]; then
        local bk
        bk="$(cat "$backup/kernel.txt")"
        [ "$bk" = "$CURRENT_KERNEL" ] || \
            die "备份对应的内核为 '$bk'，当前运行内核为 '$CURRENT_KERNEL'；不能直接混用。请切换回对应内核，或用 --backup 指定匹配的备份。"
    fi
    [ -f "$backup/modules/nvidia.ko" ] || \
        die "备份目录 $backup/modules 缺少 nvidia.ko。"
    if [ -f "$backup/modules/SHA256SUMS.txt" ]; then
        ( cd "$backup/modules" && sha256sum -c SHA256SUMS.txt >/dev/null ) || \
            die "备份模块 SHA256SUMS.txt 校验失败：$backup/modules"
    fi

    local m
    for m in "$backup"/modules/*.ko; do
        [ -f "$m" ] || continue
        cp -f "$m" "$MODDIR/$(basename "$m")"
        chmod 644 "$MODDIR/$(basename "$m")"
        chown root:root "$MODDIR/$(basename "$m")" 2>/dev/null || true
    done
    depmod -a "$CURRENT_KERNEL"
    for m in "$backup"/modules/*.ko; do
        [ -f "$m" ] || continue
        [ "$(module_sha "$MODDIR/$(basename "$m")")" = "$(module_sha "$m")" ] || \
            die "恢复后校验失败: $MODDIR/$(basename "$m")"
    done
    info "已从 $backup 恢复原模块并执行 depmod -a $CURRENT_KERNEL"

    if [ -f "$STATE_FILE" ]; then
        python3 - "$STATE_FILE" "$backup" <<'PY'
import datetime
import json
import sys

path, backup = sys.argv[1:3]
try:
    with open(path, encoding="utf-8") as fh:
        state = json.load(fh)
except Exception:
    state = {}
state["status"] = "rolled_back"
state["rolled_back_at"] = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
state["restored_from"] = backup
with open(path, "w", encoding="utf-8") as fh:
    json.dump(state, fh, indent=2)
    fh.write("\n")
print("state file updated: " + path)
PY
    fi

    echo
    echo "[OK] 原始模块已恢复（当前运行中的模块仍是重启前的旧模块，需重启生效）。"
    echo "下一步：整机重启（或重新运行 rollback --reboot）。重启后 SM 回到未解锁状态。"
    if [ "$reboot_flag" -eq 1 ]; then
        info "按要求重启..."
        reboot_now
    fi
}

case "${1:-}" in
    ""|-h|--help|help) usage; exit 0 ;;
esac

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    if [ -t 0 ] && command -v sudo >/dev/null 2>&1; then
        exec sudo -E bash "$SELF" "$@"
    fi
    die "此操作需要 root 权限，请使用: sudo $PROG $*"
fi

command="${1:-}"
shift || true
case "$command" in
    install) cmd_install "$@" ;;
    rollback) cmd_rollback "$@" ;;
    status) cmd_status "$@" ;;
    verify) cmd_verify "$@" ;;
    matrix) cmd_matrix "$@" ;;
    help|-h|--help) usage ;;
    *) echo "[ERROR] 未知命令: $command" >&2; usage; exit 2 ;;
esac
