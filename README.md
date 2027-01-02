# CMP 50HX 内核驱动版 SM/TPC 解锁（HiveOS）

> RMOS 的 CMP 50HX（TU102，`10de:1e09`）HiveOS 内核驱动解锁工具（Variant B）。在已安装 NVIDIA `610.43.03` + pearlfortune stockflow 驱动的机器上，由内核模块在每次开机时自动完成 SM/TPC 解锁。
>
> **不切换 UEFI、不修改 BIOS/ESP/BootOrder，也不需要 UEFI loader。**
>
> 当前版本：**v1.2.0**（2027-01-02）｜[下载最新版本](https://github.com/renminos/50HX_unlock_hiveos/releases/latest)

## 支持环境

| `uname -r` | NVIDIA 驱动 | 替换的模块 | 实测环境 | 实测结果 |
| --- | --- | --- | --- | --- |
| `6.10.0-hiveos` | `610.43.03` | 5 个模块（`nvidia*.ko`） | Legacy BIOS，8×CMP 50HX | 7 PASS + 1 NOOP；CUDA **448 → 496 SM**；约 **740.5 TH/s** |
| `6.6.0-hiveos` | `610.43.03` | 仅 `nvidia.ko` | Legacy BIOS，8×CMP 50HX | 7 PASS + 1 NOOP；CUDA **448 → 484 SM**；无致命日志/Xid |
| `6.1.0-hiveos` | `610.43.03` | 仅 `nvidia.ko` | UEFI，8×CMP 50HX | 8 PASS + 0 NOOP；CUDA **448 → 514 SM**；约 **808–814 TH/s**；热重启复测通过 |

- `6.1.0-hiveos` / `6.6.0-hiveos` 只替换 `nvidia.ko`，原有的 `nvidia-uvm.ko`、`nvidia-modeset.ko`、`nvidia-drm.ko`、`nvidia-peermem.ko` 保持不动；`6.10.0-hiveos` 使用之前验证过的 5 模块集。
- 目标硬件为 CMP 50HX（`10de:1e09`），模块布局为 `/lib/modules/<内核>/updates/dkms/`，原驱动需为 pearlfortune stockflow 方案。
- **只支持上表中的内核与驱动版本**。脚本按 `uname -r` 自动选包；其他内核/驱动会被明确拒绝，不会写入任何模块。其他版本需要自行按 payload 内源码重新构建并在真机验证。

## 仓库内容

| 文件 | 说明 |
| --- | --- |
| `cmp50hx-legacy-unlock.sh` | 入口脚本：`install` / `rollback` / `status` / `verify` / `matrix` |
| `cmp50hx-legacy-driver.tar.gz` | payload：三套内核模块、检查/诊断工具、源码/补丁与构建说明 |
| `SHA256SUMS.txt` | 上述两个发布文件的 SHA-256 |
| `README.md` | 本说明 |

Payload 内部主要目录：

- `modules/6.1.0-hiveos/`、`modules/6.6.0-hiveos/`、`modules/6.10.0-hiveos/`：对应内核的 Variant B 模块；
- `tools/cmp50hx_legacy_check.py`、`tools/tpc_edit.py`：`status`/`verify`/`matrix` 使用的检查与诊断工具；
- `source/`：Variant B 最终源码、补丁、`BUILD_NOTES.txt`；
- `MANIFEST.txt`、`SHA256SUMS.txt`：payload 版本、模块哈希与实测摘要。

## 下载与校验

从 [Releases](https://github.com/renminos/50HX_unlock_hiveos/releases/latest) 下载：

```sh
curl -LO https://github.com/renminos/50HX_unlock_hiveos/releases/latest/download/cmp50hx-legacy-unlock.sh
curl -LO https://github.com/renminos/50HX_unlock_hiveos/releases/latest/download/cmp50hx-legacy-driver.tar.gz
curl -LO https://github.com/renminos/50HX_unlock_hiveos/releases/latest/download/SHA256SUMS.txt
chmod +x cmp50hx-legacy-unlock.sh
sha256sum -c SHA256SUMS.txt
```

当前 v1.2.0 校验值（也可直接核对 `SHA256SUMS.txt`）：

- `cmp50hx-legacy-unlock.sh`（21,340 B）：`3c6e67c296e3ecd5843e2294b6dcd73946b7b23aa488059f47e4c2669bdfa267`
- `cmp50hx-legacy-driver.tar.gz`（37,720,932 B）：`34c5cd6bd77d4a4f68c6fdbb082032d6dadcf2546794e83c19b12fc1ede13787`

两个文件必须放在同一目录下；脚本会校验 tar 的 SHA-256 与 payload 内部清单。

## 快速开始

```sh
# 1. 安装（默认不自动重启；可加 --reboot）
sudo ./cmp50hx-legacy-unlock.sh install

# 2. 整机重启，让新模块在开机时自动执行解锁
sudo reboot

# 3. 重启约 2–3 分钟后检查（status 只读，不枚举 CUDA）
sudo ./cmp50hx-legacy-unlock.sh status
sudo ./cmp50hx-legacy-unlock.sh verify
```

安装时脚本会：

1. 校验 payload 与内核/驱动/模块 vermagic，只接受支持的内核和 `610.43.03`；
2. 将当前模块备份到 `/root/50hx-legacy-unlock-backup/<时间>/modules/`（同时写入 `kernel.txt`、`SHA256SUMS.txt`、`modinfo-nvidia.txt`）；
3. 安装当前内核对应的 Variant B 模块并执行 `depmod -a <内核>`，写入状态文件 `/root/cmp50hx-legacy-unlock-state.json`；
4. 重启后由驱动在开机阶段自动完成 V67 all-gates 与 TPC 解锁，无需任何用户态操作。

> **安装后不要再运行 `tpc_edit.py --apply`**：驱动已在开机时完成解锁，重复写入没有意义。只读诊断可用 `sudo ./cmp50hx-legacy-unlock.sh matrix`。

## 命令

```sh
sudo ./cmp50hx-legacy-unlock.sh install [--force] [--reboot]
sudo ./cmp50hx-legacy-unlock.sh rollback [--backup DIR] [--reboot]
sudo ./cmp50hx-legacy-unlock.sh status
sudo ./cmp50hx-legacy-unlock.sh verify [--no-expected] [--expected "BDF=SM,..."]
sudo ./cmp50hx-legacy-unlock.sh matrix
sudo ./cmp50hx-legacy-unlock.sh help
```

- **`install`**：按 `uname -r` 选择模块集并安装；默认不重启。原驱动不是已知 stockflow、没有 CMP 50HX 或驱动版本不符时会拒绝，确认风险后才考虑 `--force`（不推荐）。
- **`rollback`**：从状态文件记录的备份（或 `--backup DIR`）恢复原 `.ko` 并 `depmod`；**必须整机重启才生效**。
- **`status`**：只读查看模块/状态/备份/启动 TPC 标记/门状态/矿工算力，不打开 CUDA，适合挖矿中随时查询。
- **`verify`**：验证 CUDA SM、门状态、TPC 标记与安全检查；会枚举 CUDA（约 10–20 秒），可能触发 stockflow 驱动的 GSP 重新初始化，日常查看优先用 `status`。
- **`matrix`**：调用只读的 `tpc_edit.py --all` 显示 TPC 矩阵。
- **`help`**：显示内置帮助。

重复执行 `install` 会识别已安装的模块并保持幂等；模块集缺失时补齐，不会覆盖最初的原始备份。

## 验证与预期结果

`verify` 默认规则：

- 若 BDF 布局为 `02/03/04/81/82/83/84/85`，使用下面 6.10.0 机器的固定预期图；
- 其他 BDF 布局（例如 `01/03/04/05/06/07/08/09`）自动按本次启动的 TPC 标记推导 SM 多重集，并逐卡检查门与安全状态；
- 也可用 `--expected "BDF=SM,..."` 指定固定预期图，或用 `--no-expected` 强制自动校验。

### 6.1.0-hiveos 实测图（UEFI，8 卡）

```text
0000:01:00.0=70  0000:03:00.0=60  0000:04:00.0=64  0000:05:00.0=68
0000:06:00.0=66  0000:07:00.0=60  0000:08:00.0=66  0000:09:00.0=60
```

总 SM = **514**；`verify` 27/27 PASS。8 张卡均解锁到 60–70 SM（`FEAT/DBG/FSPLM=0xffffffff`、`EN_SW=1`、`PRIVKEY=0`、`SFK=0`），无 Xid / `RmInitAdapter failed` / `POST_FWSEC_COMMIT_FAIL`。

### 6.6.0-hiveos 实测图（Legacy BIOS，8 卡）

```text
0000:01:00.0=60  0000:03:00.0=58  0000:04:00.0=60  0000:05:00.0=66
0000:06:00.0=58  0000:07:00.0=56  0000:08:00.0=66  0000:09:00.0=60
```

总 SM = **484**（448 → 484，+36）；`verify` 26/26 PASS。7 卡门全开并解锁（`FEAT/DBG/FSPLM=0xffffffff`、`EN_SW=1`、`PRIVKEY=0`、`SFK=0`）；`07:00.0` 没有健康 `[OFF]` TPC，保持 56 SM（NOOP，门/安全状态未改），属正常结果。该测试机没有运行矿工，未测算力；`rollback` 恢复与重新安装验证通过。

### 6.10.0-hiveos 实测图（Legacy BIOS，8 卡）

```text
0000:02:00.0=72  0000:03:00.0=70  0000:04:00.0=58  0000:81:00.0=56
0000:82:00.0=60  0000:83:00.0=58  0000:84:00.0=62  0000:85:00.0=60
```

总 SM = **496**；`verify` 32/32 PASS。`81:00.0` 没有健康 `[OFF]` TPC，保持 56 SM（NOOP），这是正常结果。

> 不同批次/卡槽的 50HX 熔丝布局可能不同，可解锁的 TPC/最终 SM 也不同。**不要把一台机器的预期图直接套到另一台机器上**；请先用 `status`/`matrix` 观察，再用 `verify --no-expected` 或 `--expected` 校验本机结果。

## 实现方式（简述）

Variant B 基于 pearlfortune stockflow V551 源码与 NVIDIA 开源内核模块 `610.43.03`：

1. 将官方 V67 all-gates payload 写入 stockflow 签名缓冲区（替换原 ROP），在新鲜启动时打开 `DEBUGCTRL_PLM`、`FLOORSWEEP_PLM`、`FEAT_PLM`、XVE、XP3G；
2. 在第一次 Booter pass 之后、GSP-RM 启动之前，内核态执行 TPC all-off 解锁：只清除活动 GPC 上健康 `[OFF]` TPC 的 disable 位，不写 `FUSE_WDATA`/不发 `CMD_WRITE`，不动 `[DEF]`/整行关闭的 GPC；读回校验失败会自动回滚目标影子；
3. 兼容 V67 的 `0xffffffff` 开门值与 stockflow 握手/mailbox 清理，使后续 stockflow/GSP-RM 正常启动；
4. TPC 影子修改与 `EN_SW_OVERRIDE=1` 在本次开机内跨 FLR/驱动重载保留；**整机重启后状态清零，由驱动自动重新执行**。

更详细的源码、补丁与重建步骤见 payload 内的 `source/BUILD_NOTES.txt`、`source/variant_b_kernel.patch` 和 `source/stockflow_base.patch`。

## 回滚与故障恢复

正常回滚：

```sh
sudo ./cmp50hx-legacy-unlock.sh rollback
sudo reboot
```

重启后原 stockflow 驱动加载，TPC 解锁为易失状态而丢失，SM 回到基线（三种内核均为 56/卡起）。`rollback --reboot` 可在恢复后立即重启。

如果状态文件或脚本丢失，也可以手工恢复：

```sh
ls -d /root/50hx-legacy-unlock-backup/*
cat /root/50hx-legacy-unlock-backup/<时间>/kernel.txt   # 确认对应内核
sudo cp -a /root/50hx-legacy-unlock-backup/<时间>/modules/*.ko \
         /lib/modules/<内核>/updates/dkms/
sudo depmod -a <内核>
sudo reboot
```

备份目录内带 `SHA256SUMS.txt` 可校验。该驱动不影响网络，只要系统还能 SSH/终端登录，通常可回滚恢复；若整机完全失联则需现场处理。

## 风险与已知限制

- **仅限已测试范围**：目前只在 `6.1.0-hiveos` / `6.6.0-hiveos` / `6.10.0-hiveos` + `610.43.03` + stockflow 上验证；其他内核或驱动版本必须重新构建模块并真机验证，禁止混用不同内核的 `.ko`。当前脚本会拒绝不在支持列表中的内核/驱动。
- **易失解锁**：每次整机重启都会重新执行；不要使用 S3 睡眠（不经过完整重启，可能因 TPC 拓扑变化导致唤醒问题）。
- **6.1.0 的 V551 基线**：6.1.0 模块使用公开的 stockflow V551 补丁重建；原机原厂驱动还带有 V552 冷重启重试标记。本包已完成两轮启动、`verify`、挖矿与回滚/重装验证，但未覆盖所有极端冷/热重启路径。如遇 stockflow 重试类问题，请先回滚并重启，等待更新基线后再试。
- **6.10.0 热重启个例**：在一台 UEFI + 6.10.0 的测试机上曾观察到热重启后个别卡门状态/TPC 状态未复位，导致该卡 V67 失败。本包不内置 pre-agent FLR 服务；遇到时先完全断电冷启动，或对相应 `10de:1e09` 卡执行 PCI FLR 后再加载驱动。6.1.0 的 UEFI 测试机热重启复测正常，但不同主板/卡槽表现可能不同。
- **6.6.0 测试范围**：目前只在 `hive5329`（Legacy BIOS、8×CMP 50HX）完成安装、重启、`verify`、回滚/重装验证；该机没有运行矿工，未测算力，也未做多机与长期稳定性观察。
- **尚未做长期稳定性测试**：目前只有启动与挖矿起始阶段的实测。请自行观察温度、算力与 Xid；如出现 Xid，先排查超频/功耗，必要时 `rollback` + 重启回到原始 stockflow 驱动。
- **只解锁健康 `[OFF]` TPC**：不触碰 `[DEF]`；不同卡可解锁数量不同，NOOP 属正常现象。
- **风险自担**：修改内核驱动与 GPU 行为可能导致系统不稳定、驱动异常或失去保修；请仅在自有或获授权的设备上使用，并在操作前确认已做好备份、具备现场恢复条件。本项目不提供任何明示或暗示的担保，不对数据丢失、硬件损坏或收益损失负责。
- **合规**：请遵守当地法律、矿池/平台规则及硬件/软件许可；本工具不隶属于 NVIDIA，也未获得 NVIDIA 的认可或授权。NVIDIA、CMP 50HX、HiveOS 等名称/商标归各自所有者。

## 常见问题

**Q：`install` 报“当前内核不在本包支持列表”？**
A：本包只带已编译好的 `6.1.0-hiveos`、`6.6.0-hiveos` 与 `6.10.0-hiveos` 模块。请使用支持的内核，或按 `payload/source/BUILD_NOTES.txt` 在目标内核上重新构建并验证后再发布。

**Q：`install` 报“当前 nvidia.ko 不像 pearlfortune stockflow 驱动”？**
A：本包面向 stockflow 驱动。请先确认机器原驱动确为 stockflow；`--force` 仅用于你已确认风险的情况，不建议在普通官方驱动或其他魔改驱动上强行安装。

**Q：重启后 `verify` 仍显示 56 SM？**
A：确认已整机重启（不是仅重载模块）、内核与驱动版本在支持范围内；运行 `status` 和 `sudo dmesg | grep -E 'CMP50|V67|TPC_UNLOCK'` 查看驱动是否执行。若只有部分卡为 56 SM，可能该卡没有健康 `[OFF]` TPC（NOOP）或熔丝布局不同，请用 `matrix` / `verify --no-expected` 检查。

**Q：支持其他 HiveOS 内核或驱动版本吗？**
A：当前版本不支持。需要以对应内核源码重新编译模块并在真机完成安装、重启、`verify`、挖矿、回滚验证后，再加入发布包。详见 payload 内的构建说明。

**Q：可以用于其他 50HX 机器吗？**
A：可以，但前提是内核/驱动完全匹配、原驱动为 stockflow，并且先备份、再测试。不同机器的可解锁 SM 图可能不同，请使用自动校验或本机专属 `--expected`。如果机器已经在使用 UEFI loader 等其他方案，请按机器情况选择一种方案，不要混用。

## 版本记录

- **v1.2.0（2027-01-02）**：新增 `6.6.0-hiveos` 的 `nvidia.ko` 模块集（仅替换 `nvidia.ko`），脚本自动选包；在 8×CMP 50HX 测试机上验证安装、重启、`verify` 26/26 PASS、回滚/重装。6.1.0 与 6.10.0 模块集不变。
- **v1.1.0（2026-12-31）**：新增 `6.1.0-hiveos` 的 `nvidia.ko` 模块集，脚本按 `uname -r` 自动选包；新增 6.1.0 的备份/回滚/校验路径。6.10.0 沿用 1.0 的五模块集。
- **v1.0.0（2026-12-30）**：首个内核驱动版（仅 `6.10.0-hiveos`，5 模块，CUDA 496 SM）。

## 致谢与声明

- 基于 **pearlfortune/cmpunlocker** 的 stockflow V551 基线补丁与 **NVIDIA open-gpu-kernel-modules 610.43.03** 构建；
- 使用官方 V67 all-gates payload（`v67-tu10x-four-plm.bin`，64,000 B，SHA-256 `91065d9543d3f35b41a9dfef78ed6afcf7599d2c0aa19bfd2feb9aedb388b123`）；
- 感谢相关开源社区与上游作者的工作。

payload 内保留了最终源码、补丁与构建说明；第三方源码/二进制遵循其各自上游许可。本仓库未另行声明单独的开源许可证，再分发前请自行核对上游许可与合规要求。
