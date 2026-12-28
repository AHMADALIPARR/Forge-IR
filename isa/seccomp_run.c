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
 * FORGE seccomp sandbox runner (x86-64 Linux).
 *
 * Two gates, in order:
 *
 * 1. Pre-exec gate (this file, outside BPF -- BPF cannot verify ELF
 *    headers or SHA-256): before fork, the target is opened with
 *    O_RDONLY|O_NOFOLLOW, its ELF header and PT_LOAD segments are
 *    checked, and its SHA-256 is compared against the pinned
 *    engine.elf hash. The child then executes that same verified
 *    file descriptor with fexecve(2), so a TOCTOU swap of the
 *    pathname after verification cannot slip a different binary
 *    past the gate. Any mismatch fails closed: no fork, no exec,
 *    exit 203 (see fault-code note below).
 *
 *    Pinned baseline (recomputed with sha256sum, 2026-12-28):
 *      engine.elf  1ff5d1779f06e588c6443cc8c8c18960d6ea02b41913ccededb5fb55f23b3633
 *                    entry 0x401000, PT_LOAD .text R+X 0x1caef at 0x401000,
 *                    PT_LOAD .bss RW 0x12928 at 0x41e000
 *      engine.bin  d51909a0305fb66f196905d8b78ee2b1eb9d201e3d020234a1a0caae298df7ea
 *                    (117487 bytes, pinned instruction image; not an
 *                    ELF, so it is not an exec target of this gate)
 *      validation.json 7fb57c4c40050f308ab67f10c0890e3d651db9ff718476f32752635c2068810a
 *      engine.hex  dadafddddef0e74f4131eef80414e1727fc6de4aa2d0d7cdb7a4ed428c5aca6c
 *                    (25377 lines)
 *    A locally rebuilt engine.elf has a different hash and is
 *    therefore denied by this gate (exit 203), fail-closed.
 *
 * 2. Kernel filter (seccomp-bpf, in the child before exec):
 *    write(fd==1), exit(60), exit_group(231) -> ALLOW
 *    write to any other fd -> SECCOMP_RET_USER_NOTIF (parent denies
 *    with EPERM and logs it). One exception, by design: the single
 *    write of the listener fd number to the supervisor pipe, which
 *    is the only write the runner child itself makes before exec;
 *    the pipe is O_CLOEXEC, so it vanishes on exec and the target
 *    cannot write to it. engine.elf only uses write(1) and exit(60).
 *
 *    exit_group(231): KEPT, deliberately. It is a pure termination
 *    syscall -- it cannot open, write, or exec anything -- and it is
 *    what a multi-threaded runtime / libc exit() teardown uses to
 *    terminate the process group. Denying it would not shrink the
 *    kernel surface in any meaningful way, and would risk a hung
 *    child if the target tears down via exit_group instead of exit.
 *    exit(60) alone is not sufficient for that teardown path.
 *
 * Fault codes -- kept distinct, do not conflate:
 *    engine.elf attestation: exit = min(failures, 255),
 *      stdout = 278 P/F chars + newline.
 *    borrow/ABI violation: StatusBorrow = 71 (ForgeDesc /
 *      borrow.inc). 71 is never used here and never used to mimic
 *      the attestation exit contract.
 *    this gate: exit 203 = pre-exec gate denial (bad ELF, bad
 *      SHA-256, symlink, non-regular file). Distinct from 71 and
 *      from min(failures, 255), and distinct from the runner's
 *      pre-existing 2 (usage / supervisor failure), 126 (filter
 *      install failure), 127 (exec failure), and 128+signal.
 *
 * Child installs the filter before exec; everything else goes to
 * SECCOMP_RET_USER_NOTIF. Parent supervises notifications: the
 * first execve(59) is continued (it is the launch itself); every
 * other syscall, including any later execve, is denied with EPERM
 * and logged to stderr. (fexecve(2) issues execveat(322), so the
 * first execveat is likewise continued as the launch exec.) The
 * target thus runs with a write/exit-only kernel surface. Parent
 * exit status is the child's exit status (128+signal if signaled).
 * Usage: seccomp_run PROGRAM [ARGS...]
 */
#define _GNU_SOURCE
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <poll.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#ifndef __NR_seccomp
#define __NR_seccomp 317
#endif

/* Pre-exec gate denial exit code. See fault-code note above:
 * not 71 (StatusBorrow), not min(failures,255) (attestation). */
#define GATE_DENY 203

/* Pinned engine.elf baseline. Recomputed with sha256sum before
 * writing this file; do not change without re-pinning the receipt
 * in opcode-engine/pinned-baseline.txt. */
