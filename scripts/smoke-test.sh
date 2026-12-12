#!/bin/sh
# Smoke-test a built runner: create a fresh prefix with wineboot, then run a
# 64-bit and a 32-bit console .exe and check their output and exit code.
# Usage: runners/scripts/smoke-test.sh [runner-dir]   (default: the build output)
set -eu
cd "$(dirname "$0")/.."
RUNNERS=$(pwd)
. "$RUNNERS/scripts/version.sh"
RUNNER=${1:-$RUNNERS/build/dist/$ID}
. "$RUNNERS/toolchain/env.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/refract-smoke.XXXXXX")
trap 'WINEPREFIX=$WORK/prefix "$RUNNER/bin/wineserver" -k 2>/dev/null || true; rm -rf "$WORK"' EXIT

for arch in x86_64 i686; do
  "$arch-w64-mingw32-clang" -O2 -o "$WORK/hello-$arch.exe" tests/hello.c
  "$arch-w64-mingw32-clang" -O2 -o "$WORK/schannel-$arch.exe" tests/schannel.c -lsecur32
  "$arch-w64-mingw32-clang" -O2 -o "$WORK/d3d11-$arch.exe" tests/d3d11-info.c -ld3d11 -ldxgi -luuid
  "$arch-w64-mingw32-clang" -O2 -municode -o "$WORK/steam-cmdline-$arch.exe" tests/steam-cmdline.c
  "$arch-w64-mingw32-clang" -O1 -o "$WORK/ncrypt-keys-$arch.exe" tests/ncrypt-keys.c -lncrypt -lbcrypt
  "$arch-w64-mingw32-clang" -O1 -o "$WORK/ncrypt-persist-$arch.exe" tests/ncrypt-persist.c -lncrypt -lbcrypt -ladvapi32
done
"x86_64-w64-mingw32-clang" -O0 -o "$WORK/nt-query-fields.exe" tests/nt-query-fields.c
"x86_64-w64-mingw32-clang" -O0 -o "$WORK/nt-direct-syscalls.exe" tests/nt-direct-syscalls.c
"x86_64-w64-mingw32-clang" -O0 -o "$WORK/cpu-features.exe" tests/cpu-features.c
"x86_64-w64-mingw32-clang" -O0 -o "$WORK/nt-raw-syscalls.exe" tests/nt-raw-syscalls.c
"x86_64-w64-mingw32-clang" -O0 -o "$WORK/unwind-null.exe" tests/unwind-null.c
"x86_64-w64-mingw32-clang" -O0 -o "$WORK/udp-dual-stack.exe" tests/udp-dual-stack.c -lws2_32
"x86_64-w64-mingw32-clang" -O0 -o "$WORK/elevation.exe" tests/elevation.c
"x86_64-w64-mingw32-clang" -O2 -o "$WORK/honest-tools.exe" tests/honest-tools.c -lole32 -loleaut32
"x86_64-w64-mingw32-clang" -O2 -o "$WORK/os-parity.exe" tests/os-parity.c
"x86_64-w64-mingw32-clang" -O2 -o "$WORK/import-check.exe" tests/import-check.c
"x86_64-w64-mingw32-clang" -O2 -o "$WORK/server-gone.exe" tests/server-gone.c
"x86_64-w64-mingw32-clang" -O2 -o "$WORK/process-info.exe" tests/process-info.c
"x86_64-w64-mingw32-clang" -O2 -o "$WORK/plain.exe" tests/graphics-per-program.c
cp "$WORK/plain.exe" "$WORK/chosen.exe"

export WINEPREFIX=$WORK/prefix WINEDEBUG=-all
# Same as the [env] in runner.toml.in.
export DYLD_FALLBACK_LIBRARY_PATH="$RUNNER/lib:/usr/local/lib:/usr/lib"
# No `arch -x86_64` wrapper: wine is x86_64-only, so macOS runs it under Rosetta
# by itself, and /usr/bin/arch (a protected binary) would strip DYLD_* variables.
run() { "$@"; }

