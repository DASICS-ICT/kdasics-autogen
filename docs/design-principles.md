# KDASICS 自动隔离设计原则与演进路线

Last updated: 2026-12-10.

本文记录 `kdasics-autogen` 面向 KDASICS 自动生成隔离胶水的核心设计原则、边界假设、前序试验复盘与后续演进路线。仓库基线环境与可复现构建规范见 [`docs/bootstrap-status.md`](bootstrap-status.md)。

## 1. 工作目标

复用 KSplit 的静态分析管线（PDG + 数据访问分析 + 指针分类），重写面向 KDASICS 的隔离代码生成后端，将普通 Linux 内核驱动源码自动切分为：

- **可信侧胶水模块（`*_glue.ko`）**：在调用不可信驱动前安装 DASICS 跳转与访存边界，通过受控入口分发不可信侧发起的 maincall，并负责 ops 回调表替换与生命周期清理；
- **不可信侧驱动模块（`*.ko`）**：保留驱动业务逻辑，通过 maincall 入口调用可信内核服务。

第一阶段端到端验收标的为真实 `drivers/net/dummy.c`（完整自动生成，而非局部切片夹具），在开启 DASICS 的单 hart RV64 QEMU 中通过完整网卡创建/收发统计/删除/卸载重载及越界拒绝验证，同时保证工具链设计具备向其他内核驱动推广的通用性。

## 2. 核心设计原则（已对齐）

### 2.1 代码边界与隔离语义
- **可信区 / 不可信区划分**：内核为可信区，驱动代码/模块为不可信区。可信区调用不可信代码必须经受控调用设置跳转与访存边界；不可信代码调用可信代码必须经受控入口（maincall）进入，严格遵循 DASICS 语义。
- **内核 `static inline` helper 归属可信内核侧**：Linux 内核头文件中触及内核底层布局或运行时机制的 `static inline` 函数/宏（例如 per-CPU 统计操作 `dev_lstats_add`、`netdev_alloc_pcpu_stats`，以及 `skb_shinfo` 相关的 `skb_tx_timestamp` 等），逻辑上属于内核内部实现，不应展开进不可信驱动模块并借此把 `task_struct`、`__per_cpu_offset`、`skb_shinfo` 等内核私密结构暴露给不可信区。应在分析与编译驱动前，通过通用机制将这类内核 inline helper 切分为外部调用，由可信侧作为 maincall 服务执行。
- **驱动编译链接模型**：优先采用标准分离编译（驱动源码独立编译为 `.o`，与自动生成的 `client.o` + `gate.o` 链接），而非通过 `#include` 直接包裹原驱动 `.c` 文件，以避免内核头文件宏、原型与符号冲突。

### 2.2 内存授权粒度
- **字节粒度 / 不可再分叶子对象**：DASICS 内存授权遵循与 KSplit 一致的细粒度原则——以单个不可再分的叶子对象/字段为单位按实际访问权限（`READ` / `WRITE`）生成访存边界，而非粗粒度授权整个内核结构体。
- **硬件寄存器槽位压力**：当前 KDASICS 内核运行时已实现 bound 槽位不足时触发异常由软件换入换出的机制，因此现阶段不因硬件 bound 寄存器数量限制而妥协授权粒度。

### 2.3 第一阶段威胁模型（简单模型）
- **保护范围**：第一阶段聚焦**防访存越界 + 防跳转越界**——对驱动原本可访问的共享数据（经 KSplit 分析确认）施加最小访存边界，并确保所有跨边界控制流均通过可信入口（maincall 与可信 ops trampoline 表）。
- **暂不覆盖范围**：现阶段**不考虑接口语义完整性**（即不防驱动通过合法接口传入非法参数值或伪造其已被授权可写的数据指针）。因此后端不强制引入繁重的人工接口溯源契约（如逐参数 `origin` 校验）。
- **控制流必选项**：即便在简单模型下，**ops 回调表（如 `net_device_ops`、`ethtool_ops`、`rtnl_link_ops`）的替换仍是刚需**——驱动写入共享对象或注册给内核的 ops 表必须替换为可信侧 trampoline 表，否则内核回调将直接跳转到不可信代码，绕过边界安装并触发跳转越界。

