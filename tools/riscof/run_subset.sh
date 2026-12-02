#!/usr/bin/env bash
# tools/riscof/run_subset.sh
#
# Run supported RISCOF tests, selected by group or instruction-name prefix.
#
# Usage:
#   ./run_subset.sh branch            # preset group (see GROUPS below)
#   ./run_subset.sh privilege         # ECALL and EBREAK
#   ./run_subset.sh hints             # RV32I instructions with rd=x0
#   ./run_subset.sh all               # supported I + hints + M + ECALL/EBREAK
#   ./run_subset.sh jal jalr beq      # explicit test-name prefixes
#   ./run_subset.sh --list            # show preset groups
#
# Test names are matched as prefixes, so "beq" picks up beq-01.S etc.

set -euo pipefail

cd "$(dirname "$0")"

CONFIG="config.ini"
# Point ARCH_TEST at an installed checkout if the local gitlink is empty.
ARCH_TEST="${ARCH_TEST:-riscv-arch-test}"

SUITE="$ARCH_TEST/riscv-test-suite/rv32i_m"
ENV="$ARCH_TEST/riscv-test-suite/env"
WORK_DIR="${WORK_DIR:-riscof_work}"
TMP_YAML="$WORK_DIR/selected_tests.yaml"

# Preset groups, keyed to the part of the pipeline a change touches.
# Keep these small - the point is a fast loop, not coverage.
group_branch="jal jalr beq bne blt bge bltu bgeu"
group_mem="lb lh lw lbu lhu sb sh sw"
group_alu="add addi sub and andi or ori xor xori slt slti sltu sltiu"
group_shift="sll slli srl srli sra srai"
group_upper="lui auipc"
group_smoke="add addi jal beq lw sw"
group_m="mul mulh mulhsu mulhu div divu rem remu"
group_privilege="ecall ebreak"

if [ $# -lt 1 ] || [ "$1" = "--list" ]; then
    echo "Preset groups:"
    echo "  smoke   : $group_smoke"
    echo "  branch  : $group_branch"
    echo "  mem     : $group_mem"
    echo "  alu     : $group_alu"
    echo "  shift   : $group_shift"
    echo "  upper   : $group_upper"
    echo "  m       : $group_m"
    echo "  hints   : RV32I hint instructions"
    echo "  privilege: $group_privilege"
    echo "  all     : supported I + hints + M + ECALL/EBREAK (no PMP/misalignment traps)"
    echo
    echo "Usage: $0 <group|test names...>"
    exit 0
fi

# Resolve a preset group name, else treat args as literal test prefixes
case "$1" in
    smoke)  TESTS="$group_smoke" ;;
    branch) TESTS="$group_branch" ;;
    mem)    TESTS="$group_mem" ;;
    alu)    TESTS="$group_alu" ;;
    shift)  TESTS="$group_shift" ;;
    upper)  TESTS="$group_upper" ;;
    m)      TESTS="$group_m" ;;
    privilege) TESTS="$group_privilege" ;;
    all|hints) TESTS="*" ;;
    *)      TESTS="$*" ;;
esac

case "$1" in
    m) SUITE="$SUITE/M/src" ;;
    hints) SUITE="$SUITE/hints/src" ;;
    privilege) SUITE="$SUITE/privilege/src" ;;
    smoke|branch|mem|alu|shift|upper) SUITE="$SUITE/I/src" ;;
    *) ;;
esac

if [ -f "../../venv/bin/activate" ]; then
    source "../../venv/bin/activate"
else
    echo "❌ Error: Virtual environment not found at ../../venv/bin/activate"
    exit 1
fi

if [ ! -d "$SUITE" ]; then
    echo "❌ arch-test suite not found at: $SUITE"
    echo "   tools/riscof/riscv-arch-test is an unconfigured gitlink (empty on a"
    echo "   fresh clone). Point ARCH_TEST at a real checkout, e.g.:"
    echo "     ARCH_TEST=~/github/DHRUT-V/tools/riscof/riscv-arch-test $0 $*"
    exit 1
fi

echo "▶ Subset: $TESTS"
echo "▶ Generating/Updating master test list..."
riscof testlist --config "$CONFIG" --suite "$SUITE" --env "$ENV" --work-dir "$WORK_DIR"

echo "▶ Selecting matching tests..."
TESTS="$TESTS" WORK_DIR="$WORK_DIR" TMP_YAML="$TMP_YAML" python3 <<'EOF'
import os
import sys
import yaml
from filter_testlist import is_excluded, print_exclusions

wanted = os.environ["TESTS"].split()

with open(os.path.join(os.environ['WORK_DIR'], 'test_list.yaml')) as f:
    full_list = yaml.safe_load(f)

selected = {}
for path, data in full_list.items():
    name = path.rsplit("/", 1)[-1]
    stem = name[:-2] if name.endswith(".S") else name
    if is_excluded(path):
        continue
    for w in wanted:
        if w == '*' or stem == w or stem.startswith(w + "-"):
            selected[path] = data
            break

if not selected:
    print(f"❌ No tests matched: {wanted}")
    sys.exit(1)

for p in sorted(selected):
    print(f"   • {p.rsplit('/', 1)[-1]}")
print(f"   ({len(selected)} tests)")
print_exclusions(full_list)

with open(os.environ['TMP_YAML'], "w") as f:
    yaml.dump(selected, f)
EOF

if [ "${LIST_ONLY:-0}" = "1" ]; then
    echo "Selection saved to $TMP_YAML; LIST_ONLY=1 skips execution."
    exit 0
fi

echo "▶ Running RISCOF subset..."
riscof run --no-browser --config "$CONFIG" --testfile "$TMP_YAML" --suite "$SUITE" --env "$ENV" --work-dir "$WORK_DIR"

echo "✔ RISCOF selection finished. See $WORK_DIR/report.html for results."
