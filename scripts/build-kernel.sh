#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
# 使用 stock 配置 / gki_defconfig + MTK overlay + 发布向 fragment 编译内核镜像。
# 输入环境变量：
#   DEFCONFIG_MODE=stock|mtk|gki （默认 stock：原厂 5.15.197 配置；mtk：gki + mgk overlay；gki：纯 AOSP）
#   LTO_MODE=thin|full          （默认 full：与原厂 CONFIG_LTO_CLANG_FULL=y 一致）
#   KERNEL_IMAGE_FORMAT=raw|lz4 （默认 raw：Image；lz4：Image.lz4）
#   KEEP_DEBUG=0|1              （默认 1：保留原厂 KASAN/KFENCE/UBSAN 等调试项）
#   KSU_VARIANT=none|bakasu     （默认 none）
#   KERNEL_SUFFIX=...           （可选，写入 CONFIG_LOCALVERSION）
#   JOBS=...                    （默认 nproc）
# shellcheck disable=SC1091
# shellcheck source=lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

: "${LTO_MODE:=full}"
: "${KERNEL_IMAGE_FORMAT:=raw}"
: "${KEEP_DEBUG:=1}"
: "${KSU_VARIANT:=none}"
: "${KERNEL_SUFFIX:=}"
: "${DEFCONFIG_MODE:=stock}"
: "${KERNEL_BRANCH_TAG:=android13-5.15}"
JOBS="${JOBS:-$(nproc)}"

case "${KERNEL_BRANCH_TAG}" in
android[0-9]*-[0-9.]*) ;;
*) die "KERNEL_BRANCH_TAG 格式应类似 android13-5.15，当前为 '${KERNEL_BRANCH_TAG}'" ;;
esac

case "${KERNEL_SUFFIX}" in
*[!A-Za-z0-9._-]*) die "KERNEL_SUFFIX 只能包含字母、数字、点、下划线、连字符：'${KERNEL_SUFFIX}'" ;;
esac

[ -f "${KERNEL_DIR}/Makefile" ] || die "找不到内核源码：${KERNEL_DIR}（先运行 scripts/fetch-source.sh）"
[ -x "${CLANG_BIN}/clang" ] || die "找不到 clang：${CLANG_BIN}（先运行 scripts/fetch-toolchain.sh）"

if [ "${DEFCONFIG_MODE}" = "stock" ]; then
	SRC_VERSION="$(awk -F' = ' '/^VERSION =/{v=$2} /^PATCHLEVEL =/{p=$2} /^SUBLEVEL =/{s=$2} END{print v"."p"."s}' "${KERNEL_DIR}/Makefile")"
	if [ "${SRC_VERSION}" != "5.15.197" ]; then
		warn "原厂配置来自 5.15.197，而当前源码是 ${SRC_VERSION}；olddefconfig 会丢弃/调整不存在的选项"
	fi
fi

case "${LTO_MODE}" in
thin | full) ;;
*) die "LTO_MODE 只能是 thin 或 full，当前为 '${LTO_MODE}'" ;;
esac

case "${KERNEL_IMAGE_FORMAT}" in
raw | lz4) ;;
*) die "KERNEL_IMAGE_FORMAT 只能是 raw 或 lz4，当前为 '${KERNEL_IMAGE_FORMAT}'" ;;
esac
if [ "${KERNEL_IMAGE_FORMAT}" = "lz4" ]; then
	command -v lz4 >/dev/null 2>&1 || die "KERNEL_IMAGE_FORMAT=lz4 但找不到 lz4 命令"
fi

STOCK_CONFIG="${WORKSPACE}/configs/stock_5.15.197.config"
case "${DEFCONFIG_MODE}" in
stock | mtk | gki) ;;
*) die "DEFCONFIG_MODE 只能是 stock、mtk 或 gki，当前为 '${DEFCONFIG_MODE}'" ;;
esac
if [ "${DEFCONFIG_MODE}" = "stock" ]; then
	[ -f "${STOCK_CONFIG}" ] || die "找不到原厂配置：${STOCK_CONFIG}"
fi

export PATH="${CLANG_BIN}:${PATH}"

