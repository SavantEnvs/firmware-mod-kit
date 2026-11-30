/*
 * webdecomp-x <httpd> — file-input wrapper for webdecomp (DD-WRT embedded Web GUI extractor).
 *
 * Runs upstream's own CLI main() unchanged as
 * `webdecomp -b <httpd> -w <httpd> -d fmk-out -e`: the 32-bit ELF program-header parse, the
 * websRomPageIndex scan, key detection and the file-entry table walk that carves files out of
 * the www blob — here the same file as the httpd binary, so one fuzzed input drives both.
 * webdecomp.c is compiled into this TU with its main() renamed; no upstream file is modified.
 *
 * Why a wrapper: upstream needs the input twice, as the argument of -b and of -w, and Mayhem
 * substitutes only one `@@`; the wrapper passes the one input file to both. The earlier "target
 * crashes on every test case" failure in mayhem-fuzz was not caused by the argument shape (the
 * wrapper alone still failed); it went away with `MFUZZ_COMPAT_LEVEL: '2'` in
 * mayhem/Mayhemfile_webdecomp. Output goes to ./fmk-out (relative, emptied before main() by
 * mayhem/fresh_out.c).
 */
#define main fmk_webdecomp_main
#include "webdecomp.c"
#undef main

int main(int argc, char **argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: %s <httpd ELF with embedded www index>\n", argv[0]);
    return 2;
  }
  char *args[] = {"webdecomp", "-b", argv[1], "-w", argv[1], "-d", "fmk-out", "-e", NULL};
  return fmk_webdecomp_main(8, args);
}
