"""DHRUT-V address policy for the pinned upstream PyFlow generator."""
import random
import runpy
import sys

random.seed(int(sys.argv[1]))
sys.argv = sys.argv[2:]

import pygen_src.riscv_instr_pkg
from pygen_src.riscv_load_store_instr_lib import riscv_load_store_base_instr_stream


def aligned_offsets(self):
    """Keep every effective address aligned, in-page and within signed imm12."""
    base = int(self.base)
    size = int(self.max_load_store_offset)
    low = (max(0, base - 2048) + 3) & ~3
    high = min(size - 4, base + 2047) & ~3
    self.addr = [random.randrange(low, high + 1, 4) for _ in range(int(self.num_load_store))]
    self.offset = [address - base for address in self.addr]


# The pinned PyFlow offset model samples addr separately from base+offset.
# Constrain both together; all allowed byte/halfword/word accesses stay legal.
riscv_load_store_base_instr_stream.randomize_offset = aligned_offsets
runpy.run_path(sys.argv[0], run_name='__main__')
