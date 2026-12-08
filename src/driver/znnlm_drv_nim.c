#include "znnlm_drv_core.h"

void map_nim_type_to_zig_strict(const char *nim_t, char *out, size_t out_sz) {
    const char *mapped = NULL;
    if (strcmp(nim_t, "int64") == 0) mapped = "i64";
    else if (strcmp(nim_t, "int") == 0) mapped = "isize";
    else if (strcmp(nim_t, "uint64") == 0) mapped = "u64";
    else if (strcmp(nim_t, "int32") == 0) mapped = "i32";
    else if (strcmp(nim_t, "uint32") == 0) mapped = "u32";
    else if (strcmp(nim_t, "float64") == 0 || strcmp(nim_t, "float") == 0) mapped = "f64";
    else if (strcmp(nim_t, "bool") == 0) mapped = "bool";
    else {
        fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "ZNNLM " ZNNLM_VERSION " ABI Error:" C_RESET " unsupported Nim FFI type '%s'\n", nim_t);
        exit(1);
    }
    int w = snprintf(out, out_sz, "%s", mapped);
    if (w < 0 || (size_t)w >= out_sz) die("Mapped Zig type buffer overflow");
}

void update_nim_multiline_state(const char *line, bool *in_triple, int *comment_depth, bool *comment_is_doc) {
    bool in_str = false;
    bool raw_str = false;
    for (size_t i = 0; line[i] != '\0'; ) {
        if (*comment_depth > 0) {
            if (*comment_is_doc) {
                if (line[i] == '#' && line[i + 1] == '#' && line[i + 2] == '[') { (*comment_depth)++; i += 3; continue; }
                if (line[i] == ']' && line[i + 1] == '#' && line[i + 2] == '#') { (*comment_depth)--; i += 3; continue; }
            } else {
                if (line[i] == '#' && line[i + 1] == '[') { (*comment_depth)++; i += 2; continue; }
                if (line[i] == ']' && line[i + 1] == '#') { (*comment_depth)--; i += 2; continue; }
            }
            i++;
            continue;
        }
        if (*in_triple) {
            if (line[i] == '"' && line[i + 1] == '"' && line[i + 2] == '"') {
                while (line[i] == '"') i++;
                *in_triple = false;
                continue;
            }
            i++;
            continue;
        }
        if (in_str) {
            if (raw_str) {
                if (line[i] == '"' && line[i + 1] == '"') { i += 2; continue; }
                if (line[i] == '"') { in_str = false; raw_str = false; }
                i++;
                continue;
            }
            if (line[i] == '\\' && line[i + 1] != '\0') { i += 2; continue; }
            if (line[i] == '"') in_str = false;
            i++;
            continue;
        }
        if (line[i] == '#' && line[i + 1] == '#' && line[i + 2] == '[') { *comment_is_doc = true; (*comment_depth)++; i += 3; continue; }
        if (line[i] == '#' && line[i + 1] == '[') { *comment_is_doc = false; (*comment_depth)++; i += 2; continue; }
        if (line[i] == '#') break;
        if (line[i] == '\'' && (i == 0 || !is_nim_ident_char((unsigned char)line[i - 1]))) {
            size_t j = i + 1;
            if (line[j] == '\\' && line[j + 1] != '\0') j += 2;
            else if (line[j] != '\0') j++;
            if (line[j] == '\'') { i = j + 1; continue; }
        }
        if (line[i] == '"' && line[i + 1] == '"' && line[i + 2] == '"') { *in_triple = true; i += 3; continue; }
        if (line[i] == '"') {
            in_str = true;
            raw_str = (i > 0 && is_nim_ident_char((unsigned char)line[i - 1]));
            i++;
            continue;
        }
        i++;
    }
}

