#include "znnlm_drv_core.h"

bool is_ident_char(unsigned char c) {
    return isalnum(c) || c == '_';
}

bool is_nim_ident_char(unsigned char c) {
    return isalnum(c) || c == '_' || c >= 0x80;
}

static bool has_token_ci(const char *src, const char *kw) {
    size_t klen = strlen(kw);
    for (const char *p = src; *p != '\0'; p++) {
        if (strncasecmp(p, kw, klen) == 0) {
            bool left_ok = (p == src) || !is_ident_char((unsigned char)p[-1]);
            bool right_ok = !is_ident_char((unsigned char)p[klen]);
            if (left_ok && right_ok) return true;
        }
    }
    return false;
}

static size_t count_consecutive_quotes(const char *s, const char *stop) {
    size_t n = 0;
    while (s + n < stop && s[n] == '"') n++;
    return n >= 3 ? n : 0;
}

static bool skip_nim_char_literal(const char *line_start, const char **cur_ptr, const char *line_stop) {
    const char *cur = *cur_ptr;
    if (*cur != '\'') return false;
    if (cur > line_start && is_nim_ident_char((unsigned char)cur[-1])) return false;
    cur++;
    if (cur < line_stop && *cur == '\\') {
        cur++;
        if (cur < line_stop && *cur == 'x') {
            cur++;
            if (cur + 2 <= line_stop) cur += 2;
        } else if (cur < line_stop && isdigit((unsigned char)*cur)) {
            int digits = 0;
            while (cur < line_stop && isdigit((unsigned char)*cur) && digits < 3) {
                cur++;
                digits++;
            }
        } else if (cur < line_stop) {
            cur++;
        }
    } else if (cur < line_stop) {
        cur++;
    }
    if (cur >= line_stop || *cur != '\'') {
        fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " malformed Nim character literal\n");
        exit(1);
    }
    *cur_ptr = cur + 1;
    return true;
}

static void strip_comments(const char *src, char *dst, size_t dst_sz, bool is_nim) {
    size_t i = 0, j = 0;
    bool in_str = false;
    bool raw_str = false;
    bool in_char = false;
    bool in_triple = false;
    while (src[i] != '\0' && j + 1 < dst_sz) {
        if (in_triple) {
            if (src[i] == '"' && src[i + 1] == '"' && src[i + 2] == '"') {
                while (src[i] == '"' && j + 1 < dst_sz) {
                    dst[j++] = src[i++];
                }
                in_triple = false;
                continue;
            }
            dst[j++] = src[i++];
            continue;
        }
        if (in_str) {
            if (raw_str) {
                if (src[i] == '"' && src[i + 1] == '"') {
                    dst[j++] = src[i++];
                    if (j + 1 < dst_sz) dst[j++] = src[i++];
                    continue;
                }
                if (src[i] == '"') {
                    in_str = false;
                    raw_str = false;
                }
                dst[j++] = src[i++];
                continue;
            }
            if (src[i] == '\\' && src[i + 1] != '\0') {
                dst[j++] = src[i++];
                if (j + 1 < dst_sz) dst[j++] = src[i++];
                continue;
            }
            if (src[i] == '"') in_str = false;
            dst[j++] = src[i++];
            continue;
        }
        if (in_char) {
            if (src[i] == '\\' && src[i + 1] != '\0') {
                dst[j++] = src[i++];
                if (j + 1 < dst_sz) dst[j++] = src[i++];
                continue;
            }
            if (src[i] == '\'') in_char = false;
            dst[j++] = src[i++];
            continue;
        }
        if (is_nim && src[i] == '"' && src[i + 1] == '"' && src[i + 2] == '"') {
            if (j + 3 < dst_sz) {
                dst[j++] = '"';
                dst[j++] = '"';
                dst[j++] = '"';
            }
            i += 3;
            in_triple = true;
            continue;
        }
        if (!is_nim && src[i] == '\\' && src[i + 1] == '\\') {
            while (src[i] != '\0' && src[i] != '\n' && j + 1 < dst_sz) {
                dst[j++] = src[i++];
            }
            continue;
        }
        if (src[i] == '"') {
            in_str = true;
            raw_str = (is_nim && i > 0 && is_nim_ident_char((unsigned char)src[i - 1]));
            dst[j++] = src[i++];
            continue;
        }
        if (src[i] == '\'' && !(is_nim && i > 0 && is_nim_ident_char((unsigned char)src[i - 1]))) {
            in_char = true;
            dst[j++] = src[i++];
            continue;
        }
        if (!is_nim && src[i] == '/' && src[i + 1] == '/') {
            i += 2;
            while (src[i] != '\0' && src[i] != '\n') i++;
            continue;
        }
        if (is_nim && src[i] == '#' && (src[i + 1] == '[' || (src[i + 1] == '#' && src[i + 2] == '['))) {
            bool is_doc = (src[i + 1] == '#' && src[i + 2] == '[');
            int depth = 1;
            i += is_doc ? 3 : 2;
            while (src[i] != '\0' && depth > 0) {
                if (is_doc) {
                    if (src[i] == '#' && src[i + 1] == '#' && src[i + 2] == '[') {
                        depth++;
                        i += 3;
                    } else if (src[i] == ']' && src[i + 1] == '#' && src[i + 2] == '#') {
                        depth--;
                        i += 3;
                    } else {
                        i++;
                    }
                } else {
                    if (src[i] == '#' && src[i + 1] == '[') {
                        depth++;
                        i += 2;
                    } else if (src[i] == ']' && src[i + 1] == '#') {
                        depth--;
                        i += 2;
                    } else {
                        i++;
                    }
                }
            }
            if (depth != 0) {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " unterminated Nim multiline comment\n");
                exit(1);
            }
            if (j + 1 < dst_sz) dst[j++] = ' ';
            continue;
        }
        if (is_nim && src[i] == '#') {
            i++;
            while (src[i] != '\0' && src[i] != '\n') i++;
            continue;
        }
        dst[j++] = src[i++];
    }
    dst[j] = '\0';
}