log "构建参数"
printf '  KERNEL_DIR   = %s\n' "${KERNEL_DIR}"
printf '  OUT_DIR      = %s\n' "${OUT_DIR}"
printf '  CLANG        = %s\n' "$("${CLANG_BIN}/clang" --version | head -n 1)"
printf '  LTO_MODE     = %s\n' "${LTO_MODE}"
printf '  IMAGE_FORMAT = %s\n' "${KERNEL_IMAGE_FORMAT}"
printf '  DEFCONFIG    = %s\n' "${DEFCONFIG_MODE}"
printf '  KEEP_DEBUG   = %s\n' "${KEEP_DEBUG}"
printf '  KSU_VARIANT  = %s\n' "${KSU_VARIANT}"
printf '  KERNEL_SUFFIX= %s\n' "${KERNEL_SUFFIX}"
printf '  JOBS         = %s\n' "${JOBS}"

# ---------------------------------------------------------------------------
# 1) 可选的 KernelSU（BakaSU）集成
# ---------------------------------------------------------------------------
if [ "${KSU_VARIANT}" = "bakasu" ]; then
	log "集成 BakaSU（官方 setup.sh，会修改源码树：drivers/Makefile、drivers/Kconfig）"
	( cd "${KERNEL_DIR}" || exit 1
	  curl -fsSL "https://raw.githubusercontent.com/Baka-SU/BakaSU/main/kernel/setup.sh" | bash -s main ) ||
		die "BakaSU 集成失败"
elif [ "${KSU_VARIANT}" != "none" ]; then
	die "KSU_VARIANT 只能是 none 或 bakasu，当前为 '${KSU_VARIANT}'"
fi

# ---------------------------------------------------------------------------
# 2) 生成配置 fragment
# ---------------------------------------------------------------------------
BUILD_TMP="${WORKSPACE}/.build"
mkdir -p "${BUILD_TMP}"
FRAG="${BUILD_TMP}/gki_release.fragment"
{
	echo "# 由 scripts/build-kernel.sh 自动生成，请勿手改"
	cat "${WORKSPACE}/configs/gki_release.fragment"
	echo ""
	if [ "${LTO_MODE}" = "thin" ]; then
		echo "CONFIG_LTO_CLANG_THIN=y"
		echo "# CONFIG_LTO_CLANG_FULL is not set"
	else
		echo "CONFIG_LTO_CLANG_FULL=y"
		echo "# CONFIG_LTO_CLANG_THIN is not set"
	fi
	echo "CONFIG_CFI_CLANG=y"
	if [ "${KEEP_DEBUG}" != "1" ]; then
		echo "# CONFIG_KASAN is not set"
		echo "# CONFIG_KFENCE is not set"
		echo "# CONFIG_UBSAN is not set"
		echo "# CONFIG_PAGE_OWNER is not set"
		echo "# CONFIG_DEBUG_MEMORY_INIT is not set"
	fi
	if [ "${KSU_VARIANT}" = "bakasu" ]; then
		echo "CONFIG_KSU=y"
	fi
	if [ -n "${KERNEL_SUFFIX}" ]; then
		echo "CONFIG_LOCALVERSION=\"-${KERNEL_SUFFIX}\""
	fi
} >"${FRAG}"

log "fragment 内容"
cat "${FRAG}"

# ---------------------------------------------------------------------------
# 3) 配置与编译
# ---------------------------------------------------------------------------
MAKE_ARGS=(
	-C "${KERNEL_DIR}"
	O="${OUT_DIR}"
	ARCH=arm64
	LLVM=1
	LLVM_IAS=1
	CC=clang
	LD=ld.lld
	AR=llvm-ar
	NM=llvm-nm
	OBJCOPY=llvm-objcopy
	OBJDUMP=llvm-objdump
	READELF=llvm-readelf
	STRIP=llvm-strip
	CROSS_COMPILE=aarch64-linux-gnu-
	BRANCH="${KERNEL_BRANCH_TAG}"
	KMI_GENERATION=8
	KCFLAGS=-D__ANDROID_COMMON_KERNEL__
)

if [ "${CLEAN:-1}" = "1" ]; then
	log "清理输出目录"
	safe_rm_rf "${OUT_DIR}"
