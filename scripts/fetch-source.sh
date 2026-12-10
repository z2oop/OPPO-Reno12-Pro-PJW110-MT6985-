#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
# 拉取并组装内核源码：
#   1) oppo-source/android_kernel_oppo_mt6985        （内核主体，放在 kernel/）
#   2) oppo-source/android_kernel_modules_oppo_mt6985（vendor/oplus、vendor/mediatek，放在 vendor/）
#
# 目录布局必须是 Android 源码树的样子：
#   <workspace>/kernel/   <- 内核源码（Makefile、drivers/...）
#   <workspace>/vendor/   <- 模块仓库的 vendor/（与 kernel 同级！）
# 内核里的符号链接是 ../../../../vendor/...，vendor 放进 kernel/ 里面会全部悬空。
# shellcheck disable=SC1091
# shellcheck source=lib.sh
VENDOR_DIR_FROM_ENV="${VENDOR_DIR:-}"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

clone_at_commit() {
	local repo="$1" branch="$2" commit="$3" dest="$4" name="$5"
	log "克隆 ${name}：${repo}（分支 ${branch}）"
	safe_rm_rf "${dest}"
	retry 3 10 git clone --depth 1 --single-branch --branch "${branch}" "${repo}" "${dest}" ||
		die "克隆 ${name} 失败，请检查网络或仓库地址"

	if [ -n "${commit}" ]; then
		local got
		got="$(git -C "${dest}" rev-parse HEAD)"
		if [ "${got}" != "${commit}" ]; then
			warn "${name} 分支 HEAD 为 ${got}，期望 ${commit}；尝试拉取固定提交"
			if git -C "${dest}" fetch --depth 1 origin "${commit}" 2>/dev/null; then
				git -C "${dest}" checkout -q FETCH_HEAD
				got="$(git -C "${dest}" rev-parse HEAD)"
				[ "${got}" = "${commit}" ] || die "${name} 切换后 HEAD 为 ${got}，期望 ${commit}"
				log "${name} 已切换到 ${commit}"
			elif [ "${STRICT_PIN}" = "1" ]; then
				die "无法按提交拉取 ${name} @ ${commit}；调试网络问题可设 STRICT_PIN=0 后再试"
			else
				warn "无法按提交拉取，继续使用分支 HEAD（构建仍可进行，但不可复现）"
			fi
		fi
	fi
}

check_kernel_version() {
	local dir="$1"
	local v p s
	v="$(sed -n 's/^VERSION = //p' "${dir}/Makefile")"
	p="$(sed -n 's/^PATCHLEVEL = //p' "${dir}/Makefile")"
	s="$(sed -n 's/^SUBLEVEL = //p' "${dir}/Makefile")"
	log "内核源码版本：${v}.${p}.${s}（期望 ${EXPECTED_KERNEL_VERSION}）"
	if [ "${v}.${p}.${s}" != "${EXPECTED_KERNEL_VERSION}" ]; then
		if [ "${ALLOW_KERNEL_VERSION_MISMATCH:-0}" = "1" ]; then
			warn "源码版本与期望不符，继续构建（ALLOW_KERNEL_VERSION_MISMATCH=1）"
		else
			die "源码版本 ${v}.${p}.${s} 与目标 ${EXPECTED_KERNEL_VERSION} 不符"
		fi
	fi
}

check_vendor_tree() {
	local dir="$1"
	local required=(
		"oplus/kernel/boot/Makefile"
		"oplus/kernel/dfr/Makefile"
		"oplus/kernel/storage/storage_feature_in_module/Makefile"
		"oplus/kernel-5.15/drivers/gpu/drm/oplus"
		"mediatek/kernel_modules"
	)
	local p
	for p in "${required[@]}"; do
		[ -e "${dir}/${p}" ] || die "vendor 树不完整，缺少 ${p}"
	done
}

