# 不确定项、验证记录与排错

本文件是 [`../README.md`](../README.md) 第 10 节的展开。原则：**能复核的写证据，不能复核的明确写"不确定/未实测"**，不把推测当结论。

---

## 1. 本机已经完成的验证（2026-12-06）

| 验证 | 方法 | 结果 |
| --- | --- | --- |
| 源码版本 | 读取 `Makefile` 第 2–4 行 | `5.15.180` |
| 官方构建常量 | 读取 `build.config.constants`、`build.config.common` | `BRANCH=android13-5.15`、`CLANG_VERSION=r450784e`、`KMI_GENERATION=8` |
| GKI 配置来源 | 与 `aosp-mirror/kernel_common` 的 `android13-5.15` 版逐行 diff | 仅 3 行差异（ZRAM/ZSMALLOC 模块化、BLK_DEV_THROTTLING） |
| OPPO/MTK 配置 | 全文检索 `gki_defconfig` 的 `CONFIG_OPLUS_*`、`CONFIG_MTK_*` | 0 命中 |
| 公开 zip 完整性 | 列出 87891 个 zip 条目，检索 `vendor/` | 0 个 `vendor/` 条目 |
| 悬空符号链接 | 解压后递归检查 `LinkType` | 34 个指向 `vendor/`，合并前全部悬空 |
| vendor 仓库覆盖度 | 取模块仓库 recursive tree（10720 条），逐一比对 34 个目标 | 34/34 存在 |
| 模块保护符号表 | 读取 `android/abi_gki_modules_protected`、`..._exports` | 只有表头，无实际符号，保护检查不会拦模块 |
| 工作流语法 | `actionlint v1.7.12` | 通过 |
| Shell 语法/风格 | `shellcheck v0.12.0 -s bash -x` | 6 个脚本全部通过 |
| GitHub 分支 | GitHub API 查询两个仓库 | 分支存在；内核 `bd56ea5e...`、vendor `e3d77f59...`，同日同步 16.0.2.401 |

**没有完成**：

- 没有真正编译过（本机 Windows，未安装 WSL 发行版/Docker，无法跑 Linux 内核构建）；
- 没有在 GitHub Actions 跑过（没有可用的测试仓库/令牌）；
- 没有在真机刷入过；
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

- **状态**：未实测。
- **依据**：GKI 2.0 机型通常可用同 KMI 的 GKI Image 替换 boot.img；但 MT6985 的 boot header、AVB、OPPO 私有校验未知。
- **影响**：可能卡 logo/黑屏/重启。
- **验证**：备份 boot 后刷入；失败回刷。
- **失败时**：`fastboot flash boot boot_backup.img`；必要时处理 vbmeta。

### U3 原厂 GKI 是否就用这份 `gki_defconfig`

- **状态**：不确定，且很可能是"不完全一样"。
- **依据**：
  - `gki_defconfig` 与 AOSP 只差 3 行，说明它是 AOSP 基线；
  - 但 `kenv.mk` 里存在 `MTK_GKI_PREBUILTS_DIR` / `MTK_GKI_BUILD_CONFIG` 两条路径，说明 OPPO 用户版可能直接使用 MTK/Google 预编译 GKI，而不是用本仓库的 `gki_defconfig` 现场编译；
  - 即使现场编译，OPPO 也可能在 `build.config` 生成阶段叠加私有 fragment。
- **影响**：如果原厂 GKI 内置了某些 OPPO 代码，我们的 Image 可能缺少对应功能（显示、充电、指纹等），但一般不影响核心启动。
- **验证**：拿到原厂 `/proc/config.gz` 或从 boot.img 提取配置，与本工程 `artifacts/config` 对比（见第 3 节）。
- **缓解**：本工程保留 `configs/gki_release.fragment`，可按原厂配置补选项。

### U4 关闭 KASAN/KFENCE/UBSAN 是否与原厂一致

- **状态**：主动偏离，原厂是否关闭无公开证据。
- **依据**：`gki_defconfig` 默认开着这些调试项；任何量产内核都不太可能带 KASAN，因此判断原厂 release 也关闭（或通过私有 fragment 关闭）。
- **影响**：不影响模块 CRC（这些选项不改变导出符号的类型签名）；只影响性能与调试能力。
- **验证**：对比原厂 config 中 `CONFIG_KASAN` 等。
- **如需调试**：工作流输入 `keep_debug=true`。

### U5 模块 CRC / KMI 是否与原厂完全一致

- **状态**：无法保证，只能最大化兼容。
- **依据**：
  - `CONFIG_MODVERSIONS=y`，模块加载时校验每个符号的 CRC；
  - CRC 由 `genksyms` 根据导出符号的类型签名生成，与源码、配置中的类型定义有关；
  - 同源码、同 5.15.180、同 `gki_defconfig` 是能做到的最接近条件；编译器版本/LTO/KASAN 一般不影响 CRC，但不是数学证明。