#define ENGINE_ELF_SHA256 "1ff5d1779f06e588c6443cc8c8c18960d6ea02b41913ccededb5fb55f23b3633"
#define ENGINE_ENTRY 0x401000

/* Expected PT_LOAD segments: { vaddr, filesz, memsz, flags }. */
struct expected_seg { Elf64_Addr vaddr; Elf64_Xword filesz, memsz; Elf64_Word flags; };
static const struct expected_seg expected_segs[] = {
    { 0x400000, 0xe8,    0xe8,    PF_R },
    { 0x401000, 0x1caef, 0x1caef, PF_R | PF_X },   /* .text */
    { 0x41e000, 0,       0x12928, PF_R | PF_W },   /* .bss */
};

/* ------------------------------------------------------------------ */
/* SHA-256 (FIPS 180-4), in-file so the build stays a plain cc call
 * with no -lcrypto dependency. */
/* ------------------------------------------------------------------ */
typedef struct {
    uint32_t h[8];
    uint64_t len;
    unsigned char buf[64];
    size_t buflen;
} sha256_ctx;

static uint32_t rotr32(uint32_t x, unsigned n) { return (x >> n) | (x << (32 - n)); }

static const uint32_t sha256_k[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
};

static void sha256_block(sha256_ctx *c, const unsigned char *p) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++)
        w[i] = ((uint32_t)p[i * 4] << 24) | ((uint32_t)p[i * 4 + 1] << 16) |
               ((uint32_t)p[i * 4 + 2] << 8) | (uint32_t)p[i * 4 + 3];
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint32_t s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = c->h[0], b = c->h[1], d = c->h[3], e = c->h[4];
    uint32_t f = c->h[5], g = c->h[6], h = c->h[7], cc = c->h[2];
    for (int i = 0; i < 64; i++) {
        uint32_t s1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
        uint32_t ch = (e & f) ^ (~e & g);
        uint32_t t1 = h + s1 + ch + sha256_k[i] + w[i];
        uint32_t s0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
        uint32_t mj = (a & b) ^ (a & cc) ^ (b & cc);
        uint32_t t2 = s0 + mj;
        h = g; g = f; f = e; e = d + t1; d = cc; cc = b; b = a; a = t1 + t2;
    }
    c->h[0] += a; c->h[1] += b; c->h[2] += cc; c->h[3] += d;
    c->h[4] += e; c->h[5] += f; c->h[6] += g; c->h[7] += h;
}

static void sha256_init(sha256_ctx *c) {
    static const uint32_t h0[8] = {
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    };
    memcpy(c->h, h0, sizeof(h0));
    c->len = 0; c->buflen = 0;
}

static void sha256_update(sha256_ctx *c, const unsigned char *data, size_t len) {
    c->len += len;
    while (len > 0) {
        size_t take = 64 - c->buflen;
        if (take > len) take = len;
        memcpy(c->buf + c->buflen, data, take);
        c->buflen += take; data += take; len -= take;
        if (c->buflen == 64) { sha256_block(c, c->buf); c->buflen = 0; }
    }
}

static void sha256_final(sha256_ctx *c, unsigned char out[32]) {
    uint64_t bits = c->len * 8;
    unsigned char pad = 0x80;
    sha256_update(c, &pad, 1);
    unsigned char zero = 0;
    while (c->buflen != 56) sha256_update(c, &zero, 1);
    unsigned char lenbuf[8];
    for (int i = 0; i < 8; i++) lenbuf[i] = (unsigned char)(bits >> (56 - 8 * i));
    /* Feed the length without counting it in c->len: update the
     * block directly through the buffer path. */
    for (int i = 0; i < 8; i++) {
        c->buf[c->buflen++] = lenbuf[i];
        if (c->buflen == 64) { sha256_block(c, c->buf); c->buflen = 0; }
    }
    for (int i = 0; i < 8; i++) {
        out[i * 4] = (unsigned char)(c->h[i] >> 24);
        out[i * 4 + 1] = (unsigned char)(c->h[i] >> 16);
        out[i * 4 + 2] = (unsigned char)(c->h[i] >> 8);
        out[i * 4 + 3] = (unsigned char)c->h[i];
    }
}

/* ------------------------------------------------------------------ */
/* Pre-exec gate: ELF + SHA-256 on the already-open fd. Returns 0 on
 * pass, -1 on deny (reason printed to stderr). Fail closed. */
