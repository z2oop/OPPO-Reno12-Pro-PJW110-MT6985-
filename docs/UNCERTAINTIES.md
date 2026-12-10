# 不确定项、验证记录与排错

本文件是 [`../README.md`](../README.md) 第 10 节的展开。原则：**能复核的写证据，不能复核的明确写"不确定/未实测"**，不把推测当结论。

---

## 0. 2026-12-09 复盘：mgk 假设被原厂配置推翻（重要）

用户刷入上一版后反馈：**卡第一屏**，且编译出的内核**大小与官方不一致**。2026-12-09 对 `补充/boot_b` 做了解包和配置提取，结论改写如下：

- `补充/boot_b` 是 64 MiB Android boot v4；`header_size=1584`、`kernel_offset=4096`、`kernel_size=25226269`，kernel 为 LZ4 legacy 6 块；解出 raw Image **47,917,568 字节**。
- 用 `extract-ikconfig` 提取到 6994 行配置，版本 **Linux/arm64 5.15.197**；sha256 与 `补充/config` 完全一致（`7AAE5471...`）。这是**真实原厂配置**，不是推测。
- 原厂配置中 `CONFIG_ARCH_MEDIATEK` **未开启**，`CONFIG_MTK*` **0 个**；没有 `CONFIG_BUILD_CONFIG_FILE`、`CONFIG_ABI_MONITOR`、`CONFIG_OPLUS_MTK_DRM_GKI_NOTIFY`；`CONFIG_MODULE_SIG_ALL=y`、`CONFIG_MODULE_SIG_KEY="certs/signing_key.pem"`。
- 因此“官方 MTK GKI = gki + mgk”“纯 GKI 缺 175 个 MTK 内置项导致卡第一屏”这两个结论**不成立**。`mgk` 是另一套 OPPO MTK 构建的 overlay（`build.config.mtk.aarch64`），与 PJW110 原厂 boot 不符。
- 卡第一屏的真实原因仍未确定；优先怀疑 AVB/vbmeta、boot header/DTB 布局、5.15.180 源码 vs 5.15.197 原厂、AK3 重打包方式。见 U17–U19。
- 本版默认改为 `DEFCONFIG_MODE=stock`（直接使用 `configs/stock_5.15.197.config`），并保留 `mtk` 作为对比模式；默认 `KEEP_DEBUG=1`、Full LTO，与原厂一致。

---

## 1. 本机已经完成的验证（2026-12-06，2026-12-07 补充）

| 验证 | 方法 | 结果 |
| --- | --- | --- |
| 源码版本 | 读取 `Makefile` 第 2–4 行 | `5.15.180` |
| 官方构建常量 | 读取 `build.config.constants`、`build.config.common` | `BRANCH=android13-5.15`、`CLANG_VERSION=r450784e`、`KMI_GENERATION=8` |
| GKI 配置来源 | 与 `aosp-mirror/kernel_common` 的 `android13-5.15` 版逐行 diff | 仅 3 行差异（ZRAM/ZSMALLOC 模块化、BLK_DEV_THROTTLING） |
| OPPO/MTK 配置 | 全文检索 `gki_defconfig` 与 `补充/config` 的 `CONFIG_OPLUS_*`、`CONFIG_MTK_*` | `gki_defconfig` 0 命中；原厂配置 `CONFIG_MTK*` 也是 0，`ARCH_MEDIATEK` 未开启，仅 6 个 `CONFIG_OPLUS_*` 为 y |
| 原厂 boot 配置 | 解包 `补充/boot_b`，`extract-ikconfig`，与 `补充/config` 比对 | 5.15.197、6994 行；sha256 完全一致；raw Image 47,917,568 B |
| mgk overlay 统计 | 统计 `mgk_64_k515_defconfig` | 1052 行，175 个活动 `=y`、712 个活动 `=m`（另有 2/6 个被注释项，旧统计 177/718 含注释）；它是 `build.config.mtk.aarch64` 的 overlay，不是 PJW110 stock |
| 公开 zip 完整性 | 列出 87891 个 zip 条目，检索 `vendor/` | 0 个 `vendor/` 条目 |
| 悬空符号链接 | 解压后递归检查 `LinkType` | 34 个指向 `vendor/`，合并前全部悬空 |
| vendor 仓库覆盖度 | 取模块仓库 recursive tree（10720 条），逐一比对 34 个目标 | 34/34 存在 |
| 模块保护符号表 | 读取 `android/abi_gki_modules_protected`、`..._exports` | 只有表头，无实际符号，保护检查不会拦模块 |
| 工作流语法 | `actionlint v1.7.12`（2026-12-06 版）；2026-12-09 修改后仅用 PyYAML 解析 YAML 结构 | 旧版通过；当前版本 YAML 结构可解析，未重跑 actionlint |
| Shell 语法/风格 | `shellcheck 0.11.0 -s bash -x`（2026-12-09 修改后） | 7 个脚本当时全部通过；之后又加了 stock 模式，本机没有 bash/shellcheck，未能重跑，需在 CI 首次运行时复核 |
| GitHub 分支 | GitHub API 查询两个仓库 | 分支存在；内核 `bd56ea5e...`、vendor `e3d77f59...`，同日同步 16.0.2.401 |

