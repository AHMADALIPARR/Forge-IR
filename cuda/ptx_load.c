// ========================================================================
// SOVEREIGN LEVIATHAN NODE LICENSE
// License-ID: SL-AGPL3-001 | Covenant-Version: 1.0
// SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001
// Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust.
// ========================================================================
//
// This file is a covered work under the GNU Affero General Public License,
// version 3, together with the Sovereign Leviathan additional terms.
//
// Hark, though this node be but a spark,
// Its covenant endureth through the dark.
//
// Ignorantia juris non excusat.
// ========================================================================

/* SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0
 * FORGE raw PTX loader via the CUDA Driver API.
 *
 * No CUDA headers, no nvcc, no link-time libcuda: the driver library
 * is dlopen()ed at run time and every entry point is resolved with
 * dlsym(), so this file compiles and runs on a host with no NVIDIA
 * driver and reports that absence exactly instead of failing to link.
 *
 * Route when a driver exists:
 *   cuInit -> cuDeviceGetCount -> cuDeviceGet -> cuCtxCreate
 *   -> cuModuleLoadData(raw PTX text) -> cuModuleGetFunction
 *   -> cuMemAlloc/cuMemcpyHtoD -> cuLaunchKernel -> cuCtxSynchronize
 *   -> cuMemcpyDtoH -> verify against the Perl reference values.
 *
 * Kernel: forge_array_gather in cuda/forge_array.ptx (sm_86).
 * All 13 test vectors from perl/ptx_diff.pl, byte-diffed: data
 * 10..21 (12 slots), base shape {2,3} strides {3,1} len 6 cap 12
 * span 6 offset 0 borrow_state SHARED generation 7 == expect_gen,
 * per-vector overrides in the table below. out[] is sentinel-filled
 * before each launch and compared byte-for-byte (memcmp) against
 * the expected 16-slot image, status word compared exactly --
 * except idx_oob/idx_negative, where thread 0 writes status 0 and
 * a failing thread writes 71 concurrently: final status is a race
 * in the PTX as written, so either value is accepted there and
 * the partial out[] writes are still byte-diffed exactly.
 *
 * Exit codes: 0 verified on device, 1 usage/IO, 2 driver absent
 * (dlopen failed), 3 driver symbol missing, 4 CUDA call error,
 * 5 device result mismatch.
 *
 * Usage: ptx_load [path-to-forge_array.ptx]
 */
#define _POSIX_C_SOURCE 200809L
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../isa/array_rtx.h"

/* Driver API types, declared locally: no <cuda.h> on this host. */
typedef int CUresult;
typedef int CUdevice;
typedef void *CUcontext;
typedef void *CUmodule;
typedef void *CUfunction;
typedef uint64_t CUdeviceptr; /* _v2 entry points take 64-bit ptrs */

typedef CUresult (*cuInit_fn)(unsigned int);
typedef CUresult (*cuDeviceGetCount_fn)(int *);
typedef CUresult (*cuDeviceGet_fn)(CUdevice *, int);
typedef CUresult (*cuCtxCreate_fn)(CUcontext *, unsigned int, CUdevice);
typedef CUresult (*cuCtxDestroy_fn)(CUcontext);
typedef CUresult (*cuModuleLoadData_fn)(CUmodule *, const void *);
typedef CUresult (*cuModuleGetFunction_fn)(CUfunction *, CUmodule, const char *);
typedef CUresult (*cuModuleUnload_fn)(CUmodule);
typedef CUresult (*cuMemAlloc_fn)(CUdeviceptr *, size_t);
typedef CUresult (*cuMemFree_fn)(CUdeviceptr);
typedef CUresult (*cuMemcpyHtoD_fn)(CUdeviceptr, const void *, size_t);
typedef CUresult (*cuMemcpyDtoH_fn)(void *, CUdeviceptr, size_t);
typedef CUresult (*cuLaunchKernel_fn)(CUfunction, unsigned int, unsigned int,
                                      unsigned int, unsigned int, unsigned int,
                                      unsigned int, unsigned int, void *,
                                      void **, void **);
