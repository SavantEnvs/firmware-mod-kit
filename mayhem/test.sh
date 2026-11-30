#!/usr/bin/env bash
#
# mayhem/test.sh — known-answer oracle for firmware-mod-kit's extractors (upstream ships no test
# suite). Each probe runs one built extractor on a committed image (the target's own seed, made
# from a fixed tree: hello.txt = "firmware-mod-kit KAT 0123456789", sub/numbers.txt = `seq 1 400`,
# link -> hello.txt) and asserts the EXTRACTED CONTENT, not the exit status — so a neutered
# (no-op / exit(0)) extractor fails every probe. Runs only what mayhem/build.sh built.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

B="$SRC/src"; M="$SRC/mayhem"
HELLO="firmware-mod-kit KAT 0123456789"
NUMS_MD5="$(seq 1 400 | md5sum | cut -d' ' -f1)"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
pass=0; fail=0
ok()  { echo "PASS $1"; pass=$((pass+1)); }
bad() { echo "FAIL $1: $2"; fail=$((fail+1)); }

# probe_tree <name> <root dir relative to $work> <cmd...>: run cmd in $work, then check the tree.
probe_tree() {
  local name="$1" root="$2"; shift 2
  rm -rf "$work"/*; ( cd "$work" && timeout 60 "$@" ) >"$work.log" 2>&1
  local r="$work/$root"
  if [ "$(cat "$r/hello.txt" 2>/dev/null)" != "$HELLO" ]; then bad "$name" "hello.txt mismatch"; return; fi
  if [ "$(md5sum < "$r/sub/numbers.txt" 2>/dev/null | cut -d' ' -f1)" != "$NUMS_MD5" ]; then bad "$name" "sub/numbers.txt mismatch"; return; fi
  ok "$name"
}

probe_tree squashfs42-gzip   fmk-out/root "$B/others/squashfs-4.2/squashfs-tools/unsquashfs" -f -d fmk-out/root "$M/squashfs42-unsquashfs/testsuite/sq42.sqsh"
probe_tree squashfs42-xz     fmk-out/root "$B/others/squashfs-4.2/squashfs-tools/unsquashfs" -f -d fmk-out/root "$M/squashfs42-unsquashfs/testsuite/sq42xz.sqsh"
probe_tree squashfs33-lzma   fmk-out/root "$B/others/squashfs-3.3-lzma/squashfs3.3/squashfs-tools/unsquashfs" -f -d fmk-out/root "$M/squashfs33-lzma-unsquashfs/testsuite/sq33.sqsh"
probe_tree squashfs21-lzma   fmk-out/root "$B/squashfs-2.1-r2/unsquashfs-lzma" -dest fmk-out/root "$M/squashfs21-unsquashfs-lzma/testsuite/sq21.sqsh"
probe_tree squashfs40-rtk    fmk-out/root "$B/others/squashfs-4.0-realtek/unsquashfs" -f -d fmk-out/root "$M/squashfs40-realtek-unsquashfs/testsuite/rtk.sqsh"
probe_tree squashfs22-7z     fmk-out/root "$B/others/squashfs-2.2-r2-7z/unsquashfs" -dest fmk-out/root "$M/squashfs22-7z-unsquashfs/testsuite/sq22.sqsh"
probe_tree squashfs20-nb4    fmk-out/root "$B/others/squashfs-2.0-nb4/nb4-unsquashfs/unsquashfs" -f -d fmk-out/root "$M/nb4-unsquashfs/testsuite/nb4-raw.sqsh"
probe_tree cramfsck-extract  fmk-out/root "$B/cramfs-2.x/cramfsck" -x fmk-out/root "$M/cramfsck/testsuite/cram.img"
probe_tree uncramfs          fmk-out/root "$B/uncramfs/uncramfs" fmk-out/root "$M/uncramfs/testsuite/cram.img"
probe_tree unyaffs2          fmk-out      "$B/yaffs2utils/unyaffs2" "$M/unyaffs2/testsuite/yaffs.img" fmk-out

# cramfsswap: swapping twice must give back the original image byte-for-byte, and once must not.
rm -rf "$work"/*
( cd "$work" && "$B/cramfsswap/cramfsswap" "$M/cramfsswap/testsuite/cram.img" be.img >/dev/null 2>&1 \
    && "$B/cramfsswap/cramfsswap" be.img le.img >/dev/null 2>&1 )
if [ -s "$work/be.img" ] && ! cmp -s "$work/be.img" "$M/cramfsswap/testsuite/cram.img" \
   && cmp -s "$work/le.img" "$M/cramfsswap/testsuite/cram.img"; then ok cramfsswap-roundtrip
else bad cramfsswap-roundtrip "swap(swap(img)) != img"; fi

# untrx: the TRX seed carries the squashfs-4.2 seed as its rootfs segment; one extracted part
# must be byte-identical to it.
rm -rf "$work"/*
( cd "$work" && timeout 60 "$B/untrx" "$M/untrx/testsuite/fw.trx" fmk-out ) >"$work.log" 2>&1
found=0
for f in "$work"/fmk-out/*; do cmp -s "$f" "$M/squashfs42-unsquashfs/testsuite/sq42.sqsh" && found=1; done
[ "$found" = 1 ] && ok untrx-segment || bad untrx-segment "rootfs segment not extracted intact"

# tpl-tool -x: the TP-Link seed wraps a 64-byte kernel blob and the squashfs-4.2 seed; the
# extracted header/kernel/rootfs parts must have exactly those sizes and the rootfs those bytes.
rm -rf "$work"/*; mkdir -p "$work/fmk-out"
( cd "$work" && timeout 60 "$B/tpl-tool/src/tpl-tool" -o fmk-out/img -x "$M/tpl-tool/testsuite/tplink.bin" ) >"$work.log" 2>&1
if [ "$(stat -c %s "$work/fmk-out/img-header" 2>/dev/null)" = 512 ] \
   && [ "$(stat -c %s "$work/fmk-out/img-kernel" 2>/dev/null)" = 64 ] \
   && cmp -s "$work/fmk-out/img-rootfs" "$M/squashfs42-unsquashfs/testsuite/sq42.sqsh"; then ok tpl-tool-extract
else bad tpl-tool-extract "header/kernel/rootfs parts wrong"; fi

# webdecomp -e: the seed is a 32-bit ELF "httpd" whose websRomPageIndex names index.asp (the
# 52-byte ELF header, offset 0) and style.css (a known HTML line at 0x300); it is also the www blob.
rm -rf "$work"/*
( cd "$work" && timeout 60 "$B/webcomp-tools/webdecomp" -b "$M/webdecomp/testsuite/httpd.elf" \
    -w "$M/webdecomp/testsuite/httpd.elf" -d fmk-out -e ) >"$work.log" 2>&1
if [ "$(cat "$work/fmk-out/style.css" 2>/dev/null)" = "<html>firmware-mod-kit webdecomp KAT</html>" ] \
   && cmp -s "$work/fmk-out/index.asp" <(head -c 52 "$M/webdecomp/testsuite/httpd.elf"); then ok webdecomp-extract
else bad webdecomp-extract "embedded web files not carved correctly"; fi
# squashfs 3.0 / 3.2-r2 (gzip v3.0 seed, which both read) and 4.0-lzma (its own LZMA seed and the
# gzip squashfs-4.2 seed).
probe_tree squashfs30        fmk-out/root "$B/squashfs-3.0/unsquashfs" -dest fmk-out/root "$M/squashfs30-unsquashfs/testsuite/sq30.sqsh"
probe_tree squashfs32-r2     fmk-out/root "$B/others/squashfs-3.2-r2/unsquashfs" -f -d fmk-out/root "$M/squashfs32-unsquashfs/testsuite/sq30.sqsh"
probe_tree squashfs40-lzma   fmk-out/root "$B/others/squashfs-4.0-lzma/unsquashfs-lzma" -f -d fmk-out/root "$M/squashfs40-lzma-unsquashfs/testsuite/sq40lzma.sqsh"
probe_tree squashfs40-lzma-gz fmk-out/root "$B/others/squashfs-4.0-lzma/unsquashfs-lzma" -f -d fmk-out/root "$M/squashfs40-lzma-unsquashfs/testsuite/sq42.sqsh"

# splitter3: the seed is 4096 bytes of "kernel" + the squashfs-3.0 seed + an 18-byte HWID trailer;
# the three parts it writes must be exactly those bytes.
rm -rf "$work"/*
( cd "$work" && timeout 60 "$B/splitter3" "$M/splitter3/testsuite/split.bin" fmk-out ) >"$work.log" 2>&1
S="$M/splitter3/testsuite/split.bin"
if cmp -s "$work/fmk-out/vmlinuz" <(head -c 4096 "$S") \
   && cmp -s "$work/fmk-out/squashfs-lzma-image-3_0" "$M/squashfs30-unsquashfs/testsuite/sq30.sqsh" \
   && [ "$(cat "$work/fmk-out/hwid.txt" 2>/dev/null)" = "HWID-FMK-KAT-0001" ]; then ok splitter3-split
else bad splitter3-split "kernel/fs/trailer parts wrong"; fi
rm -f "$work.log"

emit_ctrf "fmk-kat" "$pass" "$fail" 0
