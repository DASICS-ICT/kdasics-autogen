#!/usr/bin/env bash
# End-to-end acceptance suite for KDASICS auto-generation (docs/design-principles.md §5):
#   1. Full unmodified Linux drivers/net/dummy.c: PDG -> IDLC -> RV64 Kbuild (0 warnings)
#      -> 2-round DASICS QEMU (dummy0, validate accept/reject, TX packets/bytes,
#         ETHTOOL_GDRVINFO, IFLA_CARRIER toggle, del/rmmod/reload).
#   2. Independent blind-test driver (sensor_drv): PDG (verifying SEQ array detection)
#      -> IDLC -> RV64 Kbuild -> DASICS QEMU positive test + 3 negative isolation tests:
#         - attack 1: byte-granular intra-struct OOB read (frame->secret)
#         - attack 2: byte-granular RO write violation (frame->tag)
#         - attack 3: control-flow direct jump bypassing idlc_gate
#   3. Repository portability check.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

RUN_DIR=${1:-"$OUT_ROOT/acceptance-$(date +%Y%m%d-%H%M%S)"}
[[ ! -e "$RUN_DIR" ]] || die "output already exists: $RUN_DIR"
mkdir -p "$RUN_DIR"
RUN_DIR=$(cd "$RUN_DIR" && pwd)

LINUX_ROOT=${KDASICS_LINUX_ROOT:-"$WORKSPACE_ROOT/linux"}
OPENSBI_FW=${KDASICS_OPENSBI_FW:-"$WORKSPACE_ROOT/opensbi/build/platform/generic/firmware/fw_dynamic.bin"}
QEMU_BIN=${KDASICS_QEMU_BIN:-"$WORKSPACE_ROOT/qemu-dasics/build/qemu-system-riscv64"}
IDLC_BIN=${KDASICS_IDLC_BIN:-"$IDLC_ROOT/build/idlc"}
PDG_PLUGIN=${PDG_PLUGIN:-"$PDG_ROOT/build/libpdg.so"}

require_executable "$IDLC_BIN"
require_file "$PDG_PLUGIN"
require_file "$OPENSBI_FW"
require_executable "$QEMU_BIN"
require_file "$LINUX_ROOT/arch/riscv/boot/Image"

# Detect RV64 cross-compiler cleanly without hard-coded host paths.
if [[ -n "${KDASICS_CROSS_COMPILE:-}" ]]; then
    CROSS="$KDASICS_CROSS_COMPILE"
elif command -v riscv64-unknown-linux-gnu-gcc >/dev/null 2>&1; then
    CROSS="riscv64-unknown-linux-gnu-"
elif command -v riscv64-linux-gnu-gcc >/dev/null 2>&1; then
    CROSS="riscv64-linux-gnu-"
else
    die "no RV64 cross-compiler found; set KDASICS_CROSS_COMPILE"
fi
export PDG_PLUGIN

note "=== 1. Analyze, generate, and build unmodified drivers/net/dummy.c ==="
"$SCRIPT_DIR/analyze-driver.sh" \
    --driver drivers/net/dummy.c \
    --modname dummy \
    --kernel-units "drivers/net/loopback,net/core/dev,net/core/rtnetlink,net/core/skbuff,net/ethernet/eth,net/ethtool/ioctl,net/sched/sch_generic,mm/percpu,kernel/sched/core,kernel/locking/rwsem,lib/string,drivers/char/random" \
    --out "$RUN_DIR/dummy-analysis"

# Verify Step 1 & Step 2 assertions on dummy IDL
grep -q 'rpc_ptr dummy_setup' "$RUN_DIR/dummy-analysis/pdg/kernel.idl"
grep -q 'kdasics_dev_lstats_add' "$RUN_DIR/dummy-analysis/pdg/imported_funcs"
grep -q 'kdasics_skb_tx_timestamp' "$RUN_DIR/dummy-analysis/pdg/imported_funcs"
grep -q 'kdasics_netdev_alloc_pcpu_stats' "$RUN_DIR/dummy-analysis/pdg/imported_funcs"
if grep -q 'size_unknown' "$RUN_DIR/dummy-analysis/pdg/kernel.idl"; then
    die "unexpected unresolved size_unknown in dummy kernel.idl after inline helper split"
fi

"$PYTHON3_BIN" "$SCRIPT_DIR/package-driver.py" \
    --idlc "$IDLC_BIN" \
    --analysis "$RUN_DIR/dummy-analysis" \
    --driver "$LINUX_ROOT/drivers/net/dummy.c" \
    --policy "$REPO_ROOT/policies/dummy.policy" \
    --module dummy \
    --service-base 0x44550000 \
    --boundary-dir "$REPO_ROOT/boundary" \
    --out "$RUN_DIR/dummy-pkg"

make -C "$LINUX_ROOT" M="$RUN_DIR/dummy-pkg/module" ARCH=riscv CROSS_COMPILE="$CROSS" modules \
    >"$RUN_DIR/dummy-kbuild.log" 2>&1
