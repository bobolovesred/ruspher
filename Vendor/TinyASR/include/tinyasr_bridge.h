#ifndef TINYASR_BRIDGE_H
#define TINYASR_BRIDGE_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Decompresses a gzip file from src_path to dst_path atomically (writes a
 * temporary sibling first and renames on success). Returns 1 on success and
 * 0 on failure, storing a human-readable reason in err. */
int ruspher_gunzip_file(const char *src_path, const char *dst_path, char *err, size_t err_len);

#ifdef __cplusplus
}
#endif

#endif