**没有完成**：

- 没有真正编译过（本机 Windows，未安装 WSL 发行版/Docker，无法跑 Linux 内核构建）；
- 没有在 GitHub Actions 跑过（没有可用的测试仓库/令牌）；
- 没有在真机刷入过（卡第一屏来自用户反馈，不是本机日志）；
- 没有实际下载过 AOSP Clang r450784e（本机网络无法访问 `android.googlesource.com`）。

因此本文所有"应该/预计"都只能算工程判断，不是实测结论。


---

## 2. 逐项不确定

### U1 工作流能否一次跑通

- **状态**：未实测。
- **依据**：脚本按 OPPO 源码结构、AOSP 常用编译参数编写，并做了静态检查；但依赖下载、Kbuild 行为、内存/磁盘都只能在真实 runner 上验证。
- **影响**：可能首次运行失败（依赖、路径、超时、OOM）。
- **验证**：直接跑 `workflow_dispatch`，保留完整日志。
- **失败时**：见第 4 节常见错误。

### U2 刷入后能否开机

- **状态**：已实测失败一次（用户反馈上一版卡第一屏），stock 修正版未再测。
- **依据**：原厂配置已从 `补充/boot_b` 提取，确认没有 `mgk` 的 MTK 内置项；上一版“缺 175 个 =y”解释不成立。
- **影响**：若仍卡第一屏，优先排查 AVB/vbmeta、boot header/DTB、5.15.180 vs 5.15.197、AK3 重打包，见 U17/U19。
- **验证**：备份 boot 后刷入；失败回刷。
- **失败时**：`fastboot flash boot boot_backup.img`；必要时处理 vbmeta（见 README 8.3）。

### U3 原厂 GKI 是否就用这份 `gki_defconfig`

- **状态**：**否**。原厂配置是 `补充/config`（5.15.197），不是 `gki_defconfig + mgk`。
- **依据**：
  - 原厂配置 `CONFIG_ARCH_MEDIATEK` 未开启，`CONFIG_MTK*` 0 个；
  - 没有 `CONFIG_BUILD_CONFIG_FILE`/`CONFIG_ABI_MONITOR`/`CONFIG_OPLUS_MTK_DRM_GKI_NOTIFY`；
  - `CONFIG_MODULE_SIG_ALL=y` 且 key 为 `certs/signing_key.pem`，与 `mgk` 相反；
  - `mgk` 是 `build.config.mtk.aarch64` 的 overlay，只适用于另一类构建。