static bool is_allowed_nim_module(const char *mod_norm) {
    return strcmp(mod_norm, "math") == 0 ||
           strcmp(mod_norm, "std/math") == 0 ||
           strcmp(mod_norm, "bitops") == 0 ||
           strcmp(mod_norm, "std/bitops") == 0 ||
           strcmp(mod_norm, "algorithm") == 0 ||
           strcmp(mod_norm, "std/algorithm") == 0;
}

static bool is_nim_generalized_raw_prefix(const char *start, const char *quote_pos) {
    return quote_pos > start && is_nim_ident_char((unsigned char)quote_pos[-1]);
}

static void enforce_nim_import_allowlist(const char *stripped) {
    const char *p = stripped;
    bool in_triple = false;
    while (*p != '\0') {
        const char *line_end = strchr(p, '\n');
        const char *line_stop = line_end ? line_end : p + strlen(p);
        const char *cur = p;
        bool in_str = false;
        bool raw_str = false;
        while (cur < line_stop) {
            if (in_triple) {
                size_t qrun = count_consecutive_quotes(cur, line_stop);
                if (qrun >= 3) {
                    cur += qrun;
                    in_triple = false;
                } else {
                    cur++;
                }
                continue;
            }
            if (in_str) {
                if (raw_str) {
                    if (*cur == '"' && cur + 1 < line_stop && cur[1] == '"') {
                        cur += 2;
                        continue;
                    }
                    if (*cur == '"') {
                        in_str = false;
                        raw_str = false;
                    }
                    cur++;
                    continue;
                }
                if (*cur == '\\' && cur + 1 < line_stop) {
                    cur += 2;
                    continue;
                }
                if (*cur == '"') in_str = false;
                cur++;
                continue;
            }
            if (cur + 2 < line_stop && cur[0] == '"' && cur[1] == '"' && cur[2] == '"') {
                in_triple = true;
                cur += 3;
                continue;
            }
            if (*cur == '"') {
                in_str = true;
                raw_str = is_nim_generalized_raw_prefix(p, cur);
                cur++;
                continue;
            }
            if (skip_nim_char_literal(p, &cur, line_stop)) {
                continue;
            }
            if (!is_ident_char((unsigned char)*cur)) {
                cur++;
                continue;
            }
            const char *tok = cur;
            while (cur < line_stop && is_ident_char((unsigned char)*cur)) cur++;
            size_t tlen = (size_t)(cur - tok);
            bool is_imp = (tlen == 6 && strncasecmp(tok, "import", 6) == 0);
            bool is_from = (tlen == 4 && strncasecmp(tok, "from", 4) == 0);
            if (!is_imp && !is_from) continue;
            const char *semi = memchr(cur, ';', (size_t)(line_stop - cur));
            const char *e = semi ? semi : line_stop;
            const char *s = cur;
            while (e > s && isspace((unsigned char)e[-1])) e--;
            if (e == s || e[-1] == ',') {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " multiline or empty Nim import rejected\n");
                exit(1);
            }
            int count = 0;
            while (s < e) {
                while (s < e && (isspace((unsigned char)*s) || *s == ',')) s++;
                if (s >= e) break;
                const char *ms = s;
                while (s < e && *s != ',' && !isspace((unsigned char)*s)) s++;
                size_t mlen = (size_t)(s - ms);
                if (mlen == 0) continue;
                char mod[128];
                size_t mi = 0;
                for (size_t k = 0; k < mlen && mi + 1 < sizeof(mod); k++) {
                    unsigned char ch = (unsigned char)ms[k];
                    if (ch == '`' || ch == '"' || ch == '\'' || ch == '_') continue;
                    mod[mi++] = (char)tolower(ch);
                }
                mod[mi] = '\0';
                if (strcmp(mod, "as") == 0) {
                    while (s < e && isspace((unsigned char)*s)) s++;
                    while (s < e && *s != ',' && !isspace((unsigned char)*s)) s++;
                    continue;
                }
                if (strcmp(mod, "except") == 0 || (is_from && strcmp(mod, "import") == 0)) break;
                if (!is_allowed_nim_module(mod)) {
                    fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " unauthorized Nim import '");
                    fprint_sanitized(stderr, mod);
                    fprintf(stderr, "'\n");
                    exit(1);
                }
                count++;
                if (is_from) break;
            }
            if (count == 0) {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " empty Nim import rejected\n");
                exit(1);
            }
            cur = semi ? semi + 1 : line_stop;
        }
        if (in_str) {
            fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " unterminated Nim string literal\n");
            exit(1);
        }
        if (!line_end) break;
        p = line_end + 1;
    }
    if (in_triple) {
        fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " unterminated Nim triple-quoted string\n");
        exit(1);
    }
}

