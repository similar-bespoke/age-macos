#pragma once

#include <sys/types.h>

// Spawns `executable` attached to a fresh isolated pseudo-terminal (PTY) with
// local echo disabled fail-closed and FD_CLOEXEC set on every descriptor.
//
// If `stdin_fd_out` is non-null, a pipe is attached to the child's STDIN so
// plaintext can be streamed from memory while `/dev/tty` receives the
// passphrase. If `stdout_fd_out` is non-null, a pipe is attached to the child's
// STDOUT so decrypted plaintext can be captured in RAM.
//
// Returns 0 on success and populates `*master_fd_out`, optional pipe fds, and
// `*pid_out`. Returns -1 on error with `errno` set.
int age_spawn_pty(
    const char *executable,
    char *const argv[],
    int *master_fd_out,
    int *stdin_fd_out,
    int *stdout_fd_out,
    pid_t *pid_out
);
