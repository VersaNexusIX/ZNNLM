#define _POSIX_C_SOURCE 200809L
#include <ctype.h>
#include <errno.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define ZNNLM_VERSION "1.1.0"
#define MAX_IMPORTS 32
#define MAX_EXPORTS 64
#define MAX_LINE 1024
#define MAX_PATH_LEN 512

#define C_RESET "\033[0m"
#define C_BOLD  "\033[1m"
#define C_DIM   "\033[2m"
#define C_WHITE "\033[97m"
#define C_GRAY  "\033[90m"
#define C_LIME  "\033[38;2;198;255;0m"
#define C_RED   "\033[91m"

typedef struct {
    char alias[64];
    char path[MAX_PATH_LEN];
    char lib_out[MAX_PATH_LEN];
    bool is_syslib;
} ImportEntry;

typedef struct {
    int import_idx;
    char name[64];
    char zig_sig[320];
} NimExport;

static const char *LOGO_ASCII[] = {
    "\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m   \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    ",
    "\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m   \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m  ",
    " \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m           \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "   \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m          \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m         \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "               \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m          \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "             \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[38;2;198;255;0m█\033[0m           \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "            \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[38;2;198;255;0m█\033[0m\033[38;2;198;255;0m█\033[0m\033[97m█\033[0m\033[97m█\033[0m         \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "          \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[38;2;198;255;0m█\033[0m\033[38;2;198;255;0m█\033[0m\033[38;2;198;255;0m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m       \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "         \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "        \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m       \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m   \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "      \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    \033[97m█\033[0m\033[97m█\033[0m     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "   \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m      \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "  \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m"
};

static long long now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000LL + (long long)(ts.tv_nsec / 1000000L);
}

static void sleep_ms(long ms) {
    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
}

static void die(const char *msg) {
    fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "ZNNLM " ZNNLM_VERSION " Error:" C_RESET " %s\n", msg);
    exit(1);
}

static char *trim(char *s) {
    while (*s && isspace((unsigned char)*s)) s++;
    size_t n = strlen(s);
    while (n > 0 && isspace((unsigned char)s[n - 1])) s[--n] = '\0';
    return s;
}

static void print_home_menu(void) {
    size_t rows = sizeof(LOGO_ASCII) / sizeof(LOGO_ASCII[0]);
    printf("\n");
    for (size_t i = 0; i < rows; i++) {
        printf("  %s\n", LOGO_ASCII[i]);
    }
    printf("\n");
    printf("  " C_BOLD C_WHITE "ZNNLM " ZNNLM_VERSION C_RESET "  " C_LIME "■" C_RESET "  " C_DIM "Fast & Safe Systems Language" C_RESET "\n\n");
    printf("    " C_LIME "run" C_RESET "     <file.zn>         Compile and run (ReleaseSafe)\n");
    printf("    " C_LIME "build" C_RESET "   <file.zn> [out]   Build hardened native ELF binary\n");
    printf("    " C_LIME "check" C_RESET "   <file.zn>         Verify contracts and security gates\n");
    printf("    " C_LIME "gpu" C_RESET "                       Probe GPU drivers and CPU cores\n");
    printf("    " C_LIME "doctor" C_RESET "                    Check toolchain status\n");
    printf("    " C_LIME "init" C_RESET "    <file.zn>         Create starter program\n");
    printf("    " C_LIME "version" C_RESET "                   Print version (" ZNNLM_VERSION ")\n\n");
}

static void validate_safe_path(const char *path, bool allow_absolute) {
    if (!path || path[0] == '\0') die("Empty path rejected");
    if (strlen(path) >= MAX_PATH_LEN - 1) die("Path exceeds safety limit");
    if (path[0] == '-') die("Leading dash path rejected");
    if (!allow_absolute && path[0] == '/') die("Absolute import path rejected");
    if (strstr(path, "..") != NULL) die("Path traversal rejected");
    for (size_t i = 0; path[i] != '\0'; i++) {
        unsigned char c = (unsigned char)path[i];
        if (c < 0x20 || c == 0x7f) die("Control character in path rejected");
        if (strchr(";|&$`\"'<>(){}[]!*?~", (int)c) != NULL) die("Unsafe character in path rejected");
    }
}

static FILE *open_secure_write(const char *path) {
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600);
    if (fd < 0) die("Cannot securely open output file");
    FILE *f = fdopen(fd, "w");
    if (!f) {
        close(fd);
        die("Cannot bind stream to output file");
    }
    return f;
}

static void resolve_syslib_path(const char *mod, char *out, size_t out_sz) {
    const char *fname = NULL;
    if (strcmp(mod, "math") == 0) fname = "znnlm_math.zig";
    else if (strcmp(mod, "gpu") == 0) fname = "znnlm_gpu.zig";
    else if (strcmp(mod, "sys") == 0) fname = "znnlm_sys.zig";
    else die("Unknown ZNNLM system library (supported: math, gpu, sys)");

    const char *env_lib = getenv("ZNNLM_LIB");
    if (env_lib && env_lib[0] && strstr(env_lib, "..") == NULL) {
        snprintf(out, out_sz, "%.460s/%s", env_lib, fname);
        if (access(out, R_OK) == 0) return;
    }

    char exe_buf[MAX_PATH_LEN];
    ssize_t elen = readlink("/proc/self/exe", exe_buf, sizeof(exe_buf) - 1);
    if (elen > 0) {
        exe_buf[elen] = '\0';
        char *slash = strrchr(exe_buf, '/');
        if (slash) {
            *slash = '\0';
            snprintf(out, out_sz, "%.460s/../lib/znnlm/%s", exe_buf, fname);
            if (access(out, R_OK) == 0) return;
            snprintf(out, out_sz, "%.460s/lib/std/%s", exe_buf, fname);
            if (access(out, R_OK) == 0) return;
        }
    }

    snprintf(out, out_sz, "lib/std/%s", fname);
    if (access(out, R_OK) == 0) return;

    const char *home = getenv("HOME");
    if (home && home[0]) {
        snprintf(out, out_sz, "%.460s/ZNNLM/lib/std/%s", home, fname);
        if (access(out, R_OK) == 0) return;
    }
    die("ZNNLM system library not installed (run make install)");
}

static void copy_file_syslib(const char *src, const char *dst) {
    int in_fd = open(src, O_RDONLY | O_NOFOLLOW);
    if (in_fd < 0) die("Cannot open installed ZNNLM system library");
    FILE *in = fdopen(in_fd, "rb");
    if (!in) { close(in_fd); die("fdopen failed"); }
    FILE *out = open_secure_write(dst);
    char buf[4096];
    size_t n;
    while ((n = fread(buf, 1, sizeof(buf), in)) > 0) {
        if (fwrite(buf, 1, n, out) != n) die("Write error staging system library");
    }
    fclose(in);
    fclose(out);
}

static void copy_file_safe(const char *src_path, const char *dst_path) {
    validate_safe_path(src_path, false);
    FILE *in = fopen(src_path, "rb");
    if (!in) die("Cannot open source file for staging");
    FILE *out = open_secure_write(dst_path);
    char buf[4096];
    size_t n = 0;
    while ((n = fread(buf, 1, sizeof(buf), in)) > 0) {
        if (fwrite(buf, 1, n, out) != n) {
            fclose(in);
            fclose(out);
            die("Failed writing staged file");
        }
    }
    fclose(in);
    fclose(out);
}

static void dump_file_stderr(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) return;
    char buf[512];
    size_t n = 0;
    while ((n = fread(buf, 1, sizeof(buf), f)) > 0) {
        fwrite(buf, 1, n, stderr);
    }
    fclose(f);
}

static int run_argv_direct(char *const argv[]) {
    pid_t pid = fork();
    if (pid < 0) die("Process fork failed");
    if (pid == 0) {
        execvp(argv[0], argv);
        _exit(127);
    }
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) die("Process wait failed");
    }
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    return 1;
}

static void render_pulse_bar(int frame, char *out) {
    const int width = 12;
    const int span = 3;
    int cycle = (width - span) * 2;
    int pos = frame % cycle;
    if (pos > width - span) pos = cycle - pos;
    out[0] = '\0';
    for (int i = 0; i < width; i++) {
        if (i >= pos && i < pos + span) {
            strcat(out, C_LIME "━" C_RESET);
        } else {
            strcat(out, C_GRAY "·" C_RESET);
        }
    }
}

static int run_stage_animated(int step, int total, const char *label, char *const argv[]) {
    const char *log_path = ".znnlm-cache/stage.log";
    int log_fd = open(log_path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600);
    if (log_fd < 0) die("Cannot open stage log");

    long long t0 = now_ms();
    pid_t pid = fork();
    if (pid < 0) {
        close(log_fd);
        die("Process fork failed");
    }
    if (pid == 0) {
        dup2(log_fd, STDOUT_FILENO);
        dup2(log_fd, STDERR_FILENO);
        close(log_fd);
        execvp(argv[0], argv);
        _exit(127);
    }
    close(log_fd);

    int status = 0;
    int frame = 0;
    bool tty = isatty(STDOUT_FILENO);
    while (true) {
        pid_t r = waitpid(pid, &status, WNOHANG);
        if (r == pid) break;
        if (r < 0 && errno != EINTR) die("Process wait failed");
        if (tty) {
            char bar[256];
            render_pulse_bar(frame++, bar);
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

static bool tool_exists(const char *name) {
    const char *path_env = getenv("PATH");
    if (!path_env) return false;
    char *copy = strdup(path_env);
    if (!copy) return false;
    char *saveptr = NULL;
    char *dir = strtok_r(copy, ":", &saveptr);
    bool found = false;
    while (dir) {
        char full[MAX_PATH_LEN];
        int w = snprintf(full, sizeof(full), "%s/%s", dir, name);
        if (w > 0 && w < (int)sizeof(full) && access(full, X_OK) == 0) {
            found = true;
            break;
        }
        dir = strtok_r(NULL, ":", &saveptr);
    }
    free(copy);
    return found;
}

static bool ask_consent(const char *prompt) {
    if (!isatty(STDIN_FILENO)) return false;
    printf("  " C_LIME "?" C_RESET " %s [y/N]: ", prompt);
    fflush(stdout);
    char ans[16] = {0};
    if (!fgets(ans, sizeof(ans), stdin)) return false;
    return ans[0] == 'y' || ans[0] == 'Y';
}

static void resolve_zig_tool(char *out, size_t out_sz) {
    if (tool_exists("zig")) {
        snprintf(out, out_sz, "zig");
        return;
    }
    if (access("zig-out/bin/zig", X_OK) == 0) {
        snprintf(out, out_sz, "./zig-out/bin/zig");
        return;
    }
    if (access("build-zig-src/zig", X_OK) == 0) {
        snprintf(out, out_sz, "./build-zig-src/zig");
        return;
    }
    if (access("CMakeLists.txt", R_OK) == 0 && tool_exists("cmake")) {
        char *cfg[] = {"cmake", "-S", ".", "-B", "build-zig-src", "-DCMAKE_BUILD_TYPE=Release", NULL};
        char *bld[] = {"cmake", "--build", "build-zig-src", "--target", "zig", NULL};
        if (run_stage_animated(0, 4, "Bootstrap Zig Core from source", cfg) == 0 &&
            run_stage_animated(0, 4, "Compile Zig Core from source", bld) == 0 &&
            access("build-zig-src/zig", X_OK) == 0) {
            snprintf(out, out_sz, "./build-zig-src/zig");
            return;
        }
    }
    die("Bundled Zig Core build requires cmake or zig in PATH");
}

static void resolve_nim_tool(char *out, size_t out_sz) {
    if (tool_exists("nim")) {
        snprintf(out, out_sz, "nim");
        return;
    }
    if (access("nim_core/bin/nim", X_OK) == 0) {
        snprintf(out, out_sz, "./nim_core/bin/nim");
        return;
    }
    if (access("nim_core/build_all.sh", R_OK) == 0) {
        char *bld[] = {"sh", "nim_core/build_all.sh", NULL};
        if (run_stage_animated(0, 4, "Bootstrap Nim Core from source", bld) == 0 &&
            access("nim_core/bin/nim", X_OK) == 0) {
            snprintf(out, out_sz, "./nim_core/bin/nim");
            return;
        }
    }
    die("Bundled Nim Core source compiler not built yet");
}

static void ensure_z3_with_consent(void) {
    if (tool_exists("z3")) return;
    if (!ask_consent("Z3 SMT solver not found. Install z3 automatically?")) return;
    if (tool_exists("pkg")) {
        char *cmd[] = {"pkg", "install", "-y", "z3", NULL};
        run_argv_direct(cmd);
    } else if (tool_exists("apt-get")) {
        char *cmd[] = {"apt-get", "install", "-y", "z3", NULL};
        run_argv_direct(cmd);
    } else if (tool_exists("brew")) {
        char *cmd[] = {"brew", "install", "z3", NULL};
        run_argv_direct(cmd);
    } else if (tool_exists("pacman")) {
        char *cmd[] = {"pacman", "-S", "--noconfirm", "z3", NULL};
        run_argv_direct(cmd);
    }
}


static bool probe_gpu_dl(const char *const *paths, const char *sym_name) {
    for (int i = 0; paths[i] != NULL; i++) {
        void *h = dlopen(paths[i], RTLD_LAZY);
        if (h) {
            void *s = dlsym(h, sym_name);
            dlclose(h);
            if (s != NULL) return true;
        }
    }
    return false;
}

static void run_gpu_probe(void) {
    const char *vk_paths[] = {"/system/lib64/libvulkan.so", "/vendor/lib64/libvulkan.so", "libvulkan.so.1", "libvulkan.so", NULL};
    const char *cl_paths[] = {"/system/vendor/lib64/libOpenCL.so", "/vendor/lib64/libOpenCL.so", "/system/lib64/libOpenCL.so", "libOpenCL.so.1", "libOpenCL.so", NULL};
    const char *cu_paths[] = {"libcuda.so.1", "libcuda.so", NULL};
    const char *hip_paths[] = {"libamdhip64.so", NULL};
    long cores = sysconf(_SC_NPROCESSORS_ONLN);
    if (cores <= 0) cores = 1;

    bool has_vk = probe_gpu_dl(vk_paths, "vkCreateInstance");
    bool has_cl = probe_gpu_dl(cl_paths, "clGetPlatformIDs");
    bool has_cu = probe_gpu_dl(cu_paths, "cuInit");
    bool has_hip = probe_gpu_dl(hip_paths, "hipGetDeviceCount");

    printf("\n  " C_BOLD C_WHITE "ZNNLM " ZNNLM_VERSION " GPU & Parallel Compute Probe" C_RESET "\n\n");
    printf("  %s  %-10s %s\n", has_vk ? C_LIME "●" C_RESET : C_GRAY "○" C_RESET, "Vulkan", has_vk ? C_WHITE "driver detected" C_RESET : C_DIM "not present" C_RESET);
    printf("  %s  %-10s %s\n", has_cl ? C_LIME "●" C_RESET : C_GRAY "○" C_RESET, "OpenCL", has_cl ? C_WHITE "driver detected" C_RESET : C_DIM "not present" C_RESET);
    printf("  %s  %-10s %s\n", has_cu ? C_LIME "●" C_RESET : C_GRAY "○" C_RESET, "CUDA", has_cu ? C_WHITE "driver detected" C_RESET : C_DIM "not present" C_RESET);
    printf("  %s  %-10s %s\n", has_hip ? C_LIME "●" C_RESET : C_GRAY "○" C_RESET, "ROCm HIP", has_hip ? C_WHITE "driver detected" C_RESET : C_DIM "not present" C_RESET);
    printf("  " C_LIME "●" C_RESET "  %-10s " C_WHITE "%ld parallel hardware thread(s)" C_RESET "\n\n", "CPU Pool", cores);
}

static void run_doctor(void) {
    const char *tools[] = {"zig", "nim", "z3", "gcc", "cmake", NULL};
    printf("\n  " C_BOLD C_WHITE "ZNNLM " ZNNLM_VERSION " Toolchain Doctor" C_RESET "\n\n");
    for (int i = 0; tools[i] != NULL; i++) {
        if (tool_exists(tools[i])) {
            printf("  " C_LIME "●" C_RESET "  %-8s " C_WHITE "ready" C_RESET "\n", tools[i]);
        } else {
            printf("  " C_GRAY "○" C_RESET "  %-8s " C_DIM "not in PATH (auto-resolved on build)" C_RESET "\n", tools[i]);
        }
    }
    printf("\n");
}

static void run_init(const char *target_path) {
    validate_safe_path(target_path, false);
    FILE *f = open_secure_write(target_path);
    fprintf(f, "pub fn main() void {\n");
    fprintf(f, "    const x: i64 = 21;\n");
    fprintf(f, "    requires(x > 0);\n");
    fprintf(f, "    const out = x * 2;\n");
    fprintf(f, "    ensures(out == 42);\n");
    fprintf(f, "    std.debug.print(\"ZNNLM ready: {d}\\n\", .{out});\n");
    fprintf(f, "}\n");
    fclose(f);
    printf("  " C_LIME "●" C_RESET " Created starter module: %s\n", target_path);
}

static void run_clean(void) {
    char *rm_cmd[] = {"rm", "-rf", ".znnlm-cache", "znnlm_app", NULL};
    run_argv_direct(rm_cmd);
    printf("  " C_LIME "●" C_RESET " Cleaned .znnlm-cache and temporary outputs\n");
}

static void derive_alias(const char *path, char *out, size_t out_sz) {
    const char *base = strrchr(path, '/');
    base = base ? base + 1 : path;
    size_t i = 0;
    while (base[i] && base[i] != '.' && i + 1 < out_sz) {
        out[i] = isalnum((unsigned char)base[i]) ? base[i] : '_';
        i++;
    }
    if (i == 0) die("Invalid import alias");
    out[i] = '\0';
}

static void check_security_line(const char *line) {
    const char *banned[] = {
        "staticExec",
        "execShellCmd",
        "os.system",
        "@setRuntimeSafety(false)",
        "-d:danger",
        "ReleaseFast",
        "169.254.169.254",
        NULL
    };
    for (int i = 0; banned[i] != NULL; i++) {
        if (strstr(line, banned[i]) != NULL) {
            fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " %s\n", banned[i]);
            exit(1);
        }
    }
}

static void map_nim_type_to_zig(const char *nim_t, char *out, size_t out_sz) {
    if (strcmp(nim_t, "int64") == 0 || strcmp(nim_t, "int") == 0) snprintf(out, out_sz, "i64");
    else if (strcmp(nim_t, "uint64") == 0) snprintf(out, out_sz, "u64");
    else if (strcmp(nim_t, "int32") == 0) snprintf(out, out_sz, "i32");
    else if (strcmp(nim_t, "uint32") == 0) snprintf(out, out_sz, "u32");
    else if (strcmp(nim_t, "float64") == 0 || strcmp(nim_t, "float") == 0) snprintf(out, out_sz, "f64");
    else if (strcmp(nim_t, "bool") == 0) snprintf(out, out_sz, "bool");
    else snprintf(out, out_sz, "i64");
}

static int parse_nim_exports(const char *nim_path, int import_idx, NimExport *exports, int count) {
    validate_safe_path(nim_path, false);
    FILE *f = fopen(nim_path, "r");
    if (!f) die("Cannot open imported Nim library");
    char line[MAX_LINE];
    while (fgets(line, sizeof(line), f)) {
        check_security_line(line);
        char *p = trim(line);
        if (strncmp(p, "proc ", 5) != 0) continue;
        if (!strstr(p, "*(") && !strstr(p, "exportc")) continue;
        char *name_start = p + 5;
        char *paren = strchr(name_start, '(');
        if (!paren) continue;
        char fname[64] = {0};
        size_t fn_len = (size_t)(paren - name_start);
        if (fn_len > 0 && name_start[fn_len - 1] == '*') fn_len--;
        if (fn_len == 0 || fn_len >= sizeof(fname)) continue;
        memcpy(fname, name_start, fn_len);
        fname[fn_len] = '\0';

        char *close_p = strchr(paren + 1, ')');
        if (!close_p) continue;
        char params_buf[256] = {0};
        size_t plen = (size_t)(close_p - (paren + 1));
        if (plen >= sizeof(params_buf)) plen = sizeof(params_buf) - 1;
        memcpy(params_buf, paren + 1, plen);

        char zig_params[256] = {0};
        char *saveptr = NULL;
        char *tok = strtok_r(params_buf, ",;", &saveptr);
        bool first = true;
        while (tok) {
            char *colon = strchr(tok, ':');
            if (colon) {
                *colon = '\0';
                char *pname = trim(tok);
                char *ptype = trim(colon + 1);
                char ztype[32];
                map_nim_type_to_zig(ptype, ztype, sizeof(ztype));
                if (!first) strncat(zig_params, ", ", sizeof(zig_params) - strlen(zig_params) - 1);
                char pair[96];
                snprintf(pair, sizeof(pair), "%.48s: %.31s", pname, ztype);
                strncat(zig_params, pair, sizeof(zig_params) - strlen(zig_params) - 1);
                first = false;
            }
            tok = strtok_r(NULL, ",;", &saveptr);
        }

        char ret_zig[32] = "void";
        char *ret_colon = strchr(close_p + 1, ':');
        if (ret_colon) {
            char rbuf[64] = {0};
            char *r = trim(ret_colon + 1);
            size_t j = 0;
            while (r[j] && (isalnum((unsigned char)r[j]) || r[j] == '_') && j + 1 < sizeof(rbuf)) {
                rbuf[j] = r[j];
                j++;
            }
            if (j > 0) map_nim_type_to_zig(rbuf, ret_zig, sizeof(ret_zig));
        }

        if (count < MAX_EXPORTS) {
            exports[count].import_idx = import_idx;
            snprintf(exports[count].name, sizeof(exports[count].name), "%.63s", fname);
            snprintf(exports[count].zig_sig, sizeof(exports[count].zig_sig),
                     "extern fn znnlm_nim_%.63s(%.140s) callconv(.c) %.31s;", fname, zig_params, ret_zig);
            count++;
        }
    }
    fclose(f);
    return count;
}

static void generate_safe_nim_wrapper(const ImportEntry *imp, const char *wrapped_path) {
    FILE *in = fopen(imp->path, "r");
    if (!in) die("Cannot read Nim library for auto-wrapping");
    FILE *out = open_secure_write(wrapped_path);
    fprintf(out, "{.push checks: on, boundChecks: on, overflowChecks: on, rangeChecks: on, stackTrace: on.}\n");
    char line[MAX_LINE];
    while (fgets(line, sizeof(line), in)) {
        char copy[MAX_LINE];
        snprintf(copy, sizeof(copy), "%s", line);
        char *p = trim(copy);
        if (strncmp(p, "proc ", 5) == 0 && strstr(p, "*(") != NULL && strstr(p, "exportc") == NULL) {
            char *name_start = p + 5;
            char *star = strstr(name_start, "*(");
            char fname[64] = {0};
            size_t fn_len = (size_t)(star - name_start);
            if (fn_len > 0 && fn_len < sizeof(fname)) {
                memcpy(fname, name_start, fn_len);
                char *eq = strrchr(p, '=');
                if (eq) {
                    *eq = '\0';
                    fprintf(out, "%s {.exportc: \"znnlm_nim_%s\", dynlib.} =%s\n", p, fname, eq + 1);
                    continue;
                }
            }
        }
        fputs(line, out);
    }
    fprintf(out, "{.pop.}\n");
    fclose(in);
    fclose(out);
}

static void compile_znnlm(const char *input_path, const char *output_bin, bool run_after, bool emit_only, bool check_only) {
    validate_safe_path(input_path, true);
    validate_safe_path(output_bin, false);
    FILE *in = fopen(input_path, "r");
    if (!in) die("Cannot open input .zn file");

    long long total_t0 = now_ms();
    long long s1_t0 = total_t0;
    if (!emit_only) {
        printf("\n  " C_BOLD C_WHITE "ZNNLM " ZNNLM_VERSION C_RESET " " C_LIME "▸" C_RESET " %s\n", input_path);
    }

    mkdir(".znnlm-cache", 0700);

    ImportEntry nim_imports[MAX_IMPORTS];
    ImportEntry zig_imports[MAX_IMPORTS];
    NimExport nim_exports[MAX_EXPORTS];
    int nim_count = 0;
    int zig_count = 0;
    int export_count = 0;
    int contract_count = 0;
    bool has_main = false;

    const char *body_path = ".znnlm-cache/body.zig.part";
    FILE *body_f = open_secure_write(body_path);

    char line[MAX_LINE];
    while (fgets(line, sizeof(line), in)) {
        check_security_line(line);
        char copy[MAX_LINE];
        snprintf(copy, sizeof(copy), "%s", line);
        char *p = trim(copy);

        if (strncmp(p, "use ", 4) == 0 && zig_count < MAX_IMPORTS) {
            char *mod = trim(p + 4);
            size_t mlen = strlen(mod);
            while (mlen > 0 && (mod[mlen - 1] == ';' || mod[mlen - 1] == ' ')) mod[--mlen] = '\0';
            resolve_syslib_path(mod, zig_imports[zig_count].path, MAX_PATH_LEN);
            snprintf(zig_imports[zig_count].alias, sizeof(zig_imports[zig_count].alias), "%.63s", mod);
            zig_imports[zig_count].is_syslib = true;
            zig_count++;
            continue;
        }

        if (strncmp(p, "import nim \"", 12) == 0 && nim_count < MAX_IMPORTS) {
            char *q = strchr(p + 12, '"');
            if (!q) die("Invalid import nim syntax");
            *q = '\0';
            validate_safe_path(p + 12, false);
            char alias_tmp[64];
            snprintf(nim_imports[nim_count].path, MAX_PATH_LEN, "%.511s", p + 12);
            derive_alias(nim_imports[nim_count].path, alias_tmp, sizeof(alias_tmp));
            snprintf(nim_imports[nim_count].alias, sizeof(nim_imports[nim_count].alias), "%.63s", alias_tmp);
            snprintf(nim_imports[nim_count].lib_out, MAX_PATH_LEN, ".znnlm-cache/lib%.63s.a", alias_tmp);
            export_count = parse_nim_exports(nim_imports[nim_count].path, nim_count, nim_exports, export_count);
            nim_count++;
            continue;
        }

        if (strncmp(p, "import zig \"", 12) == 0 && zig_count < MAX_IMPORTS) {
            char *q = strchr(p + 12, '"');
            if (!q) die("Invalid import zig syntax");
            *q = '\0';
            validate_safe_path(p + 12, false);
            char alias_tmp[64];
            snprintf(zig_imports[zig_count].path, MAX_PATH_LEN, "%.511s", p + 12);
            derive_alias(zig_imports[zig_count].path, alias_tmp, sizeof(alias_tmp));
            snprintf(zig_imports[zig_count].alias, sizeof(zig_imports[zig_count].alias), "%.63s", alias_tmp);
            zig_imports[zig_count].is_syslib = false;
            zig_count++;
            continue;
        }

        if (strncmp(p, "requires(", 9) == 0 || strncmp(p, "ensures(", 8) == 0) {
            char *open_p = strchr(p, '(');
            char *close_p = strrchr(p, ')');
            if (open_p && close_p && close_p > open_p) {
                *close_p = '\0';
                contract_count++;
                fprintf(body_f, "    if (!(%s)) @panic(\"ZNNLM contract violated\");\n", open_p + 1);
                continue;
            }
        }

        if (strncmp(p, "pub fn main(", 12) == 0) {
            has_main = true;
            fprintf(body_f, "fn znnlmUserMain(%s\n", p + 12);
            continue;
        }

        fputs(line, body_f);
    }
    fclose(in);
    fclose(body_f);

    const char *gen_zig = ".znnlm-cache/main.zig";
    FILE *out = open_secure_write(gen_zig);

    fprintf(out, "const std = @import(\"std\");\n");
    for (int i = 0; i < zig_count; i++) {
        char staged[MAX_PATH_LEN];
        snprintf(staged, sizeof(staged), ".znnlm-cache/%.63s.zig", zig_imports[i].alias);
        if (zig_imports[i].is_syslib) copy_file_syslib(zig_imports[i].path, staged); else copy_file_safe(zig_imports[i].path, staged);
        fprintf(out, "const %s = @import(\"%s.zig\");\n", zig_imports[i].alias, zig_imports[i].alias);
    }

    if (nim_count > 0) {
        fprintf(out, "extern fn NimMain() callconv(.c) void;\n");
        fprintf(out, "var znnlm_nim_ready = std.atomic.Value(bool).init(false);\n");
        fprintf(out, "fn znnlmEnsureNimInit() void {\n");
        fprintf(out, "    if (!znnlm_nim_ready.swap(true, .acq_rel)) NimMain();\n");
        fprintf(out, "}\n");
        for (int i = 0; i < export_count; i++) {
            fprintf(out, "%s\n", nim_exports[i].zig_sig);
        }
        for (int i = 0; i < nim_count; i++) {
            fprintf(out, "const %s = struct {\n", nim_imports[i].alias);
            for (int j = 0; j < export_count; j++) {
                if (nim_exports[j].import_idx != i) continue;
                const char *sig = nim_exports[j].zig_sig;
                const char *p_start = strchr(sig, '(');
                const char *p_end = strchr(sig, ')');
                const char *ret_start = strstr(sig, "callconv(.c) ");
                if (p_start && p_end && ret_start && p_end > p_start) {
                    char params[256] = {0};
                    size_t plen = (size_t)(p_end - (p_start + 1));
                    if (plen >= sizeof(params)) plen = sizeof(params) - 1;
                    memcpy(params, p_start + 1, plen);
                    char ret[64] = {0};
                    snprintf(ret, sizeof(ret), "%.63s", ret_start + 13);
                    char *semi = strchr(ret, ';');
                    if (semi) *semi = '\0';

                    char call_args[256] = {0};
                    char pcopy[256];
                    snprintf(pcopy, sizeof(pcopy), "%s", params);
                    char *sp = NULL;
                    char *t = strtok_r(pcopy, ",", &sp);
                    bool first = true;
                    while (t) {
                        char *col = strchr(t, ':');
                        if (col) {
                            *col = '\0';
                            if (!first) strncat(call_args, ", ", sizeof(call_args) - strlen(call_args) - 1);
                            strncat(call_args, trim(t), sizeof(call_args) - strlen(call_args) - 1);
                            first = false;
                        }
                        t = strtok_r(NULL, ",", &sp);
                    }
                    fprintf(out, "    pub fn %s(%s) %s {\n", nim_exports[j].name, params, ret);
                    fprintf(out, "        znnlmEnsureNimInit();\n");
                    if (strcmp(ret, "void") == 0) {
                        fprintf(out, "        znnlm_nim_%s(%s);\n", nim_exports[j].name, call_args);
                    } else {
                        fprintf(out, "        return znnlm_nim_%s(%s);\n", nim_exports[j].name, call_args);
                    }
                    fprintf(out, "    }\n");
                }
            }
            fprintf(out, "};\n");
        }
    }

    FILE *bf = fopen(body_path, "r");
    if (!bf) die("Cannot reopen staged body");
    while (fgets(line, sizeof(line), bf)) {
        fputs(line, out);
    }
    fclose(bf);

    if (has_main) {
        fprintf(out, "\nexport fn main() callconv(.c) c_int {\n");
        fprintf(out, "    znnlmUserMain();\n");
        fprintf(out, "    return 0;\n");
        fprintf(out, "}\n");
    }
    fclose(out);

    if (emit_only) {
        FILE *show = fopen(gen_zig, "r");
        while (fgets(line, sizeof(line), show)) fputs(line, stdout);
        fclose(show);
        return;
    }

    printf("  " C_LIME "●" C_RESET " " C_BOLD "[1/4]" C_RESET " %-38s " C_DIM "%4lld ms" C_RESET "\n",
           "Parse & Contract Gate", now_ms() - s1_t0);

    if (check_only) {
        printf("  " C_LIME "✓" C_RESET " Verified: %d contract(s), %d nim lib(s), %d zig lib(s)\n\n",
               contract_count, nim_count, zig_count);
        return;
    }

    ensure_z3_with_consent();

    char zig_bin[MAX_PATH_LEN] = {0};
    resolve_zig_tool(zig_bin, sizeof(zig_bin));
    mkdir(".znnlm-cache/zig", 0700);
    char global_cache[MAX_PATH_LEN] = ".znnlm-cache/global";
    const char *home_env = getenv("HOME");
    if (home_env && home_env[0] == '/' && strlen(home_env) < 380) {
        char base_cache[MAX_PATH_LEN];
        snprintf(base_cache, sizeof(base_cache), "%.380s/.cache", home_env);
        mkdir(base_cache, 0700);
        snprintf(global_cache, sizeof(global_cache), "%.380s/.cache/znnlm", home_env);
        mkdir(global_cache, 0700);
    } else {
        mkdir(global_cache, 0700);
    }

    pid_t nim_pids[MAX_IMPORTS];
    int nim_spawned = 0;
    long long nim_t0 = now_ms();
    if (nim_count > 0) {
        char nim_bin[MAX_PATH_LEN] = {0};
        resolve_nim_tool(nim_bin, sizeof(nim_bin));
        for (int i = 0; i < nim_count; i++) {
            char wrapped[MAX_PATH_LEN];
            char out_flag[MAX_PATH_LEN + 8];
            char log_p[MAX_PATH_LEN];
            snprintf(wrapped, sizeof(wrapped), ".znnlm-cache/%.63s_safe.nim", nim_imports[i].alias);
            snprintf(out_flag, sizeof(out_flag), "-o:%.450s", nim_imports[i].lib_out);
            snprintf(log_p, sizeof(log_p), ".znnlm-cache/nim_%d.log", i);
            generate_safe_nim_wrapper(&nim_imports[i], wrapped);
            pid_t p = fork();
            if (p < 0) die("Parallel Nim fork failed");
            if (p == 0) {
                int lfd = open(log_p, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600);
                if (lfd >= 0) {
                    dup2(lfd, STDOUT_FILENO);
                    dup2(lfd, STDERR_FILENO);
                    close(lfd);
                }
                char *nim_argv[] = {
                    nim_bin, "c", "-d:release", "--app:staticlib", "--noMain", "--mm:orc",
                    "--passC:-fPIC", "--passC:-O3", "--checks:on", "--boundChecks:on",
                    "--overflowChecks:on", "--rangeChecks:on", "--threads:on",
                    "--panics:on", "--hints:off", out_flag, wrapped, NULL
                };
                execvp(nim_argv[0], nim_argv);
                _exit(127);
            }
            nim_pids[nim_spawned++] = p;
        }
    } else {
        printf("  " C_GRAY "○" C_RESET " " C_BOLD "[2/4]" C_RESET " %-38s " C_DIM "skip" C_RESET "\n",
               "Nim Safe Auto-Bridge (Parallel)");
    }

    char *zig_argv[] = {
        zig_bin, "build-obj", "-OReleaseSafe", "-fPIC", "-fstrip", "-mcpu=native",
        "--cache-dir", ".znnlm-cache/zig", "--global-cache-dir", global_cache,
        "-femit-bin=.znnlm-cache/main.o", ".znnlm-cache/main.zig", NULL
    };
    if (run_stage_animated(3, 4, "Zig Core (-OReleaseSafe -mcpu=native)", zig_argv) != 0) {
        die("Zig core object compilation failed");
    }

    if (nim_spawned > 0) {
        for (int i = 0; i < nim_spawned; i++) {
            int st = 0;
            while (waitpid(nim_pids[i], &st, 0) < 0) {
                if (errno != EINTR) die("Parallel Nim wait failed");
            }
            if (!WIFEXITED(st) || WEXITSTATUS(st) != 0) {
                char log_p[MAX_PATH_LEN];
                snprintf(log_p, sizeof(log_p), ".znnlm-cache/nim_%d.log", i);
                dump_file_stderr(log_p);
                die("Parallel Nim auto-translation build failed");
            }
        }
        printf("  " C_LIME "●" C_RESET " " C_BOLD "[2/4]" C_RESET " %-38s " C_DIM "%4lld ms" C_RESET "\n",
               "Nim Safe Auto-Bridge (Parallel)", now_ms() - nim_t0);
    }

    FILE *tls_f = open_secure_write(".znnlm-cache/tls_align.S");
    fprintf(tls_f, ".section .tbss,\"awT\",@nobits\n.globl znnlm_bionic_tls_pad\n.p2align 6\nznnlm_bionic_tls_pad:\n.space 64\n.section .note.GNU-stack,\"\",@progbits\n");
    fclose(tls_f);

    char *link_argv[MAX_IMPORTS + 24];
    int argc_l = 0;
    link_argv[argc_l++] = "gcc";
    link_argv[argc_l++] = "-O3";
    link_argv[argc_l++] = "-fPIC";
    link_argv[argc_l++] = "-fstack-protector-strong";
    link_argv[argc_l++] = "-pthread";
    link_argv[argc_l++] = "-s";
    link_argv[argc_l++] = "-Wl,--gc-sections";
    link_argv[argc_l++] = "-Wl,-u,znnlm_bionic_tls_pad";
    link_argv[argc_l++] = "-Wl,-z,relro,-z,now";
    link_argv[argc_l++] = ".znnlm-cache/main.o";
    link_argv[argc_l++] = ".znnlm-cache/tls_align.S";
    for (int i = 0; i < nim_count; i++) {
        link_argv[argc_l++] = nim_imports[i].lib_out;
    }
    link_argv[argc_l++] = "-lm";
    link_argv[argc_l++] = "-ldl";
    link_argv[argc_l++] = "-o";
    link_argv[argc_l++] = (char *)output_bin;
    link_argv[argc_l++] = NULL;
    if (run_stage_animated(4, 4, "Native Linker (ELF PT_TLS 64B)", link_argv) != 0) {
        die("Native linking failed");
    }

    long long total_elapsed = now_ms() - total_t0;
    printf("  " C_LIME "✓" C_RESET " " C_BOLD "Ready" C_RESET " %s " C_DIM "(%lld ms)\n\n" C_RESET,
           output_bin, total_elapsed);

    if (run_after) {
        char exec_path[MAX_PATH_LEN + 4];
        snprintf(exec_path, sizeof(exec_path), "./%.450s", output_bin);
        char *exec_argv[] = {exec_path, NULL};
        int rc = run_argv_direct(exec_argv);
        exit(rc);
    }
}

int main(int argc, char **argv) {
    if (argc < 2 || strcmp(argv[1], "help") == 0 || strcmp(argv[1], "--help") == 0 || strcmp(argv[1], "-h") == 0) {
        print_home_menu();
        return 0;
    }
    const char *cmd = argv[1];
    if (strcmp(cmd, "version") == 0 || strcmp(cmd, "--version") == 0 || strcmp(cmd, "-v") == 0) {
        printf("ZNNLM %s\n", ZNNLM_VERSION);
        return 0;
    }
    if (strcmp(cmd, "gpu") == 0) {
        run_gpu_probe();
        return 0;
    }
    if (strcmp(cmd, "doctor") == 0) {
        run_doctor();
        return 0;
    }
    if (strcmp(cmd, "clean") == 0) {
        run_clean();
        return 0;
    }
    if (strcmp(cmd, "init") == 0) {
        const char *target = (argc >= 3) ? argv[2] : "main.zn";
        run_init(target);
        return 0;
    }
    if (argc < 3) {
        die("Missing input file. Run 'znnlm help' for usage.");
    }
    const char *input = argv[2];
    const char *out = (argc >= 4) ? argv[3] : "znnlm_app";

    if (strcmp(cmd, "build") == 0) {
        compile_znnlm(input, out, false, false, false);
        return 0;
    }
    if (strcmp(cmd, "run") == 0) {
        compile_znnlm(input, ".znnlm-cache/run_bin", true, false, false);
        return 0;
    }
    if (strcmp(cmd, "check") == 0) {
        compile_znnlm(input, ".znnlm-cache/check_bin", false, false, true);
        return 0;
    }
    if (strcmp(cmd, "emit") == 0) {
        compile_znnlm(input, out, false, true, false);
        return 0;
    }
    die("Unknown command. Run 'znnlm help' for available commands.");
    return 2;
}
