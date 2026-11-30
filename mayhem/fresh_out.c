/*
 * Per-input scratch reset for firmware-mod-kit's extractor targets.
 *
 * Every target extracts its input image into ./fmk-out (relative to the writable cwd Mayhem
 * runs it in). Several of the extractors refuse to write into a directory that already exists
 * (uncramfs, squashfs 2.x `-dest`), and all of them would otherwise see the files a previous
 * input left behind. This constructor, linked into each extractor (no upstream file changes),
 * removes ./fmk-out and recreates it empty before main() runs, so each input's result depends
 * only on that input. It touches nothing else.
 */
#define _XOPEN_SOURCE 700
#include <ftw.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

static int fmk_rm(const char *path, const struct stat *sb, int flag, struct FTW *ftw) {
  (void)sb; (void)flag; (void)ftw;
  return remove(path) == 0 ? 0 : 0;
}

__attribute__((constructor)) static void fmk_fresh_out(void) {
  struct stat st;
  if (lstat("fmk-out", &st) == 0)
    nftw("fmk-out", fmk_rm, 16, FTW_DEPTH | FTW_PHYS);
  mkdir("fmk-out", 0755);
}
