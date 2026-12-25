#!/bin/sh
# allplay-tesla standalone USB bootstrap.
# Downloaded and executed as root by the Tesla USB udev REMOVE_CMD trigger.
# No reverse tunnel or laptop is required: this script fetches the pinned
# release archive from GitHub, verifies it, checks the running QtCar build,
# installs into /tmp/allplay-tesla, and records an acceptance report.
set -u

BASE=/tmp/allplay-tesla
REPORT=/home/tesla/allplay-usb-status.txt
LOG=/tmp/allplay-usb-bootstrap.log
PKG_SHA256="3d32daae298ef10fce08805a51cdc01135b9f74d47b36918151559f3db62e853"
RAW_BASE="${ALLPLAY_RAW_BASE:-https://raw.githubusercontent.com/ddwq217/allplay-tesla-usb/main}"
PKG_URL="$RAW_BASE/packages/allplay-tesla-deploy.tar.gz"

# Build-time constants from cmake/qtcar.buildids and cmake/qtcar.layout.
EXPECTED_GUI_ID="c21fcac2164ca9884cc31bef9b8083fc172442c0"
EXPECTED_FRAMEWORK_ID="53113154a44b964212a9d756792645ac682ded0b"
EXPECTED_QTCORE_ID="118ff227547a3546149b26cb24839423503523a1"

umask 022
mkdir -p /tmp /home/tesla 2>/dev/null || true
: >>"$LOG" 2>/dev/null || true
exec >>"$LOG" 2>&1
: >"$REPORT" 2>/dev/null || true

say() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }
report() { echo "$*" >>"$REPORT" 2>/dev/null || true; }

dump_diag() {
    for f in "$BASE/rootd.log" "$BASE/supervisor.log" "$BASE/restart_media.log"; do
        [ -f "$f" ] || continue
        report "----- $f (tail) -----"
        tail -n 30 "$f" >>"$REPORT" 2>/dev/null || true
    done
}

fail() {
    say "FAIL: $*"
    report "RESULT=FAIL"
    report "REASON=$*"
    dump_diag
    exit 1
}

PKG_TMP="/tmp/.allplay-usb-pkg.$$.tgz"
STAGE="/tmp/.allplay-usb-stage.$$"
cleanup() {
    rm -rf "$STAGE" 2>/dev/null || true
    rm -f "$PKG_TMP" 2>/dev/null || true
}
trap cleanup 0
trap 'exit 130' HUP INT TERM

say "=== allplay-tesla USB bootstrap start uid=$(id -u) ==="
[ "$(id -u)" = "0" ] || fail "not running as root"
command -v tar >/dev/null 2>&1 || fail "tar is missing"
command -v od >/dev/null 2>&1 || fail "od is missing"
command -v awk >/dev/null 2>&1 || fail "awk is missing"

fetch() {
    # $1 URL, $2 output file
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 15 --max-time 180 \
            --retry 1 --retry-delay 2 -o "$2" "$1"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T 30 -O "$2" "$1"
    else
        say "neither curl nor wget is available"
        return 127
    fi
}

