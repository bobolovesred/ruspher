#include "tinyasr_bridge.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <zlib.h>

int ruspher_gunzip_file(const char *src_path, const char *dst_path, char *err, size_t err_len) {
    if (!src_path || !dst_path) {
        snprintf(err, err_len, "invalid arguments");
        return 0;
    }

    gzFile in = gzopen(src_path, "rb");
    if (!in) {
        snprintf(err, err_len, "cannot open %s: %s", src_path, strerror(errno));
        return 0;
    }

    size_t dst_len = strlen(dst_path);
    char *tmp_path = malloc(dst_len + 16);
    if (!tmp_path) {
        gzclose(in);
        snprintf(err, err_len, "out of memory");
        return 0;
    }
    snprintf(tmp_path, dst_len + 16, "%s.tmp", dst_path);

    FILE *out = fopen(tmp_path, "wb");
    if (!out) {
        snprintf(err, err_len, "cannot create %s: %s", tmp_path, strerror(errno));
        free(tmp_path);
        gzclose(in);
        return 0;
    }

    unsigned char buffer[64 * 1024];
    int ok = 1;
    for (;;) {
        int read = gzread(in, buffer, sizeof buffer);
        if (read < 0) {
            int code = 0;
            const char *reason = gzerror(in, &code);
            snprintf(err, err_len, "gzip error: %s", reason ? reason : "unknown");
            ok = 0;
            break;
        }
        if (read == 0) {
            if (!gzeof(in)) {
                int code = 0;
                const char *reason = gzerror(in, &code);
                snprintf(err, err_len, "gzip error: %s", reason ? reason : "unknown");
                ok = 0;
            }
            break;
        }
        size_t written = fwrite(buffer, 1, (size_t)read, out);
        if (written != (size_t)read) {
            snprintf(err, err_len, "write error: %s", strerror(errno));
            ok = 0;
            break;
        }
    }

    if (fclose(out) != 0 && ok) {
        snprintf(err, err_len, "write error: %s", strerror(errno));
        ok = 0;
    }
    gzclose(in);

    if (ok) {
        if (rename(tmp_path, dst_path) != 0) {
            snprintf(err, err_len, "rename error: %s", strerror(errno));
            ok = 0;
        }
    }
    if (!ok) {
        unlink(tmp_path);
    }
    free(tmp_path);
    return ok;
}
