#include "znnlm_drv_core.h"

void enforce_user_run_limits(void) {
    struct rlimit core_lim = {0, 0};
    if (setrlimit(RLIMIT_CORE, &core_lim) != 0) _exit(126);
    struct rlimit fsize_lim = {64ULL * 1024ULL * 1024ULL, 64ULL * 1024ULL * 1024ULL};
    if (setrlimit(RLIMIT_FSIZE, &fsize_lim) != 0) _exit(126);
    struct rlimit cpu_lim = {30, 30};
    if (setrlimit(RLIMIT_CPU, &cpu_lim) != 0) _exit(126);
    struct rlimit data_lim = {512ULL * 1024ULL * 1024ULL, 512ULL * 1024ULL * 1024ULL};
    (void)setrlimit(RLIMIT_DATA, &data_lim);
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
}

void *platform_open_gpu_dl(const char *path, const char *slash) {
    char dir_buf[MAX_PATH_LEN];
    size_t dlen = (size_t)(slash - path);
    if (dlen >= sizeof(dir_buf)) return NULL;
    memcpy(dir_buf, path, dlen);
    dir_buf[dlen] = '\0';
    int dfd = open_trusted_dir_fd(dir_buf, true);
    if (dfd < 0) return NULL;
    int fd = openat(dfd, slash + 1, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0 && errno == ELOOP) {
        struct stat lst;
        char lbuf[MAX_PATH_LEN];
        ssize_t llen = -1;
        if (fstatat(dfd, slash + 1, &lst, AT_SYMLINK_NOFOLLOW) == 0 && S_ISLNK(lst.st_mode) && lst.st_uid == 0) {
            llen = readlinkat(dfd, slash + 1, lbuf, sizeof(lbuf) - 1);
        }
        if (llen > 0 && (size_t)llen < sizeof(lbuf) - 1) {
            lbuf[llen] = '\0';
            if (lbuf[0] == '/') {
                char *tslash = strrchr(lbuf, '/');
                if (tslash && tslash != lbuf) {
                    *tslash = '\0';
                    int tdfd = open_trusted_dir_fd(lbuf, true);
                    if (tdfd >= 0) {
                        fd = openat(tdfd, tslash + 1, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
                        close(tdfd);
                    }
                }
            } else if (strchr(lbuf, '/') == NULL) {
                fd = openat(dfd, lbuf, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
            }
        }
    }
    close(dfd);
    if (fd < 0) return NULL;
    struct stat st;
    bool ok = (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_uid == 0 && (st.st_mode & (S_IWGRP | S_IWOTH)) == 0);
    close(fd);
    if (!ok) return NULL;
    return dlopen(path, RTLD_NOW | RTLD_LOCAL);
}
