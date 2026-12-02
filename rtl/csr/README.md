# rtl/csr — SystemRDL spec for the CSR register file

The CPU's CSR storage is generated from `csr_regfile.rdl` via
[PeakRDL](https://peakrdl.readthedocs.io). `rtl/pipeline/csr_unit.sv`
instantiates `csr_regfile_gen` and implements CSR access, trap entry, `mret`
and counter updates. Edit the `.rdl` and regenerate to change register storage.

`misa` is the fixed value `0x40001100`: RV32 with the I and M extensions.
`minstret` counts retired instructions, including instructions whose destination
is `x0`; faulting instructions do not retire. The pipeline supplies the count to
`csr_unit`, which updates the low half and carries into `minstreth`.
Branches and `mret` use the ALU0 retirement path without writing a register.
`minstret`/`minstreth` accesses wait for older instructions to retire. An explicit write to
either half of `minstret` replaces that instruction's automatic increment;
a younger instruction paired with it still contributes its own increment.

Writes to CSRs encoded read-only (`csr[11:10] = 11`), including the ID
registers, raise an illegal-instruction trap. CSRRS/CSRRC with `rs1=x0` and
their immediate forms with zero masks remain legal reads. The fixed `misa`
is in the read/write CSR address range and ignores writes.

## Files

- `csr_regfile.rdl` — the spec. Source of truth.
- `generate.sh` — regenerates `generated/` (and `html_ref/` with `docs`).
- `generated/` — tracked, reviewable in diffs.
- `html_ref/` — gitignored, local-only browsable reference (`./generate.sh docs`, open `html_ref/index.html`).

## Regenerating

```bash
./rtl/csr/generate.sh          # RTL only
./rtl/csr/generate.sh docs     # + local HTML reference
```

Installs `peakrdl`/`peakrdl-regblock` into `venv/` itself if missing.

## Adding a new CSR

1. Add a `reg <name>_reg { ... }` type to `csr_regfile.rdl` and instantiate it in the `addrmap` at the next free offset (offsets are sequential 4-byte slots, not real CSR numbers — see below).
2. Add the CSR# → offset mapping and read data in `csr_unit.sv`'s `csr_rdl_addr`/`csr_rdata_now` blocks. Keep constant read values synchronized with the `.rdl`.
3. If the field is hardware-writable (`hw=rw`), drive its `csr_hwif_in.<reg>.<field>.next`/`.we` in `csr_unit.sv`'s hardware-interface block.
4. `./rtl/csr/generate.sh`, `./tools/lint.sh`, then a directed `tests/asm/*.S` test via `simulate.sh`.

## Integration

- **Address mapping:** the `.rdl` uses sequential four-byte offsets.
  `csr_unit.sv` translates each RISC-V CSR number to its storage offset.
- **Passthrough interface:** one CSR operation resolves per cycle. Reads use
  live `hwif_out` fields and constant values; software writes use `s_cpuif_*`.
  Trap entry, `mret` and counter increments use the hardware write ports.
- **Write priority:** a software write wins over a hardware update to the same
  field. Counter halves have independent write arbitration. The lane-0 CSR
  decoder selects a CSR operation, trap entry or `mret`; lane 1 cannot issue
  CSR or privileged operations.
- **Machine mode:** `mstatus.MPP` is fixed to M-mode, `mepc[1:0]` reads zero,
  and trap redirection uses the aligned `mtvec` base. Interrupt-enable bits are
  writable, but `mip` is zero and external interrupt sources are not connected.

## Focused checks

`tests/asm/csr_minstret.S` checks exact counts across dual issue, x0 destinations,
memory stalls, multiply/divide, branches, fences, traps and `mret`. It also
checks counter read/write ordering, read-modify-write masks and 64-bit carry.
`tests/asm/csr_idregs.S` checks legal reads and illegal writes to the ID CSRs.
Both tests can run through `tools/simulate.sh`; select `MEM_STALL_MODE=zero`,
`fixed` or `random` to exercise different memory timing.

`tests/asm/csr_misa.S` checks the fixed RV32IM value and ignored writes on the
DUT. Spike's configurable `misa` is not a reference for this fixed-value test:
build it with `BUILD_ONLY=1 ./tools/simulate.sh csr_misa`, then run
`make -C fpga verify-bram BRAM_TEST=csr_misa` against the CPU RTL.
