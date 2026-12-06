# OPPO Reno12 Pro（PJW110 / MT6985）GKI 5.15 构建工程

> **状态：脚本与工作流已完成并做过静态校验（actionlint / shellcheck），但没有在真实 GitHub Actions 或真机上跑过。**
> 第 10 节「已知不确定项」列出了所有无法从公开资料确认的点，请先读那一节再刷机。

---

## 1. 结论先行

| 项目 | 内容 |
| --- | --- |
| 目标设备 | OPPO Reno12 Pro **中国版 PJW110**（天玑 9200+，MT6985） |
| 内核基线 | Linux **5.15.180**（Android 13 / `android13-5.15`，KMI generation 8） |
| 源码 | `oppo-source/android_kernel_oppo_mt6985` 分支 `oppo/mt6985_b_16.0.0_reno12_pro`，commit `bd56ea5e71b3cbf983f38a444e252a9c6f449e4a`（2026-02-28，ColorOS 16.0.2.401 CN01） |
| 必须补合的仓库 | `oppo-source/android_kernel_modules_oppo_mt6985` 同分支，提供 `vendor/oplus`、`vendor/mediatek` |
| 构建方式 | `gki_defconfig` + 发布向 fragment，AOSP Clang **r450784e**，`make Image` |
| 打包 | AnyKernel3（GKI 2.0 分支），**只替换 boot.img 中的 GKI Image**，保留原厂 vendor_boot / vendor_dlkm 模块 |
| 产物 | `AnyKernel3_MT6985_<版本>_<KSU>_<时间>.zip` + `Image` + `config` + `System.map` |

这套流程做的是 **GKI Image**，不是 OPPO 的 OKI 全量内核（后者需要 OPPO 私有的 `build/build.sh`、设备 BoardConfig 与 vendor 模块打包流程，公开源码里没有）。

---

## 2. 先确认你的机型

**只有中国版 Reno12 Pro（PJW110，天玑 9200+ / MT6985）适用。**

| 版本 | 型号 | 芯片 | 是否适用 |
| --- | --- | --- | --- |
| Reno12 Pro 中国版 | PJW110 | 天玑 9200+（MT6985） | ✅ 本工程 |
| Reno12 Pro 国际版 | CPH2629 | 天玑 7300（MT6878） | ❌ 完全不适用 |
| Reno12（非 Pro）/ 其它 MTK 机型 | — | 不同 SoC / 内核基线 | ❌ 不适用 |

验证方法：

```bash
adb shell getprop ro.product.model      # 期望 PJW110
adb shell getprop ro.product.device
adb shell uname -r                      # 记录原厂内核版本，便于回滚后对比
```

> 依据：OPPO 中国官网规格页标注天玑 9200+；国际版 CPH2629 为天玑 7300。OPPO 源码分支提交信息也明确写着 `OPPO PJW110_16.0.2.401(CN01)`。

---

## 3. 事实与出处（可复核）

以下结论都来自**你提供的 OPPO 官方源码**或可公开访问的仓库，未凭印象编造。