/* ------------------------------------------------------------------ */
static int gate_check(int fd) {
    struct stat st;
    if (fstat(fd, &st) < 0) { fprintf(stderr, "seccomp_run: gate denied: fstat failed: %s\n", strerror(errno)); return -1; }
    if (!S_ISREG(st.st_mode)) { fprintf(stderr, "seccomp_run: gate denied: target is not a regular file\n"); return -1; }

    Elf64_Ehdr eh;
    if (pread(fd, &eh, sizeof(eh), 0) != (ssize_t)sizeof(eh)) {
        fprintf(stderr, "seccomp_run: gate denied: cannot read ELF header\n"); return -1;
    }
    if (memcmp(eh.e_ident, ELFMAG, SELFMAG) != 0 ||
        eh.e_ident[EI_CLASS] != ELFCLASS64 ||
        eh.e_ident[EI_DATA] != ELFDATA2LSB ||
        eh.e_type != ET_EXEC ||
        eh.e_machine != EM_X86_64 ||
        eh.e_entry != ENGINE_ENTRY ||
        eh.e_phentsize != sizeof(Elf64_Phdr) ||
        eh.e_phnum != (Elf64_Half)(sizeof(expected_segs) / sizeof(expected_segs[0]))) {
        fprintf(stderr, "seccomp_run: gate denied: ELF header mismatch (entry/type/machine/phnum)\n"); return -1;
    }

    Elf64_Phdr ph[sizeof(expected_segs) / sizeof(expected_segs[0])];
    if (pread(fd, ph, sizeof(ph), (off_t)eh.e_phoff) != (ssize_t)sizeof(ph)) {
        fprintf(stderr, "seccomp_run: gate denied: cannot read program headers\n"); return -1;
    }
    for (size_t i = 0; i < sizeof(expected_segs) / sizeof(expected_segs[0]); i++) {
        if (ph[i].p_type != PT_LOAD ||
            ph[i].p_vaddr != expected_segs[i].vaddr ||
            ph[i].p_filesz != expected_segs[i].filesz ||
            ph[i].p_memsz != expected_segs[i].memsz ||
            ph[i].p_flags != expected_segs[i].flags) {
            fprintf(stderr, "seccomp_run: gate denied: PT_LOAD segment %zu mismatch (vaddr/filesz/memsz/flags)\n", i);
            return -1;
        }
    }

    sha256_ctx ctx;
    sha256_init(&ctx);
    unsigned char buf[8192];
    off_t off = 0;
    for (;;) {
        ssize_t n = pread(fd, buf, sizeof(buf), off);
        if (n < 0) { fprintf(stderr, "seccomp_run: gate denied: read failed: %s\n", strerror(errno)); return -1; }
        if (n == 0) break;
        sha256_update(&ctx, buf, (size_t)n);
        off += n;
    }
    unsigned char digest[32];
    sha256_final(&ctx, digest);
    char hex[65];
    for (int i = 0; i < 32; i++) snprintf(hex + 2 * i, 3, "%02x", digest[i]);
    hex[64] = '\0';
    if (strcmp(hex, ENGINE_ELF_SHA256) != 0) {
        fprintf(stderr, "seccomp_run: gate denied: SHA-256 mismatch (got %s)\n", hex);
        return -1;
    }
    return 0;
}

/* ------------------------------------------------------------------ */
/* Seccomp filter and supervisor (unchanged logic, except the write
 * pin: write is allowed only to fd 1 (stdout) and to the one-time
 * supervisor pipe fd passed in; everything else notifies). */
/* ------------------------------------------------------------------ */
#ifndef __NR_pidfd_open
#define __NR_pidfd_open 434
#endif
#ifndef __NR_pidfd_getfd
#define __NR_pidfd_getfd 438
#endif
static int steal_fd(pid_t pid, int target_fd) {
    int pidfd = (int)syscall(__NR_pidfd_open, pid, 0);
    if (pidfd < 0) return -1;
    int fd = (int)syscall(__NR_pidfd_getfd, pidfd, target_fd, 0);
    close(pidfd);
    return fd;
}

/* BPF layout (indices in comments; jump offsets are relative to the
 * next instruction):
 *   0 LD arch; 1 JEQ x86-64 -> 3, else 2; 2 RET KILL_PROCESS
 *   3 LD nr; 4 JEQ write -> 5, else 10
 *   5 LD args[0]; 6 JEQ 1 -> 7 ALLOW, else 8
 *   7 RET ALLOW; 8 JEQ pipe_fd -> 9 ALLOW, else 14 USER_NOTIF
 *   9 RET ALLOW; 10 JEQ exit -> 11 ALLOW, else 12
 *   11 RET ALLOW; 12 JEQ exit_group -> 13 ALLOW, else 14
 *   13 RET ALLOW; 14 RET USER_NOTIF */
