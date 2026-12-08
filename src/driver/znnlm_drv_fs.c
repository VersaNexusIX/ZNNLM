#include "znnlm_drv_core.h"

int open_parent_dir_no_symlink_checked(const char *path, char *base_out, size_t base_sz, const char **err_out) {
    if (!path || path[0] == '\0') { if (err_out) *err_out = "Empty output path rejected"; return -1; }
    size_t plen = strlen(path);
    if (path[plen - 1] == '/') { if (err_out) *err_out = "Output path cannot be a directory"; return -1; }

    const char *p = path;
    int dfd = -1;
    if (path[0] == '/') {
#ifdef __ANDROID__
        const char *anchors[3] = { getenv("TMPDIR"), getenv("HOME"), getenv("PREFIX") };
        for (int ai = 0; ai < 3; ai++) {
            const char *anc = anchors[ai];
            if (!anc) continue;
            size_t alen = strlen(anc);
            while (alen > 1 && anc[alen - 1] == '/') alen--;
            if (alen > 1 && anc[0] == '/' && strncmp(path, anc, alen) == 0 && path[alen] == '/') {
                char anc_buf[MAX_PATH_LEN];
                if (alen < sizeof(anc_buf)) {
                    memcpy(anc_buf, anc, alen);
                    anc_buf[alen] = '\0';
                    dfd = open_trusted_dir_fd(anc_buf, false);
                    if (dfd >= 0) {
                        p = path + alen + 1;
                        break;
                    }
                }
            }
        }
#endif
        if (dfd < 0) {
            dfd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
            p = path + 1;
        }
    } else {
        dfd = open(".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    }
    if (dfd < 0) { if (err_out) *err_out = "Cannot open base directory for output publish"; return -1; }

    while (*p == '/') p++;
    while (*p != '\0') {
        const char *slash = strchr(p, '/');
        if (!slash) {
            size_t blen = strlen(p);
            if (blen == 0 || blen >= base_sz || strcmp(p, ".") == 0 || strcmp(p, "..") == 0) {
                close(dfd);
                if (err_out) *err_out = "Invalid output binary filename";
                return -1;
            }
            memcpy(base_out, p, blen + 1);
            return dfd;
        }
        size_t slen = (size_t)(slash - p);
        if (slen == 0) {
            p = slash + 1;
            continue;
        }
        if (slen >= 256 || (slen == 2 && p[0] == '.' && p[1] == '.')) {
            close(dfd);
            if (err_out) *err_out = "Invalid parent component in output path";
            return -1;
        }
        char seg[256];
        memcpy(seg, p, slen);
        seg[slen] = '\0';
        int next_fd = openat(dfd, seg, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        close(dfd);
        if (next_fd < 0) {
            if (err_out) {
                *err_out = (errno == ELOOP || errno == ENOTDIR)
                    ? "Symlink or invalid parent directory rejected in output path"
                    : "Cannot traverse output parent directory";
            }
            return -1;
        }
        dfd = next_fd;
        p = slash + 1;
        while (*p == '/') p++;
    }
    close(dfd);
    if (err_out) *err_out = "Missing output binary filename";
    return -1;
}

int open_parent_dir_no_symlink(const char *path, char *base_out, size_t base_sz) {
    const char *err = "Invalid output path";
    int fd = open_parent_dir_no_symlink_checked(path, base_out, base_sz, &err);
    if (fd < 0) die(err);
    return fd;
}

void publish_binary_atomically(const char *staged_bin, const char *output_bin) {
    char base[256];
    int dirfd = open_parent_dir_no_symlink(output_bin, base, sizeof(base));
    struct stat st;
    if (fstatat(dirfd, base, &st, AT_SYMLINK_NOFOLLOW) == 0) {
        if (S_ISLNK(st.st_mode) || !S_ISREG(st.st_mode)) {
            close(dirfd);
            die("Refusing to overwrite non-regular output target");
        }
    }
    char sbase[256];
    int sdirfd = open_parent_dir_no_symlink(staged_bin, sbase, sizeof(sbase));
    if (renameat(sdirfd, sbase, dirfd, base) == 0) {
        close(sdirfd);
        close(dirfd);
        return;
    }
    if (errno != EXDEV) {
        close(sdirfd);
        close(dirfd);
        die("Atomic binary publish failed");
    }
    char tmp_name[320];
    int out_fd = -1;
    int rfd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
    if (rfd < 0) {
        close(sdirfd);
        close(dirfd);
        die("Cannot open /dev/urandom for atomic publish");
    }
    for (unsigned int attempt = 0; attempt < 64; attempt++) {
        unsigned char rnd[8];
        if (read(rfd, rnd, sizeof(rnd)) != (ssize_t)sizeof(rnd)) break;
        int wt = snprintf(tmp_name, sizeof(tmp_name), ".%s.tmp.%02x%02x%02x%02x%02x%02x%02x%02x",
                          base, rnd[0], rnd[1], rnd[2], rnd[3], rnd[4], rnd[5], rnd[6], rnd[7]);
        if (wt <= 0 || (size_t)wt >= sizeof(tmp_name)) {
            close(rfd);
            close(sdirfd);
            close(dirfd);
            die("Temp publish filename overflow");
        }
        out_fd = openat(dirfd, tmp_name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0700);
        if (out_fd >= 0) break;
        if (errno != EEXIST) {
            close(rfd);
            close(sdirfd);
            close(dirfd);
            die("Cannot create temp binary for atomic publish");
        }
    }
    close(rfd);
    if (out_fd < 0) {
        close(sdirfd);
        close(dirfd);
        die("Cannot allocate temp binary for atomic publish");
    }
    int in_fd = openat(sdirfd, sbase, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    close(sdirfd);
    if (in_fd < 0) {
        close(out_fd);
        unlinkat(dirfd, tmp_name, 0);
        close(dirfd);
        die("Cannot open staged binary for publish");
    }
    char buf[8192];
    ssize_t n;
    while ((n = read(in_fd, buf, sizeof(buf))) > 0) {
        ssize_t off = 0;
        while (off < n) {
            ssize_t w = write(out_fd, buf + off, (size_t)(n - off));
            if (w <= 0) {
                close(in_fd);
                close(out_fd);
                unlinkat(dirfd, tmp_name, 0);
                close(dirfd);
                die("Write error publishing output binary");
            }
            off += w;
        }
    }
    close(in_fd);
    if (n < 0 || fchmod(out_fd, 0750) != 0 || close(out_fd) != 0 || renameat(dirfd, tmp_name, dirfd, base) != 0) {
        unlinkat(dirfd, tmp_name, 0);
        close(dirfd);
        die("Atomic rename publish failed");
    }
    close(dirfd);
}

void validate_safe_path(const char *path, bool allow_absolute) {
    if (!path || path[0] == '\0') die("Empty path rejected");
    if (strlen(path) >= MAX_PATH_LEN - 1) die("Path exceeds safety limit");
    if (path[0] == '-') die("Leading dash path rejected");
    if (!allow_absolute && path[0] == '/') die("Absolute import path rejected");
    if (strstr(path, "..") != NULL) die("Path traversal rejected");
    for (size_t i = 0; path[i] != '\0'; i++) {
        unsigned char c = (unsigned char)path[i];
        if (c < 0x20 || c == 0x7f || (c >= 0x80 && c <= 0x9f)) die("Control character in path rejected");
        if (strchr(";|&$`\"'<>(){}[]!*?~", (int)c) != NULL) die("Unsafe character in path rejected");
    }
}

bool is_valid_ident(const char *s) {
    if (!s || s[0] == '\0') return false;
    if (!(isalpha((unsigned char)s[0]) || s[0] == '_')) return false;
    size_t len = 0;
    for (; s[len] != '\0'; len++) {
        unsigned char c = (unsigned char)s[len];
        if (!(isalnum(c) || c == '_')) return false;
        if (len >= 63) return false;
    }
    return len > 0;
}

void require_valid_ident(const char *s, const char *ctx) {
    if (!is_valid_ident(s)) {
        fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "ZNNLM " ZNNLM_VERSION " Security Error:" C_RESET " invalid identifier in %s\n", ctx);
        exit(1);
    }
}

bool is_safe_mode(const struct stat *st, uid_t me, gid_t my_gid, bool root_only) {
    if ((st->st_mode & S_IWOTH) != 0) return false;
    if (root_only) {
        if (st->st_uid != 0) return false;
        if ((st->st_mode & S_IWGRP) != 0) return false;
        return true;
    }
    if (st->st_uid != 0 && st->st_uid != me) return false;
    if ((st->st_mode & S_IWGRP) != 0) {
#ifdef __ANDROID__
        if (!(st->st_uid == me && st->st_gid == my_gid)) return false;
#else
        (void)my_gid;
        return false;
#endif
    }
    return true;
}

bool is_trusted_dir_policy(const char *dir, bool root_only) {
    if (!dir || dir[0] != '/' || strstr(dir, "..") != NULL) return false;
    int dfd = open_trusted_dir_fd(dir, root_only);
    if (dfd < 0) return false;
    close(dfd);
    return true;
}

bool is_trusted_dir(const char *dir) {
    return is_trusted_dir_policy(dir, false);
}

int ensure_private_dir_fd(const char *path) {
    if (mkdir(path, 0700) != 0 && errno != EEXIST) die("Cannot create private cache directory");
    int dfd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (dfd < 0) die("Cannot securely open private cache directory");
    struct stat st;
    if (fstat(dfd, &st) != 0) {
        close(dfd);
        die("Cannot stat private cache directory");
    }
    if (!S_ISDIR(st.st_mode) || st.st_uid != geteuid() || (st.st_mode & (S_IRWXG | S_IRWXO)) != 0) {
        close(dfd);
        die("Cache directory ownership or permissions invalid");
    }
    return dfd;
}

int ensure_private_subdir_at(int parent_fd, const char *name) {
    if (mkdirat(parent_fd, name, 0700) != 0 && errno != EEXIST) return -1;
    int dfd = openat(parent_fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (dfd < 0) return -1;
    struct stat st;
    if (fstat(dfd, &st) != 0 || !S_ISDIR(st.st_mode) || st.st_uid != geteuid() || (st.st_mode & (S_IRWXG | S_IRWXO)) != 0) {
        close(dfd);
        return -1;
    }
    return dfd;
}

int open_relative_no_symlink(const char *rel_path, int flags, mode_t mode) {
    char buf[MAX_PATH_LEN];
    int w = snprintf(buf, sizeof(buf), "%s", rel_path);
    if (w <= 0 || (size_t)w >= sizeof(buf)) return -1;
    int dfd = open(".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (dfd < 0) return -1;
    char *saveptr = NULL;
    char *seg = strtok_r(buf, "/", &saveptr);
    while (seg != NULL) {
        if (strcmp(seg, "..") == 0) {
            close(dfd);
            return -1;
        }
        if (strcmp(seg, ".") == 0) {
            seg = strtok_r(NULL, "/", &saveptr);
            continue;
        }
        char *next = strtok_r(NULL, "/", &saveptr);
        if (next != NULL) {
            int next_fd = openat(dfd, seg, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
            close(dfd);
            if (next_fd < 0) return -1;
            dfd = next_fd;
        } else {
            int fd = openat(dfd, seg, flags | O_NOFOLLOW | O_CLOEXEC, mode);
            close(dfd);
            return fd;
        }
        seg = next;
    }
    close(dfd);
    return -1;
}

FILE *open_secure_read(const char *path) {
    int fd = -1;
    if (path[0] == '/') {
        char base[256];
        int dirfd = open_parent_dir_no_symlink(path, base, sizeof(base));
        fd = openat(dirfd, base, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
        close(dirfd);
    } else {
        fd = open_relative_no_symlink(path, O_RDONLY, 0);
    }
    if (fd < 0) {
        if (errno == ENOENT) die("Input file not found");
        die("Cannot securely open input file");
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
        close(fd);
        die("Input path is not a regular file");
    }
    FILE *f = fdopen(fd, "r");
    if (!f) {
        close(fd);
        die("Cannot bind stream to input file");
    }
    return f;
}

FILE *open_secure_write(const char *path) {
    int fd = -1;
    if (path[0] == '/') {
        char base[256];
        int dirfd = open_parent_dir_no_symlink(path, base, sizeof(base));
        fd = openat(dirfd, base, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
        close(dirfd);
    } else {
        fd = open_relative_no_symlink(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    }
    if (fd < 0) die("Cannot securely open output file");
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
        close(fd);
        die("Output path is not a regular file");
    }
    FILE *f = fdopen(fd, "w");
    if (!f) {
        close(fd);
        die("Cannot bind stream to output file");
    }
    return f;
}

void ensure_complete_line(const char *line, FILE *f) {
    size_t len = strlen(line);
    if (len == MAX_LINE - 1 && line[len - 1] != '\n' && !feof(f)) {
        die("Source line exceeds safety limit");
    }
}

bool has_extension_ci(const char *path, const char *ext) {
    if (!path || !ext) return false;
    size_t plen = strlen(path);
    size_t elen = strlen(ext);
    return plen > elen && strcasecmp(path + plen - elen, ext) == 0;
}


int open_trusted_dir_fd(const char *dir, bool root_only) {
    if (!dir || dir[0] != '/') return -1;
    uid_t me = geteuid();
    gid_t my_gid = getegid();
    int dfd = -1;
    const char *p = dir + 1;
#ifdef __ANDROID__
    if (!root_only && strncmp(dir, "/data/data/com.termux/files", 27) == 0 && (dir[27] == '\0' || dir[27] == '/')) {
        dfd = open("/data/data/com.termux/files", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (dfd < 0) return -1;
        struct stat ast;
        if (fstat(dfd, &ast) != 0 || !S_ISDIR(ast.st_mode) || !is_safe_mode(&ast, me, my_gid, false)) {
            close(dfd);
            return -1;
        }
        p = dir + 27;
        while (*p == '/') p++;
    }
#endif
    if (dfd < 0) {
        dfd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        if (dfd < 0) return -1;
    }
    while (*p == '/') p++;
    while (*p != '\0') {
        const char *slash = strchr(p, '/');
        size_t slen = slash ? (size_t)(slash - p) : strlen(p);
        if (slen == 0) {
            if (!slash) break;
            p = slash + 1;
            continue;
        }
        if (slen >= 256 || (slen == 1 && p[0] == '.') || (slen == 2 && p[0] == '.' && p[1] == '.')) {
            close(dfd);
            return -1;
        }
        char seg[256];
        memcpy(seg, p, slen);
        seg[slen] = '\0';
        int next_fd = openat(dfd, seg, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        close(dfd);
        if (next_fd < 0) return -1;
        struct stat st;
        if (fstat(next_fd, &st) != 0 || !S_ISDIR(st.st_mode) || !is_safe_mode(&st, me, my_gid, root_only)) {
            close(next_fd);
            return -1;
        }
        dfd = next_fd;
        if (!slash) break;
        p = slash + 1;
        while (*p == '/') p++;
    }
    return dfd;
}

int open_trusted_syslib_fd(const char *dir, const char *fname, bool root_only) {
    int dfd = open_trusted_dir_fd(dir, root_only);
    if (dfd < 0) return -1;
    int fd = openat(dfd, fname, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    close(dfd);
    if (fd < 0) return -1;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) ||
        !is_safe_mode(&st, geteuid(), getegid(), root_only)) {
        close(fd);
        return -1;
    }
    return fd;
}

int resolve_syslib_fd(const char *mod) {
    const char *fname = NULL;
    if (strcmp(mod, "math") == 0) fname = "znnlm_math.zig";
    else if (strcmp(mod, "gpu") == 0) fname = "znnlm_gpu.zig";
    else if (strcmp(mod, "sys") == 0) fname = "znnlm_sys.zig";
    else if (strcmp(mod, "gfx") == 0) fname = "znnlm_gfx.zig";
    else if (strcmp(mod, "z3") == 0) fname = "znnlm_z3.zig";
    else die("Unknown ZNNLM system library (supported: math, gpu, sys, gfx, z3)");

    const char *env_lib = getenv("ZNNLM_LIB");
    if (env_lib && env_lib[0]) {
        int fd = open_trusted_syslib_fd(env_lib, fname, true);
        if (fd < 0) die("Untrusted or invalid ZNNLM_LIB directory rejected");
        return fd;
    }

    char exe_buf[MAX_PATH_LEN];
    ssize_t elen = readlink("/proc/self/exe", exe_buf, sizeof(exe_buf) - 1);
    if (elen > 0 && (size_t)elen < sizeof(exe_buf) - 1) {
        exe_buf[elen] = '\0';
        char *slash = strrchr(exe_buf, '/');
        if (slash) {
            *slash = '\0';
            char cand_dir[MAX_PATH_LEN];
            int w1 = snprintf(cand_dir, sizeof(cand_dir), "%s/../lib/znnlm", exe_buf);
            if (w1 > 0 && (size_t)w1 < sizeof(cand_dir)) {
                char *real_dir = realpath(cand_dir, NULL);
                if (real_dir != NULL) {
                    int fd = open_trusted_syslib_fd(real_dir, fname, false);
                    free(real_dir);
                    if (fd >= 0) return fd;
                }
            }
            int w2 = snprintf(cand_dir, sizeof(cand_dir), "%s/lib/std", exe_buf);
            if (w2 > 0 && (size_t)w2 < sizeof(cand_dir)) {
                int fd = open_trusted_syslib_fd(cand_dir, fname, false);
                if (fd >= 0) return fd;
            }
        }
    }
    die("ZNNLM system library not installed in trusted location (run make install)");
    return -1;
}

void copy_fd_syslib(int in_fd, const char *dst) {
    if (in_fd < 0) die("Invalid system library file descriptor");
    FILE *in = fdopen(in_fd, "rb");
    if (!in) { close(in_fd); die("fdopen failed"); }
    FILE *out = open_secure_write(dst);
    char buf[4096];
    size_t n;
    while ((n = fread(buf, 1, sizeof(buf), in)) > 0) {
        if (fwrite(buf, 1, n, out) != n) {
            fclose(in);
            fclose(out);
            die("Write error staging system library");
        }
    }
    fclose(in);
    fclose(out);
}

void copy_file_safe(const char *src_path, const char *dst_path, bool is_nim) {
    validate_safe_path(src_path, false);
    if (is_nim && !has_extension_ci(src_path, ".nim")) die("Nim import must use .nim extension");
    if (!is_nim && !has_extension_ci(src_path, ".zig")) die("Zig import must use .zig extension");
    size_t len = 0;
    char *buf = read_and_scan_once(src_path, is_nim, &len);
    size_t line_len = 0;
    for (size_t i = 0; i < len; i++) {
        if (buf[i] == '\n') {
            line_len = 0;
        } else {
            line_len++;
            if (line_len >= MAX_LINE - 1) {
                free(buf);
                die("Source line exceeds safety limit");
            }
        }
    }
    FILE *out = open_secure_write(dst_path);
    if (len > 0 && fwrite(buf, 1, len, out) != len) {
        free(buf);
        fclose(out);
        die("Failed writing staged file");
    }
    free(buf);
    fclose(out);
}

int open_path_no_symlink(const char *path, int flags, mode_t mode) {
    if (!path || path[0] == '\0') return -1;
    if (path[0] != '/') {
        return open_relative_no_symlink(path, flags, mode);
    }
    char base[256];
    int dirfd = open_parent_dir_no_symlink_checked(path, base, sizeof(base), NULL);
    if (dirfd < 0) return -1;
    int fd = openat(dirfd, base, flags | O_NOFOLLOW | O_CLOEXEC, mode);
    close(dirfd);
    return fd;
}

bool find_trusted_tool(const char *name, char *out, size_t out_sz) {
    const char *path_env = getenv("PATH");
    if (!path_env) return false;
    char *copy = strdup(path_env);
    if (!copy) return false;
    char *saveptr = NULL;
    uid_t me = geteuid();
    bool found = false;
    for (char *dir = strtok_r(copy, ":", &saveptr); dir != NULL; dir = strtok_r(NULL, ":", &saveptr)) {
        if (!is_trusted_dir(dir)) continue;
        char full[MAX_PATH_LEN];
        int w = snprintf(full, sizeof(full), "%s/%s", dir, name);
        if (w <= 0 || (size_t)w >= sizeof(full)) continue;
        char *resolved = realpath(full, NULL);
        const char *target = full;
        if (resolved != NULL) {
            char rparent[MAX_PATH_LEN];
            int rp = snprintf(rparent, sizeof(rparent), "%s", resolved);
            if (rp <= 0 || (size_t)rp >= sizeof(rparent)) {
                free(resolved);
                continue;
            }
            char *rslash = strrchr(rparent, '/');
            if (!rslash) {
                free(resolved);
                continue;
            }
            if (rslash == rparent) rparent[1] = '\0';
            else *rslash = '\0';
            if (!is_trusted_dir(rparent)) {
                free(resolved);
                continue;
            }
            target = resolved;
        }
        int tfd = open(target, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
        if (tfd < 0) {
            free(resolved);
            continue;
        }
        struct stat st;
        bool ok = (fstat(tfd, &st) == 0 && S_ISREG(st.st_mode) &&
                   is_safe_mode(&st, me, getegid(), false) &&
                   (st.st_mode & 0111) != 0);
        close(tfd);
        if (ok) {
            if (out && out_sz > 0) {
                int rw = snprintf(out, out_sz, "%s", target);
                if (rw <= 0 || (size_t)rw >= out_sz) {
                    free(resolved);
                    free(copy);
                    return false;
                }
            }
            free(resolved);
            found = true;
            break;
        }
        free(resolved);
    }
    free(copy);
    return found;
}

bool tool_exists(const char *name) {
    return find_trusted_tool(name, NULL, 0);
}

void resolve_trusted_tool(const char *name, char *out, size_t out_sz) {
    if (find_trusted_tool(name, out, out_sz)) return;
    fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "ZNNLM " ZNNLM_VERSION " Error:" C_RESET " trusted '%s' binary not found in PATH\n", name);
    exit(1);
}


static void remove_dir_fd_recursive_bounded(int dirfd, int depth) {
    if (depth > 64) {
        close(dirfd);
        return;
    }
    DIR *d = fdopendir(dirfd);
    if (!d) {
        close(dirfd);
        return;
    }
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
        struct stat st;
        if (fstatat(dirfd, ent->d_name, &st, AT_SYMLINK_NOFOLLOW) != 0) continue;
        if (S_ISDIR(st.st_mode)) {
            int subfd = openat(dirfd, ent->d_name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
            if (subfd >= 0) {
                remove_dir_fd_recursive_bounded(subfd, depth + 1);
            }
            unlinkat(dirfd, ent->d_name, AT_REMOVEDIR);
        } else {
            unlinkat(dirfd, ent->d_name, 0);
        }
    }
    closedir(d);
}

void remove_path_recursive(const char *path) {
    char base[256];
    int pfd = open_parent_dir_no_symlink_checked(path, base, sizeof(base), NULL);
    if (pfd < 0) return;
    int dfd = openat(pfd, base, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (dfd >= 0) {
        remove_dir_fd_recursive_bounded(dfd, 0);
        unlinkat(pfd, base, AT_REMOVEDIR);
    } else if (errno == ENOTDIR || errno == ELOOP) {
        unlinkat(pfd, base, 0);
    }
    close(pfd);
}

void derive_alias(const char *path, char *out, size_t out_sz) {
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

void require_unique_alias(const char *alias, const ImportEntry *zig_imports, int zig_count, const ImportEntry *nim_imports, int nim_count) {
    if (strcmp(alias, "std") == 0 || strcmp(alias, "main") == 0 || strcmp(alias, "builtin") == 0 || strcmp(alias, "print") == 0) {
        die("Reserved module alias rejected");
    }
    for (int i = 0; i < zig_count; i++) {
        if (strcmp(zig_imports[i].alias, alias) == 0) die("Duplicate module alias rejected");
    }
    for (int i = 0; i < nim_count; i++) {
        if (strcmp(nim_imports[i].alias, alias) == 0) die("Duplicate module alias rejected");
    }
}

FILE *open_secure_create_exclusive(const char *path) {
    int fd = open_relative_no_symlink(path, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) die("Target file already exists or cannot be created securely");
    FILE *f = fdopen(fd, "w");
    if (!f) {
        close(fd);
        die("Cannot bind stream to new file");
    }
    return f;
}