- **影响**：`mtk` 模式会引入原厂没有的 MTK 内置项，可能改变启动行为；默认已切到 `stock`。
- **验证**：对比 `artifacts/config` 与 `补充/config`；再刷入验证。
- **缓解**：`stock` 模式保留原厂选项；若源码 5.15.180 缺少 5.15.197 的符号，`olddefconfig` 会调整，需看日志。

### U4 关闭 KASAN/KFENCE/UBSAN 是否与原厂一致

- **状态**：原厂配置**开启**这些调试项；关闭是主动偏离。
- **依据**：`补充/config`：`CONFIG_KASAN=y`、`CONFIG_KFENCE=y`、`CONFIG_UBSAN=y`、`CONFIG_PAGE_OWNER=y`、`CONFIG_DEBUG_MEMORY_INIT=y`。
- **影响**：不影响模块 CRC；关闭后镜像更小、性能更好，但与原厂不一致，可能掩盖早期内存问题。
- **验证**：对比 `artifacts/config` 的 `CONFIG_KASAN` 等。
- **建议**：首次 bring-up 用 `keep_debug=true`；确认能开机后再评估关闭。

### U5 模块 CRC / KMI 是否与原厂完全一致

- **状态**：无法保证，只能最大化兼容。
- **依据**：
  - `CONFIG_MODVERSIONS=y`，模块加载时校验每个符号的 CRC；
  - CRC 由 `genksyms` 根据导出符号的类型签名生成，与源码、配置中的类型定义有关；
  - 同源码、同 5.15.180、同 `stock` 配置是能做到的最接近条件；但原厂是 5.15.197，仍可能有差异；编译器版本/LTO/KASAN 一般不影响 CRC，但不是数学证明。
- **影响**：若不一致，`dmesg` 会出现 `disagrees about version of symbol`，相关模块加载失败，可能无法开机。
- **验证**：刷入后 `adb shell dmesg | grep -iE "disagrees|version magic|Unknown symbol"`。
- **失败时**：只能改用与原厂完全一致的源码/config/工具链，或改刷 OKI 内核；不能靠改版本字符串解决。

### U6 `mgk` overlay 是否与原厂一致

- **状态**：**否**。原厂配置没有 `mgk` 的 MTK 内置项。
- **依据**：`补充/config` 中 `CONFIG_ARCH_MEDIATEK` 未开启、`CONFIG_MTK*` 0 个、无 `OPLUS_MTK_DRM_GKI_NOTIFY`；`mgk` 的这些项只属于 `build.config.mtk.aarch64` 构建。
- **影响**：继续用 `mtk` 会引入原厂未启用的平台/显示/功耗代码，可能改变启动行为。
- **验证**：对比 `artifacts/config` 与 `补充/config`；或刷入后看 dmesg/功能。


### U7 AOSP Clang r450784e 下载地址

- **状态**：未直接验证（本机网络访问 `android.googlesource.com` 超时/被阻断）。
- **依据**：URL 采用 AOSP gitiles 的标准目录归档格式；`r450784e` 确实是 `android13-5.15` 的 `CLANG_VERSION`。
- **影响**：若 404/超时，脚本会尝试第二个 URL，再失败则回退 Ubuntu `clang-14`。
- **验证**：看 Actions 日志中 `下载 Clang r450784e` 与 `clang version` 输出。
- **注意**：回退的发行版 clang 是 14.0.6，不是 AOSP 的 14.0.7，可能有细微差异，但通常可编译。

### U8 源码克隆耗时/磁盘

- **状态**：未实测。
- **依据**：内核仓库 GitHub 显示约 2.0 GB（含历史），`--depth 1` 只取当前树；vendor 仓库约 229 MB 文件、10720 个条目。
- **影响**：clone 可能 5–15 分钟；磁盘峰值约 10–15 GB。
- **缓解**：工作流先删除 dotnet/android/ghc/CodeQL 释放约 20 GB；超时设 360 分钟。

### U9 AnyKernel3 对 MT6985 的兼容性

