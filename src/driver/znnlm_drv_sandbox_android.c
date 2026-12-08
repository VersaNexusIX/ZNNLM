#include "znnlm_drv_core.h"

#ifdef __ANDROID__
static bool is_allowed_termux_lib_entry(const char *entry, size_t len, bool allow_file) {
    const char *p1 = "/data/data/com.termux/files/usr/lib";
    const char *p2 = "/data/user/0/com.termux/files/usr/lib";
    const char *allowed_files[] = {
        "/data/data/com.termux/files/usr/lib/libtermux-exec.so",
        "/data/user/0/com.termux/files/usr/lib/libtermux-exec.so",
        "/data/data/com.termux/files/usr/lib/libtermux-exec-ld-preload.so",
        "/data/user/0/com.termux/files/usr/lib/libtermux-exec-ld-preload.so",
        NULL
    };
    if (len == 0) return false;
    if (!allow_file) {
        return (len == strlen(p1) && memcmp(entry, p1, len) == 0) ||
               (len == strlen(p2) && memcmp(entry, p2, len) == 0);
    }
    for (int i = 0; allowed_files[i] != NULL; i++) {
        if (len == strlen(allowed_files[i]) && memcmp(entry, allowed_files[i], len) == 0) {
            int fd = open(allowed_files[i], O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
            if (fd < 0) return false;
            struct stat st;
            bool ok = (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && is_safe_mode(&st, geteuid(), getegid(), false));
            close(fd);
            return ok;
        }
    }
    return false;
}

bool is_allowed_termux_loader_list(const char *var_name, const char *val) {
    bool is_preload = strcmp(var_name, "LD_PRELOAD") == 0;
    const char *p = val;
    size_t count = 0;
    while (*p != '\0') {
        const char *start = p;
        while (*p != '\0' && *p != ':' && !(is_preload && isspace((unsigned char)*p))) p++;
        if (!is_allowed_termux_lib_entry(start, (size_t)(p - start), is_preload)) return false;
        count++;
        if (*p == ':') {
            p++;
            if (*p == '\0') return false;
        } else if (is_preload && isspace((unsigned char)*p)) {
            while (isspace((unsigned char)*p)) p++;
        }
    }
    return count > 0;
}
#endif


void enforce_user_run_limits(void) {
    struct rlimit core_lim = {0, 0};
    if (setrlimit(RLIMIT_CORE, &core_lim) != 0) _exit(126);
    struct rlimit fsize_lim = {64ULL * 1024ULL * 1024ULL, 64ULL * 1024ULL * 1024ULL};
    if (setrlimit(RLIMIT_FSIZE, &fsize_lim) != 0) _exit(126);
    struct rlimit cpu_lim = {30, 30};
    if (setrlimit(RLIMIT_CPU, &cpu_lim) != 0) _exit(126);
#ifdef RLIMIT_NPROC
    struct rlimit nproc_lim;
    if (getrlimit(RLIMIT_NPROC, &nproc_lim) == 0) {
        rlim_t target = 128;
        if (nproc_lim.rlim_max != RLIM_INFINITY && target > nproc_lim.rlim_max) target = nproc_lim.rlim_max;
        if (nproc_lim.rlim_cur == RLIM_INFINITY || nproc_lim.rlim_cur > target) {
            nproc_lim.rlim_cur = target;
            (void)setrlimit(RLIMIT_NPROC, &nproc_lim);
        }
    }
#endif
#ifdef __linux__
    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0) _exit(126);
    if (prctl(PR_SET_DUMPABLE, 0, 0, 0, 0) != 0) _exit(126);
#endif
}
static bool is_android_trusted_syslib_prefix(const char *path) {
    if (!path || strstr(path, "..") != NULL || strstr(path, "//") != NULL) return false;
    return strncmp(path, "/system/lib64/", 14) == 0 ||
           strncmp(path, "/system/vendor/lib64/", 21) == 0 ||
           strncmp(path, "/vendor/lib64/", 14) == 0;
}

static bool verify_android_sys_ancestors(const char *path) {
    const char *slash = strrchr(path, '/');
    if (!slash || slash == path) return false;
    char anc[MAX_PATH_LEN];
    size_t dlen = (size_t)(slash - path);
    if (dlen >= sizeof(anc)) return false;
    memcpy(anc, path, dlen);
    anc[dlen] = '\0';
    for (size_t i = 1; i <= dlen; i++) {
        if (anc[i] == '/' || anc[i] == '\0') {
            char saved = anc[i];
            anc[i] = '\0';
            struct stat ast;
            if (lstat(anc, &ast) != 0) return false;
            bool is_vendor_link = (S_ISLNK(ast.st_mode) && (strcmp(anc, "/vendor") == 0 || strcmp(anc, "/system/vendor") == 0));
            if (ast.st_uid != 0) return false;
            if (is_vendor_link) {
                anc[i] = saved;
                continue;
            }
            if (!S_ISDIR(ast.st_mode) || (ast.st_mode & (S_IWGRP | S_IWOTH)) != 0) {
                return false;
            }
            anc[i] = saved;
        }
    }
    return true;
}

static int open_android_trusted_syslib_fd(const char *path) {
    if (!is_android_trusted_syslib_prefix(path)) return -1;
    if (!verify_android_sys_ancestors(path)) return -1;
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0 && errno == ELOOP) {
        struct stat lst;
        char lbuf[MAX_PATH_LEN];
        ssize_t llen = -1;
        if (lstat(path, &lst) == 0 && S_ISLNK(lst.st_mode) && lst.st_uid == 0) {
            llen = readlink(path, lbuf, sizeof(lbuf) - 1);
        }
        if (llen > 0 && (size_t)llen < sizeof(lbuf) - 1) {
            lbuf[llen] = '\0';
            if (lbuf[0] == '/') {
                if (is_android_trusted_syslib_prefix(lbuf) && verify_android_sys_ancestors(lbuf)) {
                    fd = open(lbuf, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
                }
            } else if (strchr(lbuf, '/') == NULL) {
                const char *slash = strrchr(path, '/');
                size_t dlen = (size_t)(slash - path);
                char resolved[MAX_PATH_LEN];
                int wr = snprintf(resolved, sizeof(resolved), "%.*s/%s", (int)dlen, path, lbuf);
                if (wr > 0 && (size_t)wr < sizeof(resolved) && is_android_trusted_syslib_prefix(resolved)) {
                    fd = open(resolved, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
                }
            }
        }
    }
    return fd;
}

void *platform_open_gpu_dl(const char *path, const char *slash) {
    int fd = open_android_trusted_syslib_fd(path);
    if (fd < 0) return NULL;
    struct stat st;
    bool ok = (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_uid == 0 && (st.st_mode & (S_IWGRP | S_IWOTH)) == 0);
    close(fd);
    if (!ok) return NULL;
    void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!h && (strcmp(slash + 1, "libvulkan.so") == 0 || strcmp(slash + 1, "libGLESv2.so") == 0 ||
               strcmp(slash + 1, "libOpenCL.so") == 0 || strcmp(slash + 1, "libPVROCL.so") == 0)) {
        h = dlopen(slash + 1, RTLD_NOW | RTLD_LOCAL);
    }
    return h;
}
