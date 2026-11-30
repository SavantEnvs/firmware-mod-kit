#!/usr/bin/env bash
# mayhem/build.sh — build firmware-mod-kit's image extractors (unsquashfs variants, cramfs,
# yaffs2, jffs2, TRX, TP-Link, DD-WRT web, BFF, VxWorks img) with ASan+UBSan+SanCov.
#
# Upstream's Makefiles hard-code `gcc`/`g++` in their recipes (and set CFLAGS with `:=`), so
# instead of editing them we put a tiny shim dir first on PATH whose `gcc`/`g++`/`cc` exec
# clang/clang++ BY NAME with the fuzz flags appended. Every target is then built by upstream's
# own Makefile, in place (objects/binaries are gitignored by upstream's .gitignore or ours).
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${SRC:=/mayhem}"
cd "$SRC"

# UBSan `alignment` is relaxed (ASan and every other UBSan check stay halting): these on-disk
# format readers cast byte-packed image buffers straight to struct pointers everywhere (e.g.
# squashfs-4.0-realtek unsquash-4.c:103 aborts on its own valid seed), which x86 handles fine.
# Old C: implicit decls / int<->pointer conversions are hard errors in clang 19; keep them
# warnings so the upstream code builds unchanged. -fsanitize=fuzzer-no-link gives SanCov edges.
FUZZ_CFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link -fno-sanitize=alignment -fcommon -Wno-error \
 -Wno-implicit-function-declaration -Wno-implicit-int -Wno-int-conversion \
 -Wno-incompatible-pointer-types -Wno-return-type -Wno-register -Wno-deprecated-register \
 -Wno-error=incompatible-function-pointer-types -Wno-error=reserved-user-defined-literal"

SHIM="$SRC/mayhem/.shim"
rm -rf "$SHIM"; mkdir -p "$SHIM"
# LeakSanitizer off for every binary (leaks are not the bug class fuzzed here); linked in by the
# shim on every link step (not on -c/-E/-S/-M compiles).
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c mayhem/lsan_off.cc -o "$SHIM/lsan_off.o"
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c mayhem/fresh_out.c -o "$SHIM/fresh_out.o"
mkshim() { # mkshim <name> <real compiler by name> <extra flags>
  cat > "$SHIM/$1" <<SH
#!/bin/sh
link="$SHIM/lsan_off.o $SHIM/fresh_out.o"
for a in "\$@"; do case "\$a" in -c|-E|-S|-M|-MM) link= ;; esac; done
exec $2 $FUZZ_CFLAGS $3 "\$@" \$link
SH
  chmod +x "$SHIM/$1"
}
mkshim gcc "$CC" ""; mkshim cc "$CC" ""
mkshim g++ "$CXX" "-std=gnu++98"; mkshim c++ "$CXX" "-std=gnu++98"
# Upstream strips some binaries; keep the DWARF-3 debug info the triage needs.
printf '#!/bin/sh\nexit 0\n' > "$SHIM/strip"; chmod +x "$SHIM/strip"
export PATH="$SHIM:$PATH"

mk() { make -k -C "src/$1" CC=gcc CXX=g++ -j"$MAYHEM_JOBS" "${@:2}"; }

for d in others/squashfs-2.0-nb4 others/squashfs-4.2 others/squashfs-3.3-lzma squashfs-2.1-r2 \
         cramfs-2.x uncramfs-lzma yaffs2utils tpl-tool/src webcomp-tools bff \
         others/squashfs-4.0-realtek others/squashfs-2.2-r2-7z cramfsswap uncramfs \
         squashfs-3.0 others/squashfs-3.2-r2; do
  # -k: some image BUILDERS in these dirs (mksquashfs-lzma, ...) don't link under clang; they
  # are not targets, so keep going and check the extractor binaries explicitly below.
  echo "=== $d"; mk "$d" || echo "note: part of $d did not build (builders); checking targets below"
done
mk . untrx splitter3 || true
# squashfs-4.0-lzma: its Makefile links unsquashfs-lzma with `-L./lzma/C/LzmaLib -llzma` but does
# not make it depend on that liblzma.a, so a parallel make links before the archive exists and
# -llzma resolves to the system xz liblzma (undefined LzmaUncompress). Build this dir serially.
echo "=== others/squashfs-4.0-lzma"; make -k -C src/others/squashfs-4.0-lzma CC=gcc CXX=g++ -j1 \
  || echo "note: part of others/squashfs-4.0-lzma did not build; checking targets below"

# wrt_vx_imgtool: imghdr.h sizes its on-disk header fields with `DWORD`, guarded by `#ifndef DWORD`
# ("todo: add defintions for 64-bit systems"). Its default `unsigned long` is 8 bytes on x86-64, so
# main()'s SanityChecks() rejects every input before reading it. Use that switch to give the fields
# their 32/16/8-bit on-disk sizes; mayhem/wrt_vx_lp64.h (force-included) adds the one overload the
# builder paths then need to compile. upstream's Makefile recipe + CFLAGS otherwise.
mk wrt_vx_imgtool "CFLAGS=-O3 -D_LINUX -DDWORD=__UINT32_TYPE__ -DWORD=__UINT16_TYPE__ -DBYTE=__UINT8_TYPE__ -include $SRC/mayhem/wrt_vx_lp64.h"

# File-input wrappers (mayhem/harnesses/*_x.c) around upstream's own CLI main() of tpl-tool and
# webdecomp: they take the image as a bare positional argument (see the files for why). Built by
# the same shim compiler (fuzz flags + lsan_off.o + fresh_out.o), linking the objects upstream's
# Makefiles built above.
OUT="$SRC/mayhem/bin"; mkdir -p "$OUT"
gcc -I src/tpl-tool/src mayhem/harnesses/tpl_tool_x.c src/tpl-tool/src/md5.o -o "$OUT/tpl-tool-x"
gcc -I src/webcomp-tools mayhem/harnesses/webdecomp_x.c src/webcomp-tools/common.o -o "$OUT/webdecomp-x"

# Every fuzz target's binary must exist (a missing one fails the build).
missing=0
while read -r bin; do
  [ -x "src/$bin" ] || { echo "MISSING target binary src/$bin" >&2; missing=1; }
done <<'LIST'
others/squashfs-2.0-nb4/nb4-unsquashfs/unsquashfs
others/squashfs-4.2/squashfs-tools/unsquashfs
others/squashfs-3.3-lzma/squashfs3.3/squashfs-tools/unsquashfs
squashfs-2.1-r2/unsquashfs-lzma
others/squashfs-4.0-realtek/unsquashfs
others/squashfs-2.2-r2-7z/unsquashfs
cramfs-2.x/cramfsck
uncramfs/uncramfs
uncramfs-lzma/uncramfs-lzma
cramfsswap/cramfsswap
yaffs2utils/unyaffs2
untrx
splitter3
squashfs-3.0/unsquashfs
others/squashfs-3.2-r2/unsquashfs
others/squashfs-4.0-lzma/unsquashfs-lzma
tpl-tool/src/tpl-tool
webcomp-tools/webdecomp
bff/bff_huffman_decompress
wrt_vx_imgtool/wrt_vx_imgtool
LIST
for b in tpl-tool-x webdecomp-x; do
  [ -x "$OUT/$b" ] || { echo "MISSING target binary $OUT/$b" >&2; missing=1; }
done
exit "$missing"