| # | 事实 | 证据 |
| --- | --- | --- |
| F1 | 内核版本 5.15.180 | 源码 `Makefile` 第 2–4 行：`VERSION = 5` / `PATCHLEVEL = 15` / `SUBLEVEL = 180` |
| F2 | 基线为 Android 13 GKI，KMI generation 8 | `build.config.constants` 第 1 行 `BRANCH=android13-5.15`；`build.config.common` 第 3 行 `KMI_GENERATION=8` |
| F3 | 官方工具链为 Clang r450784e（14.0.x） | `build.config.constants` 第 2 行 `CLANG_VERSION=r450784e` |
| F4 | GKI 配置就是 AOSP 的 `gki_defconfig`，OPPO 只改了 3 行 | 本地与 `aosp-mirror/kernel_common` 的 `android13-5.15` 版对比：OPPO 去掉了 `CONFIG_ZRAM=m`、`CONFIG_ZSMALLOC=m`，加了 `CONFIG_BLK_DEV_THROTTLING=y` |
| F5 | `gki_defconfig` 里没有任何 `CONFIG_OPLUS_*` / `CONFIG_MTK_*` 项 | 对 719 行配置全文检索，0 命中；因此 GKI Image 基本不含 OPPO/MTK 的厂商内置驱动，这些主要由 vendor 模块提供 |
| F6 | 默认配置带 KASAN/KFENCE/UBSAN/PAGE_OWNER | `arch/arm64/configs/gki_defconfig` 第 688–705 行 |
| F7 | 默认 LTO 为 full + CFI | 同文件第 100–101 行 |
| F8 | 模块校验在「带 CRC」时忽略内核版本段 | `kernel/module.c` 第 1316–1325 行 `same_magic()`；GKI 开了 `CONFIG_MODVERSIONS=y`，所以 `-android13-8-o...` 这类版本后缀不决定模块能否加载，CRC/KMI 才决定 |
| F9 | 公开 zip 只有内核主体，**没有 `vendor/`** | 对 87891 个 zip 条目检索 `vendor/`，0 命中；解压后 34 个符号链接指向 `../../vendor/oplus/...`，全部悬空 |
| F10 | 缺 `vendor/` 会直接编译失败 | `drivers/soc/Makefile` 第 42–57 行的 `#ifdef` 只是注释，`obj-y += oplus/dfr/`、`oplus/boot/`、`oplus/dft/`、`oplus/storage/` 对 GNU make 仍然生效，会进入不存在的目录 |
| F11 | `vendor/` 在独立仓库里，且同分支同版本 | `oppo-source/android_kernel_modules_oppo_mt6985` 分支 `oppo/mt6985_b_16.0.0_reno12_pro`，commit `e3d77f59...`，提交信息同为 `PJW110_16.0.2.401(CN01)`；其 10720 个树条目覆盖了全部 34 个符号链接目标（已逐一核对） |
| F12 | `mgk_64_k515_defconfig` 是 vendor/OKI 侧配置，不是 GKI 配置 | 该文件第 1–3 行：`CONFIG_BUILD_CONFIG_FILE="build.config.mtk.aarch64"`、`CONFIG_MODULE_SIG_KEY="certs/mtk_signing_key.pem"`、`CONFIG_MODULE_SIG_ALL` 关闭；且包含大量 `=m` 的 MTK/OPLUS 驱动 |

> 说明：F4 的 AOSP 对比文件来自 GitHub 镜像 `aosp-mirror/kernel_common`（`android13-5.15` 分支）。本机无法访问 `android.googlesource.com`，因此无法直接与 Google 官方 git 再核对一次，但镜像内容与 AOSP 一致，且差异只有 3 行，不影响结论。

---

## 4. 为什么必须补 `vendor/`（本项目最重要的发现）

你手上的官方 zip 解压后：

- 内核主体约 8.2 万个文件；
- `drivers/soc/oplus/dfr`、`oplus/boot`、`oplus/dft`、`oplus/storage`、`drivers/gpu/drm/oplus`、`kernel/oplus_cpu`、`mm/oplus_mm` 等 **34 个路径是符号链接**，指向 `vendor/oplus/...`；
- 但 zip 内 `vendor/` 条目数为 **0**。

`drivers/soc/Makefile` 里这些行看起来被 `#ifdef` 包着，但 GNU make 把 `#ifdef` 当注释，`obj-y += oplus/dfr/` 等仍然生效，于是 `make` 会尝试进入不存在的目录并报错。

不只是 Makefile：根 `Kconfig` 第 35 行无条件 `source "$(KCONFIG_EXT_PREFIX)Kconfig.ext"`，而 `Kconfig.ext` 第 4 行又 `source` 了 `kernel/oplus_cpu/sched/Kconfig`；`kernel/oplus_cpu` 同样是指向 `vendor/oplus/kernel/cpu` 的符号链接。**缺 `vendor/` 时，连 `make gki_defconfig` 都过不去。**

因此工作流会额外克隆 `android_kernel_modules_oppo_mt6985`，把它的 `vendor/` 放到**与 `kernel/` 同级**的位置（Android 源码树布局，不是放进 `kernel/` 里面）：

```
<workspace>/
├── kernel/      <- 本次 clone 的内核主体（Makefile、drivers/…）
└── vendor/      <- 模块仓库的 vendor/（oplus、mediatek）
```