static void normalize_stream_token(const char *src, char *dst, size_t dst_sz) {
    size_t j = 0;
    for (size_t i = 0; src[i] != '\0' && j + 1 < dst_sz; i++) {
        unsigned char c = (unsigned char)src[i];
        if (isspace(c) || c == '_') continue;
        dst[j++] = (char)tolower(c);
    }
    dst[j] = '\0';
}

static bool has_token_norm_ci(const char *src, const char *kw_lower_no_us) {
    size_t klen = strlen(kw_lower_no_us);
    const char *p = src;
    while (*p != '\0') {
        if (!is_ident_char((unsigned char)*p)) {
            p++;
            continue;
        }
        const char *start = p;
        while (is_ident_char((unsigned char)*p)) p++;
        size_t ki = 0;
        bool match = true;
        for (const char *q = start; q < p; q++) {
            if (*q == '_') continue;
            if (ki >= klen || (char)tolower((unsigned char)*q) != kw_lower_no_us[ki]) {
                match = false;
                break;
            }
            ki++;
        }
        if (match && ki == klen) return true;
    }
    return false;
}

static bool is_allowed_nim_pragma_item(const char *item) {
    return strcmp(item, "inline") == 0 ||
           strcmp(item, "nosideeffect") == 0 ||
           strcmp(item, "pure") == 0 ||
           strcmp(item, "gcsafe") == 0;
}

static bool has_banned_nim_pragma(const char *raw_src) {
    const char *p = raw_src;
    while ((p = strstr(p, "{.")) != NULL) {
        const char *end = strstr(p + 2, ".}");
        if (!end) return true;
        size_t len = (size_t)(end - (p + 2));
        if (len == 0 || len > 256) return true;
        char block[257];
        memcpy(block, p + 2, len);
        block[len] = '\0';
        char *sp = NULL;
        int items = 0;
        for (char *tok = strtok_r(block, ",", &sp); tok != NULL; tok = strtok_r(NULL, ",", &sp)) {
            char norm[128];
            normalize_stream_token(tok, norm, sizeof(norm));
            if (norm[0] == '\0' || !is_allowed_nim_pragma_item(norm)) return true;
            items++;
        }
        if (items == 0) return true;
        p = end + 2;
    }
    return false;
}

