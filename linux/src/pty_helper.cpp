#include "pty_helper.h"

#include <errno.h>
#include <fcntl.h>
#include <pty.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

namespace {

int setCloexec(int fd) {
    const int flags = fcntl(fd, F_GETFD);
    if (flags < 0)
        return -1;
    return fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
}

void closeIfOpen(int fd) {
    if (fd >= 0)
        close(fd);
}

} // namespace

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
    if (openpty(&master_fd, &slave_fd, nullptr, nullptr, nullptr) != 0)
        return -1;

    // Mark both PTY ends close-on-exec immediately so concurrent threads
    // spawning other processes cannot inherit either descriptor.
    if (setCloexec(master_fd) != 0 || setCloexec(slave_fd) != 0) {
        const int saved = errno;
        close(master_fd);
        close(slave_fd);
        errno = saved;
        return -1;
    }

    int stdin_pipe[2] = {-1, -1};
    if (stdin_fd_out != nullptr) {
        if (pipe2(stdin_pipe, O_CLOEXEC) != 0) {
            const int saved = errno;
            close(master_fd);
            close(slave_fd);
            errno = saved;
            return -1;
        }
    }

    int stdout_pipe[2] = {-1, -1};
    if (stdout_fd_out != nullptr) {
        if (pipe2(stdout_pipe, O_CLOEXEC) != 0) {
            const int saved = errno;
            closeIfOpen(stdin_pipe[0]);
            closeIfOpen(stdin_pipe[1]);
            close(master_fd);
            close(slave_fd);
            errno = saved;
            return -1;
        }
    }

    // Disable local echo on the slave PTY; fail closed if termios cannot be applied.
    struct termios tio;
    if (tcgetattr(slave_fd, &tio) != 0) {
        const int saved = errno;
        closeIfOpen(stdout_pipe[0]);
        closeIfOpen(stdout_pipe[1]);
        closeIfOpen(stdin_pipe[0]);
        closeIfOpen(stdin_pipe[1]);
        close(master_fd);
        close(slave_fd);
        errno = saved;
        return -1;
    }
    tio.c_lflag &= static_cast<tcflag_t>(~(ECHO | ECHOE | ECHOK | ECHONL));
    if (tcsetattr(slave_fd, TCSANOW, &tio) != 0) {
        const int saved = errno;
        closeIfOpen(stdout_pipe[0]);
        closeIfOpen(stdout_pipe[1]);
        closeIfOpen(stdin_pipe[0]);
        closeIfOpen(stdin_pipe[1]);
        close(master_fd);
        close(slave_fd);
        errno = saved;
        return -1;
    }

    const pid_t pid = fork();
    if (pid < 0) {
        const int saved = errno;
        close(master_fd);
        close(slave_fd);
        closeIfOpen(stdin_pipe[0]);
        closeIfOpen(stdin_pipe[1]);
        closeIfOpen(stdout_pipe[0]);
        closeIfOpen(stdout_pipe[1]);
        errno = saved;
        return -1;
    }

    if (pid == 0) {
        // Child process: async-signal-safe POSIX calls only before execv.
        close(master_fd);
        closeIfOpen(stdin_pipe[1]);
        closeIfOpen(stdout_pipe[0]);

        if (setsid() < 0)
            _exit(126);
        if (ioctl(slave_fd, TIOCSCTTY, 0) < 0)
            _exit(126);

        // dup2 clears FD_CLOEXEC on target descriptors 0, 1, 2.
        if (stdin_pipe[0] >= 0) {
            if (dup2(stdin_pipe[0], STDIN_FILENO) < 0)
                _exit(126);
            if (stdin_pipe[0] > STDERR_FILENO)
                close(stdin_pipe[0]);
        } else {
            if (dup2(slave_fd, STDIN_FILENO) < 0)
                _exit(126);
        }

        if (stdout_pipe[1] >= 0) {
            if (dup2(stdout_pipe[1], STDOUT_FILENO) < 0)
                _exit(126);
            if (stdout_pipe[1] > STDERR_FILENO)
                close(stdout_pipe[1]);
        } else {
            if (dup2(slave_fd, STDOUT_FILENO) < 0)
                _exit(126);
        }

        if (dup2(slave_fd, STDERR_FILENO) < 0)
            _exit(126);

        if (slave_fd > STDERR_FILENO)
            close(slave_fd);

        // Close any stray descriptors above STDERR_FILENO lacking FD_CLOEXEC.
        long max_fd = sysconf(_SC_OPEN_MAX);
        if (max_fd < 0 || max_fd > 4096)
            max_fd = 4096;
        for (int fd = STDERR_FILENO + 1; fd < static_cast<int>(max_fd); ++fd)
            close(fd);

        execv(executable, argv);
        _exit(127);
    }

    // Parent process.
    close(slave_fd);
    closeIfOpen(stdin_pipe[0]);
    closeIfOpen(stdout_pipe[1]);

    *master_fd_out = master_fd;
    if (stdin_fd_out != nullptr)
        *stdin_fd_out = stdin_pipe[1];
    if (stdout_fd_out != nullptr)
        *stdout_fd_out = stdout_pipe[0];
    *pid_out = pid;
    return 0;
}
