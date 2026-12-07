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
 * Test vector (rowmajor_2x3 in perl/ptx_diff.pl): data 10..15,
 * shape {2,3}, strides {3,1}, len/capacity/span 6, offset 0,
 * borrow_state SHARED, generation 1 == expect_gen.
 * Expected: status 0, out = 10,11,12,13,14,15.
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

int main(int argc, char **argv)
{
    const char *ptx_path = argc > 1 ? argv[1] : "cuda/forge_array.ptx";
    struct driver d;
    char *ptx;
    long ptx_bytes = 0;
    int rc, count = 0;
    CUdevice dev = 0;
    CUcontext ctx = NULL;
    CUmodule mod = NULL;
    CUfunction fn = NULL;

    /* rowmajor_2x3 reference vector, identical to perl/ptx_diff.pl */
    ForgeArrayDesc desc;
    const int64_t data[6] = { 10, 11, 12, 13, 14, 15 };
    const uint64_t shape[2] = { 2, 3 };
    const int64_t strides[2] = { 3, 1 };
    uint64_t expect_gen = 1; /* non-const: address goes in kernel args */
    int64_t out[6] = { 0, 0, 0, 0, 0, 0 };
    int32_t status = -1;
    CUdeviceptr d_desc = 0, d_data = 0, d_shape = 0, d_strides = 0;
    CUdeviceptr d_out = 0, d_status = 0;
    void *args[7];
    int i, ok;

    if (argc > 2) {
        fprintf(stderr, "usage: %s [path-to-forge_array.ptx]\n", argv[0]);
        return 1;
    }
    ptx = read_file(ptx_path, &ptx_bytes);
    if (!ptx) {
        perror(ptx_path);
        return 1;
    }
    printf("ptx=%s bytes=%ld\n", ptx_path, ptx_bytes);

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

    memset(&desc, 0, sizeof desc);
    desc.offset = 0;
    desc.len = 6;
    desc.capacity = 6;
    desc.span = 6;
    desc.borrow_state = FORGE_BORROW_SHARED;
    desc.rank = 2;
    desc.generation_id = expect_gen;

    CUDA_CALL(&d, "cuMemAlloc desc", d.cuMemAlloc(&d_desc, sizeof desc));
    CUDA_CALL(&d, "cuMemAlloc data", d.cuMemAlloc(&d_data, sizeof data));
    CUDA_CALL(&d, "cuMemAlloc shape", d.cuMemAlloc(&d_shape, sizeof shape));
    CUDA_CALL(&d, "cuMemAlloc strides",
              d.cuMemAlloc(&d_strides, sizeof strides));
    CUDA_CALL(&d, "cuMemAlloc out", d.cuMemAlloc(&d_out, sizeof out));
    CUDA_CALL(&d, "cuMemAlloc status",
              d.cuMemAlloc(&d_status, sizeof status));
    CUDA_CALL(&d, "cuMemcpyHtoD desc",
              d.cuMemcpyHtoD(d_desc, &desc, sizeof desc));
    CUDA_CALL(&d, "cuMemcpyHtoD data",
              d.cuMemcpyHtoD(d_data, data, sizeof data));
    CUDA_CALL(&d, "cuMemcpyHtoD shape",
              d.cuMemcpyHtoD(d_shape, shape, sizeof shape));
    CUDA_CALL(&d, "cuMemcpyHtoD strides",
              d.cuMemcpyHtoD(d_strides, strides, sizeof strides));
    CUDA_CALL(&d, "cuMemcpyHtoD status",
              d.cuMemcpyHtoD(d_status, &status, sizeof status));

    args[0] = &d_desc;
    args[1] = &d_data;
    args[2] = &d_shape;
    args[3] = &d_strides;
    args[4] = &expect_gen;
    args[5] = &d_out;
    args[6] = &d_status;
    CUDA_CALL(&d, "cuLaunchKernel",
              d.cuLaunchKernel(fn, 1, 1, 1, 6, 1, 1, 0, NULL, args, NULL));
    CUDA_CALL(&d, "cuCtxSynchronize", d.cuCtxSynchronize());
    CUDA_CALL(&d, "cuMemcpyDtoH out",
              d.cuMemcpyDtoH(out, d_out, sizeof out));
    CUDA_CALL(&d, "cuMemcpyDtoH status",
              d.cuMemcpyDtoH(&status, d_status, sizeof status));

    printf("status=%d out=%lld,%lld,%lld,%lld,%lld,%lld\n", status,
           (long long)out[0], (long long)out[1], (long long)out[2],
           (long long)out[3], (long long)out[4], (long long)out[5]);
    ok = status == 0;
    for (i = 0; i < 6; i++)
        ok = ok && out[i] == data[i];

    d.cuMemFree(d_desc);
    d.cuMemFree(d_data);
    d.cuMemFree(d_shape);
    d.cuMemFree(d_strides);
    d.cuMemFree(d_out);
    d.cuMemFree(d_status);
    d.cuModuleUnload(mod);
    d.cuCtxDestroy(ctx);
    dlclose(d.lib);
    free(ptx);

    if (!ok) {
        printf("FAIL ptx_load device result != Perl reference "
               "0:10,11,12,13,14,15\n");
        return 5;
    }
    printf("PASS ptx_load raw PTX via cuModuleLoadData/cuLaunchKernel, "
           "device output == Perl reference\n");
    return 0;
}
