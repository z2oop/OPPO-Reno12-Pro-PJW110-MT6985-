#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
# 把 Image 打包成 AnyKernel3（GKI 2.0）刷机包。
# shellcheck disable=SC1091
# shellcheck source=lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

: "${KSU_VARIANT:=none}"
: "${LTO_MODE:=thin}"
: "${KEEP_DEBUG:=0}"
: "${DEFCONFIG_MODE:=mtk}"

IMAGE="${ARTIFACTS_DIR}/Image"
[ -s "${IMAGE}" ] || die "找不到 ${IMAGE}，请先运行 scripts/build-kernel.sh"

KREL_FILE="${ARTIFACTS_DIR}/kernel-release.txt"
if [ -f "${KREL_FILE}" ]; then
	KREL="$(cat "${KREL_FILE}")"
else
	KREL="$(make -s -C "${KERNEL_DIR}" O="${OUT_DIR}" ARCH=arm64 kernelrelease)"
fi
[ -n "${KREL}" ] || die "无法确定 kernel release"

SAFE_KREL="$(printf '%s' "${KREL}" | tr -c 'A-Za-z0-9._-' '_')"
STAMP="$(date +%Y%m%d-%H%M)"
ZIP_NAME="AnyKernel3_MT6985_${SAFE_KREL}_${DEFCONFIG_MODE}_${KSU_VARIANT}_${STAMP}.zip"

AK3_DIR="${WORKSPACE}/AnyKernel3"
log "克隆 AnyKernel3（${AK3_REPO} @ ${AK3_BRANCH}）"
safe_rm_rf "${AK3_DIR}"
retry 3 10 git clone --depth 1 --single-branch --branch "${AK3_BRANCH}" "${AK3_REPO}" "${AK3_DIR}" ||
	die "克隆 AnyKernel3 失败"

[ -f "${AK3_DIR}/anykernel.sh" ] || die "AnyKernel3 缺少 anykernel.sh"
[ -f "${AK3_DIR}/tools/ak3-core.sh" ] || die "AnyKernel3 缺少 tools/ak3-core.sh"

cp -f "${IMAGE}" "${AK3_DIR}/Image"
[ -s "${AK3_DIR}/Image" ] || die "复制 Image 失败"

# 展示在刷机界面上的名称；不允许 & | 等 sed 特殊字符
KERNEL_STRING="GKI ${KREL} | OPPO Reno12 Pro (MT6985) | KSU: ${KSU_VARIANT}"
KERNEL_STRING="$(printf '%s' "${KERNEL_STRING}" | tr '|&' '  ')"
sed -i "s|^kernel.string=.*|kernel.string=${KERNEL_STRING}|" "${AK3_DIR}/anykernel.sh"
grep -q '^do.devicecheck=0' "${AK3_DIR}/anykernel.sh" || warn "AnyKernel3 未关闭机型检查"

log "生成刷机包 ${ZIP_NAME}"
(
	cd "${AK3_DIR}" || exit 1
	rm -f ./*.zip
	zip -r9 "${ARTIFACTS_DIR}/${ZIP_NAME}" anykernel.sh META-INF tools Image
)

[ -s "${ARTIFACTS_DIR}/${ZIP_NAME}" ] || die "刷机包生成失败"
( cd "${ARTIFACTS_DIR}" || exit 1; sha256sum "${ZIP_NAME}" >"${ZIP_NAME}.sha256" )

# ---------------------------------------------------------------------------
# 构建信息与 Release 说明
# ---------------------------------------------------------------------------
cat >"${ARTIFACTS_DIR}/build-info.txt" <<EOF
device=OPPO Reno12 Pro (China, PJW110, MediaTek Dimensity 9200+ / MT6985)
kernel_release=${KREL}
kernel_source=oppo-source/android_kernel_oppo_mt6985@${KERNEL_BRANCH}
kernel_commit=$(git -C "${KERNEL_DIR}" rev-parse HEAD 2>/dev/null || echo unknown)
vendor_source=oppo-source/android_kernel_modules_oppo_mt6985@${VENDOR_BRANCH}
defconfig_mode=${DEFCONFIG_MODE}
branch_tag=${KERNEL_BRANCH_TAG:-android13-5.15}
lto=${LTO_MODE}
keep_debug=${KEEP_DEBUG}
ksu=${KSU_VARIANT}
toolchain=$("${CLANG_BIN}/clang" --version 2>/dev/null | head -n 1)
build_time=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF

cat >"${ARTIFACTS_DIR}/release-notes.md" <<EOF
## GKI 5.15 for OPPO Reno12 Pro (MT6985 / PJW110)

- 内核版本：\`${KREL}\`
- 源码：\`${KERNEL_BRANCH}\` @ \`$(git -C "${KERNEL_DIR}" rev-parse --short HEAD 2>/dev/null || echo unknown)\`
- LTO：${LTO_MODE}；配置：${DEFCONFIG_MODE}；调试项：$([ "${KEEP_DEBUG}" = "1" ] && echo 保留 || echo 关闭)
- KernelSU：${KSU_VARIANT}
- 工具链：$("${CLANG_BIN}/clang" --version 2>/dev/null | head -n 1)

### 安装
1. 先备份当前 \`boot\` 分区（KernelFlasher / TWRP 均可）。
2. 用 KernelFlasher、HorizonKernelFlasher 或第三方 Recovery 刷入本 AnyKernel3 zip。
3. 重启；若无法开机，用 fastboot 回刷备份的 boot.img。

> 仅适用于中国版 Reno12 Pro（PJW110）。国际版 CPH2629 是 MT6878，请勿刷入。
> 刷机有风险，责任自负。
EOF

log "产物列表"
ls -lh "${ARTIFACTS_DIR}"
