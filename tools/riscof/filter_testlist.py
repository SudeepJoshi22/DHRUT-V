#!/usr/bin/env python3
"""Select RV32I including hints, RV32M and machine-mode ECALL/EBREAK tests.

PMP and misalignment trapping are outside the implemented platform contract.
The installed architecture-test revision has no standalone Zicsr suite.

Usage:
    python3 tools/riscof/filter_testlist.py <in_test_list.yaml> <out_test_list.yaml>
"""
import sys
from collections import Counter
from pathlib import PurePath
import yaml


def exclusion_reason(test_path: str):
    parts = PurePath(test_path).parts
    filename = parts[-1]
    if 'pmp' in parts or 'vm_pmp' in parts:
        return 'PMP is not implemented'
    if filename.startswith("misalign"):
        return 'misalignment traps are not implemented'
    if 'rv32i_m' not in parts:
        return 'outside the RV32 suite'
    extension = parts[parts.index('rv32i_m') + 1]
    if extension in ('I', 'M', 'hints'):
        return None
    if extension == 'privilege' and filename in ('ecall.S', 'ebreak.S'):
        return None
    return f'outside the supported I/hints/M/ECALL/EBREAK selection: {extension}'


def is_excluded(test_path: str) -> bool:
    return exclusion_reason(test_path) is not None


def print_exclusions(test_paths):
    reasons = Counter(filter(None, (exclusion_reason(path) for path in test_paths)))
    for reason, count in sorted(reasons.items()):
        print(f'  Excluded {count}: {reason}')
    print('  Scope excludes PMP, misalignment traps and unsupported extensions.')


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(1)

    in_path, out_path = sys.argv[1], sys.argv[2]

    with open(in_path) as f:
        full = yaml.safe_load(f)

    filtered = {path: meta for path, meta in full.items() if not is_excluded(path)}

    excluded_count = len(full) - len(filtered)
    print(f"{len(full)} tests -> {len(filtered)} tests ({excluded_count} excluded)")
    print_exclusions(full)

    with open(out_path, "w") as f:
        yaml.dump(filtered, f, default_flow_style=False)


if __name__ == "__main__":
    main()