- **状态**：未实测。
- **依据**：`WildKernels/AnyKernel3` 的 `gki-2.0` 分支是社区广泛使用的 GKI 2.0 打包脚本，默认 `block=boot`、`do.devicecheck=0`、`patch_vbmeta_flag=auto`；本工程只替换 `Image` 或 `Image.lz4`。
- **影响**：可能无法正确解包/回包 MT6985 的 boot header。
- **验证**：刷入测试；或先用 magiskboot 手动解包确认 header 版本。
- **备选**：换 `cctv18/AnyKernel3`（参考项目使用）或手工制作 boot.img。

### U10 BakaSU 集成

- **状态**：未实测，默认关闭。
- **依据**：BakaSU 官方 `kernel/setup.sh` 支持把 KernelSU 放进 `drivers/kernelsu`，并修改 `drivers/Makefile`、`drivers/Kconfig`；5.15 GKI 属于其支持范围。
- **影响**：可能编译失败、或开机后管理器不识别。
- **验证**：先用 `none` 跑通基础内核，再单独跑 `bakasu`。
- **注意**：BakaSU 从 `main` 分支实时拉取，版本不固定。

### U11 本地 zip（16.0.0）与 GitHub 分支（16.0.2.401）的版本差

- **状态**：确定存在差异（提交信息与 zip 名称不同），且原厂 boot 配置是 5.15.197、源码是 5.15.180。
- **依据**：本地 zip 名称 `..._b_16.0.0_reno12_pro`；GitHub 分支最新提交是 `PJW110_16.0.2.401(CN01)`；`补充/config` 显示 5.15.197。
- **影响**：若手机仍停在 16.0.0，用 16.0.2.401 的源码编出的 GKI Image 与原厂 vendor 模块可能有细微不匹配；5.15.197 的配置项在 5.15.180 上会被 olddefconfig 调整。
- **缓解**：
  - 默认用 GitHub 分支并 pin commit；
  - 要严格对应 16.0.0，可把本地 zip 放到自己的 Release，用 `SOURCE_DIR` 本地构建（脚本会补 vendor），或改 `KERNEL_COMMIT`/`VENDOR_COMMIT` 为对应版本（需自行确认 commit）。

### U12 ColorOS 16 的 AVB / vbmeta 策略

- **状态**：未验证。
- **影响**：刷入后可能因校验失败无法启动；AnyKernel3 的 `patch_vbmeta_flag=auto` 只处理 boot header 里的 flag，不一定覆盖 ColorOS 的完整校验链。
- **验证**：刷入测试；失败时按 README 8.3 处理。

### U13 模块签名/保护检查

- **状态**：已核对源码，风险低。
- **依据**：
  - `kernel/module.c` 第 274 行：定义了 `MODULE_SIG_PROTECT` 时 `sig_enforce` 恒为 false，不会强制签名；
  - `android/abi_gki_modules_protected`、`..._exports` 只有表头，没有实际符号，`gki_is_module_protected_symbol()` 永远返回 false；
  - 因此原厂模块即使不是用我们的 key 签名，也不会因签名/保护符号被拒绝。
- **仍需注意**：若 OPPO 在别的分支填了保护符号表，结论会变；本分支为空。

### U14 plain make 与 OPPO 官方 Bazel/build.sh 的差异

- **状态**：未实测。
- **依据**：官方 `Android.mk` 走 `./build/build.sh`，需要 `kernel/build/`、生成的 build.config、BoardConfig；公开 zip 没有 `build/`，所以本工程改用 plain make。
- **影响**：可能缺少 Bazel 才生成的某些文件，或编译参数不同；目前检查到的生成物（`gki_module_*.h`）都有 in-tree 规则，不依赖 `build/`。
- **验证**：首次编译日志。

### U15 内核版本字符串

