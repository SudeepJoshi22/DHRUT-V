# Read-only ID CSRs allow reads and trap every encoded write attempt.
.option norvc
.option norelax
.section .text
.globl _start

.macro expect_illegal operation, dest, csr, source
    li s7, 1
    \operation \dest, \csr, \source
    bnez s7, fail_missing_trap
.endm

_start:
    li x10, 0
    li s0, 0
    li s1, 0
    li s7, 0
    la t0, trap_handler
    csrw mtvec, t0

    csrr s2, mvendorid
    csrr s3, marchid
    csrr s4, mimpid
    csrr s5, mhartid
    bnez s5, fail_1

    # Zero rs1/uimm makes set/clear operations legal reads, including rd=x0.
    csrrs t0, mvendorid, x0
    bne   t0, s2, fail_2
    csrrc t0, marchid, x0
    bne   t0, s3, fail_3
    csrrsi t0, mimpid, 0
    bne    t0, s4, fail_4
    csrrci t0, mhartid, 0
    bne    t0, s5, fail_5
    csrrs  x0, mvendorid, x0
    csrrc  x0, marchid, x0
    csrrsi x0, mimpid, 0
    csrrci x0, mhartid, 0

    # A nonzero source register encodes a write even when it contains zero.
    expect_illegal csrrw, t0, mvendorid, s1
    expect_illegal csrrw, t0, marchid, s1
    expect_illegal csrrw, t0, mimpid, s1
    expect_illegal csrrw, t0, mhartid, s1
    expect_illegal csrrs, t0, mvendorid, s1
    expect_illegal csrrc, t0, marchid, s1
    expect_illegal csrrsi, t0, mimpid, 1
    expect_illegal csrrci, t0, mhartid, 1
    expect_illegal csrrwi, t0, mvendorid, 0
    expect_illegal csrrw, x0, mhartid, x0

    li  t0, 10
    bne s0, t0, fail_6

    csrr t0, mvendorid
    bne  t0, s2, fail_7
    csrr t0, marchid
    bne  t0, s3, fail_7
    csrr t0, mimpid
    bne  t0, s4, fail_7
    csrr t0, mhartid
    bne  t0, s5, fail_7

pass:
    li x10, 1
    j terminate

trap_handler:
    beqz s7, fail_unexpected_trap
    csrr t0, mcause
    li   t1, 2
    bne  t0, t1, fail_unexpected_trap
    li   s7, 0
    addi s0, s0, 1
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret

fail_1: li x10, 0x11
        j fail
fail_2: li x10, 0x12
        j fail
fail_3: li x10, 0x13
        j fail
fail_4: li x10, 0x14
        j fail
fail_5: li x10, 0x15
        j fail
fail_6: li x10, 0x16
        j fail
fail_7: li x10, 0x17
        j fail
fail_missing_trap: li x10, 0x21
                   j fail
fail_unexpected_trap: li x10, 0x22
                      j fail

fail:
    slli x10, x10, 1
    ori  x10, x10, 1

terminate:
    la t0, tohost
    sw x10, 0(t0)
    sw x0, 4(t0)
spin:
    j spin

.section .tohost,"aw",@progbits
.align 6
.global tohost
tohost:   .dword 0
.size tohost, 8

.align 6
.global fromhost
fromhost: .dword 0
.size fromhost, 8