合并后：

- 34 个 vendor 符号链接全部可解析；
- `vendor/oplus/kernel/{boot,dfr,dft,storage}` 下的 Makefile 在 `gki_defconfig` 下基本都是 `obj-$(CONFIG_OPLUS_...)`，而 GKI 配置没有任何 `CONFIG_OPLUS_*`，所以**实际不会编入厂商驱动代码**，只是让 Kbuild 有目录可进；
- 唯一要留意的是 `Kconfig.ext` 引入的 `OPLUS_FEATURE_PERFORMANCE_SCHED` 默认 `y`：最终 `.config` 会带上它，但它只让 Kbuild 进入 `oplus_cpu/sched/`，该目录的子模块又都由默认 `n` 的 `SCHED_ASSIST`、`TASK_CPUSTATS` 等控制，实际不产生对象；
- 原厂 vendor 模块仍由手机 `vendor_boot` / `vendor_dlkm` 提供，不被本刷机包替换。

`scripts/fetch-source.sh` 在合并后会执行 `find -xtype l`，若有悬空链接会直接失败并列出前 20 条，避免出现难以定位的 Kbuild 报错。

---

## 5. 目录结构

```
Reno12Pro_MT6985_GKI/
├── .github/workflows/build-gki.yml   # GitHub Actions 工作流
├── configs/gki_release.fragment      # 发布向配置覆盖（关闭调试项）
├── scripts/
│   ├── lib.sh                        # 公共变量/函数
│   ├── fetch-source.sh               # 克隆内核 + vendor，校验版本与符号链接
│   ├── fetch-toolchain.sh            # AOSP Clang r450784e，失败回退 clang-14
│   ├── build-kernel.sh               # defconfig + fragment + make Image
│   ├── package-ak3.sh                # 打包 AnyKernel3
│   └── build-local.sh                # 本地一键构建
├── docs/UNCERTAINTIES.md             # 不确定项与验证方法（详细版）
├── README.md
└── .gitignore
```

运行时还会生成（已被 `.gitignore` 忽略）：

```
kernel/          # 内核源码主体
vendor/          # 与 kernel/ 同级的 vendor 模块树（oplus、mediatek）
toolchain/       # Clang
out/             # 编译输出
artifacts/       # Image / config / System.map / AnyKernel3 zip
AnyKernel3/      # 打包用的临时仓库
```

---

## 6. 在 GitHub Actions 上构建（推荐）

### 6.1 上传到 GitHub

方式 A：网页上传

1. 新建一个空仓库（Public / Private 均可，Private 也能用 Actions）。
2. 把本目录**里面的内容**（不是外层文件夹）上传到仓库根目录，确保 `.github/workflows/build-gki.yml` 位于仓库根下的 `.github/workflows/`。

方式 B：命令行

```bash
cd Reno12Pro_MT6985_GKI
git init
git add .
git commit -m "GKI build for OPPO Reno12 Pro (MT6985)"
git branch -M main
git remote add origin https://github.com/<你的用户名>/<仓库名>.git
git push -u origin main
```

### 6.2 运行

1. 仓库页面 → **Actions** → 左侧 **Build GKI (OPPO Reno12 Pro / MT6985 / 5.15)**；
2. 右侧 **Run workflow**，第一次建议保持默认：
   - `ksu = none`
   - `lto = thin`
   - `keep_debug = false`
   - `kernel_suffix` 留空
   - `make_release = false`
3. 运行时间约 **40–90 分钟**（clone 两个仓库 + 下载 600MB 左右 Clang + 编译）。

### 6.3 参数说明

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| `ksu` | `none` | `bakasu` 会通过 BakaSU 官方 `kernel/setup.sh` 集成 KernelSU；**未实测**，失败时先用 `none` 确认基础内核可编译 |
| `lto` | `thin` | `thin` 内存占用低、链接快；`full` 更接近 `gki_defconfig` 原值，但 16GB runner 可能 OOM |
| `keep_debug` | `false` | `true` 保留 KASAN/KFENCE/UBSAN/PAGE_OWNER，仅用于调试，日常使用会明显变慢 |
| `kernel_suffix` | 空 | 写入 `CONFIG_LOCALVERSION`，只影响版本显示，不影响模块加载（见 F8） |
| `make_release` | `false` | 构建成功后用 `gh release create` 建 Release；需要仓库 `contents: write` 权限 |