# Parse an ELF64 little-endian GNU Build ID using only od + awk, as the
# vehicle rootfs has no readelf/nm/file. Prints 40 lowercase hex characters.
elf_build_id() {
    _f=$1
    _hdr=$(od -An -v -tu1 -j 0 -N 64 "$_f" 2>/dev/null) || return 1
    _meta=$(printf '%s\n' "$_hdr" | awk '
        { for (i = 1; i <= NF; i++) a[n++] = $i + 0 }
        END {
            if (n < 64 || a[0] != 127 || a[1] != 69 || a[2] != 76 || a[3] != 70 || a[4] != 2) exit 1
            phoff = 0; for (i = 0; i < 6; i++) phoff += a[32 + i] * (2 ^ (8 * i))
            entsize = a[54] + a[55] * 256
            phnum = a[56] + a[57] * 256
            if (entsize < 56 || phnum < 1) exit 1
            printf "%.0f %.0f %.0f\n", phoff, entsize, phnum
        }')
    [ -n "$_meta" ] || return 1
    set -- $_meta
    _phoff=$1; _entsize=$2; _phnum=$3
    _i=0
    while [ "$_i" -lt "$_phnum" ]; do
        _ph=$(od -An -v -tu1 -j $((_phoff + _i * _entsize)) -N "$_entsize" "$_f" 2>/dev/null | awk '
            { for (i = 1; i <= NF; i++) a[n++] = $i + 0 }
            END {
                type = a[0] + a[1] * 256 + a[2] * 65536 + a[3] * 16777216
                off = 0; sz = 0
                for (i = 0; i < 6; i++) off += a[8 + i] * (2 ^ (8 * i))
                for (i = 0; i < 6; i++) sz += a[32 + i] * (2 ^ (8 * i))
                printf "%.0f %.0f %.0f\n", type, off, sz
            }')
        set -- $_ph
        if [ "$1" = "4" ] && [ "$3" -gt 12 ]; then
            _noteid=$(od -An -v -tu1 -j "$2" -N "$3" "$_f" 2>/dev/null | awk '
                { for (i = 1; i <= NF; i++) b[n++] = $i + 0 }
                END {
                    p = 0
                    while (p + 12 <= n) {
                        ns = b[p] + b[p+1] * 256 + b[p+2] * 65536 + b[p+3] * 16777216
                        ds = b[p+4] + b[p+5] * 256 + b[p+6] * 65536 + b[p+7] * 16777216
                        ty = b[p+8] + b[p+9] * 256 + b[p+10] * 65536 + b[p+11] * 16777216
                        namep = p + 12
                        descp = namep + ns + ((4 - ns % 4) % 4)
                        if (ty == 3 && ns == 4 && b[namep] == 71 && b[namep+1] == 78 && b[namep+2] == 85 && b[namep+3] == 0) {
                            if (ds != 20 || descp + ds > n) exit 1
                            for (i = 0; i < ds; i++) printf "%02x", b[descp+i]
                            printf "\n"
                            exit 0
                        }
                        p = descp + ds + ((4 - ds % 4) % 4)
                    }
                    exit 1
                }')
            if [ -n "$_noteid" ]; then
                printf '%s\n' "$_noteid"
                return 0
            fi
        fi
        _i=$((_i + 1))
    done
    return 1
}

# Refuse to guess offsets: only install when all three mapped host libraries
# exactly match the Build IDs compiled into this release.
check_running_qtcar() {
    _pidfile=/run/service/qtcar/qtcar.pid
    [ -r "$_pidfile" ] || fail "cannot read $_pidfile; is the car fully booted?"
    _pid=$(cat "$_pidfile" 2>/dev/null)
    case "$_pid" in ''|*[!0-9]*) fail "invalid QtCar pid: $_pid" ;; esac
    [ -r "/proc/$_pid/maps" ] || fail "QtCar pid $_pid is not running"
    say "QtCar pid=$_pid"

    _check_one() {
        _label=$1; _marker=$2; _expected=$3
        _line=$(grep -F "$_marker" "/proc/$_pid/maps" | head -n 1)
        [ -n "$_line" ] || fail "$_label is not mapped in QtCar"
        case "$_line" in *"(deleted)"*) fail "$_label mapping is (deleted); restart the car and retry" ;; esac
        _path=$(printf '%s\n' "$_line" | awk '{print $6}')
        [ -f "$_path" ] || fail "$_label mapped path is unreadable: $_path"
        _actual=$(elf_build_id "$_path" 2>/dev/null)
        [ -n "$_actual" ] || fail "could not parse GNU Build ID from $_path"
        say "$_label path=$_path buildid=$_actual"
        [ "$_actual" = "$_expected" ] || fail "$_label Build ID mismatch: got $_actual expected $_expected; this package targets 2026.26.200.11 only"
    }

    _check_one "libQtCarGUI" "libQtCarGUI.so" "$EXPECTED_GUI_ID"
    _check_one "libQtCarUIFramework" "libQtCarUIFramework.so" "$EXPECTED_FRAMEWORK_ID"
    _check_one "libQtCore" "libQtCore.so" "$EXPECTED_QTCORE_ID"
    report "QTCAR_PID=$_pid"
}

report "RESULT=RUNNING"
report "STARTED_AT=$(date '+%Y-%m-%d %H:%M:%S %z' 2>/dev/null || date)"
report "PACKAGE_SHA256=$PKG_SHA256"

check_running_qtcar

# Do not overwrite a deployment owned by another path in the same boot.
for _p in $(pgrep -x allplay-rootd 2>/dev/null) $(pgrep -x carplay-supervi 2>/dev/null); do
    _exe=$(readlink "/proc/$_p/exe" 2>/dev/null || true)
    case "$_exe" in
        "$BASE/bin/"*) ;;
        *) fail "legacy process pid=$_p exe=$_exe; reboot the car then insert/remove the USB drive again" ;;
    esac