void check_security_buffer(const char *full_content, bool is_nim) {
    size_t cap = strlen(full_content) + 1;
    char *stripped = malloc(cap);
    char *norm = malloc(cap);
    if (!stripped || !norm) {
        free(stripped);
        free(norm);
        die("Out of memory during security scan");
    }
    strip_comments(full_content, stripped, cap, is_nim);

    const char *banned_norm_tokens[] = {
        "asm",
        "cimport",
        "setruntimesafety",
        "dynlib",
        "extern",
        "gorge",
        "gorgeex",
        "staticexec",
        "execshellcmd",
        "osproc",
        "importc",
        "dlopen",
        "syscall",
        "execve",
        "releasefast",
        "embedfile",
        "passc",
        "passl",
        "slurp",
        "staticread",
        "include",
        "posix",
        "readfile",
        "writefile",
        "export",
        NULL
    };
    for (int i = 0; banned_norm_tokens[i] != NULL; i++) {
        if (has_token_norm_ci(stripped, banned_norm_tokens[i])) {
            free(stripped);
            free(norm);
            fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " %s\n", banned_norm_tokens[i]);
            exit(1);
        }
    }

    if (is_nim) {
        for (const char *cp = stripped; *cp != '\0';) {
            if (!is_ident_char((unsigned char)*cp)) {
                cp++;
                continue;
            }
            const char *cstart = cp;
            while (is_ident_char((unsigned char)*cp)) cp++;
            size_t clen = (size_t)(cp - cstart);
            if (clen >= 3 && (cstart[0] == 'c' || cstart[0] == 'C') && cstart[1] == '_') {
                free(stripped);
                free(norm);
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " nim:c_*\n");
                exit(1);
            }
        }
        const char *banned_nim_tokens[] = {
            "open", "reopen", "io", "syncio", "memfiles", "asyncnet",
            "httpclient", "nativesockets", "streams", "macro", "template",
            "os", "net", "cmdline", "envvars", "rdstdin", "terminal",
            "cast", "addr", "unsafeaddr", "ptr", "pointer", "cstring",
            "uncheckedarray", "alloc", "alloc0", "allocshared", "allocshared0",
            "allocimpl", "alloc0impl", "allocsharedimpl", "allocshared0impl",
            "realloc", "realloc0", "reallocshared", "reallocshared0",
            "reallocimpl", "realloc0impl", "reallocsharedimpl", "reallocshared0impl",
            "dealloc", "deallocshared", "deallocimpl", "deallocsharedimpl",
            "copymem", "movemem", "zeromem", "equalmem", "cmpmem",
            "nimcopymem", "nimsetmem", "nimzeromem", "nimcmpmem", "nimcstrlen",
            "cmalloc", "ccalloc", "crealloc", "cfree", "cmemcpy", "cmemmove", "cmemset",
            "cmemchr", "cmemcmp", "cstrcmp", "cstrlen", "cstrstr",
            "cprintf", "cfprintf", "csprintf", "csnprintf",
            "csignal", "csetjmp", "clongjmp",
            "cfputs", "cfputc", "cfflush", "cstdin", "cstdout", "cstderr",
            "cabort", "craise", "cfwrite", "cfread", "cfopen", "cfclose", "csystem", "cexit", "cgetenv",
            "emit", "compiletime", "importcpp", "importjs", "header",
            "create", "createu", "createshared", "createsharedu",
            "resize", "resizeshared", "freeshared",
            "lines", "readlines", "readall", "readline", "readchars",
            "readbytes", "readbuffer", "writechars", "writebytes", "writebuffer",
            "flushfile", "getfilesize", "endoffile", "stdin", "stdout", "stderr",
            "setfilepos", "getfilepos", "quit", "addquitproc",
            "setcontrolchook", "unsetcontrolchook",
            "onthreaddestruction", "nimgcsetstackbottom",
            "setstackbottom", "getstackbottom",
            "getstacktrace", "writestacktrace",
            "alloccstringarray", "dealloccstringarray",
            "currentsourcepath", "instantiationinfo", "getprojectpath",
            "getoccupiedmem", "gettotalmem", "getfreemem",
            "gcgetstatistics", "gcsetmaxpause",
            "getframe", "setframe", "pushframe", "popframe",
            "onunhandledexception", "unhandledexceptionhook", "errormessagewriter",
            "localraisehook", "globalraisehook", "outofmemhook", "dbglinehook",
            "repr", "programresult", "getfilehandle", "getosfilehandle",
            "rawenv", "rawproc", "wasmoved", "shallowcopy", "newsequninitialized",
            "gcdisable", "gcunref", "gcref", "gcenable", "gcfullcollect",
            "gcdisablemarkandsweep", "gcenablemarkandsweep",
            "gcdisableorc", "gcenableorc", "gcrunorc", "gcorcstats", "gcpartialcollect",
            "newsequninit", "newstringuninit", "setlenuninit",
            "createthread", "jointhread", "jointhreads", "thread",
            "channel", "setupforeignthreadgc", "teardownforeignthreadgc",
            "preparemutation", "shallow",
            "unsafenew", "deallocheap", "deallocall", "deallocatedrefid",
            "rawwrite", "rawwritestring", "rawalloc", "rawalloc0", "rawdealloc",
            "compileoption", "compiles", NULL
        };
        for (int i = 0; banned_nim_tokens[i] != NULL; i++) {
            if (has_token_norm_ci(stripped, banned_nim_tokens[i])) {
                free(stripped);
                free(norm);
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " nim:%s\n", banned_nim_tokens[i]);
                exit(1);
            }
        }
        enforce_nim_import_allowlist(stripped);
    }

    if (is_nim && has_banned_nim_pragma(stripped)) {
        free(stripped);
        free(norm);
        fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " prohibited Nim pragma block\n");
        exit(1);
    }

    normalize_stream_token(stripped, norm, cap);

    const char *banned_norm[] = {
        "@\"",
        "@field",
        "@cimport",
        "@embedfile",
        "@import",
        "@ptrfromint",
        "@intfromptr",
        "@ptrcast",
        "@aligncast",
        "@bitcast",
        "@constcast",
        "@volatilecast",
        "@addrspacecast",
        "@fieldparentptr",
        "@type(",
        "@union(",
        "@struct(",
        "@fn(",
        "@enum(",
        "@tuple(",
        "@pointer",
        "@enumfromint",
        "@cdefine",
        "@cinclude",
        "@cundef",
        "@extern(",
        "@export(",
        "@wasmmemorygrow",
        "@wasmmemorysize",
        "@trap(",
        "@breakpoint(",
        "@returnaddress",
        "@frameaddress",
        "@disableinstrumentation",
        "@disableintrinsics",
        "@cvastart",
        "@cvaarg",
        "@cvacopy",
        "@cvaend",
        "@setevalbranchquota",
        "@src(",
        "allowzero",
        "linksection",
        "callconv(.naked)",
        "[*]",
        "[*c]",
        "[*:",
        ".ptr",
        ".seal",
        ".mapped",
        ".epochslot",
        ".computeslot",
        ".sessionslot",
        ".raw",
        ".tids",
        ".slots",
        ".allocator",
        ".owner",
        ".epoch",
        ".canary",
        ".alive",
        ".mac",
        ".activeborrows",
        ".snihost",
        ".ipv4",
        ".ipv6",
        ".activefn",
        ".activectx",
        ".workerid",
        ".buf",
        ".items",
        ".refcount",
        ".devicelost",
        ".computeepoch",
        ".sessionepoch",
        ".fndestroy",
        ".fncreate",
        ".fnmap",
        ".fnunmap",
        ".fnqueue",
        ".fncmd",
        "packedunion",
        "externunion",
        "union{",
        "@export",
        "=std;",
        "=std,",
        "=std)",
        "(std)",
        "(std,",
        ",std)",
        "-d:danger",
        "releasefast",
        "169.254.169.254",
        "ossystem",
        "znnlmstd",
        "znnlmbuiltin",
        "znnlmnimstate",
        "znnlmnim",
        "nimmain",
        "std.c",
        "std.process",
        "std.posix",
        "std.os",
        "std.fs",
        "std.io",
        "std.net",
        "std.http",
        "std.dynamiclibrary",
        "std.mem.bytesasvalue",
        "std.mem.bytestovalue",
        "std.mem.bytesasslice",
        "std.mem.asbytes",
        "std.mem.sliceasbytes",
        "std/os",
        "std/net",
        "std/httpclient",
        "std/nativesockets",
        "std/streams",
        "system.open",
        "static:",
        "staticdo:",
        "static(",
        "checks:off",
        "boundchecks:off",
        "overflowchecks:off",
        "rangechecks:off",
        NULL
    };
    for (int i = 0; banned_norm[i] != NULL; i++) {
        if (strstr(norm, banned_norm[i]) != NULL) {
            free(stripped);
            free(norm);
            fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Security Policy Block:" C_RESET " %s\n", banned_norm[i]);
            exit(1);
        }
    }
    free(stripped);
    free(norm);
}

