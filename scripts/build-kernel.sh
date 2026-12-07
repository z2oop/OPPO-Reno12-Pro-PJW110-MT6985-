#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
# 使用 gki_defconfig + MTK overlay（mgk_64_k515_defconfig）+ 发布向 fragment 编译 Image。
# 输入环境变量：
#   DEFCONFIG_MODE=mtk|gki  （默认 mtk：官方 gki + MTK overlay；gki：纯 AOSP GKI）
#   LTO_MODE=thin|full      （默认 thin）
#   KEEP_DEBUG=0|1          （默认 0：关闭 KASAN/KFENCE/UBSAN 等）
#   KSU_VARIANT=none|bakasu （默认 none）
#   KERNEL_SUFFIX=...       （可选，写入 CONFIG_LOCALVERSION）
#   JOBS=...                （默认 nproc）
# shellcheck disable=SC1091
# shellcheck source=lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

: "${LTO_MODE:=thin}"
: "${KEEP_DEBUG:=0}"
: "${KSU_VARIANT:=none}"
: "${KERNEL_SUFFIX:=}"
: "${DEFCONFIG_MODE:=mtk}"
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

case "${LTO_MODE}" in
thin | full) ;;
*) die "LTO_MODE 只能是 thin 或 full，当前为 '${LTO_MODE}'" ;;
esac

case "${DEFCONFIG_MODE}" in
mtk | gki) ;;
*) die "DEFCONFIG_MODE 只能是 mtk 或 gki，当前为 '${DEFCONFIG_MODE}'" ;;
esac

export PATH="${CLANG_BIN}:${PATH}"

log "构建参数"
printf '  KERNEL_DIR   = %s\n' "${KERNEL_DIR}"
printf '  OUT_DIR      = %s\n' "${OUT_DIR}"
printf '  CLANG        = %s\n' "$("${CLANG_BIN}/clang" --version | head -n 1)"
printf '  LTO_MODE     = %s\n' "${LTO_MODE}"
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

log "生成基础 gki_defconfig"
make "${MAKE_ARGS[@]}" gki_defconfig

CONFIGS=("${OUT_DIR}/.config")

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
make "${MAKE_ARGS[@]}" olddefconfig

log "关键配置检查"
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
fi
if [ "${LTO_MODE}" = "thin" ]; then
	grep -q "^CONFIG_LTO_CLANG_THIN=y" "${OUT_DIR}/.config" || die "Thin LTO 未生效"
fi
if [ "${KEEP_DEBUG}" != "1" ]; then
	grep -q "^# CONFIG_KASAN is not set" "${OUT_DIR}/.config" || warn "KASAN 未按预期关闭"
fi
if [ "${KSU_VARIANT}" = "bakasu" ]; then
	grep -q "^CONFIG_KSU=y" "${OUT_DIR}/.config" || die "CONFIG_KSU=y 未生效"
fi

log "开始编译 Image（-j${JOBS}，首次约 30-90 分钟）"
make "${MAKE_ARGS[@]}" -j"${JOBS}" Image

# ---------------------------------------------------------------------------
# 4) 校验与收集产物
# ---------------------------------------------------------------------------
IMAGE="${OUT_DIR}/arch/arm64/boot/Image"
[ -s "${IMAGE}" ] || die "编译结束但找不到 ${IMAGE}"

image_size="$(stat -c '%s' "${IMAGE}")"
[ "${image_size}" -gt 10000000 ] || die "Image 只有 ${image_size} 字节，明显异常"
log "Image 大小：$((image_size / 1024 / 1024)) MiB"
file "${IMAGE}" || true

KREL="$(cat "${OUT_DIR}/include/config/kernel.release" 2>/dev/null || make -s "${MAKE_ARGS[@]}" kernelrelease)"
log "kernel release：${KREL}"
printf '%s\n' "${KREL}" >"${BUILD_TMP}/kernel-release.txt"

mkdir -p "${ARTIFACTS_DIR}"
cp -f "${IMAGE}" "${ARTIFACTS_DIR}/Image"
cp -f "${OUT_DIR}/System.map" "${ARTIFACTS_DIR}/System.map" 2>/dev/null || warn "没有 System.map"
cp -f "${OUT_DIR}/.config" "${ARTIFACTS_DIR}/config"
cp -f "${BUILD_TMP}/kernel-release.txt" "${ARTIFACTS_DIR}/kernel-release.txt"

log "编译完成"
