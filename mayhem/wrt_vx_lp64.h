/*
 * Build-only LP64 support for src/wrt_vx_imgtool (force-included with -include; no upstream file
 * is changed).
 *
 * imghdr.h guards its sizes with `#ifndef DWORD` ("todo: add defintions for 64-bit systems");
 * build.sh defines DWORD/WORD/BYTE as the 32/16/8-bit types the on-disk VxWorks header needs, so
 * sizeof(VxLinksysHeader) is the 0x200 bytes main()'s SanityChecks() demands (with the default
 * `unsigned long` it is 648 bytes on x86-64 and the tool rejects every input before reading it).
 * The image BUILDER/FIXER paths then pass those 32-bit fields to store_bigendian_l(unsigned long *,
 * ...), which C++ rejects; this overload stores the same big-endian value into a 32-bit field so
 * the file compiles. The extractor/viewer (the fuzzed path) does not call it.
 */
#ifndef FMK_WRT_VX_LP64_H
#define FMK_WRT_VX_LP64_H
unsigned long big_endian_l(unsigned long nValue);
static inline void store_bigendian_l(unsigned int *pDest, unsigned long nValue)
{
	*pDest = (unsigned int)big_endian_l(nValue);
}
#endif