if grep -E 'warning:|error:' "$RUN_DIR/dummy-kbuild.log"; then
    die "dummy Kbuild emitted warnings/errors; see $RUN_DIR/dummy-kbuild.log"
fi
# Confirm zero kernel-internal symbols leaked into isolated dummy.ko
if "${CROSS}nm" -u "$RUN_DIR/dummy-pkg/module/dummy.ko" | grep -Eq '__per_cpu_offset|cpumask_next|skb_tstamp_tx|__alloc_percpu_gfp'; then
    die "kernel-internal symbols leaked into isolated dummy.ko"
fi

note "=== 2. Analyze, generate, and build independent blind-test driver (sensor_drv) ==="
BLIND="$REPO_ROOT/tests/blind-driver"
"$SCRIPT_DIR/analyze-driver.sh" \
    --driver "$BLIND/sensor_drv.c" \
    --modname sensor_drv \
    --extra-kernel-c "$BLIND/sensor_kern.c" \
    --extra-inc "$BLIND" \
    --out "$RUN_DIR/sensor-analysis"

# Verify read-only NesCheck accurately marked frame->samples as SEQ (array<..., size_unknown>)
grep -q 'array<unsigned int, size_unknown> samples;' "$RUN_DIR/sensor-analysis/pdg/kernel.idl"
# Verify frame->secret is NOT in sensor_process projection (byte-granular exclusion)
if grep -q 'secret' "$RUN_DIR/sensor-analysis/pdg/kernel.idl"; then
    die "unauthorized field 'secret' unexpectedly appeared in sensor_drv kernel.idl"
fi

"$PYTHON3_BIN" "$SCRIPT_DIR/package-driver.py" \
    --idlc "$IDLC_BIN" \
    --analysis "$RUN_DIR/sensor-analysis" \
    --driver "$BLIND/sensor_drv.c" \
    --policy "$BLIND/sensor.policy" \
    --module sensor_drv \
    --service-base 0x44560000 \
    --extra-glue-c "$BLIND/sensor_kern.c" \
    --extra-inc "$BLIND" \
    --boundary-dir "$REPO_ROOT/boundary" \
    --out "$RUN_DIR/sensor-pkg"

make -C "$LINUX_ROOT" M="$RUN_DIR/sensor-pkg/module" ARCH=riscv CROSS_COMPILE="$CROSS" modules \
    >"$RUN_DIR/sensor-kbuild.log" 2>&1
if grep -E 'warning:|error:' "$RUN_DIR/sensor-kbuild.log"; then
    die "sensor_drv Kbuild emitted warnings/errors; see $RUN_DIR/sensor-kbuild.log"
fi

# Build 3 attack variants of untrusted sensor_drv.ko against the EXACT SAME generated glue & client stubs
for mode in 1 2 3; do
    adir="$RUN_DIR/sensor-attack-$mode"
    mkdir -p "$adir"
    cp "$RUN_DIR/sensor-pkg/module"/{dasics_abi.h,dasics_client.c,dasics_gate.S,Module.symvers} "$adir/"
    ln -s "$BLIND/sensor_drv.c" "$adir/driver_orig.c"
    cat >"$adir/Kbuild" <<EOF
obj-m := sensor_drv.o
sensor_drv-y := driver_orig.o dasics_client.o dasics_gate.o
ccflags-y += -fPIC -fno-jump-tables -fno-asynchronous-unwind-tables -fno-unwind-tables -I$BLIND
CFLAGS_driver_orig.o := -D__KDASICS_ISOLATED__ -DSENSOR_ATTACK_MODE=$mode
EOF
    make -C "$LINUX_ROOT" M="$adir" ARCH=riscv CROSS_COMPILE="$CROSS" \
        KBUILD_EXTRA_SYMBOLS="$RUN_DIR/sensor-pkg/module/Module.symvers" modules \
        >"$RUN_DIR/sensor-attack-$mode-kbuild.log" 2>&1
done

note "=== 3. Build static RV64 guest net_check verifier ==="
mkdir -p "$RUN_DIR/qemu"
"${CROSS}gcc" -O2 -static "$REPO_ROOT/tests/guest/net_check.c" -o "$RUN_DIR/qemu/net_check"

note "=== 4. Run full end-to-end DASICS QEMU acceptance suite ==="
cat >"$RUN_DIR/qemu/init" <<'INIT'
#!/bin/busybox sh
/bin/busybox --install -s /bin
export PATH=/bin
set -ex
trap 'poweroff -f' EXIT
mount -t proc proc /proc
mount -t sysfs sysfs /sys
test "$(cat /sys/devices/system/cpu/online)" = 0