### 6.4 产物

Actions 运行页底部 **Artifacts** 下载 `gki-mt6985-<run_number>-<ksu>`，包含：

- `AnyKernel3_MT6985_<kernel-release>_<ksu>_<时间>.zip` —— 刷机包
- 同名 `.sha256`
- `Image` —— 原始 GKI 内核镜像
- `config` —— 最终 `.config`
- `System.map`
- `kernel-release.txt`
- `build-info.txt` / `release-notes.md`

---

## 7. 本地构建（Linux）

> Windows 无法直接编译 Linux 内核；请用 WSL2（Ubuntu 22.04/24.04）或原生 Linux。

依赖（Ubuntu）：

```bash
sudo apt-get install -y bc bison flex libssl-dev libelf-dev libdw-dev \
  zip unzip curl wget xz-utils lz4 zstd cpio rsync file \
  python3 python-is-python3 perl git dwarves kmod
```

构建：

```bash
cd Reno12Pro_MT6985_GKI

# 方式 1：自动 clone 官方两个仓库
bash scripts/build-local.sh

# 方式 2：用你本地已解压的官方源码（vendor 会补到源码父目录的 vendor/）
SOURCE_DIR=/path/to/android_kernel_oppo_mt6985-oppo-mt6985_b_16.0.0_reno12_pro \
  bash scripts/build-local.sh

# 可选
LTO_MODE=full KSU_VARIANT=bakasu bash scripts/build-local.sh
```

资源建议：**内存 ≥ 16 GiB、磁盘 ≥ 30 GiB**。首次编译约 20–60 分钟（视 CPU 而定）。

> 本地构建会修改源码树：vendor 会被补到 `SOURCE_DIR` 的**父目录**（`<source>/../vendor`）；若选 `bakasu` 还会改 `drivers/Makefile`、`drivers/Kconfig`。建议对源码目录做备份，或让脚本自己 clone。
>
> 如果你是在 Windows 上解压官方 zip 再给 WSL 用，注意 Windows 解压可能丢失或损坏符号链接；`fetch-source.sh` 的悬空链接检查会报错。更稳妥的做法是让脚本在 Linux 下重新 clone，或在 Linux 下重新解压。

---

## 8. 刷入与回滚

### 8.1 前提

- Bootloader 已解锁（OPPO 中国版通常需要通过「深度测试」申请，是否开放、审核多久取决于 OPPO，本工程无法保证）。
- 手机电量 > 50%。
- **先备份当前 `boot` 分区**（以及 `vbmeta`，如果之前改过）。可用 KernelFlasher 的备份功能，或 TWRP。

### 8.2 刷入

任选其一：

1. **KernelFlasher**（推荐；部分版本需要 root 或 Shizuku）：选择下载的 `AnyKernel3_*.zip` → 刷入 → 重启。
2. **HorizonKernelFlasher**：同上。
3. **第三方 Recovery（TWRP）**：Install → 选择 zip → 刷入 → 重启。

AnyKernel3 会解包当前 `boot.img`，替换其中的 kernel，保留 ramdisk 与 header；不会动 `vendor_boot` / `vendor_dlkm`。

### 8.3 回滚

如果无法开机（黑屏、卡 logo、反复重启）：

1. 长按电源 + 音量键进入 fastboot；
2. 回刷备份：

```bash
fastboot flash boot boot_backup.img
fastboot reboot
```

如果提示 AVB/vbmeta 校验失败，可能还需要：

```bash
fastboot --disable-verity --disable-verification flash vbmeta vbmeta_backup.img
```

（不同 ColorOS 版本的分区名/校验策略可能不同，以上为通用做法，未在本机验证。）

### 8.4 出问题后怎么定位

- 能进 fastboot：回刷 boot，保数据。
- 能进系统但模块异常：`adb shell dmesg | grep -i -E "vermagic|disagrees|module"`，重点看模块 CRC/符号报错。
- 完全黑屏：需要 9008/售后工具，风险高；**没有备份不要刷**。

---

## 9. 设计说明与取舍