echo "== wineboot --init"
start=$(date +%s)
# wineboot installs the bundled wine-mono and wine-gecko silently. If one is
# missing, Wine shows a download prompt and waits forever, so time out instead.
# (Polls in 1 s steps so that killing it leaves no long-lived `sleep` behind.)
(
  i=0
  while [ $i -lt 300 ]; do sleep 1; i=$((i + 1)); done
  echo "FAIL: wineboot took over 5 minutes (download prompt?)" >&2
  "$RUNNER/bin/wineserver" -k
) &
watchdog=$!
run "$RUNNER/bin/wine" wineboot --init > "$WORK/boot.log" 2>&1
run "$RUNNER/bin/wineserver" -w
kill $watchdog 2>/dev/null || true
wait $watchdog 2>/dev/null || true
echo "   prefix created in $(( $(date +%s) - start ))s"
[ -f "$WINEPREFIX/system.reg" ] || { echo "FAIL: no system.reg" >&2; exit 1; }
if grep -q "cannot find the FreeType" "$WORK/boot.log"; then
  echo "FAIL: Wine could not load FreeType" >&2
  exit 1
fi
for dir in windows/mono windows/system32/gecko; do
  [ -d "$WINEPREFIX/drive_c/$dir" ] || { echo "FAIL: C:/$dir missing (add-on not installed)" >&2; exit 1; }
done
echo "   wine-mono and wine-gecko installed"
# A throwaway prefix: a crash shows in the output, never as a dialog on the Mac's screen.
run "$RUNNER/bin/wine" reg add 'HKCU\Software\Wine\WineDbg' /v ShowCrashDialog /t REG_DWORD /d 0 /f >/dev/null 2>&1 || true

fail=0

# Installed release runners must be exactly their release archives: a dev
# build written into one fails here (check-installed.sh).
# (Only in Refract's own repository: it reads data/runners/ pins.)
if [ -f "$RUNNERS/scripts/check-installed.sh" ] && [ -d "$RUNNERS/../data/runners" ]; then
  echo "== installed release runners"
  sh "$RUNNERS/scripts/check-installed.sh" || { echo "FAIL: an installed release runner was changed" >&2; fail=1; }
fi
for arch in x86_64 i686; do
  echo "== hello-$arch.exe"
  set +e
  out=$(run "$RUNNER/bin/wine" "$WORK/hello-$arch.exe" 2>&1)
  code=$?
  set -e
  echo "   $out"
  bits=$([ $arch = x86_64 ] && echo 64 || echo 32)
  if [ $code -ne 42 ] || ! echo "$out" | grep -q "hello from a $bits-bit"; then
    echo "FAIL: hello-$arch.exe (exit $code)" >&2
    fail=1
  fi
done
for arch in x86_64 i686; do
  echo "== schannel-$arch.exe"
  set +e
  out=$(run "$RUNNER/bin/wine" "$WORK/schannel-$arch.exe" 2>&1)
  code=$?
  set -e
  echo "   $out"
  [ $code -eq 0 ] || { echo "FAIL: schannel-$arch.exe (is gnutls bundled?)" >&2; fail=1; }
done

# ntdll query conformance (NtQueryInformationProcess / NtQueryVirtualMemory /
# NtQuerySystemInformation): status, returned length and structure fields, the
# way protection and anti-cheat layers read them. A wrong field here can crash
# such a program while the normal Win32 path looks fine.
echo "== nt-query-fields.exe"
set +e
out=$(run "$RUNNER/bin/wine" "$WORK/nt-query-fields.exe" 2>&1 | grep -vE "fixme|FreeType|^http|freetype")
code=$?
set -e
echo "$out" | grep -E "FAIL|[0-9]+ failed" | sed 's/^/   /'
[ $code -eq 0 ] || { echo "FAIL: nt-query-fields.exe ($code field check(s) failed)" >&2; fail=1; }

# The same three queries as raw `syscall`s (bypassing ntdll's stubs), the way
# some programs make them: the raw path must return exactly what the wrapper
# does (status, length, bytes).
echo "== nt-direct-syscalls.exe"
set +e
out=$(run "$RUNNER/bin/wine" "$WORK/nt-direct-syscalls.exe" 2>&1 | grep -vE "fixme|FreeType|^http|freetype")
code=$?
set -e
echo "$out" | grep -E "FAIL|disagreed" | sed 's/^/   /'
[ $code -eq 0 ] || { echo "FAIL: nt-direct-syscalls.exe ($code raw/wrapper mismatch(es))" >&2; fail=1; }