# --- Part A: Full unmodified dummy.c (2 complete rounds) ---
for i in 1 2; do
    echo "=== DUMMY_ROUND_$i ==="
    insmod /dummy_glue.ko trust=1
    insmod /dummy.ko trust=0
    ip link show dummy0

    # dummy_validate: accept valid unicast MAC, reject invalid multicast MAC
    ip link add chk0 address 02:11:22:33:44:55 type dummy
    if ip link add bad0 address 01:11:22:33:44:55 type dummy 2>/dev/null; then
        echo "FAIL: invalid multicast MAC accepted"
        exit 1
    fi

    # dummy_xmit + deferred kfree_skb + dummy_get_stats64
    ip addr add 192.0.2.1/24 dev chk0
    ip link set chk0 up
    p0=$(cat /sys/class/net/chk0/statistics/tx_packets)
    b0=$(cat /sys/class/net/chk0/statistics/tx_bytes)
    ping -I chk0 -W 1 -c 2 192.0.2.2 || :
    p1=$(cat /sys/class/net/chk0/statistics/tx_packets)
    b1=$(cat /sys/class/net/chk0/statistics/tx_bytes)
    test "$p1" -gt "$p0"
    test "$b1" -gt "$b0"
    echo "DUMMY_TX_OK round=$i packets=$p0->$p1 bytes=$b0->$b1"

    # dummy_get_drvinfo (ETHTOOL_GDRVINFO) + dummy_change_carrier (IFLA_CARRIER)
    /net_check chk0

    # dummy_dev_uninit + rmmod + reload
    ip link del chk0
    test ! -e /sys/class/net/chk0
    rmmod dummy
    test ! -e /sys/class/net/dummy0
    rmmod dummy_glue
done

# --- Part B: Independent blind-test driver (positive + 3 negative OOB/jump tests) ---
echo "=== BLIND_SENSOR_TESTS ==="
insmod /sensor_drv_glue.ko trust=1
insmod /sensor_drv.ko trust=0
dmesg | grep -F "BLIND_SENSOR_OK label=sensor-v1"
rmmod sensor_drv

# Negative 1: byte-granular intra-struct OOB read (frame->secret)
if insmod /attack1/sensor_drv.ko trust=0; then
    echo "FAIL: byte-granular intra-struct OOB read was not blocked"
    exit 1
fi
echo "NEG_OOB_INTRA_STRUCT_READ_BLOCKED"

# Negative 2: byte-granular RO write violation (frame->tag)
if insmod /attack2/sensor_drv.ko trust=0; then
    echo "FAIL: byte-granular RO write was not blocked"
    exit 1
fi
echo "NEG_RO_WRITE_BLOCKED"

# Negative 3: control-flow direct jump bypassing idlc_gate
if insmod /attack3/sensor_drv.ko trust=0; then
    echo "FAIL: direct jump to trusted kernel function was not blocked"
    exit 1
fi
echo "NEG_DIRECT_JUMP_BLOCKED"

# Re-verify normal sensor_drv still loads cleanly after 3 trapped faults (no kernel corruption)
insmod /sensor_drv.ko trust=0
rmmod sensor_drv
rmmod sensor_drv_glue

echo KDASICS_ACCEPTANCE_ALL_PASS
INIT
chmod +x "$RUN_DIR/qemu/init"

{
    echo "file /init $RUN_DIR/qemu/init 755 0 0"
    echo "file /net_check $RUN_DIR/qemu/net_check 755 0 0"
    echo "file /dummy_glue.ko $RUN_DIR/dummy-pkg/module/dummy_glue.ko 644 0 0"
    echo "file /dummy.ko $RUN_DIR/dummy-pkg/module/dummy.ko 644 0 0"
    echo "file /sensor_drv_glue.ko $RUN_DIR/sensor-pkg/module/sensor_drv_glue.ko 644 0 0"
    echo "file /sensor_drv.ko $RUN_DIR/sensor-pkg/module/sensor_drv.ko 644 0 0"
    for mode in 1 2 3; do
        echo "dir /attack$mode 755 0 0"
        echo "file /attack$mode/sensor_drv.ko $RUN_DIR/sensor-attack-$mode/sensor_drv.ko 644 0 0"
    done
} >"$RUN_DIR/qemu/overlay.spec"
"$LINUX_ROOT/usr/gen_init_cpio" "$RUN_DIR/qemu/overlay.spec" >"$RUN_DIR/qemu/overlay.cpio"

timeout 120 "$QEMU_BIN" \
    -M virt -m 1G -smp 1 -cpu rv64,dasics=true -display none -monitor none \
    -serial file:"$RUN_DIR/qemu/guest.log" -no-reboot \
    -bios "$OPENSBI_FW" \
    -kernel "$LINUX_ROOT/arch/riscv/boot/Image" \
    -initrd "$RUN_DIR/qemu/overlay.cpio" \
    -append 'console=ttyS0 rdinit=/init' 2>"$RUN_DIR/qemu/qemu.err" || true

tr -d '\r' <"$RUN_DIR/qemu/guest.log" | grep -Fx KDASICS_ACCEPTANCE_ALL_PASS || {
    tail -n 100 "$RUN_DIR/qemu/guest.log"
    die "QEMU acceptance failed; see $RUN_DIR/qemu/guest.log"
}

note "=== 5. Repository portability check ==="
"$SCRIPT_DIR/check-repository-portability.sh"

note "ALL ACCEPTANCE CHECKS PASSED: $RUN_DIR"