done
if grep -q ' /usr/tesla/UI/apps ' /proc/mounts 2>/dev/null; then
    _mnt=$(grep ' /usr/tesla/UI/apps ' /proc/mounts | awk '{print $1; exit}')
    case "$_mnt" in
        "$BASE/"*) ;;
        *) fail "legacy bind mount $_mnt; reboot the car then insert/remove the USB drive again" ;;
    esac
fi

say "fetching $PKG_URL"
_got=
_attempt=1
while [ "$_attempt" -le 5 ]; do
    rm -f "$PKG_TMP"
    if fetch "$PKG_URL" "$PKG_TMP"; then
        if command -v sha256sum >/dev/null 2>&1; then
            _got=$(sha256sum "$PKG_TMP" | awk '{print $1}')
        elif command -v shasum >/dev/null 2>&1; then
            _got=$(shasum -a 256 "$PKG_TMP" | awk '{print $1}')
        else
            _got=$(openssl dgst -sha256 "$PKG_TMP" 2>/dev/null | awk '{print $NF}')
        fi
        if [ "$_got" = "$PKG_SHA256" ]; then
            say "download verified: $_got"
            break
        fi
        say "checksum mismatch on attempt $_attempt: got $_got"
    else
        say "download failed on attempt $_attempt"
    fi
    _got=
    _attempt=$((_attempt + 1))
    sleep 3
done
[ -n "$_got" ] && [ "$_got" = "$PKG_SHA256" ] || fail "could not download and verify the release from GitHub"

rm -rf "$STAGE"
mkdir -p "$STAGE" || fail "cannot create staging directory"
tar -xzf "$PKG_TMP" -C "$STAGE" || fail "release archive extraction failed"
for _rel in \
    restart_media.sh \
    bin/allplay-rootd bin/allplay-usb bin/carplay-allplay bin/carplay-supervisor bin/carplay-view \
    apps/AllPlayView/libAllPlayView.so apps/AllPlayView/app.conf apps/AllPlayView/allplay.png \
    inject/ptrace_call inject/allplay_sched4.so; do
    [ -s "$STAGE/allplay-tesla/$_rel" ] || fail "release archive is missing $_rel"
done
say "staged release contents verified"

# Install to the only supported fixed path. Runtime pairing state is not part
# of the archive and remains in place when updating an existing deployment.
mkdir -p "$BASE" || fail "cannot create $BASE"
tar -xzf "$PKG_TMP" -C /tmp || fail "install extraction failed"
chmod 755 "$BASE/restart_media.sh" "$BASE/bin/"* "$BASE/inject/"* || fail "chmod failed"
report "INSTALLED_TO=$BASE"
say "release installed; restarting qtcar"

