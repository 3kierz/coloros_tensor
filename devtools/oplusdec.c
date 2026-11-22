// oplusdec <libOplusSecurity.so> <in> <out>: decrypt an OPPO camera config (e.g. oplus_camera_config) with the Find X9's own
// decoder library, on the phone (the library is AArch64). The encrypted file has a 4-byte header (OFF=4).
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef char *(*decode_t)(const char *in, int len, int mode);
typedef void (*free_t)(void *p);

int main(int argc, char **argv) {
    if (argc != 4) { fprintf(stderr, "usage: %s lib in out\n", argv[0]); return 2; }
    void *h = dlopen(argv[1], RTLD_NOW);
    if (!h) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 1; }
    decode_t dec = (decode_t)dlsym(h, "decode");
    free_t fr = (free_t)dlsym(h, "freeMemory");
    if (!dec) { fprintf(stderr, "no decode\n"); return 1; }
    FILE *f = fopen(argv[2], "rb");
    if (!f) { perror("in"); return 1; }
    fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    char *buf = malloc(n + 1);
    if (fread(buf, 1, n, f) != (size_t)n) { perror("read"); return 1; }
    fclose(f);
    int off = getenv("OFF") ? atoi(getenv("OFF")) : 4;
    char *out = dec(buf + off, (int)(n - off), 1);
    if (!out) { fprintf(stderr, "decode returned NULL\n"); return 1; }
    size_t m = strnlen(out, (size_t)n * 4);
    FILE *o = fopen(argv[3], "wb");
    if (!o) { perror("out"); return 1; }
    fwrite(out, 1, m, o); fclose(o);
    fprintf(stderr, "in %ld bytes -> out %zu bytes\n", n, m);
    if (fr) fr(out);
    return 0;
}