static int install_filter(int pipe_fd) {
    struct sock_filter filt[] = {
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, arch)),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, AUDIT_ARCH_X86_64, 1, 0),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __NR_write, 0, 5),
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, args[0])),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, 1, 0, 1),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (unsigned int)pipe_fd, 0, 5),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __NR_exit, 0, 1),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __NR_exit_group, 0, 1),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_USER_NOTIF),
    };
    struct sock_fprog prog = {
        .len = (unsigned short)(sizeof(filt) / sizeof(filt[0])),
        .filter = filt,
    };
    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) < 0) return -1;
    return (int)syscall(__NR_seccomp, SECCOMP_SET_MODE_FILTER,
                        SECCOMP_FILTER_FLAG_NEW_LISTENER, &prog);
}

extern char **environ;

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: seccomp_run PROGRAM [ARGS...]\n");
        return 2;
    }
    /* Pre-exec gate, on the fd itself (O_NOFOLLOW: a symlink target
     * is denied here, fail-closed, exit 203). */
    int target_fd = open(argv[1], O_RDONLY | O_NOFOLLOW);
    if (target_fd < 0) {
        fprintf(stderr, "seccomp_run: gate denied: cannot open %s: %s\n", argv[1], strerror(errno));
        return GATE_DENY;
    }
    /* Close on exec: fexecve still executes the fd, then closes it,
     * so the target does not inherit an extra open fd. */
    (void)fcntl(target_fd, F_SETFD, FD_CLOEXEC);
    if (gate_check(target_fd) != 0) {
        close(target_fd);
        return GATE_DENY;
    }
    int pipefd[2];
    if (pipe2(pipefd, O_CLOEXEC) < 0) {
        perror("pipe2");
        close(target_fd);
        return 2;
    }
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); close(target_fd); return 2; }
    if (pid == 0) {
        int listener = install_filter(pipefd[1]);
        if (listener < 0) _exit(126);
        /* write is allowed here only because the filter permits
         * the supervisor pipe fd (see install_filter). */
        if (write(pipefd[1], &listener, sizeof(listener)) != sizeof(listener))
            _exit(126);
        /* fd-pinned execution of the verified binary: no pathname
         * is re-resolved, so no TOCTOU swap can intervene. */
        fexecve(target_fd, &argv[1], environ);
        _exit(127);
    }
    close(pipefd[1]);
    close(target_fd);
    int child_listener = -1;
    ssize_t got = read(pipefd[0], &child_listener, sizeof(child_listener));
    close(pipefd[0]);
    int listener = (got == (ssize_t)sizeof(child_listener) && child_listener >= 0)
        ? steal_fd(pid, child_listener) : -1;
    if (listener < 0) {
        fprintf(stderr, "seccomp_run: no listener fd\n");
        kill(pid, SIGKILL);
        waitpid(pid, NULL, 0);
        return 2;
    }

    int execve_allowed = 0;
    long denied = 0;
    int status = 0, done = 0;
    while (!done) {
        struct pollfd pfd = { .fd = listener, .events = POLLIN };
        int pr = poll(&pfd, 1, 100);
        if (pr > 0 && (pfd.revents & POLLIN)) {
            struct seccomp_notif req;
            memset(&req, 0, sizeof(req));
            if (ioctl(listener, SECCOMP_IOCTL_NOTIF_RECV, &req) == 0) {
                struct seccomp_notif_resp resp;
                memset(&resp, 0, sizeof(resp));
                resp.id = req.id;
                if ((req.data.nr == __NR_execve || req.data.nr == __NR_execveat) && !execve_allowed) {
                    execve_allowed = 1;
                    resp.flags = SECCOMP_USER_NOTIF_FLAG_CONTINUE;
                } else {
                    denied++;
                    fprintf(stderr, "seccomp deny nr=%d pid=%u\n",
                            req.data.nr, req.pid);
                    resp.error = -EPERM;
                }
                if (ioctl(listener, SECCOMP_IOCTL_NOTIF_ID_VALID, &req.id) == 0)
                    (void)ioctl(listener, SECCOMP_IOCTL_NOTIF_SEND, &resp);
            }
        }
        pid_t w = waitpid(pid, &status, WNOHANG);
        if (w == pid) done = 1;
    }
    close(listener);
    fprintf(stderr, "seccomp execve_allowed=%d denied=%ld\n",
            execve_allowed, denied);
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return 2;
}
