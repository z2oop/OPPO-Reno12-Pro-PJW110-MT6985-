#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
# 公共变量与函数。所有脚本通过 `source .../lib.sh` 引入。
set -Eeuo pipefail
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# 这些文件由 fetch-source.sh / fetch-toolchain.sh 写入，供后续脚本共享路径。
if [ -z "${KERNEL_DIR:-}" ] && [ -f "${WORKSPACE}/.kernel_dir" ]; then
	KERNEL_DIR="$(cat "${WORKSPACE}/.kernel_dir")"
fi
if [ -z "${VENDOR_DIR:-}" ] && [ -f "${WORKSPACE}/.vendor_dir" ]; then
	VENDOR_DIR="$(cat "${WORKSPACE}/.vendor_dir")"
fi

KERNEL_DIR="${KERNEL_DIR:-${WORKSPACE}/kernel}"
VENDOR_DIR="${VENDOR_DIR:-$(dirname "${KERNEL_DIR}")/vendor}"
OUT_DIR="${OUT_DIR:-${WORKSPACE}/out}"
TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-${WORKSPACE}/toolchain}"
ARTIFACTS_DIR="${ARTIFACTS_DIR:-${WORKSPACE}/artifacts}"

if [ -z "${CLANG_BIN:-}" ] && [ -f "${WORKSPACE}/.clang_bin" ]; then
	CLANG_BIN="$(cat "${WORKSPACE}/.clang_bin")"
fi
CLANG_BIN="${CLANG_BIN:-${TOOLCHAIN_DIR}/clang/bin}"

# 官方源码（2026-02-28，ColorOS 16.0.2.401 CN01）
KERNEL_REPO="${KERNEL_REPO:-https://github.com/oppo-source/android_kernel_oppo_mt6985.git}"
KERNEL_BRANCH="${KERNEL_BRANCH:-oppo/mt6985_b_16.0.0_reno12_pro}"
KERNEL_COMMIT="${KERNEL_COMMIT:-bd56ea5e71b3cbf983f38a444e252a9c6f449e4a}"

# OPPO 把 vendor/oplus、vendor/mediatek 拆到了独立仓库；缺少它时
# drivers/soc/Makefile 里的 obj-y 会指向悬空符号链接，编译必然失败。
VENDOR_REPO="${VENDOR_REPO:-https://github.com/oppo-source/android_kernel_modules_oppo_mt6985.git}"
VENDOR_BRANCH="${VENDOR_BRANCH:-oppo/mt6985_b_16.0.0_reno12_pro}"
VENDOR_COMMIT="${VENDOR_COMMIT:-e3d77f5975b1ef1e52df67730d4eb8f5c0b41c3a}"

# GKI 2.0 通用 AnyKernel3
AK3_REPO="${AK3_REPO:-https://github.com/WildKernels/AnyKernel3.git}"
AK3_BRANCH="${AK3_BRANCH:-gki-2.0}"
# 固定到验证过的提交；AK3_STRICT_PIN=1 时拉取失败直接退出，避免构建不可复现。
AK3_COMMIT="${AK3_COMMIT:-e1e9dce98430c5c6f231f7094a8c7f4ecaf50948}"
AK3_STRICT_PIN="${AK3_STRICT_PIN:-1}"

# 源码 pin 失败时默认直接失败；调试网络问题时可设 STRICT_PIN=0。
STRICT_PIN="${STRICT_PIN:-1}"
EXPECTED_KERNEL_VERSION="${EXPECTED_KERNEL_VERSION:-5.15.180}"

log() {
	printf '\n\033[1;34m==> %s\033[0m\n' "$*"
}

warn() {
	printf '\033[1;33m[warn] %s\033[0m\n' "$*" >&2
}

die() {
	printf '\033[1;31m[error] %s\033[0m\n' "$*" >&2
	exit 1
}

# retry <次数> <间隔秒> <命令...>
retry() {
	local tries="$1"
	local delay="$2"
	local i=1
	shift 2
	until "$@"; do
		if [ "${i}" -ge "${tries}" ]; then
			warn "命令执行失败（已重试 $((i - 1)) 次）：$*"
			return 1
		fi
		warn "命令执行失败，${delay}s 后重试（${i}/${tries}）：$*"
		sleep "${delay}"
		i=$((i + 1))
	done
}

# 安全删除：只允许删除 WORKSPACE 下的目录
safe_rm_rf() {
	local target="$1"
	local parent
	parent="$(cd "$(dirname "${target}")" 2>/dev/null && pwd)" || die "目标父目录不存在：${target}"
	case "${parent}/$(basename "${target}")" in
	"${WORKSPACE}"/*) rm -rf -- "${target}" ;;
	*) die "拒绝删除工作区之外的路径：${target}" ;;
	esac
}