- **状态**：未实测，仅按脚本推断。
- **依据**：`Makefile` 把 `BRANCH`、`KMI_GENERATION` 传给 `scripts/setlocalversion`；本工程传 `android13-5.15` / `8`，OPPO 的脚本还会加 `-o` 后缀，最终预计类似 `5.15.180-android13-8-o-g<hash>`。
- **影响**：仅显示；按 U5/F8，版本段不决定模块加载。
- **验证**：看 `artifacts/kernel-release.txt`。

### U16 页大小是否为 4K

- **状态**：**原厂配置已确认 4K**（`CONFIG_ARM64_4K_PAGES=y`）。
- **依据**：`补充/config`；本工程 fragment 也显式写 `CONFIG_ARM64_4K_PAGES=y`。
- **影响**：不需要再按 16K 构建；若源码/配置被误改为 16K，会无法启动。
- **验证**：`adb shell getconf PAGE_SIZE`，期望 `4096`。

### U17 AVB / vbmeta 是否会导致卡第一屏

- **状态**：未验证，但与“配置缺内置驱动”是两条独立的失败路径。
- **依据**：修改 boot.img 后，vbmeta 中的 boot hash 不再匹配；AnyKernel3 的 `patch_vbmeta_flag=auto` 只改 boot header 里的 flag，不保证覆盖 ColorOS 的校验链。
- **影响**：bootloader 可能拒绝启动或卡 logo。
- **验证/处理**：
  ```bash
  fastboot --disable-verity --disable-verification flash vbmeta vbmeta.img
  fastboot flash boot boot_new.img
  ```
  （需使用与当前系统匹配的官方 vbmeta；不同 ColorOS 版本分区/策略可能不同。）

### U18 产物大小与官方不一致

- **状态**：上一版实际出现（纯 GKI 明显偏小）；stock 版未实测。
- **依据**：原厂 boot 内 kernel 解压后是 **47,917,568 B**；原厂配置已提取，stock 模式应接近该值。旧“缺 mgk 175 个 =y”解释已被推翻。
- **验证**：
  ```bash
  magiskboot unpack 补充/boot_b        # 得到 kernel（LZ4 legacy）
  magiskboot decompress kernel kernel.raw
  ls -l kernel.raw artifacts/Image
  ```
  若仍差很多，先比较 `artifacts/config` 与 `补充/config`，看 5.15.197 的符号是否被 olddefconfig 丢弃；不要再靠加 `mgk` 选项。
- **注意**：原厂 boot 的 kernel 是 LZ4 legacy 压缩，不能直接拿 boot.img 总大小与 raw `Image` 比。

### U19 DTB / boot header 是否被 AK3 保留

- **状态**：未实测。
- **依据**：`WildKernels/AnyKernel3` 的 `gki-2.0` 的 `ak3-core.sh` 有 `kernel_dtb`/`dtb` 处理分支，理论上会保留原 boot.img 的 DTB；但 MTK 的 appended DTB、header v4 变体未逐一验证。
- **影响**：DTB 丢失会在极早期卡第一屏，且没有任何内核日志。
- **验证**：用 `magiskboot unpack` 官方 boot.img，看 `dtb`/`kernel_dtb` 是否存在；刷入后若仍卡屏，改用官方 boot.img 手工 repack：
  ```bash
  magiskboot unpack stock_boot.img
  cp artifacts/Image kernel
  magiskboot repack stock_boot.img new_boot.img
  fastboot flash boot new_boot.img
  ```



---

## 3. 如何拿到原厂配置做对比

如果手机已 root：

```bash
adb shell su -c "zcat /proc/config.gz" > stock_config
```

如果只有 boot.img：

```bash
# 需要可用的 unpack_bootimg / magiskboot
python3 unpack_bootimg.py --boot_img boot.img --out boot_out
# 内核在 boot_out/kernel；尝试提取内嵌配置
./scripts/extract-ikconfig boot_out/kernel > stock_config
```

然后对比：

```bash
diff -u stock_config artifacts/config | less
```

重点看：