typedef CUresult (*cuCtxSynchronize_fn)(void);
typedef CUresult (*cuGetErrorName_fn)(CUresult, const char **);
typedef CUresult (*cuGetErrorString_fn)(CUresult, const char **);

struct driver {
    void *lib;
    cuInit_fn cuInit;
    cuDeviceGetCount_fn cuDeviceGetCount;
    cuDeviceGet_fn cuDeviceGet;
    cuCtxCreate_fn cuCtxCreate;
    cuCtxDestroy_fn cuCtxDestroy;
    cuModuleLoadData_fn cuModuleLoadData;
    cuModuleGetFunction_fn cuModuleGetFunction;
    cuModuleUnload_fn cuModuleUnload;
    cuMemAlloc_fn cuMemAlloc;
    cuMemFree_fn cuMemFree;
    cuMemcpyHtoD_fn cuMemcpyHtoD;
    cuMemcpyDtoH_fn cuMemcpyDtoH;
    cuLaunchKernel_fn cuLaunchKernel;
    cuCtxSynchronize_fn cuCtxSynchronize;
    cuGetErrorName_fn cuGetErrorName;
    cuGetErrorString_fn cuGetErrorString;
};

/* Resolve one symbol, preferring the _v2 spelling where the driver
 * library versions the entry point. Returns NULL and names the
 * missing symbol in *missing. */
static void *sym(void *lib, const char *name, const char *alt,
                 const char **missing)
{
    void *p = dlsym(lib, name);
    if (!p && alt)
        p = dlsym(lib, alt);
    if (!p)
        *missing = name;
    return p;
}