int parse_nim_exports(const char *nim_path, const char *alias, int import_idx, NimExport *exports, int count) {
    validate_safe_path(nim_path, false);
    FILE *f = open_secure_read(nim_path);
    char line[MAX_LINE];
    bool in_triple = false;
    int comment_depth = 0;
    bool comment_is_doc = false;
    while (fgets(line, sizeof(line), f)) {
        ensure_complete_line(line, f);
        bool skip = in_triple || comment_depth > 0;
        update_nim_multiline_state(line, &in_triple, &comment_depth, &comment_is_doc);
        if (skip) continue;
        if (line[0] != 'p' || strncmp(line, "proc ", 5) != 0) continue;
        char *p = trim(line);
        char *comment_pos = strchr(p, '#');
        char *star_pos = strstr(p, "*(");
        char *exp_pos = strstr(p, "exportc");
        bool has_star = (star_pos != NULL && (!comment_pos || star_pos < comment_pos));
        bool has_exp = (exp_pos != NULL && (!comment_pos || exp_pos < comment_pos));
        if (!has_star && !has_exp) continue;
        char *name_start = p + 5;
        char *paren = strchr(name_start, '(');
        if (!paren) continue;
        char fname[64] = {0};
        size_t fn_len = (size_t)(paren - name_start);
        if (fn_len > 0 && name_start[fn_len - 1] == '*') fn_len--;
        if (fn_len == 0 || fn_len >= sizeof(fname)) die("Invalid Nim export name length");
        memcpy(fname, name_start, fn_len);
        fname[fn_len] = '\0';
        require_valid_ident(fname, "Nim export name");

        char *close_p = strchr(paren + 1, ')');
        if (!close_p) die("Malformed Nim parameter list");
        char params_buf[256] = {0};
        size_t plen = (size_t)(close_p - (paren + 1));
        if (plen >= sizeof(params_buf)) die("Nim parameter list exceeds safety limit");
        memcpy(params_buf, paren + 1, plen);

        char zig_params[256] = {0};
        size_t zp_off = 0;
        char *saveptr = NULL;
        char *tok = strtok_r(params_buf, ",;", &saveptr);
        bool first = true;
        while (tok) {
            char *t = trim(tok);
            if (t[0] != '\0') {
                char *colon = strchr(t, ':');
                if (!colon) die("Invalid Nim parameter syntax");
                *colon = '\0';
                char *pname = trim(t);
                require_valid_ident(pname, "Nim parameter name");
                char *ptype = trim(colon + 1);
                require_valid_ident(ptype, "Nim parameter type");
                char ztype[32];
                map_nim_type_to_zig_strict(ptype, ztype, sizeof(ztype));
                int w = snprintf(zig_params + zp_off, sizeof(zig_params) - zp_off, "%s%s: %s", first ? "" : ", ", pname, ztype);
                if (w < 0 || (size_t)w >= sizeof(zig_params) - zp_off) die("Nim FFI parameter signature exceeds limit");
                zp_off += (size_t)w;
                first = false;
            }
            tok = strtok_r(NULL, ",;", &saveptr);
        }

        char ret_zig[32] = "void";
        char *stop_scan = strstr(close_p + 1, "{.");
        char *eq_scan = strchr(close_p + 1, '=');
        char *comment_scan = strchr(close_p + 1, '#');
        if (eq_scan && (!stop_scan || eq_scan < stop_scan)) stop_scan = eq_scan;
        if (comment_scan && (!stop_scan || comment_scan < stop_scan)) stop_scan = comment_scan;
        char *ret_colon = strchr(close_p + 1, ':');
        if (ret_colon && (!stop_scan || ret_colon < stop_scan)) {
            for (const char *gap = close_p + 1; gap < ret_colon; gap++) {
                if (!isspace((unsigned char)*gap)) die("Unexpected tokens before Nim return type");
            }
            char rbuf[64] = {0};
            char *r = trim(ret_colon + 1);
            size_t j = 0;
            while (r[j] && (isalnum((unsigned char)r[j]) || r[j] == '_') && j + 1 < sizeof(rbuf)) {
                rbuf[j] = r[j];
                j++;
            }
            if (j == 0) die("Missing Nim return type");
            char next_ch = r[j];
            if (next_ch != '\0' && !isspace((unsigned char)next_ch) && next_ch != '=' && next_ch != '{' && next_ch != '#') {
                die("Unsupported composite Nim return type");
            }
            map_nim_type_to_zig_strict(rbuf, ret_zig, sizeof(ret_zig));
        }

        if (count >= MAX_EXPORTS) die("Exceeded maximum Nim exports limit");
        exports[count].import_idx = import_idx;
        int wn = snprintf(exports[count].name, sizeof(exports[count].name), "%s", fname);
        if (wn < 0 || (size_t)wn >= sizeof(exports[count].name)) die("Nim export name exceeds limit");
        int ws = snprintf(exports[count].zig_sig, sizeof(exports[count].zig_sig),
                          "extern fn znnlm_nim_%s_%s(%s) callconv(.c) %s;", alias, fname, zig_params, ret_zig);
        if (ws < 0 || (size_t)ws >= sizeof(exports[count].zig_sig)) die("Generated Nim FFI signature exceeds buffer limit");
        count++;
    }
    fclose(f);
    return count;
}

