#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
# 从 stock boot.img 或设备提取内核 .config，供 build-kernel.sh 的产物做 diff。
#
# 用法：
#   bash scripts/extract-stock-config.sh --config /path/to/stock.config
#   bash scripts/extract-stock-config.sh --boot /path/to/stock-boot.img
#   bash scripts/extract-stock-config.sh --kernel /path/to/Image
#   bash scripts/extract-stock-config.sh --device
#
# 输出默认 artifacts/stock.config；可用 --out 指定。
# 依赖：bash、grep、gzip；--boot 还需要 unpack_bootimg 或 magiskboot；
#       --device 需要 adb（root 不是必须，部分机型 /proc/config.gz 可读）。
# shellcheck disable=SC1091
# shellcheck source=lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

MODE=""
INPUT=""
OUT="${ARTIFACTS_DIR}/stock.config"

usage() {
	cat <<'EOF'
用法：
  bash scripts/extract-stock-config.sh --config <stock.config>
  bash scripts/extract-stock-config.sh --boot <boot.img>
  bash scripts/extract-stock-config.sh --kernel <Image>
  bash scripts/extract-stock-config.sh --device
可选：
  --out <path>   输出文件（默认 artifacts/stock.config）
EOF
}

while [ "$#" -gt 0 ]; do
	case "$1" in
	--config)
		MODE="config"
		INPUT="${2:-}"
		shift 2
		;;
	--boot)
		MODE="boot"
		INPUT="${2:-}"
		shift 2
		;;
	--kernel)
		MODE="kernel"
		INPUT="${2:-}"
		shift 2
		;;
	--device)
		MODE="device"
		shift
		;;
	--out)
		OUT="${2:-}"
		shift 2
		;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		usage >&2
		die "未知参数：$1"
		;;
	esac
done

[ -n "${MODE}" ] || {
	usage >&2
	die "必须指定 --config、--boot、--kernel 或 --device"
}

mkdir -p "$(dirname "${OUT}")"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

extract_from_kernel() {
	local kernel="$1"
	local extract="${KERNEL_DIR}/scripts/extract-ikconfig"

	[ -s "${kernel}" ] || return 1
	[ -f "${extract}" ] || die "找不到 ${extract}；请先运行 scripts/fetch-source.sh"

	# extract-ikconfig 会自己识别 gzip/xz/lz4/zstd 等压缩格式。
	# 用 bash 调用，避免 Windows 解压/本地源码丢失可执行位。
	if bash "${extract}" "${kernel}" >"${TMP}/config" 2>"${TMP}/extract.err" && [ -s "${TMP}/config" ]; then
		return 0
	fi
	cat "${TMP}/extract.err" >&2 || true
	return 1
}

case "${MODE}" in
config)
	[ -f "${INPUT}" ] || die "找不到配置文件：${INPUT}"
	cp -f "${INPUT}" "${OUT}"
	;;
kernel)
	[ -f "${INPUT}" ] || die "找不到内核镜像：${INPUT}"
	extract_from_kernel "${INPUT}" || die "无法从 ${INPUT} 提取 IKCONFIG"
	cp -f "${TMP}/config" "${OUT}"
	;;
boot)
	[ -f "${INPUT}" ] || die "找不到 boot 镜像：${INPUT}"
	if command -v unpack_bootimg >/dev/null 2>&1; then
		unpack_bootimg --boot_img "${INPUT}" --out "${TMP}/unpack" >/dev/null 2>&1 || true
		for k in "${TMP}/unpack/kernel" "${TMP}/unpack/boot.img-kernel"; do
			if [ -s "${k}" ] && extract_from_kernel "${k}"; then
				cp -f "${TMP}/config" "${OUT}"
				break
			fi
		done
	elif command -v magiskboot >/dev/null 2>&1; then
		(
			cd "${TMP}" || exit 1
			magiskboot unpack -h "${INPUT}" >/dev/null 2>&1 || true
		)
		for k in "${TMP}/kernel" "${TMP}/boot.img-kernel"; do
			if [ -s "${k}" ] && extract_from_kernel "${k}"; then
				cp -f "${TMP}/config" "${OUT}"
				break
			fi
		done
	else
		die "需要 unpack_bootimg 或 magiskboot 才能解包 boot.img"
	fi
	[ -s "${OUT}" ] || die "未能从 ${INPUT} 提取 IKCONFIG（可能 stock 内核未启用 CONFIG_IKCONFIG）"
	;;
device)
	command -v adb >/dev/null 2>&1 || die "找不到 adb"
	adb exec-out 'zcat /proc/config.gz' >"${OUT}" 2>/dev/null || true
	if ! grep -q '^CONFIG_' "${OUT}" 2>/dev/null; then
		adb shell 'su -c "zcat /proc/config.gz"' >"${OUT}" 2>/dev/null || true
	fi
	[ -s "${OUT}" ] || die "无法从设备读取 /proc/config.gz；可改用 --boot 提取"
	;;
esac

grep -q '^CONFIG_' "${OUT}" || die "输出 ${OUT} 不含 CONFIG_ 行，提取失败"
log "stock config 已写入：${OUT}"
printf '  行数: %s\n' "$(wc -l <"${OUT}")"
printf '  sha256: %s\n' "$(sha256sum "${OUT}" | awk '{print $1}')"
cat <<EOF

下一步：
  diff -u "${OUT}" "${ARTIFACTS_DIR}/config" | less
或只比较启用的选项：
  grep '^CONFIG_' "${OUT}" | sort > /tmp/stock.enabled
  grep '^CONFIG_' "${ARTIFACTS_DIR}/config" | sort > /tmp/build.enabled
  diff -u /tmp/stock.enabled /tmp/build.enabled | less
EOF