### 9.1 为什么用 OPPO 源码而不是 Google ACK

- OPPO 这棵树本身就是 `android13-5.15` ACK + OPPO/MTK 改动，`gki_defconfig` 与 AOSP 仅差 3 行；
- 用 OPPO 源码可以带上 OPPO 对 f2fs 等核心子系统的改动，理论上更贴近原厂数据格式；但**部分改动在 `CONFIG_OPLUS_*` 下，`gki_defconfig` 并未启用**，不能保证与 ColorOS 原厂完全一致（见 U6），刷机前仍应备份数据；
- 版本正好是设备对应的 5.15.180，KMI generation 8 与 `build.config.common` 一致。

### 9.2 为什么只编 Image，不编 vendor 模块

- MT6985 是 GKI 2.0：boot.img 里是 GKI Image，vendor 驱动在 `vendor_boot` / `vendor_dlkm`；
- 重编 vendor 模块需要 OPPO 的 `build/build.sh`、`gen_build_config.py` 生成的 build.config、设备 BoardConfig 和签名密钥，公开源码不完整；
- 保留原厂 vendor 模块，只替换 GKI Image，是社区自定义 GKI 内核的常规做法。

### 9.3 模块为什么还能加载（vermagic 问题）

`kernel/module.c` 的 `same_magic()` 在模块带 CRC 时只比较 vermagic 中**空格之后**的部分（SMP、preempt、mod_unload、modversions、aarch64 等），忽略内核版本字符串。GKI 开了 `CONFIG_MODVERSIONS=y`，原厂模块带 CRC，因此：

- 我们编出的 `5.15.180-android13-8-o-g...` 与原厂 `5.15.180-...` 版本字符串不同，**不影响加载**；
- 真正影响加载的是 **CRC 与 KMI 符号**。同源码、同 sublevel、同 gki_defconfig 能最大程度保证 CRC 一致，但无法 100% 保证（见 U5）。

### 9.4 为什么默认关 KASAN 等

`gki_defconfig` 是 AOSP 的开发/调试基线，默认开 KASAN/KFENCE/UBSAN/PAGE_OWNER。日常使用会带来明显性能与内存开销，因此 `configs/gki_release.fragment` 默认关闭它们；LTO 默认改为 thin（BakaSU 教程也建议 `LTO=thin`，避免小内存机器链接失败）。

### 9.5 为什么不用 Bazel / build.sh

OPPO 官方构建入口是 `Android.mk` → `cd kernel && ./build/build.sh`，依赖：

- `kernel/build/`（AOSP build 脚本，公开 zip 里没有）；
- `scripts/gen_build_config.py` 生成的 build.config；
- 设备 BoardConfig 里的 `KERNEL_DEFCONFIG`、overlay、签名配置。

这些都不在公开源码里。本工程改用 plain make + 固定 defconfig，绕开私有构建系统；代价是没有 KMI 裁剪、没有官方 boot.img 打包，需用 AnyKernel3 代替。

---

## 10. 已知不确定项（务必阅读）

完整版见 [`docs/UNCERTAINTIES.md`](docs/UNCERTAINTIES.md)，这里列最关键的：