### 2.4 NesCheck 指针分类的定位
- **不能跳过只读指针分类**：在 C 语言中，单元素指针与数组/缓冲区指针在类型层面无法区分。KSplit 中 `NesCheck` 对 IDL 的核心实质贡献，是通过静态检查指针算术/下标访问将数组指针标记为 `SEQ`（在 IDL 中输出 `array<T, size_unknown>`），提示后端不能按单元素 `sizeof(*p)` 授权，否则运行时必然误触发越界。
- **必须去除破坏性 IR 插桩**：原版 KSplit 将“只读指针分类”与“破坏 LLVM IR 的动态插桩/函数签名重写”耦合在了同一个 `-nescheck` pass 中。基线提交 `37cb64a` 添加的 `-nescheck-analysis-only` 实际在入口直接跳过了整个指针分类循环，仅执行了 `-daa` 的 IDL 输出，无法满足完整后端需求。正确方向是在 `components/pdg` 中将只读指针分类与 IR 改写彻底解耦，做到既产出 `SEQ` 分类结果，又 100% 通过 LLVM verifier。

## 3. 前序试验（2026-12-09 `components/idlc` 未提交工作区）复盘

前序试验完成了 IDLC `--dasics` 后端原型与若干局部验证（详见归档记录 `components/idlc/HANDOFF.md`），按上述原则复盘，明确保留与弃用边界：

| 类别 | 具体内容 | 处置结论 |
| --- | --- | --- |
| **可复用思路** | 基于 KSplit PGraph 叶子字段生成字节粒度 `dasics_region`；RV64 `idlc_gate.S` 入口；与 LVD 共用公共 RPC 遍历逻辑（`rpc_glue.h`） | 在新分支中提炼复用 |
| **明确弃用** | 未切分内核 `static inline` helper 而衍生出的外挂特化脚本（`percpu-ranges.cpp`、`ksplit_union_fields.py`）以及把 `task_struct`/`__per_cpu_offset` 暴露给不可信区的做法 | 弃用；改为从边界层切分内核 inline helper |
| **明确弃用** | 超出第一阶段威胁模型的繁重人工接口完整性契约（`origin` 溯源体系、`forwarded-origins.py` 等） | 弃用；大幅简化后端输入，仅保留静态分析原则上不可知的少量信息（如变长缓冲长度、生命周期/睡眠属性） |
| **明确弃用** | `#include IDLC_DRIVER_SOURCE` 包装模式、单槽静态 `frame`/`busy`（不支持嵌套回调）、以及将真实驱动切碎塞入手写夹具的推进方式 | 弃用；改用分离编译链接、可嵌套调用帧池与完整驱动端到端推进 |

## 4. 后续演进路线

在保留现有提交底座（固定工具链、Python 3 IDLC 构建、PDG 的 `ConstantExpr` 与缺 `DIType` 修复）的前提下，另开干净工作分支按以下三步推进：

1. **Step 1 — PDG 静态分析整理**：
   - 解耦 `NesCheck.cpp` 的只读指针分类与 IR 插桩，消除 `Broken module`，移除假 analysis-only 绕路及无用的 `neschecklib.bc` 依赖；
   - 将回调实参绑定能力（如 `alloc_netdev_mqs(..., dummy_setup, ...)`）合入 PDG 分析链路，减少外部文本修补。
2. **Step 2 — 边界切分与分离编译链路**：
   - 建立通用机制将内核内部 `static inline` helper 转为跨边界外部调用，确保驱动源码本身无需手工改写即可被 PDG 自动识别为 `imported_funcs`；
   - 搭建“原驱动 `.c` 独立编译 + 链接生成的 `client.o`/`gate.o`”的 Kbuild 构建模式。
3. **Step 3 — IDLC DASICS 后端重写与完整 `dummy.c` 端到端验收**：
   - 保留字节粒度字段授权，移除接口完整性类冗余契约；
   - 补齐完整驱动必需的 4 项基础机制：含数据成员的 ops 表 trampoline 生成与自动替换、支持嵌套的 `dasics_call_frame` 池、返回值动态 `dasics_maincall_grant`、释放类调用的 bound 清理/延迟释放；
   - 在开启 DASICS 的单 hart QEMU 中，对完整自动生成的 `dummy_glue.ko` + `dummy.ko` 完成功能、卸载重载与越界拒绝验收。

