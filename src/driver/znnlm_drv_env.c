#include "znnlm_drv_core.h"

char g_active_stage_dir[MAX_PATH_LEN] = {0};
pid_t g_active_nim_pids[MAX_IMPORTS] = {0};
int g_active_nim_count = 0;
bool g_allow_no_landlock = false;

void reap_nim_children(pid_t *pids, int count) {
    for (int i = 0; i < count; i++) {
        if (pids[i] > 0) kill(-pids[i], SIGTERM);
    }
    struct timespec ts = {0, 20000000L};
    for (int attempt = 0; attempt < 50; attempt++) {
        bool any_left = false;
        for (int i = 0; i < count; i++) {
            if (pids[i] > 0) {
                int st = 0;
                pid_t r = waitpid(pids[i], &st, WNOHANG);
                if (r > 0 || (r < 0 && errno == ECHILD)) {
                    pids[i] = 0;
                } else {
                    any_left = true;
                }
            }
        }
        if (!any_left) return;
        nanosleep(&ts, NULL);
    }
    for (int i = 0; i < count; i++) {
        if (pids[i] > 0) {
            kill(-pids[i], SIGKILL);
            int st = 0;
            while (waitpid(pids[i], &st, 0) < 0 && errno == EINTR) {}
            pids[i] = 0;
        }
    }
}

void cleanup_on_exit(void) {
    if (g_active_nim_count > 0) {
        reap_nim_children(g_active_nim_pids, g_active_nim_count);
        g_active_nim_count = 0;
    }
    if (g_active_stage_dir[0] != '\0') {
        remove_path_recursive(g_active_stage_dir);
        g_active_stage_dir[0] = '\0';
    }
}

volatile sig_atomic_t g_terminated_sig = 0;

static void handle_termination_signal(int sig) {
    g_terminated_sig = sig;
}

void abort_if_signaled(void) {
    if (g_terminated_sig != 0) {
        int sig = (int)g_terminated_sig;
        cleanup_on_exit();
        _exit(128 + sig);
    }
}

void install_signal_cleanup_handlers(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = handle_termination_signal;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGTERM, &sa, NULL);
}



void reject_unsafe_loader_env(void) {
    const char *fatal_vars[] = {
        "LD_PRELOAD", "LD_LIBRARY_PATH", "LD_AUDIT", "LD_RUN_PATH",
        "LD_DYNAMIC_WEAK", "LD_PROFILE", "LD_PROFILE_OUTPUT",
        "GCONV_PATH", NULL
    };
    for (int i = 0; fatal_vars[i] != NULL; i++) {
        const char *v = getenv(fatal_vars[i]);
        if (v != NULL && v[0] != '\0') {
#ifdef __ANDROID__
            if ((strcmp(fatal_vars[i], "LD_PRELOAD") == 0 || strcmp(fatal_vars[i], "LD_LIBRARY_PATH") == 0) &&
                is_allowed_termux_loader_list(fatal_vars[i], v)) {
                continue;
            }
#endif
            die("Unsafe dynamic loader environment variable rejected");
        }
    }
}