fi
mkdir -p "${OUT_DIR}"

if [ "${DEFCONFIG_MODE}" = "stock" ]; then
	log "使用原厂配置作为基线：${STOCK_CONFIG}"
	cp -f "${STOCK_CONFIG}" "${OUT_DIR}/.config"
	CONFIGS=("${OUT_DIR}/.config")
else
	log "生成基础 gki_defconfig"
	make "${MAKE_ARGS[@]}" gki_defconfig
	CONFIGS=("${OUT_DIR}/.config")
fi

if [ "${DEFCONFIG_MODE}" = "mtk" ]; then
	OVERLAY_SRC="${KERNEL_DIR}/arch/arm64/configs/mgk_64_k515_defconfig"
	[ -f "${OVERLAY_SRC}" ] || die "找不到 MTK overlay：${OVERLAY_SRC}"
	OVERLAY="${BUILD_TMP}/mgk_64_k515.overlay"
	# CONFIG_BUILD_CONFIG_FILE 是 OPPO 构建脚本的元数据，不是 Kconfig 符号
	grep -v -E '^CONFIG_BUILD_CONFIG_FILE=' "${OVERLAY_SRC}" >"${OVERLAY}" || true
	log "叠加 MTK 官方 overlay：mgk_64_k515_defconfig"
	CONFIGS+=("${OVERLAY}")
fi
CONFIGS+=("${FRAG}")

log "合并配置（base + ${DEFCONFIG_MODE} overlay + 发布 fragment）"
(
	cd "${KERNEL_DIR}" || exit 1
	scripts/kconfig/merge_config.sh -m -O "${OUT_DIR}" "${CONFIGS[@]}"
)

# stock 配置来自 OPPO 构建机，CONFIG_UNUSED_KSYMS_WHITELIST 指向
# /work/.../abi_symbollist.raw；CI/本地没有这个文件，gen_autoksyms.sh 会直接失败。
# 这里没有 build/abi 脚本生成它，所以关闭 KSM 裁剪（导出全部符号，vendor 模块兼容性更好）。
"${KERNEL_DIR}/scripts/config" --file "${OUT_DIR}/.config" \
	-d TRIM_UNUSED_KSYMS \
	--set-str UNUSED_KSYMS_WHITELIST "" ||
	die "清理 CONFIG_TRIM_UNUSED_KSYMS / UNUSED_KSYMS_WHITELIST 失败"

make "${MAKE_ARGS[@]}" olddefconfig

log "关键配置检查"
if grep -q '^CONFIG_TRIM_UNUSED_KSYMS=y' "${OUT_DIR}/.config"; then
	die "CONFIG_TRIM_UNUSED_KSYMS 仍为 y，autoksyms 会再次失败"
fi
if grep -q '^CONFIG_UNUSED_KSYMS_WHITELIST=' "${OUT_DIR}/.config"; then
	warn "CONFIG_UNUSED_KSYMS_WHITELIST 仍存在（TRIM 已关闭，通常不会再生效）"
fi
for opt in CONFIG_ARM64_4K_PAGES CONFIG_MODVERSIONS CONFIG_CFI_CLANG; do
	grep -q "^${opt}=y" "${OUT_DIR}/.config" || warn "期望 ${opt}=y，但 .config 中未生效"
done
if [ "${DEFCONFIG_MODE}" = "mtk" ]; then
	grep -q '^CONFIG_ARCH_MEDIATEK=y' "${OUT_DIR}/.config" ||
		die "MTK overlay 未生效（CONFIG_ARCH_MEDIATEK 不是 y），不能继续"
	grep -q '^CONFIG_OPLUS_MTK_DRM_GKI_NOTIFY=y' "${OUT_DIR}/.config" ||
		warn "CONFIG_OPLUS_MTK_DRM_GKI_NOTIFY 未生效，显示相关内置驱动可能缺失"
	grep -q '^CONFIG_MODULE_SIG_KEY="certs/mtk_signing_key.pem"' "${OUT_DIR}/.config" ||
		warn "CONFIG_MODULE_SIG_KEY 不是 MTK 密钥，原厂模块签名可能不被信任"