void reject_binary_or_nul(const char *buf, size_t len) {
    if (memchr(buf, '\0', len) != NULL) {
        die("Embedded NUL byte rejected");
    }
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)buf[i];
        if ((c < 0x20 && c != '\n' && c != '\r' && c != '\t') || c == 0x7f || (c >= 0x80 && c <= 0x9f)) {
            die("Control character in source rejected");
        }
    }
}

char *read_and_scan_once(const char *path, bool is_nim, size_t *out_len) {
    FILE *f = open_secure_read(path);
    struct stat st;
    if (fstat(fileno(f), &st) != 0 || st.st_size < 0 || st.st_size > 16 * 1024 * 1024) {
        fclose(f);
        die("Source file size exceeds security limit");
    }
    size_t sz = (size_t)st.st_size;
    char *buf = malloc(sz + 1);
    if (!buf) {
        fclose(f);
        die("Out of memory reading source file");
    }
    size_t n = fread(buf, 1, sz, f);
    if (ferror(f) || n != sz) {
        free(buf);
        fclose(f);
        die("Incomplete source read");
    }
    fclose(f);
    reject_binary_or_nul(buf, n);
    buf[n] = '\0';
    check_security_buffer(buf, is_nim);
    if (out_len) *out_len = n;
    return buf;
}

