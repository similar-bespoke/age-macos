#ifndef PTY_HELPER_H
#define PTY_HELPER_H

#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Spawns `executable` directly via `execv` (no shell) attached to a new private
/// pseudo-terminal (PTY) as its controlling terminal.
///
/// - Parameters:
///   - executable: Absolute path to the binary.
///   - argv: NULL-terminated argument array (`argv[0]` should be executable).
///   - master_fd_out: Receives the master PTY file descriptor on success.
///   - stdin_fd_out: Optional. If non-NULL, stdin is redirected to a separate pipe
///     whose write end is returned here (keeping /dev/tty on slave_fd for passphrases).
///   - stdout_fd_out: Optional. If non-NULL, stdout is redirected to a separate pipe
///     whose read end is returned here (keeping TTY prompts/stderr on master_fd).
///   - pid_out: Receives the child PID on success.
/// - Returns: 0 on success, or -1 on error (with `errno` set).
int age_spawn_pty(
    const char *executable,
    char *const argv[],
    int *master_fd_out,
    int *stdin_fd_out,
    int *stdout_fd_out,
    pid_t *pid_out
);

#ifdef __cplusplus
}
#endif

#endif /* PTY_HELPER_H */