# CPU features advertised (CPUID) vs runnable under Rosetta. The exit code is
# the number advertised-but-faulting (the kind that crashes a program trusting
# CPUID); benign "runs but not advertised" mismatches don't fail it.
echo "== cpu-features.exe"
set +e
out=$(run "$RUNNER/bin/wine" "$WORK/cpu-features.exe" 2>&1 | grep -vE "fixme|FreeType|^http|freetype")
code=$?
set -e
echo "$out" | grep -E "FAULTS|not runnable" | sed 's/^/   /'
[ $code -eq 0 ] || { echo "FAIL: cpu-features.exe ($code feature(s) advertised but not runnable)" >&2; fail=1; }

# The memory, section, file and handle calls (and the three queries) as raw
# syscalls from this image and from private memory outside any module, the
# way protection layers make them: each must match ntdll's own path. Exit
# code = checks that disagreed.
echo "== nt-raw-syscalls.exe"
set +e
out=$(run "$RUNNER/bin/wine" "$WORK/nt-raw-syscalls.exe" 2>&1 | grep -vE "fixme|FreeType|^http|freetype")
code=$?
set -e
echo "$out" | grep -E "FAIL|^    " | sed 's/^/   /'
[ $code -eq 0 ] || { echo "FAIL: nt-raw-syscalls.exe ($code check(s) disagreed with ntdll)" >&2; fail=1; }

# RtlVirtualUnwind2 with its optional outputs NULL (patch 0031), and the
# socket calls a dual-stack UDP socket takes on Windows (patch 0032). Exit
# code = failed checks; a crash in the first means NULLs were written through.
for t in unwind-null udp-dual-stack; do
  echo "== $t.exe"
  set +e
  out=$(WINEDLLOVERRIDES="winedbg.exe=d" run "$RUNNER/bin/wine" "$WORK/$t.exe" 2>&1 | grep -vE "fixme|FreeType|^http|freetype")
  code=$?
  set -e
  echo "$out" | grep -E "FAIL|failed" | sed 's/^/   /'
  [ $code -eq 0 ] || { echo "FAIL: $t.exe ($code check(s) failed, or it crashed)" >&2; fail=1; }
done