char *find_matching_paren(char *open_p) {
    int depth = 0;
    bool in_str = false;
    bool in_char = false;
    bool escaped = false;
    for (char *q = open_p; *q != '\0'; q++) {
        char c = *q;
        if (in_str || in_char) {
            if (escaped) escaped = false;
            else if (c == '\\') escaped = true;
            else if (in_str && c == '"') in_str = false;
            else if (in_char && c == '\'') in_char = false;
            continue;
        }
        if (c == '/' && q[1] == '/') return NULL;
        if (c == '"') { in_str = true; continue; }
        if (c == '\'') { in_char = true; continue; }
        if (c == '(') depth++;
        else if (c == ')') {
            depth--;
            if (depth == 0) return q;
            if (depth < 0) return NULL;
        }
    }
    return NULL;
}

void validate_contract_expr(const char *expr) {
    if (!expr || expr[0] == '\0') die("Empty contract expression rejected");
    int depth = 0;
    bool in_str = false;
    bool in_char = false;
    bool escaped = false;
    for (size_t i = 0; expr[i] != '\0'; i++) {
        char c = expr[i];
        if (c == '\n' || c == '\r' || c == ';' || c == '{' || c == '}') {
            die("Prohibited statement character in contract expression");
        }
        if (in_str || in_char) {
            if (escaped) {
                escaped = false;
            } else if (c == '\\') {
                escaped = true;
            } else if (in_str && c == '"') {
                in_str = false;
            } else if (in_char && c == '\'') {
                in_char = false;
            }
            continue;
        }
        if (c == '/' && expr[i + 1] == '/') die("Comment inside contract expression rejected");
        if (c == '"') {
            in_str = true;
            continue;
        }
        if (c == '\'') {
            in_char = true;
            continue;
        }
        if (c == '(') depth++;
        else if (c == ')') {
            depth--;
            if (depth < 0) die("Unbalanced parentheses in contract expression");
        }
    }
    if (in_str || in_char || depth != 0) die("Malformed contract expression");
    if (strstr(expr, "@import") != NULL || has_token_ci(expr, "asm")) {
        die("Prohibited construct in contract expression");
    }
}

