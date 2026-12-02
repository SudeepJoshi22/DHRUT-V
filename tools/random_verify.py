#!/usr/bin/env python3
"""Generate bounded riscv-dv programs and compare DUT/Spike state signatures."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import xml.etree.ElementTree as ET

REVISION = 'f557b89ed6881a20515481a2585e9d004cd9642b'
ROOT = Path(__file__).resolve().parents[1]
CACHE = Path.home() / '.cache/dhrutv'
DV = CACHE / 'riscv-dv'
PYTHON = CACHE / 'pyflow-venv/bin/python'


def command(args, cwd, log, env=None, timeout=300):
    with log.open('w') as stream:
        process = subprocess.Popen(args, cwd=cwd, env=env, stdout=stream,
                                   stderr=subprocess.STDOUT, start_new_session=True)
        try:
            status = process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait()
            raise
        if status:
            raise subprocess.CalledProcessError(status, args)


def signatures_match(dut, reference, expected):
    return expected > 0 and len(dut) == expected and dut == reference


def setup():
    CACHE.mkdir(parents=True, exist_ok=True)
    if not DV.exists():
        subprocess.run(['git', 'clone', 'https://github.com/chipsalliance/riscv-dv.git', str(DV)], check=True)
        subprocess.run(['git', '-C', str(DV), 'checkout', REVISION], check=True)
    revision = subprocess.check_output(['git', '-C', str(DV), 'rev-parse', 'HEAD'], text=True).strip()
    if revision != REVISION:
        raise RuntimeError(f'Expected riscv-dv {REVISION}, found {revision}')
    if not PYTHON.exists():
        subprocess.run(['uv', 'venv', '--python', '3.12', str(PYTHON.parent.parent)], check=True)
    subprocess.run(['uv', 'pip', 'install', '--python', str(PYTHON), 'pip',
                    '-r', str(DV / 'requirements.txt')], check=True)


def run(seed, count, profile):
    revision = subprocess.check_output(['git', '-C', str(DV), 'rev-parse', 'HEAD'], text=True).strip()
    if revision != REVISION:
        raise RuntimeError('riscv-dv checkout differs from the pinned revision')
    subprocess.run(['git', '-C', str(DV), 'diff', '--quiet', REVISION, '--'], check=True)
    out = ROOT / f'tests/build/riscv-dv/{profile}-{seed}'
    out.mkdir(parents=True, exist_ok=True)
    (out / 'result.json').write_text(json.dumps(dict(seed=seed, profile=profile, passed=False)) + '\n')
    env = os.environ.copy()
    env.update(PYTHONHASHSEED=str(seed), PYTHONPATH=str(DV / 'pygen'))
    flags = ['--target', 'rv32imc', '--seed', str(seed), '--instr_cnt', str(count),
             '--num_of_sub_program', '0', '--disable_compressed_instr', '1',
             '--bare_program_mode', '1', '--no_csr_instr', '1', '--no_fence', '1',
             '--no_ebreak', '1', '--no_wfi', '1', '--enable_unaligned_load_store', '0',
             '--no_load_store', '1' if profile == 'arithmetic' else '0',
             '--no_branch_jump', '1' if profile == 'arithmetic' else '0',
             '--asm_file_name', str(out / 'random')]
    if profile == 'mixed':
        # PyFlow inserts at least one stream. Keep a single memory stream so
        # interleaved streams cannot overwrite each other's base registers.
        flags += ['--directed_instr_0', 'riscv_load_store_rand_instr_stream,0']
    command([str(PYTHON), str(ROOT / 'tools/riscv_dv_generate.py'), str(seed),
             'pygen/pygen_src/test/riscv_instr_base_test.py', *flags], DV,
            out / 'generator.log', env, 720)
    source = out / 'random_0.S'
    original = source.read_text()
    dump = ['csrw mscratch, x31', 'la x31, register_signature']
    dump += [f'sw x{reg}, {reg * 4}(x31)' for reg in range(31)]
    dump += ['csrr x30, mscratch', 'sw x30, 124(x31)']
    adapted, n = re.subn(r'(?m)^test_done:\s*$',
                         'test_done:\n' + '\n'.join(dump), original)
    if n != 1:
        raise RuntimeError('Expected exactly one upstream test_done hook')
    # HTIF consumes and clears tohost; keep transport words outside CPU state.
    adapted, n = re.subn(r'(?m)^.*\.global (?:tohost|fromhost);.*$',
                         lambda m: '.pushsection .tohost,"aw",@progbits\n' + m[0] + '\n.popsection', adapted)
    if n != 2:
        raise RuntimeError('Expected upstream tohost/fromhost declarations')
    adapted += '\n.section .signature,"aw",@progbits\n.balign 16\nregister_signature:\n.zero 128\n'
    (out / 'program.S').write_text(adapted)
    (out / 'link.ld').write_text('''OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS {
 . = 0x80000000;
 .text : { *(.text*) }
 .tohost : { *(.tohost) }
 . = ALIGN(16);
 begin_signature = .;
 .signature : { *(.signature) }
 .data : { *(.data*) *(.sdata*) }
 .stack : { *(*user_stack) }
 .bss : { *(.bss*) *(.sbss*) *(COMMON) }
 . = ALIGN(16);
 end_signature = .;
}
''')
    elf = out / 'program.elf'
    command(['riscv-none-elf-gcc', '-march=rv32im_zicsr', '-mabi=ilp32',
             '-mno-relax', '-nostdlib', '-nostartfiles', '-static',
             '-I' + str(DV / 'user_extension'), '-T', str(out / 'link.ld'),
             str(out / 'program.S'), '-o', str(elf)], ROOT, out / 'compile.log')
    subprocess.run(['riscv-none-elf-objcopy', '-O', 'verilog', str(elf), str(out / 'program.hex')], check=True)
    symbols = {p[2]: int(p[0], 16) for line in subprocess.check_output(
        ['riscv-none-elf-nm', str(elf)], text=True).splitlines() if len(p := line.split()) == 3}
    for name in ('spike.signature', 'dut.signature', 'results.xml'):
        (out / name).unlink(missing_ok=True)
    command(['spike', '--isa=rv32im_zicsr', '--priv=m', '-m0x80000000:0x100000',
             '+signature=' + str(out / 'spike.signature'), '+signature-granularity=4', str(elf)],
            out, out / 'spike.log', timeout=60)
    env = os.environ.copy()
    env.update(TEST_ELF=str(elf), TEST_HEX=str(out / 'program.hex'),
               SIG_BEGIN=hex(symbols['begin_signature']), SIG_END=hex(symbols['end_signature']),
               TOHOST_ADDR=hex(symbols['tohost']), SIGNATURE_FILE=str(out / 'dut.signature'),
               WAVES='0', CPU_TRACE='0', MEM_STALL_MODE='random', COCOTB_RANDOM_SEED=str(seed),
               CYCLE_TIMEOUT='100000', COCOTB_LOG_LEVEL='WARNING')
    command(['make', '-f', str(ROOT / 'tools/pyUVM/Makefile'), 'SIM=verilator',
             'SIM_BUILD=' + str(ROOT / 'tools/pyUVM/sim_build'), 'COCOTB_TEST_MODULES=run_test'],
            out, out / 'rtl.log', env)
    xml = ET.parse(out / 'results.xml')
    if not list(xml.iter('testcase')) or list(xml.iter('failure')) or list(xml.iter('error')):
        raise RuntimeError('RTL test failed')
    dut = (out / 'dut.signature').read_text().split()
    reference = (out / 'spike.signature').read_text().split()
    expected = (symbols['end_signature'] - symbols['begin_signature']) // 4
    passed = signatures_match(dut, reference, expected)
    result = dict(seed=seed, profile=profile, requested_instructions=count,
                  generator_revision=REVISION, source_sha256=hashlib.sha256(original.encode()).hexdigest(),
                  generator_flags=flags, signature_words=expected, passed=passed)
    result['compiler'] = subprocess.check_output(['riscv-none-elf-gcc', '--version'], text=True).splitlines()[0]
    command([str(PYTHON), '-m', 'pip', 'freeze'], out, out / 'generator-packages.txt')
    (out / 'result.json').write_text(json.dumps(result, indent=2) + '\n')
    if not passed:
        raise RuntimeError(f'Signature mismatch: {out}')
    print(f'PASS {profile} seed={seed}: {expected} signature words', flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--setup', action='store_true')
    parser.add_argument('--seeds', type=int, nargs='+', default=[1])
    parser.add_argument('--count', type=int, default=200)
    parser.add_argument('--profile', choices=['arithmetic', 'mixed'], default='arithmetic')
    args = parser.parse_args()
    if args.setup:
        setup()
    else:
        if not PYTHON.exists():
            parser.error('Run --setup first')
        if not 1 <= args.count <= 10000 or any(not 0 <= s <= 0xffffffff for s in args.seeds):
            parser.error('count must be 1..10000; seeds must be unsigned 32-bit integers')
        for seed in args.seeds:
            run(seed, args.count, args.profile)
