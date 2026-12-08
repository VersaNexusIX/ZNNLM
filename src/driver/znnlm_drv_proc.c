#include "znnlm_drv_core.h"

int open_trusted_exec_fd(const char *path) {
    if (!path || path[0] == '\0') return -1;
    int dfd = -1;
    char base[256];
    const char *fname = NULL;
    if (path[0] == '/') {
        const char *slash = strrchr(path, '/');
        if (!slash || slash == path) return -1;
        char dir_buf[MAX_PATH_LEN];
        size_t dlen = (size_t)(slash - path);
        if (dlen >= sizeof(dir_buf)) return -1;
        memcpy(dir_buf, path, dlen);
        dir_buf[dlen] = '\0';
        dfd = open_trusted_dir_fd(dir_buf, false);
        fname = slash + 1;
    } else {
        dfd = open_parent_dir_no_symlink_checked(path, base, sizeof(base), NULL);
        fname = base;
    }
    if (dfd < 0) return -1;
    int fd = openat(dfd, fname, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    close(dfd);
    if (fd < 0) return -1;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) ||
        !is_safe_mode(&st, geteuid(), getegid(), false) || (st.st_mode & 0111) == 0) {
        close(fd);
        return -1;
    }
    return fd;
}

void exec_with_clean_env_opts(const char *bin, char *const argv[], bool user_run) {
    const char *home = getenv("HOME");
    char home_kv[MAX_PATH_LEN + 8] = {0};
    char *envp[14];
    int n = 0;
#ifdef __ANDROID__
    envp[n++] = "PATH=/data/data/com.termux/files/usr/bin:/usr/local/bin:/usr/bin:/bin";
    envp[n++] = "PREFIX=/data/data/com.termux/files/usr";
    envp[n++] = "TMPDIR=/data/data/com.termux/files/usr/tmp";
#else
    envp[n++] = "PATH=/usr/local/bin:/usr/bin:/bin";
#endif
    envp[n++] = "LC_ALL=C";
    envp[n++] = "TERM=xterm-256color";
    envp[n++] = "VK_LOADER_LAYERS_DISABLE=~all~";
    envp[n++] = "XDG_DATA_HOME=/nonexistent";
    envp[n++] = "XDG_CONFIG_HOME=/nonexistent";
    envp[n++] = "XDG_CONFIG_DIRS=/etc/xdg";
    envp[n++] = "XDG_DATA_DIRS=/usr/share";
    if (home && is_trusted_dir(home)) {
        int wh = snprintf(home_kv, sizeof(home_kv), "HOME=%s", home);
        if (wh > 0 && (size_t)wh < sizeof(home_kv)) envp[n++] = home_kv;
    }
    envp[n] = NULL;
    int bfd = open_trusted_exec_fd(bin);
    if (bfd < 0) _exit(127);
    enforce_child_sandbox();
    if (user_run) enforce_user_run_limits();
#if defined(__linux__) && defined(__ANDROID__)
    char fd_exec[64];
    int wfd = snprintf(fd_exec, sizeof(fd_exec), "/proc/self/fd/%d", bfd);
    if (wfd > 0 && (size_t)wfd < sizeof(fd_exec)) {
        execve(fd_exec, argv, envp);
    }
    close(bfd);
    _exit(127);
#elif defined(__linux__) || defined(__FreeBSD__)
    fexecve(bfd, argv, envp);
    close(bfd);
    _exit(127);
#elif defined(__APPLE__) || defined(__OpenBSD__) || defined(__NetBSD__)
    struct stat st_fd;
    struct stat st_path;
    if (fstat(bfd, &st_fd) == 0 && lstat(bin, &st_path) == 0 &&
        st_fd.st_dev == st_path.st_dev && st_fd.st_ino == st_path.st_ino) {
        close(bfd);
        execve(bin, argv, envp);
    } else {
        close(bfd);
    }
    _exit(127);
#else
    close(bfd);
    _exit(126);
#endif
}

void exec_with_clean_env(const char *bin, char *const argv[]) {
    exec_with_clean_env_opts(bin, argv, false);
}

void dump_file_stderr(const char *path) {
    int fd = open_path_no_symlink(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC, 0);
    if (fd < 0) return;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
        close(fd);
        return;
    }
    FILE *f = fdopen(fd, "r");
    if (!f) { close(fd); return; }
    char buf[512];
    size_t n = 0;
    while ((n = fread(buf, 1, sizeof(buf), f)) > 0) {
        for (size_t i = 0; i < n; i++) {
            unsigned char c = (unsigned char)buf[i];
            if (c == 0x1b || c == 0x7f || (c < 0x20 && c != '\n' && c != '\r' && c != '\t') || (c >= 0x80 && c <= 0x9f)) continue;
            fputc((int)c, stderr);
        }
    }
    fclose(f);
}

