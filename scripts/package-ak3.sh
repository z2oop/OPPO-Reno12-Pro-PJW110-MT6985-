#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
# 把 Image / Image.lz4 打包成 AnyKernel3（GKI 2.0）刷机包。
# shellcheck disable=SC1091
# shellcheck source=lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

: "${KSU_VARIANT:=none}"
: "${LTO_MODE:=full}"
: "${KEEP_DEBUG:=1}"
: "${DEFCONFIG_MODE:=stock}"

# 未显式指定时，读取 build-kernel.sh 留下的格式标记；旧产物没有标记则按 raw。
if [ -z "${KERNEL_IMAGE_FORMAT:-}" ] && [ -f "${ARTIFACTS_DIR}/image-format.txt" ]; then
	KERNEL_IMAGE_FORMAT="$(cat "${ARTIFACTS_DIR}/image-format.txt")"
fi
: "${KERNEL_IMAGE_FORMAT:=raw}"
case "${KERNEL_IMAGE_FORMAT}" in
raw) IMAGE_NAME="Image" ;;
lz4) IMAGE_NAME="Image.lz4" ;;
*) die "KERNEL_IMAGE_FORMAT 只能是 raw 或 lz4，当前为 '${KERNEL_IMAGE_FORMAT}'" ;;
esac

IMAGE="${ARTIFACTS_DIR}/${IMAGE_NAME}"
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
ZIP_NAME="AnyKernel3_MT6985_${SAFE_KREL}_${DEFCONFIG_MODE}_${KERNEL_IMAGE_FORMAT}_${KSU_VARIANT}_${STAMP}.zip"

AK3_DIR="${WORKSPACE}/AnyKernel3"
log "克隆 AnyKernel3（${AK3_REPO} @ ${AK3_BRANCH}）"
safe_rm_rf "${AK3_DIR}"
# AK3 仓库很小，保留完整历史，确保固定提交一定可 checkout。
retry 3 10 git clone --single-branch --branch "${AK3_BRANCH}" "${AK3_REPO}" "${AK3_DIR}" ||
	die "克隆 AnyKernel3 失败"

if [ -n "${AK3_COMMIT}" ]; then
	[[ "${AK3_COMMIT}" =~ ^[0-9a-f]{40}$ ]] || die "AK3_COMMIT 必须是 40 位小写十六进制：${AK3_COMMIT}"
	if ! git -C "${AK3_DIR}" cat-file -e "${AK3_COMMIT}^{commit}" 2>/dev/null; then
		if ! retry 3 10 git -C "${AK3_DIR}" fetch --depth 1 origin "${AK3_COMMIT}"; then
			if [ "${AK3_STRICT_PIN}" = "1" ]; then
				die "无法拉取 AnyKernel3 固定提交 ${AK3_COMMIT}；可设 AK3_STRICT_PIN=0 暂时跳过"
			else
				warn "无法拉取 AnyKernel3 固定提交，继续使用 ${AK3_BRANCH} 分支 HEAD"
			fi
		fi
	fi
	if git -C "${AK3_DIR}" cat-file -e "${AK3_COMMIT}^{commit}" 2>/dev/null; then
		git -C "${AK3_DIR}" checkout -q --detach "${AK3_COMMIT}" ||
			die "切换到 AnyKernel3 提交 ${AK3_COMMIT} 失败"
		log "AnyKernel3 已固定到 ${AK3_COMMIT}"
	elif [ "${AK3_STRICT_PIN}" = "1" ]; then
		die "AnyKernel3 提交 ${AK3_COMMIT} 不存在"
	fi
fi

[ -f "${AK3_DIR}/anykernel.sh" ] || die "AnyKernel3 缺少 anykernel.sh"
[ -f "${AK3_DIR}/tools/ak3-core.sh" ] || die "AnyKernel3 缺少 tools/ak3-core.sh"

rm -f "${AK3_DIR}/Image" "${AK3_DIR}/Image.lz4"
cp -f "${IMAGE}" "${AK3_DIR}/${IMAGE_NAME}"
[ -s "${AK3_DIR}/${IMAGE_NAME}" ] || die "复制 ${IMAGE_NAME} 失败"

# 展示在刷机界面上的名称；不允许 & | 等 sed 特殊字符
KERNEL_STRING="GKI ${KREL} | OPPO Reno12 Pro (MT6985) | KSU: ${KSU_VARIANT}"
KERNEL_STRING="$(printf '%s' "${KERNEL_STRING}" | tr '|&' '  ')"
sed -i "s|^kernel.string=.*|kernel.string=${KERNEL_STRING}|" "${AK3_DIR}/anykernel.sh"

# 不依赖上游默认值：固定 boot 分区、关闭机型检查、保留 slot 自动判断。
sed -i \
	-e 's|^do.devicecheck=.*|do.devicecheck=0|' \
	-e 's|^do.check_boot_version=.*|do.check_boot_version=0|' \
	-e 's|^block=.*|block=boot|' \
	-e 's|^is_slot_device=.*|is_slot_device=auto|' \
	-e 's|^no_magisk_check=.*|no_magisk_check=1|' \
	"${AK3_DIR}/anykernel.sh"
for kv in "do.devicecheck=0" "do.check_boot_version=0" "block=boot" "is_slot_device=auto" "no_magisk_check=1"; do
	grep -q "^${kv}$" "${AK3_DIR}/anykernel.sh" || die "AnyKernel3 属性未生效：${kv}"
done

log "生成刷机包 ${ZIP_NAME}"
(
	cd "${AK3_DIR}" || exit 1
	rm -f ./*.zip
	zip -r9 "${ARTIFACTS_DIR}/${ZIP_NAME}" anykernel.sh META-INF tools "${IMAGE_NAME}"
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
image_format=${KERNEL_IMAGE_FORMAT}
lto=${LTO_MODE}
keep_debug=${KEEP_DEBUG}
ksu=${KSU_VARIANT}
ak3_commit=$(git -C "${AK3_DIR}" rev-parse HEAD 2>/dev/null || echo unknown)
ak3_requested=${AK3_COMMIT}
toolchain=$("${CLANG_BIN}/clang" --version 2>/dev/null | head -n 1)
build_time=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF

cat >"${ARTIFACTS_DIR}/release-notes.md" <<EOF
## GKI 5.15 for OPPO Reno12 Pro (MT6985 / PJW110)

- 内核版本：\`${KREL}\`
- 源码：\`${KERNEL_BRANCH}\` @ \`$(git -C "${KERNEL_DIR}" rev-parse --short HEAD 2>/dev/null || echo unknown)\`
- LTO：${LTO_MODE}；配置：${DEFCONFIG_MODE}；镜像：${KERNEL_IMAGE_FORMAT}；调试项：$([ "${KEEP_DEBUG}" = "1" ] && echo 保留 || echo 关闭)
- KernelSU：${KSU_VARIANT}
- AnyKernel3：${AK3_BRANCH} @ $(git -C "${AK3_DIR}" rev-parse --short HEAD 2>/dev/null || echo unknown)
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
