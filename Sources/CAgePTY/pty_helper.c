#include "pty_helper.h"

#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>
#include <util.h>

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

    fcntl(master_fd, F_SETFD, FD_CLOEXEC);

    int stdin_pipe[2] = { -1, -1 };
    if (stdin_fd_out != NULL) {
        if (pipe(stdin_pipe) != 0) {
            int saved_errno = errno;
            close(master_fd);
            close(slave_fd);
            errno = saved_errno;
            return -1;
        }
        fcntl(stdin_pipe[1], F_SETFD, FD_CLOEXEC);
    }

    int stdout_pipe[2] = { -1, -1 };
    if (stdout_fd_out != NULL) {
        if (pipe(stdout_pipe) != 0) {
            int saved_errno = errno;
            close(master_fd);
            close(slave_fd);
            if (stdin_pipe[0] >= 0) close(stdin_pipe[0]);
            if (stdin_pipe[1] >= 0) close(stdin_pipe[1]);
            errno = saved_errno;
            return -1;
        }
        fcntl(stdout_pipe[0], F_SETFD, FD_CLOEXEC);
    }

    // Disable local echo on the slave PTY so passphrases are never echoed back.
    struct termios tio;
    if (tcgetattr(slave_fd, &tio) == 0) {
        tio.c_lflag &= (tcflag_t)~(ECHO | ECHOE | ECHOK | ECHONL);
        tcsetattr(slave_fd, TCSANOW, &tio);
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
        // Child process: async-signal-safe calls only before execv.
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

        if (stdin_pipe[0] >= 0) {
            dup2(stdin_pipe[0], STDIN_FILENO);
            close(stdin_pipe[0]);
        } else {
            dup2(slave_fd, STDIN_FILENO);
        }

        if (stdout_pipe[1] >= 0) {
            dup2(stdout_pipe[1], STDOUT_FILENO);
            close(stdout_pipe[1]);
        } else {
            dup2(slave_fd, STDOUT_FILENO);
        }
        dup2(slave_fd, STDERR_FILENO);

        if (slave_fd > STDERR_FILENO) {
            close(slave_fd);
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
