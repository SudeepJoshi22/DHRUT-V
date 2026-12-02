# Exact retired-instruction counts, CSR write priority, traps and RV32 carry.
.option norvc
.option norelax
.section .text
.globl _start

_start:
    li x10, 0
    la s0, scratch
    la t0, trap_handler
    csrw mtvec, t0

    # Counter writes replace the increment; reads observe preceding retirements.
    li   s1, 100
    csrw minstret, s1
    csrr t0, minstret
    csrr t1, minstret
    bne  t0, s1, fail_1
    addi s1, s1, 1
    bne  t1, s1, fail_2

    # Nonzero rs1 encodes a write even when its value is zero.
    li   s1, 100
    li   s2, 0
    csrw minstret, s1
    csrrs t0, minstret, s2
    csrr  t1, minstret
    csrrc t2, minstret, s2
    csrr  t3, minstret
    bne  t0, s1, fail_14
    bne  t1, s1, fail_14
    addi s1, s1, 1
    bne  t2, s1, fail_14
    bne  t3, s1, fail_14

    # Zero rs1/uimm makes CSRRS/CSRRC a read, even when rd is x0.
    csrw minstret, x0
    csrrs  x0, minstret, x0
    csrrc  x0, minstret, x0
    csrrsi x0, minstret, 0
    csrrci x0, minstret, 0
    csrr t0, minstret
    li   t1, 4
    bne  t0, t1, fail_15

    # Independent ALUs can pair; writes to x0 still retire.
    csrw minstret, x0
    addi x0, x0, 0
    addi s2, x0, 11
    addi s3, x0, 22
    addi s4, x0, 33
    addi s5, x0, 44
    add  x0, s2, s3
    fence rw, rw
    csrr t0, minstret
    li   t1, 7
    bne  t0, t1, fail_3

    # Stores and loads to x0 count once, including memory/ALU pairs.
    csrw minstret, x0
    sw   s2, 0(s0)
    addi s3, x0, 22
    lw   s4, 0(s0)
    addi s5, x0, 44
    lw   x0, 0(s0)
    sb   s3, 4(s0)
    lbu  s6, 4(s0)
    csrr t0, minstret
    li   t1, 7
    bne  t0, t1, fail_4
    bne  s4, s2, fail_4
    bne  s6, s3, fail_4

    # Long-latency M operations count once, including discarded results.
    li   s2, 27
    li   s3, 3
    csrw minstret, x0
    mul  s4, s2, s3
    addi s5, x0, 44
    div  s6, s2, s3
    mul  x0, s2, s3
    div  x0, s2, s3
    rem  s10, s2, s3
    csrr t0, minstret
    li   t1, 6
    bne  t0, t1, fail_5

    # Taken and untaken branches and jumps count; skipped instructions do not.
    csrw minstret, x0
    beq  s2, s3, fail_6
    beq  x0, x0, branch_taken
    addi x0, x0, 0
branch_taken:
    jal  x0, jump_taken
    addi x0, x0, 0
jump_taken:
    la   t2, indirect_taken
    jalr ra, 0(t2)
    addi x0, x0, 0
indirect_taken:
    csrr t0, minstret
    li   t1, 6
    bne  t0, t1, fail_6

    # Faulting instructions do not retire; the eight handler instructions do.
    li   s8, 1
    li   s9, 9
    li   s7, 11
    csrw minstret, x0
    mul  x0, s2, s3
    ecall
    csrr t0, minstret
    bne  t0, s9, fail_7

    li   s7, 3
    csrw minstret, x0
    sw   s2, 0(s0)
    ebreak
    csrr t0, minstret
    bne  t0, s9, fail_8

    li   s7, 2
    csrw minstret, x0
    addi x0, x0, 0
    .word 0x00000000
    csrr t0, minstret
    bne  t0, s9, fail_9

    # An illegal write to a read-only CSR also does not retire.
    csrw minstret, x0
    addi x0, x0, 0
    csrw mhartid, x0
    csrr t0, minstret
    bne  t0, s9, fail_13

    # Reads from an unimplemented CSR trap without incrementing minstret.
    csrw minstret, x0
    addi x0, x0, 0
    csrr t3, 0x7ff
    csrr t0, minstret
    bne  t0, s9, fail_16

    # Writing the high half preserves the low half without an increment.
    li   s1, 7
    csrw minstret, x0
    csrw minstreth, s1
    csrr t0, minstret
    csrr t1, minstreth
    bnez t0, fail_10
    bne  t1, s1, fail_10

    # Two independent completions carry from low to high exactly once.
    li   s1, -1
    .balign 8
    csrw minstreth, x0
    csrw minstret, s1
    addi s4, x0, 33
    addi s5, x0, 44
    csrr t0, minstret
    csrr t1, minstreth
    li   t2, 1
    bne  t0, t2, fail_11
    bne  t1, t2, fail_11

    # A high-half write at low=0xffffffff must not trigger a premature carry.
    li   s1, -1
    li   s2, 5
    csrw minstret, s1
    csrw minstreth, s2
    csrr t0, minstret
    csrr t1, minstreth
    bne  t0, s1, fail_12
    li   t2, 6
    bne  t1, t2, fail_12

pass:
    li x10, 1
    j terminate

trap_handler:
    csrr t0, minstret
    bne  t0, s8, fail_trap_count
    csrr t1, mcause
    bne  t1, s7, fail_trap_cause
    csrr t2, mepc
    addi t2, t2, 4
    csrw mepc, t2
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
fail_8: li x10, 0x18
        j fail
fail_9: li x10, 0x19
        j fail
fail_10: li x10, 0x1a
         j fail
fail_11: li x10, 0x1b
         j fail
fail_12: li x10, 0x1c
         j fail
fail_13: li x10, 0x1d
         j fail
fail_14: li x10, 0x1e
         j fail
fail_15: li x10, 0x1f
         j fail
fail_16: li x10, 0x20
         j fail
fail_trap_count: li x10, 0x21
                 j fail
fail_trap_cause: li x10, 0x22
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

.section .data
.align 2
scratch: .word 0, 0
