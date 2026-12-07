#include "pty_helper.h"

#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>
#include <util.h>

static int set_cloexec(int fd) {
    int flags = fcntl(fd, F_GETFD);
    if (flags < 0) {
        return -1;
    }
    return fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
}

int age_spawn_pty(
    const char *executable,
    char *const argv[],
    int *master_fd_out,
    int *stdin_fd_out,
    int *stdout_fd_out,
    pid_t *pid_out
) {
    if (!executable || !argv || !master_fd_out || !pid_out) {
        errno = EINVAL;
        return -1;
    }

    int master_fd = -1;
    int slave_fd = -1;
    if (openpty(&master_fd, &slave_fd, NULL, NULL, NULL) != 0) {
        return -1;
    }

    // Mark both PTY ends close-on-exec immediately so concurrent threads
    // spawning other processes cannot inherit slave_fd or master_fd.
    if (set_cloexec(master_fd) != 0 || set_cloexec(slave_fd) != 0) {
        int saved_errno = errno;
        close(master_fd);
        close(slave_fd);
        errno = saved_errno;
        return -1;
    }

    int stdin_pipe[2] = { -1, -1 };
    if (stdin_fd_out != NULL) {
        if (pipe(stdin_pipe) != 0 || set_cloexec(stdin_pipe[0]) != 0 || set_cloexec(stdin_pipe[1]) != 0) {
            int saved_errno = errno;
            if (stdin_pipe[0] >= 0) close(stdin_pipe[0]);
            if (stdin_pipe[1] >= 0) close(stdin_pipe[1]);
            close(master_fd);
            close(slave_fd);
            errno = saved_errno;
            return -1;
        }
    }

    int stdout_pipe[2] = { -1, -1 };
    if (stdout_fd_out != NULL) {
        if (pipe(stdout_pipe) != 0 || set_cloexec(stdout_pipe[0]) != 0 || set_cloexec(stdout_pipe[1]) != 0) {
            int saved_errno = errno;
            if (stdout_pipe[0] >= 0) close(stdout_pipe[0]);
            if (stdout_pipe[1] >= 0) close(stdout_pipe[1]);
            if (stdin_pipe[0] >= 0) close(stdin_pipe[0]);
            if (stdin_pipe[1] >= 0) close(stdin_pipe[1]);
            close(master_fd);
            close(slave_fd);
            errno = saved_errno;
            return -1;
        }
    }

    // Disable local echo on the slave PTY; fail closed if termios cannot be applied.
    struct termios tio;
    if (tcgetattr(slave_fd, &tio) != 0) {
        int saved_errno = errno;
        if (stdout_pipe[0] >= 0) close(stdout_pipe[0]);
        if (stdout_pipe[1] >= 0) close(stdout_pipe[1]);
        if (stdin_pipe[0] >= 0) close(stdin_pipe[0]);
        if (stdin_pipe[1] >= 0) close(stdin_pipe[1]);
        close(master_fd);
        close(slave_fd);
        errno = saved_errno;
        return -1;
    }
    tio.c_lflag &= (tcflag_t)~(ECHO | ECHOE | ECHOK | ECHONL);
    if (tcsetattr(slave_fd, TCSANOW, &tio) != 0) {
        int saved_errno = errno;
        if (stdout_pipe[0] >= 0) close(stdout_pipe[0]);
        if (stdout_pipe[1] >= 0) close(stdout_pipe[1]);
        if (stdin_pipe[0] >= 0) close(stdin_pipe[0]);
        if (stdin_pipe[1] >= 0) close(stdin_pipe[1]);
        close(master_fd);
        close(slave_fd);
        errno = saved_errno;
        return -1;
    }

    pid_t pid = fork();
    if (pid < 0) {
        int saved_errno = errno;
        close(master_fd);
        close(slave_fd);
        if (stdin_pipe[0] >= 0) close(stdin_pipe[0]);
        if (stdin_pipe[1] >= 0) close(stdin_pipe[1]);
        if (stdout_pipe[0] >= 0) close(stdout_pipe[0]);
        if (stdout_pipe[1] >= 0) close(stdout_pipe[1]);
        errno = saved_errno;
        return -1;
    }

    if (pid == 0) {
        // Child process: async-signal-safe POSIX calls only before execv.
        close(master_fd);
        if (stdin_pipe[1] >= 0) {
            close(stdin_pipe[1]);
        }
        if (stdout_pipe[0] >= 0) {
            close(stdout_pipe[0]);
        }

        if (setsid() < 0) {
            _exit(126);
        }
        if (ioctl(slave_fd, TIOCSCTTY, 0) < 0) {
            _exit(126);
        }

        // Note: dup2 clears FD_CLOEXEC on target descriptors 0, 1, 2.
        if (stdin_pipe[0] >= 0) {
            if (dup2(stdin_pipe[0], STDIN_FILENO) < 0) _exit(126);
            if (stdin_pipe[0] > STDERR_FILENO) close(stdin_pipe[0]);
        } else {
            if (dup2(slave_fd, STDIN_FILENO) < 0) _exit(126);
        }

        if (stdout_pipe[1] >= 0) {
            if (dup2(stdout_pipe[1], STDOUT_FILENO) < 0) _exit(126);
            if (stdout_pipe[1] > STDERR_FILENO) close(stdout_pipe[1]);
        } else {
            if (dup2(slave_fd, STDOUT_FILENO) < 0) _exit(126);
        }

        if (dup2(slave_fd, STDERR_FILENO) < 0) {
            _exit(126);
        }

        if (slave_fd > STDERR_FILENO) {
            close(slave_fd);
        }

        // Close any stray descriptors above STDERR_FILENO lacking FD_CLOEXEC.
        int max_fd = getdtablesize();
        if (max_fd < 0 || max_fd > 4096) {
            max_fd = 4096;
        }
        for (int fd = STDERR_FILENO + 1; fd < max_fd; fd++) {
            close(fd);
        }

        execv(executable, argv);
        _exit(127);
    }

    // Parent process.
    close(slave_fd);
    if (stdin_pipe[0] >= 0) {
        close(stdin_pipe[0]);
    }
    if (stdout_pipe[1] >= 0) {
        close(stdout_pipe[1]);
    }

    *master_fd_out = master_fd;
    if (stdin_fd_out != NULL) {
        *stdin_fd_out = stdin_pipe[1];
    }
    if (stdout_fd_out != NULL) {
        *stdout_fd_out = stdout_pipe[0];
    }
    *pid_out = pid;
    return 0;
}