- **影响**：若不一致，`dmesg` 会出现 `disagrees about version of symbol`，相关模块加载失败，可能无法开机。
- **验证**：刷入后 `adb shell dmesg | grep -iE "disagrees|version magic|Unknown symbol"`。
- **失败时**：只能改用与原厂完全一致的 config/工具链，或改刷 OKI 内核；不能靠改版本字符串解决。

### U6 OPPO 是否在 GKI Image 内置了 vendor/oplus 代码

- **状态**：不确定。
- **依据**：
  - 当前 `gki_defconfig` 没有任何 `CONFIG_OPLUS_*`，所以 `vendor/oplus` 下绝大多数代码不会被编译；
  - 但 `Kconfig.ext` 会引入 `kernel/oplus_cpu/sched/Kconfig`，其中 `OPLUS_FEATURE_PERFORMANCE_SCHED` 默认 `y`，最终 `.config` 会带上它；该选项只让 Kbuild 进入 `oplus_cpu/sched/`，而该目录的子模块由默认 `n` 的 `SCHED_ASSIST`、`TASK_CPUSTATS` 等控制，实际不产生对象；
  - `drivers/soc/Makefile` 有 4 个 `obj-y`（dfr/boot/dft/storage）是无条件进入目录的，目录里的 Makefile 又基本是 `obj-$(CONFIG_...)`，同样不产生对象；
  - 也就是说：**合并 vendor 主要是为了满足 Kbuild/Kconfig 的目录与文件存在性，不等于把厂商驱动编进 Image**。
- **影响**：若原厂确实内置了某些 OPPO 功能，我们的 Image 可能缺功能。
- **验证**：对比原厂 config 中的 `CONFIG_OPLUS_*`；或刷入后检查相关功能。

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
- **缓解**：工作流先删除 dotnet/android/ghc/CodeQL 释放约 20 GB；超时设 240 分钟。

### U9 AnyKernel3 对 MT6985 的兼容性

- **状态**：未实测。
- **依据**：`WildKernels/AnyKernel3` 的 `gki-2.0` 分支是社区广泛使用的 GKI 2.0 打包脚本，默认 `block=boot`、`do.devicecheck=0`、`patch_vbmeta_flag=auto`；本工程只替换 `Image`。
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

- **状态**：确定存在差异（提交信息与 zip 名称不同），差异内容未知。
- **依据**：本地 zip 名称 `..._b_16.0.0_reno12_pro`；GitHub 分支最新提交是 `PJW110_16.0.2.401(CN01)`。
- **影响**：若手机仍停在 16.0.0，用 16.0.2.401 的源码编出的 GKI Image 与原厂 vendor 模块可能有细微不匹配。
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

- **状态**：假设为 4K，未在真机确认。
- **依据**：Android GKI arm64 默认 4K；`gki_defconfig` 未显式改页大小；本工程 fragment 显式写 `CONFIG_ARM64_4K_PAGES=y`。
- **影响**：若原厂是 16K 页，内核镜像根本无法启动，且模块 ABI 也不匹配。
- **验证**：`adb shell getconf PAGE_SIZE`，期望 `4096`。
- **失败时**：不要刷入；需要按 16K 重新配置（本工程未提供）。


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
| `Killed` / OOM | Thin LTO 链接内存不足 | 保持 `lto=thin`；降低 `JOBS`；runner 内存 ≥ 16 GB |
| `Value requested for CONFIG_LTO_CLANG_FULL not in final .config` | `merge_config` 对 choice 的常规告警 | 可忽略，只要 `.config` 里 THIN=y |
| `git clone` 超时 | 网络 | 重跑；脚本自身有 3 次重试 |
| `fatal: could not read Username` | 仓库地址错误/私有 | 确认两个仓库都是公开的 oppo-source 地址 |
| 刷入后 `Failed to load module ... disagrees about version of symbol` | CRC 不匹配（U5） | 回刷 boot；考虑换配置/工具链或 OKI |

---

## 5. 结论

这套工程把**能从公开资料确认的部分**都做成了可复核的脚本和注释；**不能确认的部分**集中在"原厂 GKI 配置是否完全一致"和"真机/CI 实跑"两件事上。建议按以下顺序推进：

1. 先跑默认参数，确认能产出 `Image` 和 AK3 zip；
2. 备份 boot 后刷入，验证能否开机、模块是否正常；
3. 若失败，按第 4 节和 dmesg 定位；
4. 需要 root 再单独测试 `bakasu`。
