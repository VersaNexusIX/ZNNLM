#include "znnlm_drv_core.h"

static bool translate_zn_print_to_c(const char *p, FILE *out) {
    const char *start = NULL;
    if (strncmp(p, "print(", 6) == 0) start = p + 6;
    else if (strncmp(p, "std.debug.print(", 16) == 0) start = p + 16;
    else return false;
    const char *q1 = strchr(start, '"');
    if (!q1) return false;
    const char *q2 = q1 + 1;
    while (*q2 != '\0' && !(*q2 == '"' && q2[-1] != '\\')) q2++;
    if (*q2 != '"') return false;

    char fmt_c[512];
    size_t fi = 0;
    for (const char *c = q1 + 1; c < q2 && fi + 8 < sizeof(fmt_c); ) {
        if (*c == '{') {
            const char *cb = strchr(c, '}');
            if (cb && cb < q2) {
                if (c[1] == 'd' && c[2] == ':') {
                    fmt_c[fi++] = '%';
                    for (const char *sp = c + 3; sp < cb && fi + 4 < sizeof(fmt_c); sp++) fmt_c[fi++] = *sp;
                    fmt_c[fi++] = 'f';
                } else if (c[1] == 'd') {
                    fmt_c[fi++] = '%'; fmt_c[fi++] = 'l'; fmt_c[fi++] = 'l'; fmt_c[fi++] = 'd';
                } else if (c[1] == 's') {
                    fmt_c[fi++] = '%'; fmt_c[fi++] = 's';
                } else if (c[1] == 'x') {
                    fmt_c[fi++] = '%'; fmt_c[fi++] = 'l'; fmt_c[fi++] = 'l'; fmt_c[fi++] = 'x';
                } else {
                    fmt_c[fi++] = '%'; fmt_c[fi++] = 'l'; fmt_c[fi++] = 'l'; fmt_c[fi++] = 'd';
                }
                c = cb + 1;
                continue;
            }
        }
        fmt_c[fi++] = *c++;
    }
    fmt_c[fi] = '\0';

    const char *brace = strstr(q2 + 1, ".{");
    if (!brace) return false;
    const char *end_b = strchr(brace + 2, '}');
    if (!end_b) return false;
    char args_buf[512];
    size_t alen = (size_t)(end_b - (brace + 2));
    if (alen >= sizeof(args_buf)) return false;
    memcpy(args_buf, brace + 2, alen);
    args_buf[alen] = '\0';
    char *at = trim(args_buf);
    if (at[0] == '\0') {
        fprintf(out, "    printf(\"%s\");\n", fmt_c);
    } else {
        fprintf(out, "    printf(\"%s\", %s);\n", fmt_c, at);
    }
    return true;
}

static const char *map_zn_type_to_c(const char *t) {
    if (strcmp(t, "i64") == 0 || strcmp(t, "isize") == 0) return "long long";
    if (strcmp(t, "u64") == 0 || strcmp(t, "usize") == 0) return "unsigned long long";
    if (strcmp(t, "i32") == 0) return "int";
    if (strcmp(t, "u32") == 0) return "unsigned int";
    if (strcmp(t, "f64") == 0) return "double";
    if (strcmp(t, "f32") == 0) return "float";
    if (strcmp(t, "bool") == 0) return "bool";
    return "long long";
}