void sanitize_parent_env(void) {
    const char *drop[] = {
        "LD_PRELOAD", "LD_LIBRARY_PATH", "LD_AUDIT", "LD_RUN_PATH",
        "LD_DYNAMIC_WEAK", "LD_PROFILE", "LD_PROFILE_OUTPUT",
        "GCC_EXEC_PREFIX", "COMPILER_PATH",
        "LIBRARY_PATH", "C_INCLUDE_PATH", "CPLUS_INCLUDE_PATH",
        "OBJC_INCLUDE_PATH", "OBJCPLUS_INCLUDE_PATH", "CPATH",
        "CFLAGS", "CXXFLAGS", "CPPFLAGS", "LDFLAGS", "GCONV_PATH",
        "ZIG_LIB_DIR", "ZIG_LIBC", "ZIG_GLOBAL_CACHE_DIR",
        "ZIG_LOCAL_CACHE_DIR", "ZIG_BUILD_RUNNER", "XDG_CACHE_HOME",
        "CC", "CXX",
        "VK_ICD_FILENAMES", "VK_DRIVER_FILES", "VK_ADD_DRIVER_FILES",
        "VK_LAYER_PATH", "VK_ADD_LAYER_PATH", "VK_IMPLICIT_LAYER_PATH",
        "VK_INSTANCE_LAYERS", "VK_LOADER_LAYERS_ENABLE", "VK_LOADER_LAYERS_ALLOW",
        "VK_LOADER_DRIVERS_SELECT", "VK_LOADER_DRIVERS_DISABLE",
        "VK_LOADER_DEBUG", "OCL_ICD_VENDORS", "OCL_ICD_FILENAMES",
        "OPENCL_VENDOR_PATH", "OPENCL_ICD_PATH", "LIBGL_DRIVERS_PATH",
        "MESA_LOADER_DRIVER_OVERRIDE", "GALLIUM_DRIVER",
        "CUDA_INJECTION64_PATH", "HSA_TOOLS_LIB", "ROCP_TOOL_LIB",
        "ROCM_PATH", "HIP_PATH",
        "XDG_DATA_HOME", "XDG_DATA_DIRS", "XDG_CONFIG_HOME", "XDG_CONFIG_DIRS",
        NULL
    };
    for (int i = 0; drop[i] != NULL; i++) unsetenv(drop[i]);
    setenv("VK_LOADER_LAYERS_DISABLE", "~all~", 1);
    setenv("XDG_DATA_HOME", "/nonexistent", 1);
    setenv("XDG_CONFIG_HOME", "/nonexistent", 1);
    setenv("XDG_CONFIG_DIRS", "/etc/xdg", 1);
    setenv("XDG_DATA_DIRS", "/usr/share", 1);
}

void enforce_child_sandbox(void) {
    sanitize_parent_env();
    struct rlimit core_lim = {0, 0};
    if (setrlimit(RLIMIT_CORE, &core_lim) != 0) _exit(126);
    struct rlimit fsize_lim = {256ULL * 1024ULL * 1024ULL, 256ULL * 1024ULL * 1024ULL};
    if (setrlimit(RLIMIT_FSIZE, &fsize_lim) != 0) _exit(126);
    struct rlimit cpu_lim = {120, 120};
    if (setrlimit(RLIMIT_CPU, &cpu_lim) != 0) _exit(126);
#ifndef __ANDROID__
    struct rlimit data_lim = {2048ULL * 1024ULL * 1024ULL, 2048ULL * 1024ULL * 1024ULL};
    if (setrlimit(RLIMIT_DATA, &data_lim) != 0) _exit(126);
#endif
#ifdef __linux__
    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0) _exit(126);
    (void)prctl(PR_SET_DUMPABLE, 0, 0, 0, 0);
#endif
}

void reset_child_cleanup_state(void) {
    g_active_stage_dir[0] = '\0';
    g_active_nim_count = 0;
}

long long now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000LL + (long long)(ts.tv_nsec / 1000000L);
}

void sleep_ms(long ms) {
    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
}

void die(const char *msg) {
    fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "ZNNLM " ZNNLM_VERSION " Error:" C_RESET " %s\n", msg);
    exit(1);
}

char *trim(char *s) {
    while (*s && isspace((unsigned char)*s)) s++;
    size_t n = strlen(s);
    while (n > 0 && isspace((unsigned char)s[n - 1])) s[--n] = '\0';
    return s;
}

void fprint_sanitized(FILE *stream, const char *s) {
    if (!s) return;
    for (const unsigned char *p = (const unsigned char *)s; *p != '\0'; p++) {
        unsigned char c = *p;
        if (c == 0x1b || c == 0x7f || c < 0x20 || (c >= 0x80 && c <= 0x9f)) {
            fputc('?', stream);
            continue;
        }
        fputc((int)c, stream);
    }
}

