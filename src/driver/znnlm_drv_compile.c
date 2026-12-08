#include "znnlm_drv_core.h"

void create_run_staging_dir(char *out_dir, size_t out_sz) {
    int cache_dfd = ensure_private_dir_fd(".znnlm-cache");
    int rfd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
    if (rfd < 0) {
        close(cache_dfd);
        die("Cannot open /dev/urandom for staging directory");
    }
    for (int attempt = 0; attempt < 64; attempt++) {
        unsigned char rnd[8];
        if (read(rfd, rnd, sizeof(rnd)) != (ssize_t)sizeof(rnd)) {
            close(rfd);
            close(cache_dfd);
            die("Entropy read failed for staging directory");
        }
        char sub[32];
        int sw = snprintf(sub, sizeof(sub), "run-%02x%02x%02x%02x%02x%02x%02x%02x",
                          rnd[0], rnd[1], rnd[2], rnd[3], rnd[4], rnd[5], rnd[6], rnd[7]);
        if (sw <= 0 || (size_t)sw >= sizeof(sub)) {
            close(rfd);
            close(cache_dfd);
            die("Staging name overflow");
        }
        if (mkdirat(cache_dfd, sub, 0700) == 0) {
            int sfd = openat(cache_dfd, sub, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
            close(rfd);
            close(cache_dfd);
            if (sfd < 0) die("Cannot verify isolated staging directory");
            close(sfd);
            int w = snprintf(out_dir, out_sz, ".znnlm-cache/%s", sub);
            if (w <= 0 || (size_t)w >= out_sz) die("Staging directory path overflow");
            return;
        }
        if (errno != EEXIST) break;
    }
    close(rfd);
    close(cache_dfd);
    die("Cannot create isolated staging directory");
}

bool resolve_self_exe(char *out, size_t out_sz) {
#if defined(__linux__) || defined(__ANDROID__)
    ssize_t n = readlink("/proc/self/exe", out, out_sz - 1);
    if (n > 0 && (size_t)n < out_sz) {
        out[n] = '\0';
        return true;
    }
#endif
    return false;
}

#ifdef ZNNLM_EMBEDDED_ZIG
static const char *detect_embedded_zig_target(void) {
#if defined(__ANDROID__) && defined(__aarch64__)
    return "aarch64-linux-android";
#elif defined(__ANDROID__) && defined(__x86_64__)
    return "x86_64-linux-android";
#elif defined(__aarch64__) && defined(__APPLE__)
    return "aarch64-macos";
#elif defined(__x86_64__) && defined(__APPLE__)
    return "x86_64-macos";
#elif defined(__aarch64__)
    return "aarch64-linux";
#elif defined(__x86_64__)
    return "x86_64-linux";
#else
    return "native";
#endif
}

static bool find_embedded_zig_assets(char *zig_lib_out, size_t lib_sz, char *zig_h_inc_out, size_t inc_sz) {
    struct stat st;
    if (stat("lib/std/std.zig", &st) == 0 && stat("stage1/zig.h", &st) == 0) {
        snprintf(zig_lib_out, lib_sz, "lib");
        snprintf(zig_h_inc_out, inc_sz, "stage1");
        return true;
    }
    const char *prefix = getenv("PREFIX");
    if (prefix && prefix[0] == '/') {
        char p_lib[MAX_PATH_LEN];
        char p_inc[MAX_PATH_LEN];
        char chk1[MAX_PATH_LEN + 32];
        char chk2[MAX_PATH_LEN + 32];
        snprintf(p_lib, sizeof(p_lib), "%s/lib/znnlm/zig_lib", prefix);
        snprintf(p_inc, sizeof(p_inc), "%s/lib/znnlm/include", prefix);
        snprintf(chk1, sizeof(chk1), "%s/std/std.zig", p_lib);
        snprintf(chk2, sizeof(chk2), "%s/zig.h", p_inc);
        if (stat(chk1, &st) == 0 && stat(chk2, &st) == 0) {
            snprintf(zig_lib_out, lib_sz, "%s", p_lib);
            snprintf(zig_h_inc_out, inc_sz, "%s", p_inc);
            return true;
        }
    }
    if (stat("/usr/local/lib/znnlm/zig_lib/std/std.zig", &st) == 0 &&
        stat("/usr/local/lib/znnlm/include/zig.h", &st) == 0) {
        snprintf(zig_lib_out, lib_sz, "/usr/local/lib/znnlm/zig_lib");
        snprintf(zig_h_inc_out, inc_sz, "/usr/local/lib/znnlm/include");
        return true;
    }
    return false;
}

#endif

bool compile_znnlm_embedded_zig(const char *stage_dir, const char *gen_zig, const char *output_bin, bool run_after, bool check_only) {
#ifndef ZNNLM_EMBEDDED_ZIG
    (void)stage_dir; (void)gen_zig; (void)output_bin; (void)run_after; (void)check_only;
    return false;
#else
    char self_exe[MAX_PATH_LEN];
    if (!resolve_self_exe(self_exe, sizeof(self_exe))) return false;
    char zig_lib[MAX_PATH_LEN];
    char zig_inc[MAX_PATH_LEN];
    if (!find_embedded_zig_assets(zig_lib, sizeof(zig_lib), zig_inc, sizeof(zig_inc))) return false;
    char gcc_bin[MAX_PATH_LEN];
    if (!find_trusted_tool("gcc", gcc_bin, sizeof(gcc_bin))) {
        if (!find_trusted_tool("cc", gcc_bin, sizeof(gcc_bin))) return false;
    }

    char out_c[MAX_PATH_LEN];
    char emit_flag[MAX_PATH_LEN + 32];
    char root_flag[MAX_PATH_LEN + 16];
    char inc_flag[MAX_PATH_LEN + 8];
    char z1_log[MAX_PATH_LEN];
    char cc_log[MAX_PATH_LEN];
    snprintf(out_c, sizeof(out_c), "%s/embedded_zig.c", stage_dir);
    snprintf(emit_flag, sizeof(emit_flag), "-femit-bin=%s", out_c);
    snprintf(root_flag, sizeof(root_flag), "-Mroot=%s", gen_zig);
    snprintf(inc_flag, sizeof(inc_flag), "-I%s", zig_inc);
    snprintf(z1_log, sizeof(z1_log), "%s/embedded_zig.log", stage_dir);
    snprintf(cc_log, sizeof(cc_log), "%s/embedded_cc.log", stage_dir);

    char a_int[] = "--internal-zig";
    char a_be[] = "build-obj";
    char a_ofmt[] = "-ofmt=c";
    char a_lc[] = "-lc";
    char a_opt[] = "-OReleaseFast";
    char a_tgt[] = "-target";
    char a_tgtv[64];
    snprintf(a_tgtv, sizeof(a_tgtv), "%s", detect_embedded_zig_target());
    char a_nm[] = "--name";
    char a_nmv[] = "znnlm_app";

    char *z_argv[] = {
        self_exe, a_int, zig_lib, a_be, a_ofmt, a_lc, a_opt,
        a_tgt, a_tgtv, a_nm, a_nmv, emit_flag, root_flag, NULL
    };

    if (run_stage_animated(2, 3, "Zig Compilation", z1_log, z_argv) != 0) {
        return false;
    }

    char rt_c[MAX_PATH_LEN];
    snprintf(rt_c, sizeof(rt_c), "%s/embedded_rt.c", stage_dir);
    FILE *rf = open_secure_write(rt_c);
    fprintf(rf,
        "__attribute__((weak)) double __floatundidf(unsigned long long a) { return (double)a; }\n"
        "__attribute__((weak)) double __floatdidf(long long a) { return (double)a; }\n"
        "__attribute__((weak)) float __floatundisf(unsigned long long a) { return (float)a; }\n"
        "__attribute__((weak)) float __floatdisf(long long a) { return (float)a; }\n"
        "__attribute__((weak)) unsigned long long __fixunsdfdi(double a) { return (unsigned long long)a; }\n"
        "__attribute__((weak)) long long __fixdfdi(double a) { return (long long)a; }\n"
        "__attribute__((weak)) unsigned int __fixunssfsi(float a) { return (unsigned int)a; }\n"
        "__attribute__((weak)) int __fixsfsi(float a) { return (int)a; }\n"
        "__attribute__((weak)) unsigned int __fixunsdfsi(double a) { return (unsigned int)a; }\n"
        "__attribute__((weak)) int __fixdfsi(double a) { return (int)a; }\n"
        "__attribute__((weak)) float __floatunsisf(unsigned int a) { return (float)a; }\n"
        "__attribute__((weak)) float __floatsisf(int a) { return (float)a; }\n"
        "__attribute__((weak)) double __floatunsidf(unsigned int a) { return (double)a; }\n"
        "__attribute__((weak)) double __floatsidf(int a) { return (double)a; }\n"
        "__attribute__((weak)) unsigned long long __fixunssfdi(float a) { return (unsigned long long)a; }\n"
        "__attribute__((weak)) long long __fixsfdi(float a) { return (long long)a; }\n");
    fclose(rf);

    char out_arg[MAX_PATH_LEN];
    snprintf(out_arg, sizeof(out_arg), "%s", output_bin);
    char c_std[] = "-std=c99";
    char c_o3[] = "-O3";
    char c_fpie[] = "-fPIE";
    char c_pie[] = "-pie";
    char c_sp[] = "-fstack-protector-strong";
    char c_relro[] = "-Wl,-z,relro,-z,now";
    char c_nx[] = "-Wl,-z,noexecstack";
    char c_w[] = "-w";
    char c_o[] = "-o";
    char c_lm[] = "-lm";
    char c_lp[] = "-lpthread";
    char c_ldl[] = "-ldl";
    char *cc_argv[] = {
        gcc_bin, c_std, c_o3, c_w, c_fpie, c_pie, c_sp, c_relro, c_nx,
        inc_flag, out_c, rt_c, c_o, out_arg, c_lm, c_lp, c_ldl, NULL
    };
    if (run_stage_animated(3, 3, "Native Linker", cc_log, cc_argv) != 0) {
        return false;
    }
    if (check_only) return true;
    if (run_after) {
        char *run_argv[] = { out_arg, NULL };
        if (run_argv_direct(run_argv) != 0) die("Program exited with non-zero status");
        return true;
    }
    return true;
#endif
}
void compile_znnlm(const char *input_path, const char *output_bin, bool run_after, bool emit_only, bool check_only) {
    validate_safe_path(input_path, true);
    validate_safe_path(output_bin, false);
    size_t src_len = 0;
    char *src_buf = read_and_scan_once(input_path, false, &src_len);
    FILE *in = fmemopen(src_buf, src_len > 0 ? src_len : 1, "r");
    if (!in) {
        free(src_buf);
        die("Cannot open in-memory source stream");
    }

    long long total_t0 = now_ms();
    long long s1_t0 = total_t0;
    if (!emit_only) {
        printf("\n  " C_BOLD C_WHITE "ZNNLM " ZNNLM_VERSION C_RESET " " C_LIME "▸" C_RESET " %s\n", input_path);
    }

    char stage_dir[MAX_PATH_LEN];
    create_run_staging_dir(stage_dir, sizeof(stage_dir));
    snprintf(g_active_stage_dir, sizeof(g_active_stage_dir), "%s", stage_dir);
    atexit(cleanup_on_exit);
    install_signal_cleanup_handlers();

    ImportEntry nim_imports[MAX_IMPORTS];
    ImportEntry zig_imports[MAX_IMPORTS];
    NimExport nim_exports[MAX_EXPORTS];
    int nim_count = 0;
    int zig_count = 0;
    int export_count = 0;
    int contract_count = 0;
    bool has_main = false;
    int brace_depth = 0;

    char body_path[MAX_PATH_LEN];
    int wb = snprintf(body_path, sizeof(body_path), "%s/body.zig.part", stage_dir);
    if (wb <= 0 || (size_t)wb >= sizeof(body_path)) die("Staging body path overflow");
    FILE *body_f = open_secure_write(body_path);

    bool in_header = true;
    char line[MAX_LINE];
    while (src_len > 0 && fgets(line, sizeof(line), in)) {
        ensure_complete_line(line, in);
        char copy[MAX_LINE];
        snprintf(copy, sizeof(copy), "%s", line);
        char *p = trim(copy);

        if (in_header && strncmp(p, "use ", 4) == 0) {
            char *rest = trim(p + 4);
            size_t rlen = strlen(rest);
            while (rlen > 0 && (rest[rlen - 1] == ';' || rest[rlen - 1] == ' ')) rest[--rlen] = '\0';
            char *cur = rest;
            bool parsed_any = false;
            while (*cur != '\0') {
                char *comma = strchr(cur, ',');
                if (comma) *comma = '\0';
                char *item = trim(cur);
                if (item[0] == '\0') die("Empty module in use directive");
                char *as_kw = strstr(item, " as ");
                char *mod = item;
                char *alias = item;
                if (as_kw) {
                    *as_kw = '\0';
                    mod = trim(item);
                    alias = trim(as_kw + 4);
                }
                if (zig_count >= MAX_IMPORTS) die("Exceeded maximum Zig imports limit");
                require_valid_ident(mod, "use module");
                require_valid_ident(alias, "use alias");
                require_unique_alias(alias, zig_imports, zig_count, nim_imports, nim_count);
                zig_imports[zig_count].syslib_fd = resolve_syslib_fd(mod);
                zig_imports[zig_count].path[0] = '\0';
                int wa = snprintf(zig_imports[zig_count].alias, sizeof(zig_imports[zig_count].alias), "%s", alias);
                if (wa <= 0 || (size_t)wa >= sizeof(zig_imports[zig_count].alias)) die("Module alias overflow");
                zig_imports[zig_count].is_syslib = true;
                zig_count++;
                parsed_any = true;
                if (!comma) break;
                cur = comma + 1;
            }
            if (!parsed_any) die("Empty use directive");
            continue;
        }

        if (in_header && strncmp(p, "import ", 7) == 0) {
            char *ip = trim(p + 7);
            int kind = 0;
            if (strncmp(ip, "nim ", 4) == 0) {
                kind = 1;
                ip = trim(ip + 4);
            } else if (strncmp(ip, "zig ", 4) == 0) {
                kind = 2;
                ip = trim(ip + 4);
            }
            if (*ip != '"') die("Invalid import syntax: expected quoted path");
            char *path_start = ip + 1;
            char *q = strchr(path_start, '"');
            if (!q) die("Invalid import syntax: unterminated string");
            *q = '\0';
            char *after = trim(q + 1);
            size_t alen = strlen(after);
            while (alen > 0 && (after[alen - 1] == ';' || after[alen - 1] == ' ')) after[--alen] = '\0';
            char alias_tmp[64];
            if (after[0] == '\0') {
                derive_alias(path_start, alias_tmp, sizeof(alias_tmp));
            } else if (strncmp(after, "as ", 3) == 0) {
                char *custom_a = trim(after + 3);
                if (snprintf(alias_tmp, sizeof(alias_tmp), "%s", custom_a) >= (int)sizeof(alias_tmp)) {
                    die("Import alias overflow");
                }
            } else {
                die("Unexpected trailing tokens after import directive");
            }
            if (kind == 0) {
                if (has_extension_ci(path_start, ".nim")) kind = 1;
                else if (has_extension_ci(path_start, ".zig")) kind = 2;
                else die("Auto-import requires .nim or .zig file extension");
            }
            validate_safe_path(path_start, false);
            require_valid_ident(alias_tmp, "import alias");
            require_unique_alias(alias_tmp, zig_imports, zig_count, nim_imports, nim_count);
            if (kind == 1) {
                if (nim_count >= MAX_IMPORTS) die("Exceeded maximum Nim imports limit");
                char staged_nim[MAX_PATH_LEN];
                int ws = snprintf(staged_nim, sizeof(staged_nim), "%s/%s_src.nim", stage_dir, alias_tmp);
                if (ws <= 0 || (size_t)ws >= sizeof(staged_nim)) die("Staged Nim path overflow");
                copy_file_safe(path_start, staged_nim, true);
                int wp = snprintf(nim_imports[nim_count].path, MAX_PATH_LEN, "%s", staged_nim);
                int wa = snprintf(nim_imports[nim_count].alias, sizeof(nim_imports[nim_count].alias), "%s", alias_tmp);
                int wl = snprintf(nim_imports[nim_count].lib_out, MAX_PATH_LEN, "%s/lib%s.a", stage_dir, alias_tmp);
                if (wp <= 0 || (size_t)wp >= MAX_PATH_LEN || wa <= 0 || (size_t)wa >= sizeof(nim_imports[nim_count].alias) || wl <= 0 || (size_t)wl >= MAX_PATH_LEN) die("Nim import path overflow");
                export_count = parse_nim_exports(nim_imports[nim_count].path, nim_imports[nim_count].alias, nim_count, nim_exports, export_count);
                nim_count++;
            } else {
                if (zig_count >= MAX_IMPORTS) die("Exceeded maximum Zig imports limit");
                int wp = snprintf(zig_imports[zig_count].path, MAX_PATH_LEN, "%s", path_start);
                int wa = snprintf(zig_imports[zig_count].alias, sizeof(zig_imports[zig_count].alias), "%s", alias_tmp);
                if (wp <= 0 || (size_t)wp >= MAX_PATH_LEN || wa <= 0 || (size_t)wa >= sizeof(zig_imports[zig_count].alias)) die("Zig import path overflow");
                zig_imports[zig_count].is_syslib = false;
                zig_imports[zig_count].syslib_fd = -1;
                zig_count++;
            }
            continue;
        }

        if (p[0] != '\0' && !(p[0] == '/' && p[1] == '/')) in_header = false;

        if (strncmp(p, "\\\\", 2) == 0) {
            fputs(line, body_f);
            continue;
        }

        bool is_req = (strncmp(p, "requires", 8) == 0 && (p[8] == '(' || isspace((unsigned char)p[8])));
        bool is_ens = (strncmp(p, "ensures", 7) == 0 && (p[7] == '(' || isspace((unsigned char)p[7])));
        bool is_inv = (strncmp(p, "invariant", 9) == 0 && (p[9] == '(' || isspace((unsigned char)p[9])));
        if (is_req || is_ens || is_inv) {
            const char *cname = is_req ? "requires" : (is_ens ? "ensures" : "invariant");
            char *cp = p + (is_req ? 8 : (is_ens ? 7 : 9));
            while (isspace((unsigned char)*cp)) cp++;
            if (*cp != '(') goto not_contract;
            char *open_p = cp;
            char *close_p = open_p ? find_matching_paren(open_p) : NULL;
            if (!open_p || !close_p || close_p <= open_p) die("Malformed contract statement");
            bool seen_semi = false;
            for (const char *tail = close_p + 1; *tail != '\0'; tail++) {
                if (isspace((unsigned char)*tail)) continue;
                if (*tail == '/' && tail[1] == '/') break;
                if (*tail == ';' && !seen_semi) {
                    seen_semi = true;
                    continue;
                }
                die("Unexpected trailing tokens after contract statement");
            }
            *close_p = '\0';
            validate_contract_expr(open_p + 1);
            contract_count++;
            fprintf(body_f, "    if (!(%s)) @panic(\"ZNNLM %s contract violated\");\n", open_p + 1, cname);
            continue;
        }
        not_contract:

        if (brace_depth == 0) {
            const char *mp = p;
            if (strncmp(mp, "pub", 3) == 0 && isspace((unsigned char)mp[3])) {
                mp += 3;
                while (isspace((unsigned char)*mp)) mp++;
            }
            if (strncmp(mp, "fn", 2) == 0 && isspace((unsigned char)mp[2])) {
                mp += 2;
                while (isspace((unsigned char)*mp)) mp++;
                if (strncmp(mp, "main", 4) == 0) {
                    mp += 4;
                    while (isspace((unsigned char)*mp)) mp++;
                    if (*mp == '(') {
                        if (has_main) die("Duplicate top-level 'main' rejected");
                        has_main = true;
                        fprintf(body_f, "fn znnlmUserMain(%s\n", mp + 1);
                        for (const char *bp = mp + 1; *bp != '\0'; bp++) {
                            if (*bp == '/' && bp[1] == '/') break;
                            if (*bp == '{') brace_depth++;
                            else if (*bp == '}' && brace_depth > 0) brace_depth--;
                        }
                        continue;
                    }
                }
            }
        }
        {
            bool in_str = false;
            bool in_chr = false;
            for (const char *bp = p; *bp != '\0'; bp++) {
                if (!in_str && !in_chr && *bp == '/' && bp[1] == '/') break;
                if (!in_chr && *bp == '"' && (bp == p || bp[-1] != '\\')) in_str = !in_str;
                else if (!in_str && *bp == '\'' && (bp == p || bp[-1] != '\\')) in_chr = !in_chr;
                else if (!in_str && !in_chr) {
                    if (*bp == '{') brace_depth++;
                    else if (*bp == '}' && brace_depth > 0) brace_depth--;
                }
            }
        }

        fputs(line, body_f);
    }
    fclose(in);
    fclose(body_f);
    if (!has_main) die("Missing required 'pub fn main(...)' entry point");

    char gen_zig[MAX_PATH_LEN];
    int wg = snprintf(gen_zig, sizeof(gen_zig), "%s/main.zig", stage_dir);
    if (wg <= 0 || (size_t)wg >= sizeof(gen_zig)) die("Generated Zig path overflow");
    FILE *out = open_secure_write(gen_zig);

    fprintf(out, "const __znnlm_std = @import(\"std\");\n");
    fprintf(out, "const print = __znnlm_std.debug.print;\n");
    fprintf(out, "const std = struct {\n");
    fprintf(out, "    pub const debug = struct { pub const print = __znnlm_std.debug.print; };\n");
    fprintf(out, "    pub const math = __znnlm_std.math;\n");
    fprintf(out, "    pub const mem = struct {\n");
    fprintf(out, "        pub const eql = __znnlm_std.mem.eql;\n");
    fprintf(out, "        pub const zeroes = __znnlm_std.mem.zeroes;\n");
    fprintf(out, "        pub const indexOf = __znnlm_std.mem.indexOf;\n");
    fprintf(out, "        pub const indexOfScalar = __znnlm_std.mem.indexOfScalar;\n");
    fprintf(out, "        pub const startsWith = __znnlm_std.mem.startsWith;\n");
    fprintf(out, "        pub const endsWith = __znnlm_std.mem.endsWith;\n");
    fprintf(out, "        pub const copyForwards = __znnlm_std.mem.copyForwards;\n");
    fprintf(out, "    };\n");
    fprintf(out, "};\n");
    for (int i = 0; i < zig_count; i++) {
        char staged[MAX_PATH_LEN];
        int ws = snprintf(staged, sizeof(staged), "%s/%s.zig", stage_dir, zig_imports[i].alias);
        if (ws <= 0 || (size_t)ws >= sizeof(staged)) die("Staged Zig path overflow");
        if (zig_imports[i].is_syslib) {
            copy_fd_syslib(zig_imports[i].syslib_fd, staged);
            zig_imports[i].syslib_fd = -1;
        } else {
            copy_file_safe(zig_imports[i].path, staged, false);
        }
        fprintf(out, "const %s = @import(\"%s.zig\");\n", zig_imports[i].alias, zig_imports[i].alias);
    }

    if (nim_count > 0) {
        char bridge_path[MAX_PATH_LEN];
        int wbr = snprintf(bridge_path, sizeof(bridge_path), "%s/znnlm_nim_bridge_gen.zig", stage_dir);
        if (wbr <= 0 || (size_t)wbr >= sizeof(bridge_path)) die("Nim bridge path overflow");
        FILE *br = open_secure_write(bridge_path);
        fprintf(br, "const __znnlm_std = @import(\"std\");\n");
        fprintf(br, "const __znnlm_builtin = @import(\"builtin\");\n");
        for (int i = 0; i < nim_count; i++) {
            fprintf(br, "extern fn %s_NimMain() callconv(.c) void;\n", nim_imports[i].alias);
        }
        fprintf(br, "var znnlm_nim_state = __znnlm_std.atomic.Value(u32).init(0);\n");
        fprintf(br, "fn znnlmEnsureNimInit() void {\n");
        fprintf(br, "    if (znnlm_nim_state.load(.acquire) == 2) return;\n");
        fprintf(br, "    if (znnlm_nim_state.cmpxchgStrong(0, 1, .acq_rel, .acquire) == null) {\n");
        for (int i = 0; i < nim_count; i++) {
            fprintf(br, "        %s_NimMain();\n", nim_imports[i].alias);
        }
        fprintf(br, "        znnlm_nim_state.store(2, .release);\n");
        fprintf(br, "        if (__znnlm_builtin.os.tag == .linux) _ = __znnlm_std.os.linux.syscall3(.futex, @intFromPtr(&znnlm_nim_state.raw), 129, 0x7fffffff);\n");
        fprintf(br, "        return;\n");
        fprintf(br, "    }\n");
        fprintf(br, "    while (znnlm_nim_state.load(.acquire) != 2) {\n");
        fprintf(br, "        if (__znnlm_builtin.os.tag == .linux) {\n");
        fprintf(br, "            _ = __znnlm_std.os.linux.syscall6(.futex, @intFromPtr(&znnlm_nim_state.raw), 128, 1, 0, 0, 0);\n");
        fprintf(br, "        } else {\n");
        fprintf(br, "            __znnlm_std.atomic.spinLoopHint();\n");
        fprintf(br, "        }\n");
        fprintf(br, "    }\n");
        fprintf(br, "}\n");
        for (int i = 0; i < export_count; i++) {
            fprintf(br, "%s\n", nim_exports[i].zig_sig);
        }
        for (int i = 0; i < nim_count; i++) {
            fprintf(br, "pub const %s = struct {\n", nim_imports[i].alias);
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
                    size_t ca_off = 0;
                    char pcopy[256];
                    snprintf(pcopy, sizeof(pcopy), "%s", params);
                    char *sp = NULL;
                    char *t = strtok_r(pcopy, ",", &sp);
                    bool first = true;
                    while (t) {
                        char *col = strchr(t, ':');
                        if (col) {
                            *col = '\0';
                            int w = snprintf(call_args + ca_off, sizeof(call_args) - ca_off, "%s%s", first ? "" : ", ", trim(t));
                            if (w < 0 || (size_t)w >= sizeof(call_args) - ca_off) die("Generated Nim call arguments overflow");
                            ca_off += (size_t)w;
                            first = false;
                        }
                        t = strtok_r(NULL, ",", &sp);
                    }
                    fprintf(br, "    pub fn %s(%s) %s {\n", nim_exports[j].name, params, ret);
                    fprintf(br, "        znnlmEnsureNimInit();\n");
                    if (strcmp(ret, "void") == 0) {
                        fprintf(br, "        znnlm_nim_%s_%s(%s);\n", nim_imports[i].alias, nim_exports[j].name, call_args);
                    } else {
                        fprintf(br, "        return znnlm_nim_%s_%s(%s);\n", nim_imports[i].alias, nim_exports[j].name, call_args);
                    }
                    fprintf(br, "    }\n");
                }
            }
            fprintf(br, "};\n");
        }
        fclose(br);
        fprintf(out, "const __znnlm_nim_bridge = @import(\"znnlm_nim_bridge_gen.zig\");\n");
        for (int i = 0; i < nim_count; i++) {
            fprintf(out, "const %s = __znnlm_nim_bridge.%s;\n", nim_imports[i].alias, nim_imports[i].alias);
        }
    }

    FILE *bf = open_secure_read(body_path);
    while (fgets(line, sizeof(line), bf)) {
        fputs(line, out);
    }
    fclose(bf);

    bool has_gpu_syslib = false;
    for (int i = 0; i < zig_count; i++) {
        if (zig_imports[i].is_syslib && strcmp(zig_imports[i].alias, "gpu") == 0) {
            has_gpu_syslib = true;
            break;
        }
    }
    if (has_main) {
        fprintf(out, "\nexport fn main() callconv(.c) c_int {\n");
        if (has_gpu_syslib) fprintf(out, "    gpu.initGpuEnvSingleThreaded();\n");
        fprintf(out, "    if (@import(\"builtin\").os.tag == .linux) {\n");
        fprintf(out, "        const arch = @import(\"builtin\").cpu.arch;\n");
        fprintf(out, "        const audit_arch: u32 = switch (arch) {\n");
        fprintf(out, "            .x86_64 => 0xC000003E,\n");
        fprintf(out, "            .aarch64 => 0xC00000B7,\n");
        fprintf(out, "            .riscv64 => 0xC00000F3,\n");
        fprintf(out, "            .arm => 0x40000028,\n");
        fprintf(out, "            .x86 => 0x40000003,\n");
        fprintf(out, "            else => 0,\n");
        fprintf(out, "        };\n");
        fprintf(out, "        if (audit_arch == 0) __znnlm_std.os.linux.exit_group(126);\n");
        fprintf(out, "        const execve_nr: u32 = switch (arch) {\n");
        fprintf(out, "            .x86_64 => 59,\n");
        fprintf(out, "            .aarch64, .riscv64 => 221,\n");
        fprintf(out, "            .arm, .x86 => 11,\n");
        fprintf(out, "            else => 0,\n");
        fprintf(out, "        };\n");
        fprintf(out, "        const execveat_nr: u32 = switch (arch) {\n");
        fprintf(out, "            .x86_64 => 322,\n");
        fprintf(out, "            .aarch64, .riscv64 => 281,\n");
        fprintf(out, "            .arm => 387,\n");
        fprintf(out, "            .x86 => 358,\n");
        fprintf(out, "            else => 0,\n");
        fprintf(out, "        };\n");
        fprintf(out, "        const ptrace_nr: u32 = switch (arch) { .x86_64 => 101, .aarch64, .riscv64 => 117, .arm, .x86 => 26, else => 0 };\n");
        fprintf(out, "        const mprotect_nr: u32 = switch (arch) { .x86_64 => 10, .aarch64, .riscv64 => 226, .arm, .x86 => 125, else => 0 };\n");
        fprintf(out, "        const pkey_mprot_nr: u32 = switch (arch) { .x86_64 => 329, .aarch64, .riscv64 => 288, .arm => 394, .x86 => 380, else => 0 };\n");
        fprintf(out, "        const mmap_nr: u32 = switch (arch) { .x86_64 => 9, .aarch64, .riscv64 => 222, .arm, .x86 => 192, else => 0 };\n");
        fprintf(out, "        const old_mmap_nr: u32 = if (arch == .x86) 90 else 0xFFFF_FFFF;\n");
        fprintf(out, "        const prctl_nr: u32 = switch (arch) { .x86_64 => 157, .aarch64, .riscv64 => 167, .arm, .x86 => 172, else => 0 };\n");
        fprintf(out, "        const pvm_read_nr: u32 = switch (arch) { .x86_64 => 310, .aarch64, .riscv64 => 270, .arm => 376, .x86 => 347, else => 0 };\n");
        fprintf(out, "        const pvm_write_nr: u32 = switch (arch) { .x86_64 => 311, .aarch64, .riscv64 => 271, .arm => 377, .x86 => 348, else => 0 };\n");
        fprintf(out, "        const memfd_nr: u32 = switch (arch) { .x86_64 => 319, .aarch64, .riscv64 => 279, .arm => 385, .x86 => 356, else => 0 };\n");
        fprintf(out, "        const uffd_nr: u32 = switch (arch) { .x86_64 => 323, .aarch64, .riscv64 => 282, .arm => 388, .x86 => 374, else => 0 };\n");
        fprintf(out, "        const bpf_nr: u32 = switch (arch) { .x86_64 => 321, .aarch64, .riscv64 => 280, .arm => 386, .x86 => 357, else => 0 };\n");
        fprintf(out, "        const iouring_nr: u32 = 425;\n");
        fprintf(out, "        const unshare_nr: u32 = switch (arch) { .x86_64 => 272, .aarch64, .riscv64 => 97, .arm => 337, .x86 => 310, else => 0 };\n");
        fprintf(out, "        const setns_nr: u32 = switch (arch) { .x86_64 => 308, .aarch64, .riscv64 => 268, .arm => 375, .x86 => 346, else => 0 };\n");
        fprintf(out, "        const memfd_secret_nr: u32 = 447;\n");
        fprintf(out, "        const open_by_handle_nr: u32 = switch (arch) { .x86_64 => 304, .aarch64, .riscv64 => 265, .arm => 371, .x86 => 342, else => 0 };\n");
        fprintf(out, "        const kexec_load_nr: u32 = switch (arch) { .x86_64 => 246, .aarch64, .riscv64 => 104, .arm => 347, .x86 => 283, else => 0 };\n");
        fprintf(out, "        const kexec_file_nr: u32 = switch (arch) { .x86_64 => 320, .aarch64, .riscv64 => 294, .arm => 401, .x86 => 0xFFFF_FFFF, else => 0 };\n");
        fprintf(out, "        const init_mod_nr: u32 = switch (arch) { .x86_64 => 175, .aarch64, .riscv64 => 105, .arm, .x86 => 128, else => 0 };\n");
        fprintf(out, "        const finit_mod_nr: u32 = switch (arch) { .x86_64 => 313, .aarch64, .riscv64 => 273, .arm => 379, .x86 => 350, else => 0 };\n");
        fprintf(out, "        const mount_nr: u32 = switch (arch) { .x86_64 => 165, .aarch64, .riscv64 => 40, .arm, .x86 => 21, else => 0 };\n");
        fprintf(out, "        const umount2_nr: u32 = switch (arch) { .x86_64 => 166, .aarch64, .riscv64 => 39, .arm, .x86 => 52, else => 0 };\n");
        fprintf(out, "        const chroot_nr: u32 = switch (arch) { .x86_64 => 161, .aarch64, .riscv64 => 51, .arm, .x86 => 61, else => 0 };\n");
        fprintf(out, "        const pivot_root_nr: u32 = switch (arch) { .x86_64 => 155, .aarch64, .riscv64 => 41, .arm => 218, .x86 => 217, else => 0 };\n");
        fprintf(out, "        const keyctl_nr: u32 = switch (arch) { .x86_64 => 250, .aarch64, .riscv64 => 219, .arm => 311, .x86 => 288, else => 0 };\n");
        fprintf(out, "        const add_key_nr: u32 = switch (arch) { .x86_64 => 248, .aarch64, .riscv64 => 217, .arm => 309, .x86 => 286, else => 0 };\n");
        fprintf(out, "        const request_key_nr: u32 = switch (arch) { .x86_64 => 249, .aarch64, .riscv64 => 218, .arm => 310, .x86 => 287, else => 0 };\n");
        fprintf(out, "        const shmget_nr: u32 = switch (arch) { .x86_64 => 29, .aarch64, .riscv64 => 194, .arm => 307, .x86 => 395, else => 0 };\n");
        fprintf(out, "        const shmat_nr: u32 = switch (arch) { .x86_64 => 30, .aarch64, .riscv64 => 196, .arm => 305, .x86 => 397, else => 0 };\n");
        fprintf(out, "        const shmctl_nr: u32 = switch (arch) { .x86_64 => 31, .aarch64, .riscv64 => 195, .arm => 308, .x86 => 396, else => 0 };\n");
        fprintf(out, "        const ipc_nr: u32 = if (arch == .x86) 117 else 0xFFFF_FFFF;\n");
        fprintf(out, "        const socket_nr: u32 = switch (arch) { .x86_64 => 41, .aarch64, .riscv64 => 198, .arm => 281, .x86 => 359, else => 0 };\n");
        fprintf(out, "        const socketpair_nr: u32 = switch (arch) { .x86_64 => 53, .aarch64, .riscv64 => 199, .arm => 288, .x86 => 360, else => 0 };\n");
        fprintf(out, "        const fork_nr: u32 = switch (arch) { .x86_64 => 57, .arm, .x86 => 2, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const vfork_nr: u32 = switch (arch) { .x86_64 => 58, .arm, .x86 => 190, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const clone3_nr: u32 = 435;\n");
        fprintf(out, "        const iouring_enter_nr: u32 = 426;\n");
        fprintf(out, "        const iouring_reg_nr: u32 = 427;\n");
        fprintf(out, "        const clone_nr: u32 = switch (arch) { .x86_64 => 56, .aarch64, .riscv64 => 220, .arm, .x86 => 120, else => 0 };\n");
        fprintf(out, "        const openat_nr: u32 = switch (arch) { .x86_64 => 257, .aarch64, .riscv64 => 56, .arm => 322, .x86 => 295, else => 0 };\n");
        fprintf(out, "        const open_nr: u32 = switch (arch) { .x86_64 => 2, .arm, .x86 => 5, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const kill_nr: u32 = switch (arch) { .x86_64 => 62, .aarch64, .riscv64 => 129, .arm, .x86 => 37, else => 0 };\n");
        fprintf(out, "        const tkill_nr: u32 = switch (arch) { .x86_64 => 200, .aarch64, .riscv64 => 130, .arm, .x86 => 238, else => 0 };\n");
        fprintf(out, "        const tgkill_nr: u32 = switch (arch) { .x86_64 => 234, .aarch64, .riscv64 => 131, .arm => 268, .x86 => 270, else => 0 };\n");
        fprintf(out, "        const pidfd_open_nr: u32 = 434;\n");
        fprintf(out, "        const pidfd_send_nr: u32 = 424;\n");
        fprintf(out, "        const rt_sigq_nr: u32 = switch (arch) { .x86_64 => 129, .aarch64, .riscv64 => 138, .arm, .x86 => 178, else => 0 };\n");
        fprintf(out, "        const rt_tgsigq_nr: u32 = switch (arch) { .x86_64 => 297, .aarch64, .riscv64 => 240, .arm => 363, .x86 => 335, else => 0 };\n");
        fprintf(out, "        const unlink_nr: u32 = switch (arch) { .x86_64 => 87, .arm, .x86 => 10, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const unlinkat_nr: u32 = switch (arch) { .x86_64 => 263, .aarch64, .riscv64 => 35, .arm => 328, .x86 => 301, else => 0 };\n");
        fprintf(out, "        const rename_nr: u32 = switch (arch) { .x86_64 => 82, .arm, .x86 => 38, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const renameat_nr: u32 = switch (arch) { .x86_64 => 264, .aarch64, .riscv64 => 38, .arm => 329, .x86 => 302, else => 0 };\n");
        fprintf(out, "        const renameat2_nr: u32 = switch (arch) { .x86_64 => 316, .aarch64, .riscv64 => 276, .arm => 382, .x86 => 353, else => 0 };\n");
        fprintf(out, "        const chmod_nr: u32 = switch (arch) { .x86_64 => 90, .arm, .x86 => 15, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const fchmod_nr: u32 = switch (arch) { .x86_64 => 91, .aarch64, .riscv64 => 52, .arm, .x86 => 94, else => 0 };\n");
        fprintf(out, "        const fchmodat_nr: u32 = switch (arch) { .x86_64 => 268, .aarch64, .riscv64 => 53, .arm => 333, .x86 => 306, else => 0 };\n");
        fprintf(out, "        const chown_nr: u32 = switch (arch) { .x86_64 => 92, .arm, .x86 => 182, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const fchown_nr: u32 = switch (arch) { .x86_64 => 93, .aarch64, .riscv64 => 55, .arm, .x86 => 95, else => 0 };\n");
        fprintf(out, "        const fchownat_nr: u32 = switch (arch) { .x86_64 => 260, .aarch64, .riscv64 => 54, .arm => 325, .x86 => 298, else => 0 };\n");
        fprintf(out, "        const truncate_nr: u32 = switch (arch) { .x86_64 => 76, .aarch64, .riscv64 => 45, .arm, .x86 => 92, else => 0 };\n");
        fprintf(out, "        const ftruncate_nr: u32 = switch (arch) { .x86_64 => 77, .aarch64, .riscv64 => 46, .arm, .x86 => 93, else => 0 };\n");
        fprintf(out, "        const openat2_nr: u32 = 437;\n");
        fprintf(out, "        const creat_nr: u32 = switch (arch) { .x86_64 => 85, .arm, .x86 => 8, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const mkdir_nr: u32 = switch (arch) { .x86_64 => 83, .arm, .x86 => 39, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const mkdirat_nr: u32 = switch (arch) { .x86_64 => 258, .aarch64, .riscv64 => 34, .arm => 323, .x86 => 296, else => 0 };\n");
        fprintf(out, "        const rmdir_nr: u32 = switch (arch) { .x86_64 => 84, .arm, .x86 => 40, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const link_nr: u32 = switch (arch) { .x86_64 => 86, .arm, .x86 => 9, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const linkat_nr: u32 = switch (arch) { .x86_64 => 265, .aarch64, .riscv64 => 37, .arm => 330, .x86 => 303, else => 0 };\n");
        fprintf(out, "        const symlink_nr: u32 = switch (arch) { .x86_64 => 88, .arm, .x86 => 83, else => 0xFFFF_FFFF };\n");
        fprintf(out, "        const symlinkat_nr: u32 = switch (arch) { .x86_64 => 266, .aarch64, .riscv64 => 36, .arm => 331, .x86 => 304, else => 0 };\n");
        fprintf(out, "        const SockFilter = extern struct { code: u16, jt: u8, jf: u8, k: u32 };\n");
        fprintf(out, "        const SockFprog = extern struct { len: u16, filter: [*]const SockFilter };\n");
        fprintf(out, "        const filter = [_]SockFilter{\n");
        fprintf(out, "            .{ .code = 0x20, .jt = 0, .jf = 0, .k = 4 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 1, .jf = 0, .k = audit_arch },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x80000000 },\n");
        fprintf(out, "            .{ .code = 0x20, .jt = 0, .jf = 0, .k = 0 },\n");
        fprintf(out, "            .{ .code = 0x35, .jt = 0, .jf = 1, .k = 0x40000000 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x80000000 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 63, .jf = 0, .k = execve_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 62, .jf = 0, .k = execveat_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 61, .jf = 0, .k = ptrace_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 60, .jf = 0, .k = pvm_read_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 59, .jf = 0, .k = pvm_write_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 58, .jf = 0, .k = memfd_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 57, .jf = 0, .k = uffd_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 56, .jf = 0, .k = bpf_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 55, .jf = 0, .k = iouring_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 54, .jf = 0, .k = iouring_enter_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 53, .jf = 0, .k = iouring_reg_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 52, .jf = 0, .k = unshare_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 51, .jf = 0, .k = setns_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 50, .jf = 0, .k = memfd_secret_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 49, .jf = 0, .k = open_by_handle_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 48, .jf = 0, .k = kexec_load_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 47, .jf = 0, .k = kexec_file_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 46, .jf = 0, .k = init_mod_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 45, .jf = 0, .k = finit_mod_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 44, .jf = 0, .k = mount_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 43, .jf = 0, .k = umount2_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 42, .jf = 0, .k = chroot_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 41, .jf = 0, .k = pivot_root_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 40, .jf = 0, .k = keyctl_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 39, .jf = 0, .k = add_key_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 38, .jf = 0, .k = request_key_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 37, .jf = 0, .k = shmget_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 36, .jf = 0, .k = shmat_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 35, .jf = 0, .k = shmctl_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 34, .jf = 0, .k = ipc_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 33, .jf = 0, .k = socket_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 32, .jf = 0, .k = socketpair_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 31, .jf = 0, .k = fork_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 30, .jf = 0, .k = vfork_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 29, .jf = 0, .k = clone3_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 28, .jf = 0, .k = kill_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 27, .jf = 0, .k = tkill_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 26, .jf = 0, .k = tgkill_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 25, .jf = 0, .k = pidfd_open_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 24, .jf = 0, .k = pidfd_send_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 23, .jf = 0, .k = rt_sigq_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 22, .jf = 0, .k = rt_tgsigq_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 21, .jf = 0, .k = unlink_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 20, .jf = 0, .k = unlinkat_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 19, .jf = 0, .k = rename_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 18, .jf = 0, .k = renameat_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 17, .jf = 0, .k = renameat2_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 16, .jf = 0, .k = chmod_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 15, .jf = 0, .k = fchmod_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 14, .jf = 0, .k = fchmodat_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 13, .jf = 0, .k = chown_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 12, .jf = 0, .k = fchown_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 11, .jf = 0, .k = fchownat_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 10, .jf = 0, .k = truncate_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 9, .jf = 0, .k = ftruncate_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 8, .jf = 0, .k = openat2_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 7, .jf = 0, .k = creat_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 6, .jf = 0, .k = mkdir_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 5, .jf = 0, .k = mkdirat_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 4, .jf = 0, .k = rmdir_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 3, .jf = 0, .k = link_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 2, .jf = 0, .k = linkat_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 1, .jf = 0, .k = symlink_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 0, .jf = 1, .k = symlinkat_nr },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x00050001 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 1, .jf = 0, .k = mprotect_nr },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 0, .jf = 4, .k = pkey_mprot_nr },\n");
        fprintf(out, "            .{ .code = 0x20, .jt = 0, .jf = 0, .k = 32 },\n");
        fprintf(out, "            .{ .code = 0x45, .jt = 0, .jf = 1, .k = 4 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x00050001 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x7fff0000 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 0, .jf = 1, .k = old_mmap_nr },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x00050001 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 0, .jf = 5, .k = mmap_nr },\n");
        fprintf(out, "            .{ .code = 0x20, .jt = 0, .jf = 0, .k = 32 },\n");
        fprintf(out, "            .{ .code = 0x54, .jt = 0, .jf = 0, .k = 6 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 0, .jf = 1, .k = 6 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x00050001 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x7fff0000 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 0, .jf = 8, .k = prctl_nr },\n");
        fprintf(out, "            .{ .code = 0x20, .jt = 0, .jf = 0, .k = 16 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 0, .jf = 5, .k = 4 },\n");
        fprintf(out, "            .{ .code = 0x20, .jt = 0, .jf = 0, .k = 24 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 0, .jf = 2, .k = 0 },\n");
        fprintf(out, "            .{ .code = 0x20, .jt = 0, .jf = 0, .k = 28 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 1, .jf = 0, .k = 0 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x00050001 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x7fff0000 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 0, .jf = 4, .k = clone_nr },\n");
        fprintf(out, "            .{ .code = 0x20, .jt = 0, .jf = 0, .k = 16 },\n");
        fprintf(out, "            .{ .code = 0x45, .jt = 1, .jf = 0, .k = 0x00010000 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x00050001 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x7fff0000 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 0, .jf = 4, .k = openat_nr },\n");
        fprintf(out, "            .{ .code = 0x20, .jt = 0, .jf = 0, .k = 32 },\n");
        fprintf(out, "            .{ .code = 0x45, .jt = 0, .jf = 1, .k = 0x0643 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x00050001 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x7fff0000 },\n");
        fprintf(out, "            .{ .code = 0x15, .jt = 0, .jf = 4, .k = open_nr },\n");
        fprintf(out, "            .{ .code = 0x20, .jt = 0, .jf = 0, .k = 24 },\n");
        fprintf(out, "            .{ .code = 0x45, .jt = 0, .jf = 1, .k = 0x0643 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x00050001 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x7fff0000 },\n");
        fprintf(out, "            .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x7fff0000 },\n");
        fprintf(out, "        };\n");
        fprintf(out, "        const prog = SockFprog{ .len = filter.len, .filter = &filter };\n");
        fprintf(out, "        const core_lim = __znnlm_std.os.linux.rlimit{ .cur = 0, .max = 0 };\n");
        fprintf(out, "        _ = __znnlm_std.os.linux.setrlimit(.CORE, &core_lim);\n");
        fprintf(out, "        if (__znnlm_std.os.linux.syscall5(.prctl, 4, 0, 0, 0, 0) != 0) __znnlm_std.os.linux.exit_group(126);\n");
        fprintf(out, "        if (__znnlm_std.os.linux.syscall5(.prctl, 38, 1, 0, 0, 0) != 0) __znnlm_std.os.linux.exit_group(126);\n");
        fprintf(out, "        if (__znnlm_std.os.linux.syscall3(.prctl, 22, 2, @intFromPtr(&prog)) != 0) __znnlm_std.os.linux.exit_group(126);\n");
        fprintf(out, "    }\n");
        fprintf(out, "    if (@typeInfo(@TypeOf(znnlmUserMain)).@\"fn\".return_type.? == void) {\n");
        fprintf(out, "        znnlmUserMain();\n");
        fprintf(out, "    } else {\n");
        fprintf(out, "        znnlmUserMain() catch return 1;\n");
        fprintf(out, "    }\n");
        fprintf(out, "    return 0;\n");
        fprintf(out, "}\n");
    }
    fclose(out);

    if (emit_only) {
        FILE *show = open_secure_read(gen_zig);
        while (fgets(line, sizeof(line), show)) fputs(line, stdout);
        fclose(show);
        free(src_buf);
        g_active_stage_dir[0] = '\0';
        remove_path_recursive(stage_dir);
        return;
    }

    int ui_total = check_only ? (nim_count > 0 ? 4 : 3) : ((!tool_exists("zig") && nim_count == 0 && zig_count == 0) ? 3 : 4);
    printf("  " C_LIME "●" C_RESET " " C_BOLD "[1/%d]" C_RESET " %-38s " C_DIM "%4lld ms" C_RESET "\n",
           ui_total, "Parser", now_ms() - s1_t0);

    if (contract_count > 0 || tool_exists("z3")) {
        long long z3_t0 = now_ms();
        int z3_proved = 0;
        int z3_skipped = 0;
        bool strict_z3 = (getenv("ZNNLM_STRICT_Z3") != NULL && strcmp(getenv("ZNNLM_STRICT_Z3"), "1") == 0);
        z3_verify_contracts_in_source(stage_dir, src_buf, strict_z3, &z3_proved, &z3_skipped);
        if (z3_proved > 0) {
            char z3_lbl[64];
            snprintf(z3_lbl, sizeof(z3_lbl), "Z3 SMT Solver (%d proved)", z3_proved);
            printf("  " C_LIME "●" C_RESET " " C_BOLD "[2/%d]" C_RESET " %-38s " C_DIM "%4lld ms" C_RESET "\n",
                   ui_total, z3_lbl, now_ms() - z3_t0);
        } else if (!tool_exists("z3")) {
            printf("  " C_GRAY "○" C_RESET " " C_DIM "[2/%d] %-38s skipped" C_RESET "\n",
                   ui_total, "Z3 SMT Solver");
        }
    }