_old_rootd_lines=0
if [ -f "$BASE/rootd.log" ]; then
    _old_rootd_lines=$(wc -l <"$BASE/rootd.log" 2>/dev/null || echo 0)
fi

sv restart qtcar || fail "sv restart qtcar failed"
sync
sleep 2
say "starting AllPlay rootd and supervisor"
"$BASE/restart_media.sh" || fail "restart_media.sh failed"
grep -q 'AllPlay supervisor=' "$BASE/restart_media.log" 2>/dev/null || fail "restart_media.log has no supervisor startup line"

"$BASE/bin/allplay-rootd" --request hotspot on || say "WARNING: hotspot request returned non-zero"
"$BASE/bin/allplay-rootd" --request bluetooth on || say "WARNING: bluetooth request returned non-zero"
say "requested hotspot and bluetooth on; waiting for input and AppArmor acceptance markers"

_n=0
while [ "$_n" -lt 60 ]; do
    _r="$BASE/rootd.log"
    if [ -f "$_r" ] && \
       tail -n "+$((_old_rootd_lines + 1))" "$_r" | grep -q 'input peers registered' && \
       tail -n "+$((_old_rootd_lines + 1))" "$_r" | grep -q 'vehicle inputs two-way link ready' && \
       tail -n "+$((_old_rootd_lines + 1))" "$_r" | grep -Eq 'launcher injected into QtCar pid=[0-9]+' && \
       tail -n "+$((_old_rootd_lines + 1))" "$_r" | grep -q 'QtCar factory AppArmor restored and verified'; then
        break
    fi
    _n=$((_n + 1))
    sleep 2
done

_ok=1
for _check in \
    'input peers registered' \
    'vehicle inputs two-way link ready' \
    'launcher injected into QtCar pid=' \
    'QtCar factory AppArmor restored and verified'; do
    if [ -f "$BASE/rootd.log" ] && tail -n "+$((_old_rootd_lines + 1))" "$BASE/rootd.log" 2>/dev/null | grep -Fq "$_check"; then
        say "rootd.log marker OK: $_check"
        report "LOG_OK=$_check"
    else
        say "rootd.log marker MISSING: $_check"
        report "LOG_MISSING=$_check"
        _ok=0
    fi
done

for _pair in 'allplay-rootd:allplay-rootd' 'carplay-supervi:carplay-supervisor'; do
    _comm=${_pair%%:*}
    _bin=${_pair#*:}
    _found=0
    for _p in $(pgrep -x "$_comm" 2>/dev/null); do
        if [ "$(readlink "/proc/$_p/exe" 2>/dev/null || true)" = "$BASE/bin/$_bin" ]; then
            _found=1
            say "process OK: $_bin pid=$_p"
            report "PROCESS_OK=$_bin:$_p"
        fi
    done
    [ "$_found" = "1" ] || { say "process MISSING: $_bin"; report "PROCESS_MISSING=$_bin"; _ok=0; }
done
if [ -f "$BASE/restart_media.log" ] && grep -q 'AllPlay supervisor=' "$BASE/restart_media.log"; then
    report "SUPERVISOR_LINE=$(grep 'AllPlay supervisor=' "$BASE/restart_media.log" | tail -n 1)"
else
    report "SUPERVISOR_LINE_MISSING"
    _ok=0
fi

report "FINISHED_AT=$(date '+%Y-%m-%d %H:%M:%S %z' 2>/dev/null || date)"
if [ "$_ok" = "1" ]; then
    say "PASS: allplay-tesla is running and verified"
    report "RESULT=PASS"
    report "NEXT=Open AllPlay on the car and confirm Bluetooth/hotspot show no red error; keep the car parked."
    exit 0
fi
say "FAIL: one or more runtime checks failed"
report "RESULT=FAIL"
report "REASON=runtime markers or process paths missing"
dump_diag
exit 1
