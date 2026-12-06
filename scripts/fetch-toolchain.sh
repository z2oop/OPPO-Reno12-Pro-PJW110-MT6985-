#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
# 获取 AOSP 预编译 Clang r450784e（与 OPPO build.config.constants 一致）。
# 下载失败时回退到发行版 clang-14（Ubuntu 22.04/24.04 的 apt 包）。
# shellcheck disable=SC1091
# shellcheck source=lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

EXPECTED_MAJOR=14

verify_clang() {
	local bin="$1"
	[ -x "${bin}/clang" ] || return 1
	[ -x "${bin}/ld.lld" ] || return 1
	"${bin}/clang" --version | head -n 1 | grep -q "clang version ${EXPECTED_MAJOR}\." || {
		warn "clang 版本不是 ${EXPECTED_MAJOR}.x：$("${bin}/clang" --version | head -n 1)"
		return 1
	}
}

use_toolchain() {
	local bin="$1"
	local missing=() t
	for t in clang ld.lld llvm-ar llvm-nm llvm-objcopy llvm-objdump llvm-readelf llvm-strip; do
		[ -x "${bin}/${t}" ] || missing+=("${t}")
	done
	if [ "${#missing[@]}" -gt 0 ]; then
		die "工具链 ${bin} 缺少：${missing[*]}"
	fi
	printf '%s\n' "${bin}" >"${WORKSPACE}/.clang_bin"
	log "工具链：${bin}"
	"${bin}/clang" --version | head -n 2
	"${bin}/ld.lld" --version | head -n 1
}

# 0) 调用方显式指定
if [ -n "${CLANG_DIR:-}" ]; then
	[ -x "${CLANG_DIR}/bin/clang" ] || die "CLANG_DIR 无效：${CLANG_DIR}"
	use_toolchain "${CLANG_DIR}/bin"
	exit 0
fi

# 1) 已下载（或上一次已选定）
if [ -f "${WORKSPACE}/.clang_bin" ] && verify_clang "$(cat "${WORKSPACE}/.clang_bin")" 2>/dev/null; then
	use_toolchain "$(cat "${WORKSPACE}/.clang_bin")"
	exit 0
fi
if verify_clang "${TOOLCHAIN_DIR}/clang/bin" 2>/dev/null; then
	use_toolchain "${TOOLCHAIN_DIR}/clang/bin"
	exit 0
fi

# 2) 官方 AOSP prebuilt（gitiles 目录归档）
mkdir -p "${TOOLCHAIN_DIR}"
URLS=(
	"https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android13-release/clang-r450784e.tar.gz"
	"https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/tags/android-13.0.0_r74/clang-r450784e.tar.gz"
)

downloaded=0
for url in "${URLS[@]}"; do
	log "下载 Clang r450784e：${url}"
	safe_rm_rf "${TOOLCHAIN_DIR}/clang"
	mkdir -p "${TOOLCHAIN_DIR}/clang"
	if retry 2 5 curl -fL --connect-timeout 30 --max-time 1800 --retry 3 --retry-delay 5 \
		-o "${TOOLCHAIN_DIR}/clang.tar.gz" "${url}"; then
		if tar -xzf "${TOOLCHAIN_DIR}/clang.tar.gz" -C "${TOOLCHAIN_DIR}/clang"; then
			downloaded=1
			break
		fi
		warn "解压失败：${url}"
	fi
done
rm -f "${TOOLCHAIN_DIR}/clang.tar.gz"

if [ "${downloaded}" = "1" ]; then
	# gitiles 归档通常把 bin/ 放在根目录；兼容带 clang-r450784e/ 前缀的情况。
	root="${TOOLCHAIN_DIR}/clang"
	if [ ! -x "${root}/bin/clang" ] && [ -x "${root}/clang-r450784e/bin/clang" ]; then
		root="${root}/clang-r450784e"
	fi
	[ -d "${root}/bin" ] && chmod -R u+rwX "${root}/bin" 2>/dev/null || true
	if verify_clang "${root}/bin"; then
		use_toolchain "${root}/bin"
		exit 0
	fi
	warn "AOSP Clang 归档不可用，转入发行版 clang-14 回退"
fi

# 3) 回退：发行版 clang-14 + lld-14 + llvm-14
if ! command -v clang-14 >/dev/null 2>&1; then
	if command -v apt-get >/dev/null 2>&1; then
		log "尝试 apt 安装 clang-14 / lld-14 / llvm-14"
		SUDO=()
		if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
			SUDO=(sudo)
		fi
		"${SUDO[@]}" apt-get update -qq || true
		"${SUDO[@]}" apt-get install -y --no-install-recommends clang-14 lld-14 llvm-14 || true
	fi
fi

if command -v clang-14 >/dev/null 2>&1 && command -v ld.lld-14 >/dev/null 2>&1; then
	bin="${TOOLCHAIN_DIR}/clang/bin"
	mkdir -p "${bin}"
	for name in clang clang++ ld.lld llvm-ar llvm-nm llvm-objcopy llvm-objdump llvm-readelf llvm-strip llvm-size; do
		src="$(command -v "${name}-14" 2>/dev/null || true)"
		[ -n "${src}" ] && ln -sf "${src}" "${bin}/${name}"
	done
	if verify_clang "${bin}"; then
		warn "使用发行版 clang-14（非 AOSP r450784e），构建结果可能与官方工具链有细微差异"
		use_toolchain "${bin}"
		exit 0
	fi
fi

die "无法获取 Clang 14 工具链：AOSP 下载失败且系统没有 clang-14/lld-14。请在 CI 中重试或预装 clang-14。"
