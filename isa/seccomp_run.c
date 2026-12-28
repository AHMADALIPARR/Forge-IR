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
 * Child installs a seccomp-bpf filter before exec:
 *   write(1), exit(60), exit_group(231)  -> ALLOW
 *   everything else                      -> SECCOMP_RET_USER_NOTIF
 * Parent supervises notifications: the first execve(59) is continued
 * (it is the launch itself); every other syscall, including any later
 * execve, is denied with EPERM and logged to stderr. The target thus
 * runs with a write/exit-only kernel surface. Parent exit status is
 * the child's exit status (128+signal if signaled).
 * Usage: seccomp_run PROGRAM [ARGS...]
 */
#define _GNU_SOURCE
#include <errno.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <poll.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <fcntl.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#ifndef __NR_seccomp
#define __NR_seccomp 317
#endif

/* The listener fd cannot be sent with sendmsg after the filter is
 * installed (sendmsg itself would notify, and nobody supervises yet).
 * Child writes the fd number through a pipe (write is allowed);
 * parent duplicates it with pidfd_getfd. */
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

static int install_filter(void) {
    struct sock_filter filt[] = {
        /* arch must be x86-64, else kill the process */
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, arch)),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, AUDIT_ARCH_X86_64, 1, 0),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __NR_write, 0, 1),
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

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: seccomp_run PROGRAM [ARGS...]\n");
        return 2;
    }
    int pipefd[2];
    if (pipe2(pipefd, O_CLOEXEC) < 0) {
        perror("pipe2");
        return 2;
    }
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 2; }
    if (pid == 0) {
        int listener = install_filter();
        if (listener < 0) _exit(126);
        /* write is allowed; pipe is O_CLOEXEC so it vanishes on exec.
         * Listener stays open in the child (close would notify). */
        if (write(pipefd[1], &listener, sizeof(listener)) != sizeof(listener))
            _exit(126);
        execvp(argv[1], &argv[1]);
        /* execve denied/failed: write is still allowed */
        const char msg[] = "seccomp_run: exec failed\n";
        (void)!write(2, msg, sizeof(msg) - 1);
        _exit(127);
    }
    close(pipefd[1]);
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
                if (req.data.nr == __NR_execve && !execve_allowed) {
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