void generate_safe_nim_wrapper(const char *staged_nim_path, const char *alias, const char *wrapped_path) {
    FILE *in = open_secure_read(staged_nim_path);
    FILE *out = open_secure_write(wrapped_path);
    fprintf(out, "{.push checks: on, boundChecks: on, overflowChecks: on, rangeChecks: on, stackTrace: on.}\n");
    char line[MAX_LINE];
    bool in_triple = false;
    int comment_depth = 0;
    bool comment_is_doc = false;
    while (fgets(line, sizeof(line), in)) {
        ensure_complete_line(line, in);
        bool skip = in_triple || comment_depth > 0;
        update_nim_multiline_state(line, &in_triple, &comment_depth, &comment_is_doc);
        if (skip) {
            fputs(line, out);
            continue;
        }
        if (line[0] == 'p' && strncmp(line, "proc ", 5) == 0) {
            char copy[MAX_LINE];
            snprintf(copy, sizeof(copy), "%s", line);
            char *p = trim(copy);
            char *comment_pos = strchr(p, '#');
            char *exp_pos = strstr(p, "exportc");
            bool has_exportc = (exp_pos != NULL && (!comment_pos || exp_pos < comment_pos));
            if (strstr(p, "*(") != NULL && !has_exportc) {
                char *name_start = p + 5;
                char *star = strstr(name_start, "*(");
                char *close_p = strchr(star + 2, ')');
                char fname[64] = {0};
                size_t fn_len = (size_t)(star - name_start);
                if (close_p && fn_len > 0 && fn_len < sizeof(fname)) {
                    memcpy(fname, name_start, fn_len);
                    fname[fn_len] = '\0';
                    require_valid_ident(fname, "Nim wrapper export name");
                    char *prag_start = strstr(close_p + 1, "{.");
                    char *hash_eq = strchr(close_p + 1, '#');
                    char *eq = strchr(close_p + 1, '=');
                    if (prag_start && (!hash_eq || prag_start < hash_eq) && eq && prag_start < eq) {
                        char *prag_end = strstr(prag_start + 2, ".}");
                        if (prag_end && prag_end < eq) {
                            *prag_end = '\0';
                            fprintf(out, "%s, exportc: \"znnlm_nim_%s_%s\", cdecl, dynlib.}%s\n", p, alias, fname, prag_end + 2);
                            continue;
                        }
                    } else if (eq && (!hash_eq || eq < hash_eq)) {
                        *eq = '\0';
                        fprintf(out, "%s {.exportc: \"znnlm_nim_%s_%s\", cdecl, dynlib.} =%s\n", p, alias, fname, eq + 1);
                        continue;
                    }
                }
            }
        }
        fputs(line, out);
    }
    fprintf(out, "{.pop.}\n");
    fclose(in);
    fclose(out);
}