bool compile_znnlm_native_c(const char *stage_dir, const char *src_buf, const char *output_bin, bool run_after, bool check_only) {
    char c_path[MAX_PATH_LEN];
    char bin_path[MAX_PATH_LEN];
    char log_path[MAX_PATH_LEN];
    snprintf(c_path, sizeof(c_path), "%s/main_native.c", stage_dir);
    snprintf(bin_path, sizeof(bin_path), "%s/%s", stage_dir, run_after ? "run_bin" : "out_bin");
    snprintf(log_path, sizeof(log_path), "%s/native_c.log", stage_dir);

    FILE *out = open_secure_write(c_path);
    fprintf(out, "#define _POSIX_C_SOURCE 200809L\n");
    fprintf(out, "#include <math.h>\n#include <stdbool.h>\n#include <stdint.h>\n#include <stdio.h>\n#include <stdlib.h>\n#include <time.h>\n");
    fprintf(out, "static double znnlm_now_ms(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6; }\n");
    fprintf(out, "static void znnlm_panic(const char *m) { fprintf(stderr, \"panic: %%s\\n\", m); exit(1); }\n");

    const char *cur = src_buf;
    bool in_header = true;
    int brace_depth = 0;
    while (*cur != '\0') {
        const char *nl = strchr(cur, '\n');
        size_t len = nl ? (size_t)(nl - cur) : strlen(cur);
        if (len >= MAX_LINE) len = MAX_LINE - 1;
        char line[MAX_LINE];
        memcpy(line, cur, len);
        line[len] = '\0';
        char *p = trim(line);

        if (in_header && (strncmp(p, "use ", 4) == 0 || strncmp(p, "import ", 7) == 0)) {
            if (!nl) break;
            cur = nl + 1;
            continue;
        }
        if (p[0] != '\0' && !(p[0] == '/' && p[1] == '/')) in_header = false;

        if (p[0] == '\0' || (p[0] == '/' && p[1] == '/')) {
            if (!nl) break;
            cur = nl + 1;
            continue;
        }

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
                    fprintf(out, "int main(void) {\n");
                    brace_depth = 1;
                    if (!nl) break;
                    cur = nl + 1;
                    continue;
                }
            }
        }

        bool is_req = (strncmp(p, "requires", 8) == 0 && (p[8] == '(' || isspace((unsigned char)p[8])));
        bool is_ens = (strncmp(p, "ensures", 7) == 0 && (p[7] == '(' || isspace((unsigned char)p[7])));
        bool is_inv = (strncmp(p, "invariant", 9) == 0 && (p[9] == '(' || isspace((unsigned char)p[9])));
        if (is_req || is_ens || is_inv) {
            const char *cname = is_req ? "requires" : (is_ens ? "ensures" : "invariant");
            char *cp = p + (is_req ? 8 : (is_ens ? 7 : 9));
            while (isspace((unsigned char)*cp)) cp++;
            char *close_p = (*cp == '(') ? find_matching_paren(cp) : NULL;
            if (close_p && close_p > cp) {
                *close_p = '\0';
                char expr_c[512];
                size_t ei = 0;
                for (const char *ep = cp + 1; *ep != '\0' && ei + 4 < sizeof(expr_c); ) {
                    if (strncmp(ep, " and ", 5) == 0) {
                        memcpy(expr_c + ei, " && ", 4); ei += 4; ep += 5;
                    } else if (strncmp(ep, " or ", 4) == 0) {
                        memcpy(expr_c + ei, " || ", 4); ei += 4; ep += 4;
                    } else {
                        expr_c[ei++] = *ep++;
                    }
                }
                expr_c[ei] = '\0';
                fprintf(out, "    if (!(%s)) znnlm_panic(\"ZNNLM %s contract violated\");\n", expr_c, cname);
                if (!nl) break;
                cur = nl + 1;
                continue;
            }
        }

        if (translate_zn_print_to_c(p, out)) {
            if (!nl) break;
            cur = nl + 1;
            continue;
        }

        if (strncmp(p, "for (", 5) == 0) {
            const char *dots = strstr(p + 5, "..");
            const char *rp = dots ? strchr(dots + 2, ')') : NULL;
            const char *b1 = rp ? strchr(rp + 1, '|') : NULL;
            const char *b2 = b1 ? strchr(b1 + 1, '|') : NULL;
            if (dots && rp && b1 && b2) {
                char lo[64], hi[64], iv[64];
                size_t l1 = (size_t)(dots - (p + 5));
                size_t l2 = (size_t)(rp - (dots + 2));
                size_t l3 = (size_t)(b2 - (b1 + 1));
                if (l1 < sizeof(lo) && l2 < sizeof(hi) && l3 < sizeof(iv)) {
                    memcpy(lo, p + 5, l1); lo[l1] = '\0';
                    memcpy(hi, dots + 2, l2); hi[l2] = '\0';
                    memcpy(iv, b1 + 1, l3); iv[l3] = '\0';
                    fprintf(out, "    for (long long %s = %s; %s < %s; %s++) {\n", iv, lo, iv, hi, iv);
                    brace_depth++;
                    if (!nl) break;
                    cur = nl + 1;
                    continue;
                }
            }
        }

        if (strncmp(p, "const ", 6) == 0 || strncmp(p, "var ", 4) == 0) {
            bool is_const = (p[0] == 'c');
            char *vp = trim(p + (is_const ? 6 : 4));
            char name[64];
            size_t ni = 0;
            while (is_ident_char((unsigned char)vp[ni]) && ni + 1 < sizeof(name)) {
                name[ni] = vp[ni];
                ni++;
            }
            name[ni] = '\0';
            char *rest = trim(vp + ni);
            const char *ctype = "long long";
            if (*rest == ':') {
                rest = trim(rest + 1);
                char tname[32];
                size_t ti = 0;
                while (is_ident_char((unsigned char)rest[ti]) && ti + 1 < sizeof(tname)) {
                    tname[ti] = rest[ti];
                    ti++;
                }
                tname[ti] = '\0';
                ctype = map_zn_type_to_c(tname);
                rest = trim(rest + ti);
            }
            if (*rest == '=') {
                char *rhs = trim(rest + 1);
                char rhs_c[512];
                if (strstr(rhs, "sys.nowMs()") != NULL) {
                    ctype = "double";
                    const char *pos = strstr(rhs, "sys.nowMs()");
                    size_t pre = (size_t)(pos - rhs);
                    snprintf(rhs_c, sizeof(rhs_c), "%.*sznnlm_now_ms()%s", (int)pre, rhs, pos + 11);
                } else {
                    snprintf(rhs_c, sizeof(rhs_c), "%s", rhs);
                }
                fprintf(out, "    %s%s %s = %s\n", is_const ? "const " : "", ctype, name, rhs_c);
                if (!nl) break;
                cur = nl + 1;
                continue;
            }
        }

        if (strcmp(p, "}") == 0) {
            if (brace_depth == 1) {
                fprintf(out, "    return 0;\n}\n");
            } else {
                fprintf(out, "    }\n");
            }
            if (brace_depth > 0) brace_depth--;
            if (!nl) break;
            cur = nl + 1;
            continue;
        }

        char line_c[MAX_LINE];
        if (strstr(p, "sys.nowMs()") != NULL) {
            const char *pos = strstr(p, "sys.nowMs()");
            size_t pre = (size_t)(pos - p);
            snprintf(line_c, sizeof(line_c), "%.*sznnlm_now_ms()%s", (int)pre, p, pos + 11);
        } else {
            snprintf(line_c, sizeof(line_c), "%s", p);
        }
        fprintf(out, "    %s\n", line_c);
        for (const char *bp = p; *bp != '\0'; bp++) {
            if (*bp == '{') brace_depth++;
            else if (*bp == '}' && brace_depth > 0) brace_depth--;
        }
        if (!nl) break;
        cur = nl + 1;
    }
    fclose(out);

    char gcc_bin[MAX_PATH_LEN];
    if (!find_trusted_tool("gcc", gcc_bin, sizeof(gcc_bin))) {
        resolve_trusted_tool("clang", gcc_bin, sizeof(gcc_bin));
    }

    char *cc_argv[32];
    int ac = 0;
    cc_argv[ac++] = gcc_bin;
    cc_argv[ac++] = "-std=c11";
    cc_argv[ac++] = "-O3";
    cc_argv[ac++] = "-fomit-frame-pointer";
    cc_argv[ac++] = "-funroll-loops";
    cc_argv[ac++] = "-fstrict-aliasing";
    cc_argv[ac++] = "-ffunction-sections";
    cc_argv[ac++] = "-fdata-sections";
    cc_argv[ac++] = "-fno-delete-null-pointer-checks";
    cc_argv[ac++] = "-D_FORTIFY_SOURCE=2";
    cc_argv[ac++] = "-fPIE";
    cc_argv[ac++] = "-fstack-protector-strong";
#if defined(__APPLE__)
    cc_argv[ac++] = "-Wl,-pie";
#else
    cc_argv[ac++] = "-pie";
    cc_argv[ac++] = "-Wl,-z,relro,-z,now";
    cc_argv[ac++] = "-Wl,-z,noexecstack";
    cc_argv[ac++] = "-Wl,--gc-sections";
    cc_argv[ac++] = "-Wl,--as-needed";
#endif
    cc_argv[ac++] = c_path;
    cc_argv[ac++] = "-lm";
    cc_argv[ac++] = "-o";
    cc_argv[ac++] = bin_path;
    cc_argv[ac++] = NULL;

    if (run_stage_animated(3, 3, "C11 Compilation", log_path, cc_argv) != 0) {
        die("Native C11 backend compilation failed");
    }
    if (check_only) return true;
    if (!run_after) {
        publish_binary_atomically(bin_path, output_bin);
        return true;
    }
    char *run_argv[] = { bin_path, NULL };
    int rc = run_argv_direct(run_argv);
    if (rc != 0) exit(rc);
    return true;
}
