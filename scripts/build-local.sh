#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
# 本地一键构建（Linux）。CI 中由 build-gki.yml 分步调用各脚本。
#
# 用法：
#   bash scripts/build-local.sh
#   SOURCE_DIR=/path/to/kernel bash scripts/build-local.sh
#   DEFCONFIG_MODE=stock LTO_MODE=full KERNEL_IMAGE_FORMAT=raw KEEP_DEBUG=1 KSU_VARIANT=bakasu bash scripts/build-local.sh
#   DEFCONFIG_MODE=mtk bash scripts/build-local.sh    # 旧 mgk overlay，仅对比
#   DEFCONFIG_MODE=gki bash scripts/build-local.sh    # 纯 AOSP GKI，仅对比/排错
#
# 依赖：bash、git、curl、tar、bc、bison、flex、libssl-dev、libelf-dev、
#       dwarves(pahole)、zip、python3、make、gcc；内存建议 >= 16 GiB，磁盘 >= 30 GiB。
# shellcheck disable=SC1091
# shellcheck source=lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

start="$(date +%s)"
bash "${SCRIPT_DIR}/fetch-source.sh"
bash "${SCRIPT_DIR}/fetch-toolchain.sh"
bash "${SCRIPT_DIR}/build-kernel.sh"
bash "${SCRIPT_DIR}/package-ak3.sh"
end="$(date +%s)"

log "全部完成，用时 $(((end - start) / 60)) 分钟"
ls -lh "${ARTIFACTS_DIR}"