| 编号 | 事项 | 当前状态 | 影响 |
| --- | --- | --- | --- |
| U1 | 整个工作流未在真实 GitHub Actions 运行过 | **未实测**（本机无 Linux/无法建仓库） | 首次运行可能暴露依赖或路径问题 |
| U2 | 未在真机刷入验证 | **未实测** | 可能无法开机/模块加载失败 |
| U3 | 官方 release GKI 是否就用这份 `gki_defconfig` | **不确定**。`kenv.mk` 显示用户版可能用 MTK 预编译 GKI（`MTK_GKI_PREBUILTS_DIR`） | 若原厂 Image 有 OPPO 私有 fragment，我们的 Image 可能缺少某些内置项 |
| U4 | 关闭 KASAN/KFENCE/UBSAN 是否与原厂一致 | **主动偏离**，原厂大概率也关闭，但无公开配置可证 | 不影响模块 CRC；仅性能/调试能力不同 |
| U5 | CRC/KMI 是否与原厂模块完全一致 | **无法保证**，只能靠同源码同版本最大化兼容 | 模块可能报 `disagrees about version of symbol` |
| U6 | OPPO 是否在 GKI Image 中内置了 vendor/oplus 的某些代码 | 当前 `gki_defconfig` 下这些代码不会被编译（无 `CONFIG_OPLUS_*`） | 若原厂有内置，可能缺少功能（显示/充电等） |
| U7 | AOSP Clang r450784e 下载地址可用性 | 本机网络无法访问 `android.googlesource.com`，**未直接验证** | 失败时脚本自动回退发行版 clang-14 |
| U8 | `git clone --depth 1` 2GB 仓库在 Actions 的耗时 | 未实测 | 可能 5–15 分钟；超时上限已设 240 分钟 |
| U9 | AnyKernel3 `gki-2.0` 对 MT6985 boot header 的兼容性 | 未实测；该分支广泛用于 GKI 2.0 机型 | 刷入可能失败或无法启动 |
| U10 | BakaSU 在 5.15 上的集成 | **未实测**，默认关闭 | 开启后可能编译失败或无法开机 |
| U11 | 你手上的 zip 是 16.0.0，GitHub 分支已到 16.0.2.401 | 默认用分支并 pin commit | 若设备仍为 16.0.0，驱动/模块版本可能有差异 |
| U12 | ColorOS 16 的 AVB/vbmeta 策略 | 未验证 | 刷入后可能因校验失败无法启动，需要额外处理 vbmeta |
| U16 | 原厂是否为 4K 页 | 假设是（GKI 默认），未实测 | 若是 16K 页，镜像无法启动；用 `adb shell getconf PAGE_SIZE` 确认 |

---

## 11. 首次运行检查清单

- [ ] 确认型号是 **PJW110**，不是 CPH2629；
- [ ] 已解锁 bootloader，且知道如何进 fastboot；
- [ ] 已备份 `boot`（强烈建议连 `vbmeta` 一起备份）；
- [ ] 仓库根目录能看到 `.github/workflows/build-gki.yml`；
- [ ] Actions 没有被禁用（Settings → Actions → General）；
- [ ] 第一次跑默认参数（`ksu=none`、`lto=thin`、`keep_debug=false`）；
- [ ] 日志中出现 `源码准备完成`、`工具链：`、`Image 大小：`、`编译完成`；
- [ ] 下载 artifact 后核对 `.sha256`；
- [ ] 刷入前再确认一次机型与分区。

---

## 12. 参考

**官方源码 / 配置**

- OPPO 内核仓库：<https://github.com/oppo-source/android_kernel_oppo_mt6985/tree/oppo/mt6985_b_16.0.0_reno12_pro>
- OPPO vendor 模块仓库：<https://github.com/oppo-source/android_kernel_modules_oppo_mt6985/tree/oppo/mt6985_b_16.0.0_reno12_pro>
- AOSP 5.15 GKI 配置（镜像）：<https://github.com/aosp-mirror/kernel_common/blob/android13-5.15/arch/arm64/configs/gki_defconfig>
- Android 官方内核构建文档：<https://source.android.com/docs/setup/build/building-kernels>
- GKI 调试功能说明（KASAN 等）：<https://source.android.com/docs/core/architecture/kernel/debugging-with-gki>

**方法 / 工具参考**

- cctv18 的 OPPO/一加/真我内核自动化项目（本工作流的结构与思路来源）：<https://github.com/cctv18/oppo_oplus_realme_sm8750>
- BakaSU 官方构建指南（`LTO=thin`、GKI 构建流程）：<https://bakasu.org/zh-Hans/guide/build>
- BakaSU 仓库：<https://github.com/Baka-SU/BakaSU>
- AnyKernel3（GKI 2.0 分支）：<https://github.com/WildKernels/AnyKernel3/tree/gki-2.0>
- 设备规格（中国版天玑 9200+）：<https://www.oppo.com/cn/smartphones/series-reno/reno12-pro/specs/>

---

## 13. 免责声明

刷机有风险，可能导致无法开机、数据丢失甚至硬件损坏。本工程按“现状”提供，不附带任何担保；因使用本工程造成的任何损失，由使用者自行承担。请务必先备份 `boot` 与个人数据。