#ifdef ZNNLM_EMBEDDED_ZIG
    if (nim_count == 0) {
        if (compile_znnlm_embedded_zig(stage_dir, gen_zig, output_bin, run_after, check_only)) {
            free(src_buf);
            if (!run_after && !check_only) {
                printf("  " C_LIME "✓" C_RESET " Built " C_BOLD "%s" C_RESET " (%lld ms)\n\n",
                       output_bin, now_ms() - total_t0);
            } else if (check_only) {
                printf("  " C_LIME "✓" C_RESET " Verified: %d contract(s)\n\n", contract_count);
            }
            g_active_stage_dir[0] = '\0';
            remove_path_recursive(stage_dir);
            return;
        }
    }
#endif

    if (!tool_exists("zig") && nim_count == 0 && zig_count == 0) {
        if (compile_znnlm_native_c(stage_dir, src_buf, output_bin, run_after, check_only)) {
            free(src_buf);
            if (!run_after && !check_only) {
                printf("  " C_LIME "✓" C_RESET " Built " C_BOLD "%s" C_RESET " (%lld ms)\n\n",
                       output_bin, now_ms() - total_t0);
            } else if (check_only) {
                printf("  " C_LIME "✓" C_RESET " Verified: %d contract(s)\n\n", contract_count);
            }
            g_active_stage_dir[0] = '\0';
            remove_path_recursive(stage_dir);
            return;
        }
    }
    free(src_buf);

    if (check_only) {
        char zig_bin[MAX_PATH_LEN] = {0};
        resolve_trusted_tool("zig", zig_bin, sizeof(zig_bin));
        char check_log[MAX_PATH_LEN];
        int wl = snprintf(check_log, sizeof(check_log), "%s/check.log", stage_dir);
        if (wl <= 0 || (size_t)wl >= sizeof(check_log)) die("Check log path overflow");
        char *ast_argv[] = {zig_bin, "ast-check", gen_zig, NULL};
        if (run_stage_animated(3, ui_total, "Zig Check", check_log, ast_argv) != 0) {
            die("Static verification failed");
        }
        if (nim_count > 0) {
            char nim_bin[MAX_PATH_LEN] = {0};
            resolve_trusted_tool("nim", nim_bin, sizeof(nim_bin));
            for (int i = 0; i < nim_count; i++) {
                char *nim_chk_argv[] = {
                    nim_bin, "check", "--skipCfg", "--skipUserCfg",
                    "--skipParentCfg", "--skipProjCfg", "--noNimblePath",
                    "--hints:off", nim_imports[i].path, NULL
                };
                if (run_stage_animated(4, ui_total, "Nim Check", check_log, nim_chk_argv) != 0) {
                    die("Nim static verification failed");
                }
            }
        }
        printf("  " C_LIME "✓" C_RESET " Verified: %d contract(s), %d nim lib(s), %d zig lib(s)\n\n",
               contract_count, nim_count, zig_count);
        g_active_stage_dir[0] = '\0';
        remove_path_recursive(stage_dir);
        return;
    }

    char zig_bin[MAX_PATH_LEN] = {0};
    resolve_trusted_tool("zig", zig_bin, sizeof(zig_bin));
    char gcc_bin[MAX_PATH_LEN] = {0};
    resolve_trusted_tool("gcc", gcc_bin, sizeof(gcc_bin));

    int cache_dfd = ensure_private_dir_fd(".znnlm-cache");
    int zig_dfd = ensure_private_subdir_at(cache_dfd, "zig");
    if (zig_dfd < 0) {
        close(cache_dfd);
        die("Cannot create private Zig cache directory");
    }
    close(zig_dfd);
    char global_cache[MAX_PATH_LEN] = ".znnlm-cache/global";
    const char *home_env = getenv("HOME");
    bool global_ok = false;
    if (home_env && strlen(home_env) < 380) {
        int hfd = open_trusted_dir_fd(home_env, false);
        if (hfd >= 0) {
            int cfd = ensure_private_subdir_at(hfd, ".cache");
            close(hfd);
            if (cfd >= 0) {
                int zfd = ensure_private_subdir_at(cfd, "znnlm");
                close(cfd);
                if (zfd >= 0) {
                    close(zfd);
                    int w2 = snprintf(global_cache, sizeof(global_cache), "%s/.cache/znnlm", home_env);
                    if (w2 > 0 && (size_t)w2 < sizeof(global_cache)) global_ok = true;
                }
            }
        }
    }
    if (!global_ok) {
        snprintf(global_cache, sizeof(global_cache), ".znnlm-cache/global");
        int glob_dfd = ensure_private_subdir_at(cache_dfd, "global");
        if (glob_dfd < 0) {
            close(cache_dfd);
            die("Cannot create private global cache directory");
        }
        close(glob_dfd);
    }
    close(cache_dfd);

    pid_t nim_pids[MAX_IMPORTS];
    int nim_spawned = 0;
    long long nim_t0 = now_ms();
    long long nim_deadline = nim_t0 + 120000LL;
    int nim_reaped = 0;
    if (nim_count > 0) {
        char nim_bin[MAX_PATH_LEN] = {0};
        resolve_trusted_tool("nim", nim_bin, sizeof(nim_bin));
        for (int i = 0; i < nim_count; i++) {
            if (nim_spawned - nim_reaped >= 4) {
                int st_cap = 0;
                while (true) {
                    if (g_terminated_sig != 0) {
                        reap_nim_children(nim_pids, nim_spawned);
                        g_active_nim_count = 0;
                        abort_if_signaled();
                    }
                    if (now_ms() >= nim_deadline) {
                        reap_nim_children(nim_pids, nim_spawned);
                        g_active_nim_count = 0;
                        die("Parallel Nim build wall-clock timeout exceeded");
                    }
                    pid_t wr = waitpid(nim_pids[nim_reaped], &st_cap, WNOHANG);
                    if (wr == nim_pids[nim_reaped]) break;
                    if (wr < 0 && errno != EINTR) die("Parallel Nim wait failed");
                    sleep_ms(20);
                }
                nim_pids[nim_reaped] = 0;
                g_active_nim_pids[nim_reaped] = 0;
                if (!WIFEXITED(st_cap) || WEXITSTATUS(st_cap) != 0) {
                    reap_nim_children(nim_pids, nim_spawned);
                    g_active_nim_count = 0;
                    char log_e[MAX_PATH_LEN + 32];
                    int wl = snprintf(log_e, sizeof(log_e), "%s/nim_%d.log", stage_dir, nim_reaped);
                    if (wl > 0 && (size_t)wl < sizeof(log_e)) dump_file_stderr(log_e);
                    die("Parallel Nim auto-translation build failed");
                }
                nim_reaped++;
            }
            char wrapped[MAX_PATH_LEN];
            char out_flag[MAX_PATH_LEN + 8];
            char nimcache_flag[MAX_PATH_LEN + 24];
            char prefix_flag[128];
            char log_p[MAX_PATH_LEN];
            int w1 = snprintf(wrapped, sizeof(wrapped), "%s/%s_safe.nim", stage_dir, nim_imports[i].alias);
            int w2 = snprintf(out_flag, sizeof(out_flag), "-o:%s", nim_imports[i].lib_out);
            int w3 = snprintf(log_p, sizeof(log_p), "%s/nim_%d.log", stage_dir, i);
            int w4 = snprintf(nimcache_flag, sizeof(nimcache_flag), "--nimcache:%s/nimcache_%s", stage_dir, nim_imports[i].alias);
            int w5 = snprintf(prefix_flag, sizeof(prefix_flag), "--nimMainPrefix:%s_", nim_imports[i].alias);
            if (w1 <= 0 || (size_t)w1 >= sizeof(wrapped) || w2 <= 0 || (size_t)w2 >= sizeof(out_flag) || w3 <= 0 || (size_t)w3 >= sizeof(log_p) || w4 <= 0 || (size_t)w4 >= sizeof(nimcache_flag) || w5 <= 0 || (size_t)w5 >= sizeof(prefix_flag)) {
                die("Nim staging path overflow");
            }
            generate_safe_nim_wrapper(nim_imports[i].path, nim_imports[i].alias, wrapped);
            pid_t p = fork();
            if (p < 0) die("Parallel Nim fork failed");
            if (p == 0) {
                if (setpgid(0, 0) != 0) _exit(126);
                reset_child_cleanup_state();
                int lfd = open_relative_no_symlink(log_p, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
                if (lfd < 0) _exit(126);
                dup2(lfd, STDOUT_FILENO);
                dup2(lfd, STDERR_FILENO);
                close(lfd);
                char *nim_argv[] = {
                    nim_bin, "c",
                    "--skipCfg", "--skipUserCfg", "--skipParentCfg", "--skipProjCfg",
                    "--noNimblePath", nimcache_flag, prefix_flag,
                    "-d:release", "--app:staticlib", "--noMain", "--mm:orc",
                    "--passC:-fPIC", "--passC:-O3",
                    "--passC:-fstack-protector-strong", "--passC:-D_FORTIFY_SOURCE=2",
#ifndef __ANDROID__
                    "--passC:-fstack-clash-protection",
#endif
#if defined(__x86_64__)
                    "--passC:-fcf-protection=full",
#elif defined(__aarch64__)
                    "--passC:-mbranch-protection=standard",
#endif
                    "--checks:on", "--boundChecks:on",
                    "--overflowChecks:on", "--rangeChecks:on", "--threads:on",
                    "--panics:on", "--hints:off", out_flag, wrapped, NULL
                };
                exec_with_clean_env(nim_argv[0], nim_argv);
            }
            (void)setpgid(p, p);
            nim_pids[nim_spawned] = p;
            g_active_nim_pids[nim_spawned] = p;
            nim_spawned++;
            g_active_nim_count = nim_spawned;
        }
    } else {
        printf("  " C_GRAY "○" C_RESET " " C_BOLD "[2/4]" C_RESET " %-38s " C_DIM "skip" C_RESET "\n",
               "Nim Safe Auto-Bridge (Parallel)");
    }

    char main_obj[MAX_PATH_LEN];
    char emit_obj_flag[MAX_PATH_LEN + 16];
    char stage_log[MAX_PATH_LEN];
    int wm = snprintf(main_obj, sizeof(main_obj), "%s/main.o", stage_dir);
    int wf = snprintf(emit_obj_flag, sizeof(emit_obj_flag), "-femit-bin=%s", main_obj);
    int wlog = snprintf(stage_log, sizeof(stage_log), "%s/stage.log", stage_dir);
    if (wm <= 0 || (size_t)wm >= sizeof(main_obj) || wf <= 0 || (size_t)wf >= sizeof(emit_obj_flag) || wlog <= 0 || (size_t)wlog >= sizeof(stage_log)) {
        die("Build staging path overflow");
    }

    char *zig_argv[] = {
        zig_bin, "build-obj", "-OReleaseSafe", "-fPIC", "-fstrip",
#ifndef __ANDROID__
        "-lc", "-fstack-protector", "-fstack-check",
#endif
        "-mcpu=native",
        "--cache-dir", ".znnlm-cache/zig", "--global-cache-dir", global_cache,
        emit_obj_flag, gen_zig, NULL
    };
    if (run_stage_animated(3, 4, "Zig Compilation", stage_log, zig_argv) != 0) {
        reap_nim_children(nim_pids, nim_spawned);
        g_active_nim_count = 0;
        die("Zig core object compilation failed");
    }

    if (nim_spawned > 0) {
        for (int i = nim_reaped; i < nim_spawned; i++) {
            int st = 0;
            while (true) {
                if (g_terminated_sig != 0) {
                    reap_nim_children(nim_pids, nim_spawned);
                    g_active_nim_count = 0;
                    abort_if_signaled();
                }
                if (now_ms() >= nim_deadline) {
                    reap_nim_children(nim_pids, nim_spawned);
                    g_active_nim_count = 0;
                    die("Parallel Nim build wall-clock timeout exceeded");
                }
                pid_t wr = waitpid(nim_pids[i], &st, WNOHANG);
                if (wr == nim_pids[i]) break;
                if (wr < 0 && errno != EINTR) die("Parallel Nim wait failed");
                sleep_ms(20);
            }
            nim_pids[i] = 0;
            g_active_nim_pids[i] = 0;
            if (!WIFEXITED(st) || WEXITSTATUS(st) != 0) {
                reap_nim_children(nim_pids, nim_spawned);
                g_active_nim_count = 0;
                char log_p[MAX_PATH_LEN + 32];
                int wl = snprintf(log_p, sizeof(log_p), "%s/nim_%d.log", stage_dir, i);
                if (wl > 0 && (size_t)wl < sizeof(log_p)) dump_file_stderr(log_p);
                die("Parallel Nim auto-translation build failed");
            }
        }
        g_active_nim_count = 0;
        printf("  " C_LIME "●" C_RESET " " C_BOLD "[2/4]" C_RESET " %-38s " C_DIM "%4lld ms" C_RESET "\n",
               "Nim Safe Auto-Bridge (Parallel)", now_ms() - nim_t0);
    }

#ifndef __APPLE__
    char tls_path[MAX_PATH_LEN];
    int wt = snprintf(tls_path, sizeof(tls_path), "%s/tls_align.S", stage_dir);
    if (wt <= 0 || (size_t)wt >= sizeof(tls_path)) die("TLS assembly path overflow");
    FILE *tls_f = open_secure_write(tls_path);
    fprintf(tls_f,
        ".section .tbss,\"awT\",@nobits\n"
        ".globl znnlm_bionic_tls_pad\n"
        ".p2align 6\n"
        "znnlm_bionic_tls_pad:\n"
        ".space 64\n"
        ".section .note.GNU-stack,\"\",@progbits\n"
    );
    fclose(tls_f);
#endif

    abort_if_signaled();
    char staged_bin[MAX_PATH_LEN];
    int wr = snprintf(staged_bin, sizeof(staged_bin), "%s/%s", stage_dir, run_after ? "run_bin" : "out_bin");
    if (wr <= 0 || (size_t)wr >= sizeof(staged_bin)) die("Staged binary path overflow");

    char *link_argv[MAX_IMPORTS + 28];
    int argc_l = 0;
    link_argv[argc_l++] = gcc_bin;
    link_argv[argc_l++] = "-O3";
    link_argv[argc_l++] = "-fPIC";
    link_argv[argc_l++] = "-fstack-protector-strong";
#if defined(__APPLE__)
    link_argv[argc_l++] = "-Wl,-pie";
    link_argv[argc_l++] = "-Wl,-dead_strip";
    link_argv[argc_l++] = "-pthread";
    link_argv[argc_l++] = main_obj;
    for (int i = 0; i < nim_count; i++) {
        link_argv[argc_l++] = nim_imports[i].lib_out;
    }
    link_argv[argc_l++] = "-lm";
#else
    link_argv[argc_l++] = "-pie";
#ifndef __ANDROID__
    link_argv[argc_l++] = "-fstack-clash-protection";
#endif
#if defined(__x86_64__)
    link_argv[argc_l++] = "-fcf-protection=full";
#elif defined(__aarch64__)
    link_argv[argc_l++] = "-mbranch-protection=standard";
#endif
    link_argv[argc_l++] = "-pthread";
    link_argv[argc_l++] = "-s";
    link_argv[argc_l++] = "-Wl,--gc-sections";
    link_argv[argc_l++] = "-Wl,-u,znnlm_bionic_tls_pad";
    link_argv[argc_l++] = "-Wl,-z,relro,-z,now";
    link_argv[argc_l++] = "-Wl,-z,noexecstack";
    link_argv[argc_l++] = main_obj;
    link_argv[argc_l++] = tls_path;
    for (int i = 0; i < nim_count; i++) {
        link_argv[argc_l++] = nim_imports[i].lib_out;
    }
    link_argv[argc_l++] = "-lm";
    link_argv[argc_l++] = "-ldl";
#endif
    link_argv[argc_l++] = "-o";
    link_argv[argc_l++] = staged_bin;
    link_argv[argc_l++] = NULL;
    if (run_stage_animated(4, 4, "Native Linker", stage_log, link_argv) != 0) {
        die("Native linking failed");
    }
    abort_if_signaled();

    const char *ready_label = run_after ? staged_bin : output_bin;
    if (!run_after) {
        publish_binary_atomically(staged_bin, output_bin);
    }

    long long total_elapsed = now_ms() - total_t0;
    printf("  " C_LIME "✓" C_RESET " " C_BOLD "Ready" C_RESET " %s " C_DIM "(%lld ms)\n\n" C_RESET,
           ready_label, total_elapsed);

    if (run_after) {
        char exec_path[MAX_PATH_LEN + 4];
        int we = snprintf(exec_path, sizeof(exec_path), "./%s", staged_bin);
        if (we <= 0 || (size_t)we >= sizeof(exec_path)) die("Executable path overflow");
        char *exec_argv[] = {exec_path, NULL};
        int rc = run_argv_direct(exec_argv);
        exit(rc);
    }
}