# Run as administrator (patch 0033): a program runs limited by default and
# elevated with __COMPAT_LAYER=RunAsAdmin, its children too.
for pair in none:limited RunAsAdmin:full; do
  layer=${pair%%:*}; want=${pair##*:}
  echo "== elevation.exe ($layer)"
  set +e
  if [ "$layer" = none ]; then
    out=$(run "$RUNNER/bin/wine" "$WORK/elevation.exe" "$want" 2>&1)
  else
    out=$(__COMPAT_LAYER=$layer run "$RUNNER/bin/wine" "$WORK/elevation.exe" "$want" 2>&1)
  fi
  code=$?
  set -e
  echo "$out" | grep -E "MISMATCH" | sed 's/^/   /'
  [ $code -eq 0 ] || { echo "FAIL: elevation.exe with __COMPAT_LAYER=$layer" >&2; fail=1; }
done

# Installers ask Windows' tools questions and read the exit code: a tool must
# not report success for what it didn't do (patches 0035-0037).
echo "== honest-tools.exe"
set +e
out=$(run "$RUNNER/bin/wine" "$WORK/honest-tools.exe" 2>&1)
code=$?
set -e
echo "$out" | grep -E "MISMATCH" | sed 's/^/   /'
[ $code -eq 0 ] || { echo "FAIL: honest-tools.exe ($code mismatch(es))" >&2; fail=1; }

# Launchers sign in with ECDSA keys from ncrypt (Epic's DPoP): RSA and ECDSA
# P-256/384/521, persisted and not, created, finalized, exported, signed and
# verified, from 64- and 32-bit code (patch 0053).
for arch in x86_64 i686; do
  echo "== ncrypt-keys-$arch.exe"
  set +e
  out=$(run "$RUNNER/bin/wine" "$WORK/ncrypt-keys-$arch.exe" 2>&1)
  code=$?
  set -e
  echo "$out" | grep -E "=0x" | sed 's/^/   /'
  [ $code -eq 0 ] || { echo "FAIL: ncrypt-keys-$arch.exe ($code failed step(s))" >&2; fail=1; }
done

# Saved sign-ins (patch 0058, secret-storage.md): a named key kept across processes and a server
# restart, and an app's own sign-out: the key deleted leaves nothing in the registry, and a
# Credential Manager entry written then deleted is gone too.
for arch in x86_64 i686; do
  echo "== ncrypt-persist-$arch.exe"
  for step in create use exists restart use delete cred; do
    if [ $step = restart ]; then "$RUNNER/bin/wineserver" -k 2>/dev/null || true; "$RUNNER/bin/wineserver" -w 2>/dev/null || true; continue; fi
    set +e
    out=$(run "$RUNNER/bin/wine" "$WORK/ncrypt-persist-$arch.exe" $step 'C:\windows\temp\probe-pub.bin' 2>&1)
    code=$?
    set -e
    echo "$out" | grep -E "^(PASS|FAIL)" | sed 's/^/   /'
    [ $code -eq 0 ] || { echo "FAIL: ncrypt-persist-$arch.exe $step" >&2; fail=1; }
  done
done

# Every place a program reads the OS version (RtlGetVersion, PEB,
# KUSER_SHARED_DATA, registry) must agree, as must processor count and
# feature flags: a startup check that reads a different source than the rest
# of the program otherwise sees another Windows. Exit code = mismatches;
# missing exports are listed, not counted (DX12 audit §1-2).
echo "== os-parity.exe"
set +e
out=$(run "$RUNNER/bin/wine" "$WORK/os-parity.exe" 2>&1 | grep -vE "fixme|FreeType|^http|freetype")
code=$?
set -e
echo "$out" | grep -E "MISMATCH|^EXPORTS" | sed 's/^/   /'
[ $code -eq 0 ] || { echo "FAIL: os-parity.exe ($code OS-version source(s) disagree)" >&2; fail=1; }

# Every import of the 64-bit test programs resolves in this runner, as the
# loader would resolve it (a missing DLL or export means c0000135/c0000139
# before main). Exit code = unresolved imports.
echo "== import-check.exe"
set +e
out=$(run "$RUNNER/bin/wine" "$WORK/import-check.exe" "$WORK"/*-x86_64.exe "$WORK/nt-query-fields.exe" \
  "$WORK/nt-direct-syscalls.exe" "$WORK/nt-raw-syscalls.exe" "$WORK/cpu-features.exe" "$WORK/os-parity.exe" 2>&1 \
  | grep -vE "fixme|FreeType|^http|freetype")
code=$?
set -e
echo "$out" | grep -E "^SUMMARY|MISSING" | sed 's/^/   /'
[ $code -eq 0 ] || { echo "FAIL: import-check.exe ($code import(s) unresolved)" >&2; fail=1; }

# Patch 0017: Steam's own steam.exe, started by any program, gets
# -cef-disable-gpu once, right after the program; nothing else is changed
# (tests/steam-cmdline.c, docs/design/steam-windows-registration.md).
for arch in x86_64 i686; do
  echo "== steam-cmdline-$arch.exe"
  set +e
  out=$(run "$RUNNER/bin/wine" "$WORK/steam-cmdline-$arch.exe" 2>&1)
  code=$?
  set -e
  echo "$out" | grep -E "^(FAIL|ALL PASSED|FAILED)" | sed 's/^/   /'
  [ $code -eq 0 ] || { echo "FAIL: steam-cmdline-$arch.exe" >&2; fail=1; }
done

# DXMT (D3D11 -> Metal) if the runner bundles it; needs a Metal GPU.
if [ -d "$RUNNER/lib/dxmt" ]; then
  for arch in x86_64 i686; do
    echo "== d3d11-$arch.exe with DXMT"
    set +e
    out=$(WINEDLLPATH_PREPEND="$RUNNER/lib/dxmt" DXMT_LOG_PATH=none run "$RUNNER/bin/wine" \
      "$WORK/d3d11-$arch.exe" 2>&1 | grep -E "^(adapter|feature level|D3D11)")
    set -e
    echo "$out" | sed 's/^/   /'
    echo "$out" | grep -q "feature level: 11" || { echo "FAIL: DXMT did not give D3D11 (d3d11-$arch.exe)" >&2; fail=1; }
  done
fi

# Launchers ask wmic about a process by id and read NAME=VALUE lines
# ("is the game still running?"; patch 0043). Exit code = mismatches.
echo "== process-info.exe"
set +e
out=$(run "$RUNNER/bin/wine" "$WORK/process-info.exe" 2>&1)
code=$?
set -e
echo "$out" | grep -E "MISMATCH" | sed 's/^/   /'
[ $code -eq 0 ] || { echo "FAIL: process-info.exe ($code mismatch(es))" >&2; fail=1; }

# A graphics backend per program (patch 0044): with the bottle on DXMT, a
# program named DXVK in AppDefaults\<exe>\RefractGraphics gets DXVK's
# d3d11 and dxgi, a program without the value DXMT's, and an unknown name
# changes nothing. Compared by the DLLs' SizeOfImage.
echo "== graphics-per-program.exe"
image_size() { python3 -c 'import sys,struct;d=open(sys.argv[1],"rb").read();o=struct.unpack_from("<I",d,0x3c)[0];print(struct.unpack_from("<I",d,o+80)[0])' "$1"; }
dxmt_d3d11=$(image_size "$RUNNER/lib/dxmt/x86_64-windows/d3d11.dll")
dxvk_d3d11=$(image_size "$RUNNER/lib/dxvk/x86_64-windows/d3d11.dll")
gpp() {
  REFRACT_GRAPHICS_DIRS="dxmt=$RUNNER/lib/dxmt;dxvk=$RUNNER/lib/dxvk" WINEDLLPATH_PREPEND="$RUNNER/lib/dxmt" \
    run "$RUNNER/bin/wine" "$WORK/$1" 2>/dev/null | sed -n 's/^d3d11.dll: //p' | tr -d '\r'
}
graphics_value() {
  run "$RUNNER/bin/wine" reg add 'HKCU\Software\Wine\AppDefaults\chosen.exe' /v RefractGraphics /d "$1" /f >/dev/null 2>&1
}
graphics_value dxvk
plain=$(gpp plain.exe)
chosen=$(gpp chosen.exe)
graphics_value nonesuch
unknown=$(gpp chosen.exe)
echo "   plain $plain (DXMT $dxmt_d3d11), chosen $chosen (DXVK $dxvk_d3d11), unknown $unknown"
[ "$plain" = "$dxmt_d3d11" ] && [ "$chosen" = "$dxvk_d3d11" ] && [ "$unknown" = "$dxmt_d3d11" ] ||
  { echo "FAIL: graphics-per-program.exe" >&2; fail=1; }

# A program whose wineserver is gone must end, not spin writing "Failed to
# send server register wait" (patch 0039; msync, the runner's default sync).
# Last: it kills this prefix's wineserver. Only this prefix's processes are
# touched: the wineserver holding its lock file, the program by its unique
# path, and whatever still has files open under the prefix.
echo "== server-gone.exe (wineserver killed)"
"$RUNNER/bin/wineserver" -k 2>/dev/null || true
"$RUNNER/bin/wineserver" -w
WINEMSYNC=1 run "$RUNNER/bin/wine" "$WORK/server-gone.exe" >"$WORK/server-gone.out" 2>&1 &
i=0
until grep -q waiting "$WORK/server-gone.out" 2>/dev/null || [ $i -ge 60 ]; do sleep 1; i=$((i + 1)); done
dir=/tmp/.wine-$(id -u)/server-$(printf %x "$(stat -f %d "$WINEPREFIX")")-$(printf %x "$(stat -f %i "$WINEPREFIX")")
server=$(lsof -a -t -c wineserver "$dir/lock" 2>/dev/null || true)
prog=$(pgrep -f "$(basename "$WORK").server-gone" || true)
if [ -z "$server" ] || [ -z "$prog" ]; then
  echo "FAIL: server-gone.exe did not start (server '$server', program '$prog')" >&2; fail=1
else
  kill -9 $server
  i=0
  while kill -0 $prog 2>/dev/null && [ $i -lt 15 ]; do sleep 1; i=$((i + 1)); done
  if kill -0 $prog 2>/dev/null; then
    echo "FAIL: server-gone.exe still running 15 s after its wineserver was killed" >&2; fail=1
  else
    echo "   ended ${i} s after its wineserver"
  fi
  echo "   output: $(wc -c <"$WORK/server-gone.out" | tr -d ' ') bytes"
fi
left=$(lsof -t +D "$WINEPREFIX" 2>/dev/null | sort -u || true)
[ -n "$left" ] && { echo "   ending $(echo $left | wc -w | tr -d ' ') leftover process(es) of this prefix"; kill -9 $left 2>/dev/null || true; }

[ $fail -eq 0 ] && echo "PASS"
exit $fail