## 5. 验收标准

### 5.1 三条红线（一票否决）
1. **不认碎片夹具**：最终验收必须基于完整真实的 `drivers/net/dummy.c`，不得从驱动中抠取局部语句拼入自定义夹具替代端到端验收。
2. **不认带病输入**：全链路 LLVM IR 必须通过 `opt -verify`（退出码 0），RV64 内核模块编译无致命告警或隐式指针类型错误。
3. **不认特化硬编码**：PDG、IDLC 与边界工具代码中不得硬编码 `dummy` 专属的函数名、字段名或特定指令序列模板。

### 5.2 分阶段里程碑验收
- **Step 1（PDG 只读 NesCheck + 回调绑定）**：
  - 在上游控制 fixture 与当前目标内核 `dummy` 上运行 PDG，`opt -verify` 退出码为 0；
  - 真实数组/算术指针被准确标记为 `SEQ`（IDL 输出 `array<..., size_unknown>`），单指针保持单指针；
  - 回调形参（如 `alloc_netdev_mqs` 传入的 `dummy_setup`）直接输出绑定后的回调类型名，无需外部正则补丁即可通过 IDLC 名称绑定。
- **Step 2（内核 `static inline` 边界切分 + 分离编译）**：
  - 原 `drivers/net/dummy.c` 源码 **0 行修改**；
  - 内核底层 `static inline` helper（如 `dev_lstats_add`、`skb_tx_timestamp`、`netdev_alloc_pcpu_stats` 等）自动进入 `imported_funcs` 与 `kernel.idl`，驱动 bitcode 不再直接访问 `task_struct`、`__per_cpu_offset`、`skb_shinfo`；
  - 原驱动独立编译为 `.o` 并与生成的 `client.o`、`gate.o` 链接成不可信 `dummy.ko`（不通过 `#include` 包裹原驱动）。
- **Step 3（IDLC DASICS 后端与端到端验收）**：满足下方 5.3 全部 4 项硬指标。

### 5.3 最终端到端硬指标
1. **完整网卡功能（单 hart RV64 QEMU，`-cpu rv64,dasics=true`）**：
   - 依次加载 `dummy_glue.ko trust=1` 与 `dummy.ko trust=0`；
   - 验证 `dummy0` 与动态新建网卡（覆盖 `dummy_validate`、`dummy_setup`、`dummy_dev_init`），拉起发包确认 `tx_packets`/`tx_bytes` 增长（覆盖 `dummy_xmit`、`dummy_get_stats64`），触发 `dummy_get_drvinfo` 与 `dummy_change_carrier`；
   - 删除设备（触发 `dummy_dev_uninit`）并依次卸载 `dummy` 与 `dummy_glue`，重载执行第二轮全部通过。
2. **隔离有效性（负向越界测试）**：
   - **字节粒度访存越界**：隔离侧尝试读写同一共享结构体内的未授权相邻字段及内核核心地址，触发 DASICS load/store fault 并被可信运行时安全捕获恢复（不触发内核 panic）；
   - **控制流跳转越界**：隔离侧绕过 `idlc_gate` 直接跳转可信内核函数，触发 DASICS jump fault 并被拦截；
   - **ops 表控制流验证**：内核通过 `netdev_ops`/`ethtool_ops`/`rtnl_link_ops` 回调驱动时全部经由可信 trampoline 与 `dasics_call`。
3. **自动化程度与泛化盲测**：
   - `dummy.c` 源码改动 0 行；人工输入仅限静态分析原则上不可知的极简声明（如变长缓冲长度、生命周期/睡眠属性），无 `origin` 等接口完整性契约；
   - 不修改任何工具代码，对至少 1 个结构/命名不同的独立测试驱动模块（含多字段结构体、带非函数成员的 ops 表、嵌套回调、数组指针）跑通同一自动生成与 QEMU 隔离验收链路。
4. **工程可复现性**：
   - 从干净输出目录一键端到端复现通过；原版 LVD 基线（`scripts/check-baseline.sh`）与可移植性检查（`scripts/check-repository-portability.sh`）保持全绿。
