#ifndef ZNNLM_DRV_CORE_H
#define ZNNLM_DRV_CORE_H

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#ifndef _XOPEN_SOURCE
#define _XOPEN_SOURCE 700
#endif
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#ifdef __linux__
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <stddef.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#if defined(__x86_64__)
#define ZNNLM_AUDIT_ARCH AUDIT_ARCH_X86_64
#elif defined(__aarch64__)
#define ZNNLM_AUDIT_ARCH AUDIT_ARCH_AARCH64
#elif defined(__riscv) && (__riscv_xlen == 64)
#define ZNNLM_AUDIT_ARCH AUDIT_ARCH_RISCV64
#elif defined(__arm__)
#define ZNNLM_AUDIT_ARCH AUDIT_ARCH_ARM
#elif defined(__i386__)
#define ZNNLM_AUDIT_ARCH AUDIT_ARCH_I386
#else
#define ZNNLM_AUDIT_ARCH 0
#endif
#endif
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
    int syslib_fd;
} ImportEntry;

typedef struct {
    int import_idx;
    char name[64];
    char zig_sig[320];
} NimExport;

extern char g_active_stage_dir[MAX_PATH_LEN];
extern pid_t g_active_nim_pids[MAX_IMPORTS];
extern int g_active_nim_count;
extern volatile sig_atomic_t g_terminated_sig;
extern bool g_allow_no_landlock;

void reap_nim_children(pid_t *pids, int count);
void cleanup_on_exit(void);
void abort_if_signaled(void);
void install_signal_cleanup_handlers(void);
void reset_child_cleanup_state(void);
void reject_unsafe_loader_env(void);
void sanitize_parent_env(void);
void enforce_child_sandbox(void);
void enforce_user_run_limits(void);
void *platform_open_gpu_dl(const char *path, const char *slash);
#ifdef __ANDROID__
bool is_allowed_termux_loader_list(const char *var_name, const char *val);
#endif

long long now_ms(void);
void sleep_ms(long ms);
void die(const char *msg);
char *trim(char *s);
void fprint_sanitized(FILE *stream, const char *s);

void validate_safe_path(const char *path, bool allow_absolute);
bool is_valid_ident(const char *s);
void require_valid_ident(const char *s, const char *ctx);
bool is_safe_mode(const struct stat *st, uid_t me, gid_t my_gid, bool root_only);
bool is_trusted_dir_policy(const char *dir, bool root_only);
bool is_trusted_dir(const char *dir);
int ensure_private_dir_fd(const char *path);
int ensure_private_subdir_at(int parent_fd, const char *name);
int open_relative_no_symlink(const char *rel_path, int flags, mode_t mode);
FILE *open_secure_read(const char *path);
FILE *open_secure_write(const char *path);
FILE *open_secure_create_exclusive(const char *path);
void ensure_complete_line(const char *line, FILE *f);
bool has_extension_ci(const char *path, const char *ext);
int open_trusted_dir_fd(const char *dir, bool root_only);
int open_trusted_syslib_fd(const char *dir, const char *fname, bool root_only);
int resolve_syslib_fd(const char *mod);
void copy_fd_syslib(int in_fd, const char *dst);
void copy_file_safe(const char *src_path, const char *dst_path, bool is_nim);
int open_path_no_symlink(const char *path, int flags, mode_t mode);
int open_parent_dir_no_symlink_checked(const char *path, char *base_out, size_t base_sz, const char **err_out);
int open_parent_dir_no_symlink(const char *path, char *base_out, size_t base_sz);
void publish_binary_atomically(const char *staged_bin, const char *output_bin);
void remove_path_recursive(const char *path);
bool find_trusted_tool(const char *name, char *out, size_t out_sz);
bool tool_exists(const char *name);
void resolve_trusted_tool(const char *name, char *out, size_t out_sz);
void derive_alias(const char *path, char *out, size_t out_sz);
void require_unique_alias(const char *alias, const ImportEntry *zig_imports, int zig_count, const ImportEntry *nim_imports, int nim_count);

int open_trusted_exec_fd(const char *path);
void exec_with_clean_env_opts(const char *bin, char *const argv[], bool user_run);
void exec_with_clean_env(const char *bin, char *const argv[]);
void dump_file_stderr(const char *path);
void terminate_child_bounded(pid_t pid, int *status_out);
int run_argv_direct(char *const argv[]);
int run_stage_animated(int step, int total, const char *label, const char *log_path, char *const argv[]);

void run_gpu_probe(void);

bool is_ident_char(unsigned char c);
bool is_nim_ident_char(unsigned char c);
void check_security_buffer(const char *full_content, bool is_nim);
void reject_binary_or_nul(const char *buf, size_t len);
char *read_and_scan_once(const char *path, bool is_nim, size_t *out_len);
char *find_matching_paren(char *open_p);
void validate_contract_expr(const char *expr);

void map_nim_type_to_zig_strict(const char *nim_t, char *out, size_t out_sz);
void update_nim_multiline_state(const char *line, bool *in_triple, int *comment_depth, bool *comment_is_doc);
int parse_nim_exports(const char *nim_path, const char *alias, int import_idx, NimExport *exports, int count);
void generate_safe_nim_wrapper(const char *staged_nim_path, const char *alias, const char *wrapped_path);

void create_run_staging_dir(char *out_dir, size_t out_sz);
int z3_verify_contracts_in_source(const char *stage_dir, const char *src_buf, bool strict_require_z3, int *proved_out, int *skipped_out);
bool compile_znnlm_native_c(const char *stage_dir, const char *src_buf, const char *output_bin, bool run_after, bool check_only);
#ifdef ZNNLM_EMBEDDED_ZIG
extern int znnlm_embedded_zig_main(int argc, char **argv);
#endif
bool resolve_self_exe(char *out, size_t out_sz);
bool compile_znnlm_embedded_zig(const char *stage_dir, const char *gen_zig, const char *output_bin, bool run_after, bool check_only);
void compile_znnlm(const char *input_path, const char *output_bin, bool run_after, bool emit_only, bool check_only);

#endif