- `CONFIG_KASAN`、`CONFIG_KFENCE`、`CONFIG_UBSAN`、`CONFIG_PAGE_OWNER`
- `CONFIG_LTO_CLANG_FULL` / `CONFIG_LTO_CLANG_THIN`
- `CONFIG_OPLUS_*`、`CONFIG_MTK_*`
- `CONFIG_LOCALVERSION`

> 注意：OPPO 量产内核可能关闭 `CONFIG_IKCONFIG_PROC`，此时拿不到 `/proc/config.gz`；这不代表构建失败。

---

## 4. 首次构建常见错误

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| `No rule to make target 'drivers/soc/oplus/dfr/'` | vendor 未合并/不完整 | 重新跑 `fetch-source.sh`；确认与 `kernel/` 同级的 `vendor/oplus/kernel/dfr` 存在 |
| `clang: command not found` | 工具链路径未生效 | 检查 `toolchain/clang/bin/clang`；重跑 `fetch-toolchain.sh` |
| `BTF: .tmp_vmlinux.btf: pahole ... failed` | pahole 版本/内存问题 | 安装 `dwarves`；或在 fragment 加 `# CONFIG_DEBUG_INFO_BTF is not set` |
| `error: implicit function declaration` | 用了 Clang 16+ 编 5.15 | 用 r450784e / clang-14，不要用新版 clang |
| `Killed` / OOM | Full LTO 链接内存不足 | 保持默认 8 GiB swap；仍 OOM 则改 `lto=thin`；降低 `JOBS`；runner 内存 ≥ 16 GB |
| `Value requested for CONFIG_LTO_CLANG_FULL not in final .config` | `merge_config` 对 choice 的常规告警 | 可忽略，只要 `.config` 里 THIN=y |
| `git clone` 超时 | 网络 | 重跑；脚本自身有 3 次重试 |
| `fatal: could not read Username` | 仓库地址错误/私有 | 确认两个仓库都是公开的 oppo-source 地址 |
| `Image` 比官方 47.9 MB 小很多 | stock 配置被 olddefconfig 丢弃过多，或源码 5.15.180 缺少 5.15.197 选项 | 对比 `artifacts/config` 与 `补充/config`；看日志里的版本警告；不要改用 `mtk` 掩盖问题 |
| 模块签名报 `certs/signing_key.pem` 不存在 | stock 配置引用该文件，公开源码只有 `certs/mtk_signing_key.pem` | 只构建 Image 通常不触发；构建模块需补密钥或改 `CONFIG_MODULE_SIG_KEY`（U20） |
| 刷入后卡第一屏、无 adb | AVB / DTB / 版本差（U17/U19/U5），不再是“缺 MTK 内置驱动” | 先确认 stock 配置与 Image 大小；再试禁用 vbmeta 校验；最后用官方 boot.img 手工 repack |
| 刷入后 `Failed to load module ... disagrees about version of symbol` | CRC 不匹配（U5） | 回刷 boot；考虑换配置/工具链或 OKI |

---

## 5. 结论

这套工程把**能从公开资料确认的部分**都做成了可复核的脚本和注释；**不能确认的部分**集中在“5.15.180 源码能否吃下 5.15.197 配置”和“真机/CI 实跑”两件事上。建议按以下顺序推进：

1. 用默认参数（`defconfig=stock`、`ksu=none`、`lto=full`、`kernel_image_format=raw`、`keep_debug=true`）跑一次，确认能产出 `Image` 和 AK3 zip；
2. 对比 `artifacts/config` 与 `补充/config`，记录 olddefconfig 丢弃/改写的 5.15.197 选项；对比 raw Image 与 47,917,568 B；
3. 备份 boot、处理 vbmeta 后刷入，验证能否开机；
4. 若仍卡第一屏，改用官方 boot.img 手工 repack（U19），排除 AK3/DTB 因素；
5. 需要 root 再单独测试 `bakasu`。