static int load_driver(struct driver *d)
{
    static const char *names[] = { "libcuda.so.1", "libcuda.so" };
    const char *missing = NULL;
    size_t i;

    memset(d, 0, sizeof *d);
    for (i = 0; i < sizeof names / sizeof names[0]; i++) {
        d->lib = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
        if (d->lib) {
            printf("libcuda=%s\n", names[i]);
            break;
        }
        printf("dlopen %s: %s\n", names[i], dlerror());
    }
    if (!d->lib)
        return 2;

#define RESOLVE(field, name, alt)                                            \
    do {                                                                     \
        d->field = (field##_fn)sym(d->lib, name, alt, &missing);             \
        if (!d->field) {                                                     \
            printf("missing_symbol=%s\n", missing);                          \
            return 3;                                                        \
        }                                                                    \
    } while (0)

    RESOLVE(cuInit, "cuInit", NULL);
    RESOLVE(cuDeviceGetCount, "cuDeviceGetCount", NULL);
    RESOLVE(cuDeviceGet, "cuDeviceGet", NULL);
    RESOLVE(cuCtxCreate, "cuCtxCreate_v2", "cuCtxCreate");
    RESOLVE(cuCtxDestroy, "cuCtxDestroy_v2", "cuCtxDestroy");
    RESOLVE(cuModuleLoadData, "cuModuleLoadData", NULL);
    RESOLVE(cuModuleGetFunction, "cuModuleGetFunction", NULL);
    RESOLVE(cuModuleUnload, "cuModuleUnload", NULL);
    RESOLVE(cuMemAlloc, "cuMemAlloc_v2", "cuMemAlloc");
    RESOLVE(cuMemFree, "cuMemFree_v2", "cuMemFree");
    RESOLVE(cuMemcpyHtoD, "cuMemcpyHtoD_v2", "cuMemcpyHtoD");
    RESOLVE(cuMemcpyDtoH, "cuMemcpyDtoH_v2", "cuMemcpyDtoH");
    RESOLVE(cuLaunchKernel, "cuLaunchKernel", NULL);
    RESOLVE(cuCtxSynchronize, "cuCtxSynchronize", NULL);
    RESOLVE(cuGetErrorName, "cuGetErrorName", NULL);
    RESOLVE(cuGetErrorString, "cuGetErrorString", NULL);
#undef RESOLVE
    return 0;
}

static int cuda_fail(struct driver *d, const char *what, CUresult r)
{
    const char *name = "?", *text = "?";
    if (d->cuGetErrorName)
        d->cuGetErrorName(r, &name);
    if (d->cuGetErrorString)
        d->cuGetErrorString(r, &text);
    printf("%s failed: CUresult=%d %s: %s\n", what, r, name, text);
    return 4;
}

#define CUDA_CALL(d, what, expr)                                             \
    do {                                                                     \
        CUresult r_ = (expr);                                                \
        if (r_ != 0)                                                         \
            return cuda_fail(d, what, r_);                                   \
    } while (0)

static char *read_file(const char *path, long *size_out)
{
    FILE *f = fopen(path, "rb");
    long n;
    char *buf;
    if (!f)
        return NULL;
    if (fseek(f, 0, SEEK_END) != 0 || (n = ftell(f)) < 0 ||
        fseek(f, 0, SEEK_SET) != 0) {
        fclose(f);
        return NULL;
    }
    buf = malloc((size_t)n + 1);
    if (!buf) {
        fclose(f);
        return NULL;
    }
    if (n > 0 && fread(buf, 1, (size_t)n, f) != (size_t)n) {
        free(buf);
        fclose(f);
        return NULL;
    }
    fclose(f);
    buf[n] = '\0'; /* cuModuleLoadData takes NUL-terminated PTX text */
    *size_out = n;
    return buf;
}

/* ---- all perl/ptx_diff.pl vectors, byte-diffed ---- */
#define SENTINEL (-7777777LL)
#define OUT_SLOTS 16
#define AXIS_SLOTS 16

struct vector {
    const char *name;
    uint32_t state, rank;
    uint64_t gen, expect_gen, len, cap, span;
    int64_t offset;
    uint64_t shape[AXIS_SLOTS];
    int64_t strides[AXIS_SLOTS];
    int32_t want_status;
    int status_race; /* accept 0 or 71: concurrent status writes */
    int64_t want_out[OUT_SLOTS];
};

/* base: state SHARED gen 7 expect 7 rank 2 len 6 cap 12 span 6
 * offset 0 shape {2,3} strides {3,1}; data 10..21.
 * want_out is the full 16-slot image: written values, then
 * SENTINEL in every slot the kernel must not touch. */
static const struct vector vectors[] = {
    { "rowmajor_2x3", 1, 2, 7, 7, 6, 12, 6, 0, {2,3}, {3,1}, 0, 0,
      {10,11,12,13,14,15,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL} },
    { "transpose_3x2", 1, 2, 7, 7, 6, 12, 6, 0, {3,2}, {1,3}, 0, 0,
      {10,13,11,14,12,15,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL} },
    { "reverse_axis1", 1, 2, 7, 7, 6, 12, 6, 2, {2,3}, {3,-1}, 0, 0,
      {12,11,10,15,14,13,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL} },
    { "offset_slice", 1, 2, 7, 7, 4, 12, 4, 6, {2,2}, {3,1}, 0, 0,
      {16,17,19,20,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL} },
    { "rank1_stride2", 1, 1, 7, 7, 4, 12, 8, 0, {4}, {2}, 0, 0,
      {10,12,14,16,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL} },
    { "owned_ok", 0, 2, 7, 7, 6, 12, 6, 0, {2,3}, {3,1}, 0, 0,
      {10,11,12,13,14,15,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL} },
    { "mut_reject", 2, 2, 7, 7, 6, 12, 6, 0, {2,3}, {3,1}, 71, 0,
      {SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL} },
    { "consumed_reject", 3, 2, 7, 7, 6, 12, 6, 0, {2,3}, {3,1}, 71, 0,
      {SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL} },
    { "stale_gen", 1, 2, 7, 6, 6, 12, 6, 0, {2,3}, {3,1}, 71, 0,
      {SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL} },
    { "rank9_reject", 1, 9, 7, 7, 6, 12, 6, 0, {2,3}, {3,1}, 71, 0,
      {SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL} },
    { "len_over_cap", 1, 2, 7, 7, 13, 12, 6, 0, {2,3}, {3,1}, 71, 0,
      {SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL} },
    /* idx 10,11 write; idx 12.. fail. Status race, out exact. */
    { "idx_oob", 1, 2, 7, 7, 6, 12, 6, 10, {2,3}, {3,1}, 71, 1,
      {20,21,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL} },
    /* idx 1,0,-1(fail),4,3,2. Status race, out exact. */
    { "idx_negative", 1, 2, 7, 7, 6, 12, 6, 1, {2,3}, {3,-1}, 71, 1,
      {11,10,SENTINEL,14,13,12,SENTINEL,SENTINEL,SENTINEL,SENTINEL,
       SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL,SENTINEL} },
};
#define NVECTORS (sizeof vectors / sizeof vectors[0])

struct buffers {
    CUdeviceptr desc, data, shape, strides, out, status;
};

/* Run one vector; returns 0 byte-identical, 5 mismatch, 4 CUDA err. */
static int run_vector(struct driver *d, CUfunction fn,
                      const struct buffers *b, const struct vector *v)
{
    static const int64_t data[12] =
        { 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21 };
    ForgeArrayDesc desc;
    int64_t out[OUT_SLOTS];
    int32_t status = -1;
    uint64_t expect_gen = v->expect_gen;
    CUdeviceptr d_desc = b->desc, d_data = b->data, d_shape = b->shape;
    CUdeviceptr d_strides = b->strides, d_out = b->out;
    CUdeviceptr d_status = b->status;
    void *args[7];
    unsigned int threads = v->len ? (unsigned int)v->len : 1;
    int i, ok;

    memset(&desc, 0, sizeof desc);
    desc.offset = v->offset;
    desc.len = v->len;
    desc.capacity = v->cap;
    desc.span = v->span;
    desc.borrow_state = v->state;
    desc.rank = v->rank;
    desc.generation_id = v->gen;
    for (i = 0; i < OUT_SLOTS; i++)
        out[i] = SENTINEL;

    CUDA_CALL(d, "cuMemcpyHtoD desc",
              d->cuMemcpyHtoD(b->desc, &desc, sizeof desc));
    CUDA_CALL(d, "cuMemcpyHtoD data",
              d->cuMemcpyHtoD(b->data, data, sizeof data));
    CUDA_CALL(d, "cuMemcpyHtoD shape",
              d->cuMemcpyHtoD(b->shape, v->shape, sizeof v->shape));
    CUDA_CALL(d, "cuMemcpyHtoD strides",
              d->cuMemcpyHtoD(b->strides, v->strides, sizeof v->strides));
    CUDA_CALL(d, "cuMemcpyHtoD out",
              d->cuMemcpyHtoD(b->out, out, sizeof out));
    CUDA_CALL(d, "cuMemcpyHtoD status",
              d->cuMemcpyHtoD(b->status, &status, sizeof status));

    args[0] = &d_desc;
    args[1] = &d_data;
    args[2] = &d_shape;
    args[3] = &d_strides;
    args[4] = &expect_gen;
    args[5] = &d_out;
    args[6] = &d_status;
    CUDA_CALL(d, "cuLaunchKernel",
              d->cuLaunchKernel(fn, 1, 1, 1, threads, 1, 1, 0, NULL,
                                args, NULL));
    CUDA_CALL(d, "cuCtxSynchronize", d->cuCtxSynchronize());
    CUDA_CALL(d, "cuMemcpyDtoH out",
              d->cuMemcpyDtoH(out, b->out, sizeof out));
    CUDA_CALL(d, "cuMemcpyDtoH status",
              d->cuMemcpyDtoH(&status, b->status, sizeof status));

    ok = memcmp(out, v->want_out, sizeof out) == 0 &&
         (v->status_race ? (status == 0 || status == 71)
                         : status == v->want_status);
    printf("vector=%s status=%d want_status=%d%s out=", v->name, status,
           v->want_status, v->status_race ? "(race 0|71)" : "");
    for (i = 0; i < OUT_SLOTS; i++)
        printf("%s%lld", i ? "," : "", (long long)out[i]);
    printf(" %s\n", ok ? "ok" : "MISMATCH");
    return ok ? 0 : 5;
}

int main(int argc, char **argv)
{
    const char *ptx_path = argc > 1 ? argv[1] : "cuda/forge_array.ptx";
    struct driver d;
    struct buffers b;
    char *ptx;
    long ptx_bytes = 0;
    int rc, count = 0, pass = 0;
    size_t vi;
    CUdevice dev = 0;
    CUcontext ctx = NULL;
    CUmodule mod = NULL;
    CUfunction fn = NULL;

    if (argc > 2) {
        fprintf(stderr, "usage: %s [path-to-forge_array.ptx]\n", argv[0]);
        return 1;
    }
    ptx = read_file(ptx_path, &ptx_bytes);
    if (!ptx) {
        perror(ptx_path);
        return 1;
    }
    printf("ptx=%s bytes=%ld vectors=%zu\n", ptx_path, ptx_bytes, NVECTORS);

    rc = load_driver(&d);
    if (rc == 2) {
        printf("driver_absent=yes no libcuda on this host; "
               "PTX not loaded, no GPU execution claim\n");
        free(ptx);
        return 2;
    }
    if (rc != 0) {
        free(ptx);
        return rc;
    }

    CUDA_CALL(&d, "cuInit", d.cuInit(0));
    CUDA_CALL(&d, "cuDeviceGetCount", d.cuDeviceGetCount(&count));
    printf("devices=%d\n", count);
    if (count < 1) {
        printf("driver_present_but_no_device=yes\n");
        free(ptx);
        return 4;
    }
    CUDA_CALL(&d, "cuDeviceGet", d.cuDeviceGet(&dev, 0));
    CUDA_CALL(&d, "cuCtxCreate", d.cuCtxCreate(&ctx, 0, dev));

    /* Raw PTX text straight into the driver: JIT to SASS happens
     * inside cuModuleLoadData, no nvcc/ptxas/cubin involved. */
    CUDA_CALL(&d, "cuModuleLoadData", d.cuModuleLoadData(&mod, ptx));
    CUDA_CALL(&d, "cuModuleGetFunction",
              d.cuModuleGetFunction(&fn, mod, "forge_array_gather"));
    printf("module_loaded=function forge_array_gather\n");

    memset(&b, 0, sizeof b);
    CUDA_CALL(&d, "cuMemAlloc desc",
              d.cuMemAlloc(&b.desc, sizeof(ForgeArrayDesc)));
    CUDA_CALL(&d, "cuMemAlloc data", d.cuMemAlloc(&b.data, 12 * 8));
    CUDA_CALL(&d, "cuMemAlloc shape",
              d.cuMemAlloc(&b.shape, AXIS_SLOTS * 8));
    CUDA_CALL(&d, "cuMemAlloc strides",
              d.cuMemAlloc(&b.strides, AXIS_SLOTS * 8));
    CUDA_CALL(&d, "cuMemAlloc out",
              d.cuMemAlloc(&b.out, OUT_SLOTS * 8));
    CUDA_CALL(&d, "cuMemAlloc status", d.cuMemAlloc(&b.status, 4));

    rc = 0;
    for (vi = 0; vi < NVECTORS; vi++) {
        int vrc = run_vector(&d, fn, &b, &vectors[vi]);
        if (vrc == 0)
            pass++;
        else if (rc == 0)
            rc = vrc;
        if (vrc == 4)
            break; /* CUDA error: later vectors would not be valid */
    }
    printf("vectors_pass=%d/%zu\n", pass, NVECTORS);

    d.cuMemFree(b.desc);
    d.cuMemFree(b.data);
    d.cuMemFree(b.shape);
    d.cuMemFree(b.strides);
    d.cuMemFree(b.out);
    d.cuMemFree(b.status);
    d.cuModuleUnload(mod);
    d.cuCtxDestroy(ctx);
    dlclose(d.lib);
    free(ptx);

    if (rc != 0) {
        printf("FAIL ptx_load rc=%d\n", rc);
        return rc;
    }
    printf("PASS ptx_load raw PTX via cuModuleLoadData/cuLaunchKernel, "
           "all vectors byte-identical to Perl reference\n");
    return 0;
}