void terminate_child_bounded(pid_t pid, int *status_out) {
    if (pid <= 0) return;
    kill(-pid, SIGTERM);
    for (int i = 0; i < 50; i++) {
        pid_t r = waitpid(pid, status_out, WNOHANG);
        if (r == pid || (r < 0 && errno == ECHILD)) return;
        sleep_ms(20);
    }
    kill(-pid, SIGKILL);
    while (waitpid(pid, status_out, 0) < 0 && errno == EINTR) {}
}

int run_argv_direct(char *const argv[]) {
    pid_t pid = fork();
    if (pid < 0) die("Process fork failed");
    if (pid == 0) {
        if (setpgid(0, 0) != 0) _exit(126);
        reset_child_cleanup_state();
        exec_with_clean_env_opts(argv[0], argv, true);
    }
    (void)setpgid(pid, pid);
    int status = 0;
    long long deadline = now_ms() + 60000LL;
    while (true) {
        if (g_terminated_sig != 0) {
            terminate_child_bounded(pid, &status);
            abort_if_signaled();
        }
        pid_t r = waitpid(pid, &status, WNOHANG);
        if (r == pid) break;
        if (r < 0 && errno != EINTR) die("Process wait failed");
        if (now_ms() >= deadline) {
            terminate_child_bounded(pid, &status);
            die("Execution wall-clock timeout exceeded");
        }
        sleep_ms(20);
    }
    if (WIFSIGNALED(status)) {
        fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "ZNNLM " ZNNLM_VERSION " Runtime:" C_RESET " process terminated by signal %d\n", WTERMSIG(status));
        return 128 + WTERMSIG(status);
    }
    int code = WIFEXITED(status) ? WEXITSTATUS(status) : 1;
    if (code == 126 || code == 127) {
        fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "ZNNLM " ZNNLM_VERSION " Runtime:" C_RESET " sandbox execution failed (exit %d)\n", code);
    }
    return code;
}

static void render_pulse_bar(int frame, char *out, size_t out_sz) {
    const int width = 12;
    const int span = 3;
    int cycle = (width - span) * 2;
    int pos = frame % cycle;
    if (pos > width - span) pos = cycle - pos;
    size_t off = 0;
    if (out_sz > 0) out[0] = '\0';
    for (int i = 0; i < width && off + 1 < out_sz; i++) {
        const char *seg = (i >= pos && i < pos + span) ? (C_LIME "━" C_RESET) : (C_GRAY "·" C_RESET);
        int wrote = snprintf(out + off, out_sz - off, "%s", seg);
        if (wrote < 0 || (size_t)wrote >= out_sz - off) break;
        off += (size_t)wrote;
    }
}

int run_stage_animated(int step, int total, const char *label, const char *log_path, char *const argv[]) {
    int log_fd = open_path_no_symlink(log_path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (log_fd < 0) die("Cannot open stage log");

    long long t0 = now_ms();
    pid_t pid = fork();
    if (pid < 0) {
        close(log_fd);
        die("Process fork failed");
    }
    if (pid == 0) {
        if (setpgid(0, 0) != 0) _exit(126);
        reset_child_cleanup_state();
        dup2(log_fd, STDOUT_FILENO);
        dup2(log_fd, STDERR_FILENO);
        close(log_fd);
        exec_with_clean_env(argv[0], argv);
    }
    (void)setpgid(pid, pid);
    close(log_fd);

    int status = 0;
    int frame = 0;
    bool tty = isatty(STDOUT_FILENO);
    long long deadline = t0 + 120000LL;
    while (true) {
        if (g_terminated_sig != 0) {
            terminate_child_bounded(pid, &status);
            abort_if_signaled();
        }
        if (now_ms() >= deadline) {
            terminate_child_bounded(pid, &status);
            if (tty) printf("\r\033[2K");
            die("Build stage wall-clock timeout exceeded");
        }
        pid_t r = waitpid(pid, &status, WNOHANG);
        if (r == pid) break;
        if (r < 0 && errno != EINTR) die("Process wait failed");
        if (tty) {
            char bar[256];
            render_pulse_bar(frame++, bar, sizeof(bar));
            long long elapsed = now_ms() - t0;
            printf("\r  %s  " C_BOLD "[%d/%d]" C_RESET " %-34s " C_DIM "%4lld ms" C_RESET,
                   bar, step, total, label, elapsed);
            fflush(stdout);
        }
        sleep_ms(55);
    }

    long long elapsed = now_ms() - t0;
    int rc = WIFEXITED(status) ? WEXITSTATUS(status) : 1;
    if (tty) printf("\r\033[2K");
    if (rc == 0) {
        printf("  " C_LIME "●" C_RESET " " C_BOLD "[%d/%d]" C_RESET " %-38s " C_DIM "%4lld ms" C_RESET "\n",
               step, total, label, elapsed);
    } else {
        printf("  " C_RED "✖" C_RESET " " C_BOLD "[%d/%d]" C_RESET " %-38s " C_RED "FAILED" C_RESET "\n",
               step, total, label);
        dump_file_stderr(log_path);
    }
    fflush(stdout);
    return rc;
}