check_symlinks() {
	local dir="$1"
	local out="${WORKSPACE}/.broken_symlinks"
	find "${dir}" -path "${dir}/.git" -prune -o -xtype l -print >"${out}" 2>/dev/null || true
	if [ -s "${out}" ]; then
		warn "发现悬空符号链接（前 20 条）："
		head -n 20 "${out}" >&2
		if [ "${ALLOW_BROKEN_SYMLINKS:-0}" != "1" ]; then
			die "源码树存在悬空符号链接，编译会在 Kconfig/drivers/soc 等位置失败。可用 ALLOW_BROKEN_SYMLINKS=1 跳过检查。"
		fi
	else
		log "符号链接检查通过：没有悬空链接"
	fi
}

# 确保 <kernel 的同级>/vendor 存在且完整
ensure_vendor() {
	local kdir="$1"
	VENDOR_DIR="${VENDOR_DIR:-$(dirname "${kdir}")/vendor}"
	log "vendor 目录应为：${VENDOR_DIR}"

	if [ -d "${kdir}/vendor/oplus/kernel/boot" ] && [ ! -e "${VENDOR_DIR}" ]; then
		warn "检测到 vendor 被放在内核目录内部；符号链接要求它与内核目录同级"
		ln -s "${kdir}/vendor" "${VENDOR_DIR}" || die "无法创建符号链接 ${VENDOR_DIR}"
		log "已创建 ${VENDOR_DIR} -> ${kdir}/vendor"
	fi

	if [ -e "${VENDOR_DIR}" ]; then
		check_vendor_tree "${VENDOR_DIR}"
		log "复用已有 vendor：${VENDOR_DIR}"
		return 0
	fi

	[ -w "$(dirname "${VENDOR_DIR}")" ] || die "$(dirname "${VENDOR_DIR}") 不可写，无法放置 vendor/"
	clone_at_commit "${VENDOR_REPO}" "${VENDOR_BRANCH}" "${VENDOR_COMMIT}" \
		"${WORKSPACE}/.vendor-clone" "OPPO vendor 模块"
	mv "${WORKSPACE}/.vendor-clone/vendor" "${VENDOR_DIR}"
	safe_rm_rf "${WORKSPACE}/.vendor-clone"
	check_vendor_tree "${VENDOR_DIR}"
	log "vendor 已就绪：${VENDOR_DIR}"
}

# ---------------------------------------------------------------------------
# 模式 A：使用本地已解压的源码（SOURCE_DIR）
# ---------------------------------------------------------------------------
if [ -n "${SOURCE_DIR:-}" ]; then
	SOURCE_DIR="$(cd "${SOURCE_DIR}" && pwd)"
	[ -f "${SOURCE_DIR}/Makefile" ] || die "SOURCE_DIR 不是内核源码目录：${SOURCE_DIR}"
	log "使用本地源码：${SOURCE_DIR}"
	check_kernel_version "${SOURCE_DIR}"
	KERNEL_DIR="${SOURCE_DIR}"
	if [ -z "${VENDOR_DIR_FROM_ENV}" ]; then
		# 本地源码在任意位置时，vendor 必须放在它的父目录
		VENDOR_DIR="$(dirname "${SOURCE_DIR}")/vendor"
	fi
	ensure_vendor "${SOURCE_DIR}"
	check_symlinks "${SOURCE_DIR}"
	printf '%s\n' "${SOURCE_DIR}" >"${WORKSPACE}/.kernel_dir"
	printf '%s\n' "${VENDOR_DIR}" >"${WORKSPACE}/.vendor_dir"
	log "源码准备完成：${SOURCE_DIR}"
	exit 0
fi

# ---------------------------------------------------------------------------
# 模式 B：从 GitHub 拉取（CI 默认）
# ---------------------------------------------------------------------------
clone_at_commit "${KERNEL_REPO}" "${KERNEL_BRANCH}" "${KERNEL_COMMIT}" "${KERNEL_DIR}" "OPPO 内核"
check_kernel_version "${KERNEL_DIR}"
ensure_vendor "${KERNEL_DIR}"
check_symlinks "${KERNEL_DIR}"

printf '%s\n' "${KERNEL_DIR}" >"${WORKSPACE}/.kernel_dir"
printf '%s\n' "${VENDOR_DIR}" >"${WORKSPACE}/.vendor_dir"
log "源码准备完成：${KERNEL_DIR}"
du -sh "${KERNEL_DIR}" "${VENDOR_DIR}" 2>/dev/null || true