else
	grep -q '^# CONFIG_ARCH_MEDIATEK is not set' "${OUT_DIR}/.config" ||
		warn "非 mtk 模式中 CONFIG_ARCH_MEDIATEK 不是关闭状态，请核对基线配置"
	if [ "${DEFCONFIG_MODE}" = "stock" ] &&
		grep -q '^CONFIG_MODULE_SIG_KEY="certs/signing_key.pem"' "${OUT_DIR}/.config" &&
		[ ! -f "${KERNEL_DIR}/certs/signing_key.pem" ]; then
		warn "stock 配置引用 certs/signing_key.pem，但公开源码只有 certs/mtk_signing_key.pem"
		warn "本次只构建 Image 通常不触发；若要构建模块/签名，需补密钥或改 CONFIG_MODULE_SIG_KEY"
	fi
fi
if [ "${LTO_MODE}" = "thin" ]; then
	grep -q "^CONFIG_LTO_CLANG_THIN=y" "${OUT_DIR}/.config" || die "Thin LTO 未生效"
else
	grep -q "^CONFIG_LTO_CLANG_FULL=y" "${OUT_DIR}/.config" || die "Full LTO 未生效"
fi
if [ "${KEEP_DEBUG}" != "1" ]; then
	grep -q "^# CONFIG_KASAN is not set" "${OUT_DIR}/.config" || warn "KASAN 未按预期关闭"
else
	grep -q "^CONFIG_KASAN=y" "${OUT_DIR}/.config" || warn "KEEP_DEBUG=1 但 KASAN 未生效"
fi
if [ "${KSU_VARIANT}" = "bakasu" ]; then
	grep -q "^CONFIG_KSU=y" "${OUT_DIR}/.config" || die "CONFIG_KSU=y 未生效"
fi

IMAGE_NAME="Image"
if [ "${KERNEL_IMAGE_FORMAT}" = "lz4" ]; then
	IMAGE_NAME="Image.lz4"
fi

log "开始编译 ${IMAGE_NAME}（-j${JOBS}，首次约 30-90 分钟）"
make "${MAKE_ARGS[@]}" -j"${JOBS}" "${IMAGE_NAME}"

# ---------------------------------------------------------------------------
# 4) 校验与收集产物
# ---------------------------------------------------------------------------
IMAGE="${OUT_DIR}/arch/arm64/boot/${IMAGE_NAME}"
[ -s "${IMAGE}" ] || die "编译结束但找不到 ${IMAGE}"

image_size="$(stat -c '%s' "${IMAGE}")"
if [ "${KERNEL_IMAGE_FORMAT}" = "raw" ]; then
	[ "${image_size}" -gt 10000000 ] || die "Image 只有 ${image_size} 字节，明显异常"
else
	[ "${image_size}" -gt 1000000 ] || die "Image.lz4 只有 ${image_size} 字节，明显异常"
fi
log "${IMAGE_NAME} 大小：$((image_size / 1024 / 1024)) MiB"
file "${IMAGE}" || true

KREL="$(cat "${OUT_DIR}/include/config/kernel.release" 2>/dev/null || make -s "${MAKE_ARGS[@]}" kernelrelease)"
log "kernel release：${KREL}"
printf '%s\n' "${KREL}" >"${BUILD_TMP}/kernel-release.txt"
printf '%s\n' "${KERNEL_IMAGE_FORMAT}" >"${BUILD_TMP}/image-format.txt"

mkdir -p "${ARTIFACTS_DIR}"
rm -f "${ARTIFACTS_DIR}/Image" "${ARTIFACTS_DIR}/Image.lz4"
cp -f "${IMAGE}" "${ARTIFACTS_DIR}/${IMAGE_NAME}"
cp -f "${OUT_DIR}/System.map" "${ARTIFACTS_DIR}/System.map" 2>/dev/null || warn "没有 System.map"
cp -f "${OUT_DIR}/.config" "${ARTIFACTS_DIR}/config"
cp -f "${BUILD_TMP}/kernel-release.txt" "${ARTIFACTS_DIR}/kernel-release.txt"
cp -f "${BUILD_TMP}/image-format.txt" "${ARTIFACTS_DIR}/image-format.txt"

log "编译完成"
