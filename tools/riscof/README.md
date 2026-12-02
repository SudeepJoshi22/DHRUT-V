# RISCOF architectural tests

RISCOF compares signatures from the DHRUT-V RTL simulation against Spike.
`config.ini` selects the two plugins, both configured for RV32IM and Zicsr.
The DUT runs through Verilator, cocotb and pyUVM; the reference runs Spike in
machine mode. This flow verifies instruction behavior, not FPGA timing.

## Prerequisites

- The repository `venv` with RISCOF, cocotb, pyUVM and PyYAML.
- `riscv-none-elf-gcc`, its binutils, Verilator and Spike on `PATH`.
- A compatible `riscv-arch-test` checkout containing
  `riscv-test-suite/rv32i_m` and `riscv-test-suite/env`.

`tools/install.sh sim` installs the toolchain and Python dependencies.
`run_subset.sh` activates the repository's `venv/bin/activate`. On this machine,
the FPGA clone shares the stable clone's environment and architecture tests.
Use the installed checkout explicitly if the local `riscv-arch-test` gitlink
directory is empty:

```bash
cd /home/sudeep/github/DHRUT-V-FPGA
export ARCH_TEST=/home/sudeep/github/DHRUT-V/tools/riscof/riscv-arch-test
```

Use an absolute `ARCH_TEST` path: the runner changes directory to `tools/riscof`.
The installed architecture-test revision is
`281d71ef3d61e32111217b20305ea3ef9b1582e2`; record the checkout revision alongside
results when using another suite revision.

## Run the supported suite

From the repository root:

```bash
MEM_STALL_MODE=random COCOTB_RANDOM_SEED=20261202 \
  WORK_DIR=riscof_all ./tools/riscof/run_subset.sh all
```

`all` selects the supported RV32I and RV32M tests plus machine-mode ECALL and
EBREAK. The runner generates the test list, applies the exclusions below,
compiles both implementations, runs them and compares their signatures.

Random memory latency is the default. `COCOTB_RANDOM_SEED` makes the randomized
timing reproducible; record it with the result. DUT runs disable waveforms and
the passive CPU tracer, while keeping signature capture, the watchdog and RTL
assertions. `CYCLE_TIMEOUT` defaults to 50,000 simulated cycles per DUT test.

`WORK_DIR` defaults to `riscof_work`, relative to `tools/riscof`. Each work
directory owns a simulator build. Keep `jobs=1` in the DUT configuration and
run only one invocation per work directory.

## Targeted selections

```bash
./tools/riscof/run_subset.sh --list
./tools/riscof/run_subset.sh m
./tools/riscof/run_subset.sh privilege
./tools/riscof/run_subset.sh jal jalr beq
LIST_ONLY=1 ./tools/riscof/run_subset.sh all
```

| Group | Scope |
|---|---|
| `smoke` | ADD, ADDI, JAL, BEQ, LW, SW |
| `branch` | Jumps and conditional branches |
| `mem` | Byte, halfword and word loads/stores |
| `alu` | Arithmetic, comparisons and bitwise operations |
| `shift` | Register and immediate shifts |
| `upper` | LUI and AUIPC |
| `m` | Multiply, divide and remainder |
| `privilege` | Machine-mode ECALL and EBREAK |
| `all` | Every supported test selected from the installed RV32 suite |

Explicit instruction names match the test stem or a stem followed by `-`.
For example, `mul` selects `mul-01.S`; it does not select `mulh-01.S`.
`LIST_ONLY=1` generates and prints the selection without executing it.

## Results and coverage

The 2026-12-02 regression against CPU revision `d381fa2` passed all 70
supported architectural tests: 38 RV32I, 22 RV32I hints, 8 RV32M and 2
machine-mode trap tests. Memory timing was randomized with seed `20261202`.
The 33 directed assembly tests also passed, with `DELAY_SHIFT=4` for the
FPGA LED fixture. UART, loader, memory-image, memory-timing and benchmark
reporter checks passed. These are simulation results, not a new board run.

The work directory contains:

- `report.html`: signature-comparison results for the selected tests.
- `test_list.yaml` and `selected_tests.yaml`: discovered and selected inputs.
- Per-test `dut/rtl.log`, `dut/results.xml`, and `dut/DUT-dhrutv.signature`.
- Per-test `ref/spike.log`, `ref/spike.elf`, and `ref/Reference-spike.signature`.
- Per-test DUT `dut/my.elf`, `dut/my.hex`, and `dut/my.dis`.

Compilation errors, simulator failures, timeouts and missing signatures are
errors; check the HTML report for signature mismatches. Preserve the report,
selected list and relevant logs with the RTL revision, suite revision and seed.

`filter_testlist.py` excludes PMP, misalignment traps and unsupported extension
groups. Passing `all` means the supported selection passed; it does not establish
compliance for these excluded features. Randomized memory response timing also
does not constitute random instruction-stream verification.

The installed architecture-test revision has no standalone Zicsr suite. The
ECALL/EBREAK selection does not replace directed CSR and trap checks in
`tests/asm/csr_*.S` and `tests/asm/trap_*.S`. For example:

```bash
source venv/bin/activate
./tools/simulate.sh csr_basic
./tools/simulate.sh csr_minstret
./tools/simulate.sh trap_mret
```

The fixed-value `csr_misa` test runs directly against the RTL; Spike's
configurable `misa` is not its reference. See the
[CSR focused checks](../../rtl/csr/README.md#focused-checks) for that command.
