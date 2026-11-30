/*
 * tpl-tool-x <image> — file-input wrapper for tpl-tool's extractor (TP-Link firmware header
 * parser / splitter).
 *
 * Runs upstream's own CLI main() unchanged as `tpl-tool -o fmk-out/img -x <image>`: header
 * version / vendor / product-id checks, the MD5 image checksum, the optional bootloader and inner
 * "image2" header, and the kernel/rootfs offset+length splitting. tpl-tool.c is compiled into
 * this TU with its main() renamed (its helpers are static); no upstream file is modified.
 *
 * Why a wrapper: it hands upstream's main() a fixed `-o fmk-out/img -x <image>` so the Mayhemfile
 * is a bare `tpl-tool-x @@`. It is a convenience, not a fix: the earlier "target crashes on every
 * test case" failure in mayhem-fuzz was not caused by the argument shape (the wrapper alone still
 * failed); it went away with `MFUZZ_COMPAT_LEVEL: '2'` in mayhem/Mayhemfile_tpl-tool. Output goes
 * to ./fmk-out (relative, emptied before main() by mayhem/fresh_out.c).
 */
#define main fmk_tpl_tool_main
#include "tpl-tool.c"
#undef main

int main(int argc, char **argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: %s <tp-link image>\n", argv[0]);
    return 2;
  }
  char *args[] = {"tpl-tool", "-o", "fmk-out/img", "-x", argv[1], NULL};
  return fmk_tpl_tool_main(5, args);
}
