# runidbg TODO

记录后续计划落地的工程改进与细节优化项。

---

## 已完成

### 1. [x] Linker：内置 Android Bionic `_ctype_` 数据符号 (`STT_OBJECT`)

- **来源**：`v0.6.2` 桌面离线加载真实 Android `.so`（如小红书 `libtiny.so`）实测发现。
- **现象**：加载时触发 `WARN runidbg::linker: 未实现的数据符号 (STT_OBJECT)，已分配 RW 零内存替代可执行 HLE 跳板 symbol="_ctype_"`。
- **实现**：
  - 在 [src/loader/trampoline.rs](src/loader/trampoline.rs) 将 `_ctype_` 加入 `TrampolineTable::is_builtin_data_symbol`，并通过 `build_bionic_ctype_table()` 构造与 Android 15 Bionic `/apex/com.android.runtime/lib64/bionic/libc.so` 逐字节一致的 257 字节分类表（下标 `0` 对应 `EOF=-1`，下标 `1+c` 对应 ASCII `c`），写入 8 字节全局指针变量 `const char* _ctype_`；同时将 `init_builtin_data_symbols` 改为按符号组逐项幂等补齐，并在 `resolve_builtin_data_symbol` 与 [src/loader/linker.rs](src/loader/linker.rs) 补齐旧 `.rtape` 增量补初始化、`sym_size` 校验及 `R_AARCH64_JUMP_SLOT` 守卫。
  - 在 [tests/libnms_compat_regressions.rs](tests/libnms_compat_regressions.rs) 新增 `test_bionic_ctype_builtin_data_symbol` 回归单测（覆盖 `R_AARCH64_GLOB_DAT` `STT_OBJECT`/`STT_NOTYPE`、ARM64 执行 `(*&_ctype_ + 1)[c]`、全量 257 字节、`dlsym` 与旧版 `.rtape` 增量补齐）。

### 2. [x] 离线 `funcs`：兼容桌面独立仿真 trace 的 JNI 桩识别

- **来源**：`v0.6.2` 对比 Android 15 真机混合 trace 与桌面 Unicorn 独立仿真 trace（均针对 `libtiny.so!JNI_OnLoad`）时发现。
- **现象**：桌面独立仿真中 `BLR` 会踏入未归属用户模块的 1-insn JNI 桩（`0x1801_xxxx: ret`），原逻辑仅对逃逸 `BLR` 调用 `detect_jni_vtable_call`，导致 4 个 JNI 接口被归为内部 1-insn 函数。
- **实现**：
  - 在 [src/tracer/analysis.rs](src/tracer/analysis.rs) 扩展 `BLR`/`BLRA` 归类：对满足 `seq_low32` 连续性、排除 HLE 跳板与 `hle_by_seq` 记录、非用户模块（无 `.modules` 时仅限定 `JNI_TRAMPOLINE_BASE`）的 1-insn `RET` 外部 JNI 桩（含截断在桩 `RET` 上的边界情况），复用 `detect_jni_vtable_call` 归入 `外部 JNI/HLE` 并跳过其帧统计。
  - 同步强化 `JavaVM::GetEnv` vs `JNIEnv::FindClass` 的 `X2` 刷新回溯（256 条冷路径窗口、区分进入当前函数的 `BL`/`BLR` 透传与已返回/逃逸调用），并在 `insn_writes_gpr` 中补齐 PAC 分支、独占存储 (`stxr`/`stxp`)、`cas*`/`casp*`、LSE 原子指令 (`swp*`/`ldadd*` 等) 及零分配 `insn.op().mnem()`。
  - 在 [tests/trace_analysis_v051.rs](tests/trace_analysis_v051.rs) 扩充 `test_desktop_single_insn_jni_stub_funcs_detection` 回归单测（覆盖 `BL helper` 透传 `X2`、>32 指令间隔、嵌套子函数调用全部 4 个 JNI、截断在桩 `RET`，以及无 `.modules` 1-insn 虚函数与 HLE 跳板负例）。
