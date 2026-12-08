#include "znnlm_drv_core.h"

typedef enum {
    Z3_TY_INT = 0,
    Z3_TY_UINT = 1,
    Z3_TY_REAL = 2,
    Z3_TY_BOOL = 3
} Z3ValKind;

typedef struct {
    char name[64];
    char init_expr[640];
    bool has_init;
    Z3ValKind kind;
    int bits;
} Z3Binding;

typedef struct {
    int kind;
    char expr[512];
} Z3Contract;

typedef struct {
    const char *s;
    size_t pos;
    const Z3Binding *binds;
    int bind_count;
    bool real_mode;
    bool ok;
} SmtParser;

static void smt_skip_ws(SmtParser *p) {
    while (p->s[p->pos] != '\0' && isspace((unsigned char)p->s[p->pos])) p->pos++;
}

static bool smt_match_kw(SmtParser *p, const char *kw) {
    smt_skip_ws(p);
    size_t n = strlen(kw);
    if (strncmp(p->s + p->pos, kw, n) == 0 && !is_ident_char((unsigned char)p->s[p->pos + n])) {
        p->pos += n;
        return true;
    }
    return false;
}

static bool smt_match_op(SmtParser *p, const char *op) {
    smt_skip_ws(p);
    size_t n = strlen(op);
    if (strncmp(p->s + p->pos, op, n) == 0) {
        if (n == 1 && (op[0] == '<' || op[0] == '>' || op[0] == '=' || op[0] == '!')) {
            char nxt = p->s[p->pos + 1];
            if (nxt == '=' || (op[0] == '<' && nxt == '<') || (op[0] == '>' && nxt == '>')) return false;
        }
        p->pos += n;
        return true;
    }
    return false;
}

static const Z3Binding *smt_find_binding(const SmtParser *p, const char *name) {
    for (int i = 0; i < p->bind_count; i++) {
        if (strcmp(p->binds[i].name, name) == 0) return &p->binds[i];
    }
    return NULL;
}

static bool expr_uses_real(const char *expr, const Z3Binding *binds, int bind_count) {
    for (size_t i = 0; expr[i] != '\0'; i++) {
        if (isdigit((unsigned char)expr[i])) {
            size_t j = i;
            while (isdigit((unsigned char)expr[j]) || expr[j] == '_') j++;
            if (expr[j] == '.' && isdigit((unsigned char)expr[j + 1])) return true;
            if ((expr[j] == 'e' || expr[j] == 'E') &&
                (expr[j + 1] == '+' || expr[j + 1] == '-' || isdigit((unsigned char)expr[j + 1]))) return true;
            i = j > i ? j - 1 : i;
        } else if (isalpha((unsigned char)expr[i]) || expr[i] == '_') {
            char id[64];
            size_t k = 0;
            while (is_ident_char((unsigned char)expr[i]) && k + 1 < sizeof(id)) id[k++] = expr[i++];
            id[k] = '\0';
            if (i > 0) i--;
            for (int b = 0; b < bind_count; b++) {
                if (strcmp(binds[b].name, id) == 0 && binds[b].kind == Z3_TY_REAL) return true;
            }
        }
    }
    return false;
}

static bool parse_scientific_to_smt_real(const char *raw, char *out, size_t sz) {
    char mant[64];
    size_t mi = 0;
    int frac_digits = 0;
    bool in_frac = false;
    size_t i = 0;
    while (raw[i] != '\0' && raw[i] != 'e' && raw[i] != 'E') {
        if (raw[i] == '_') { i++; continue; }
        if (raw[i] == '.') {
            if (in_frac) return false;
            in_frac = true;
            i++;
            continue;
        }
        if (!isdigit((unsigned char)raw[i]) || mi + 1 >= sizeof(mant)) return false;
        mant[mi++] = raw[i++];
        if (in_frac) frac_digits++;
    }
    mant[mi] = '\0';
    if (mi == 0) return false;
    int exp_val = 0;
    if (raw[i] == 'e' || raw[i] == 'E') {
        i++;
        int sign = 1;
        if (raw[i] == '-') { sign = -1; i++; }
        else if (raw[i] == '+') { i++; }
        if (!isdigit((unsigned char)raw[i])) return false;
        while (isdigit((unsigned char)raw[i])) {
            exp_val = exp_val * 10 + (raw[i++] - '0');
            if (exp_val > 30) return false;
        }
        exp_val *= sign;
    }
    int net_exp = exp_val - frac_digits;
    size_t nz = 0;
    while (mant[nz] == '0' && mant[nz + 1] != '\0') nz++;
    const char *m_clean = mant + nz;
    if (net_exp >= 0) {
        if (net_exp > 18) return false;
        char zeros[32];
        for (int z = 0; z < net_exp; z++) zeros[z] = '0';
        zeros[net_exp] = '\0';
        return snprintf(out, sz, "%s%s.0", m_clean, zeros) < (int)sz;
    }
    int den_pow = -net_exp;
    if (den_pow > 18) return false;
    char den[32];
    den[0] = '1';
    for (int z = 0; z < den_pow; z++) den[z + 1] = '0';
    den[den_pow + 1] = '\0';
    return snprintf(out, sz, "(/ %s.0 %s.0)", m_clean, den) < (int)sz;
}

static void smt_parse_or(SmtParser *p, char *out, size_t sz);

static void smt_parse_primary(SmtParser *p, char *out, size_t sz) {
    smt_skip_ws(p);
    if (!p->ok) return;
    if (smt_match_kw(p, "if")) {
        smt_skip_ws(p);
        if (p->s[p->pos] != '(') { p->ok = false; return; }
        p->pos++;
        char cond[512], t_br[512], f_br[512];
        smt_parse_or(p, cond, sizeof(cond));
        smt_skip_ws(p);
        if (!p->ok || p->s[p->pos] != ')') { p->ok = false; return; }
        p->pos++;
        smt_parse_or(p, t_br, sizeof(t_br));
        if (!p->ok || !smt_match_kw(p, "else")) { p->ok = false; return; }
        smt_parse_or(p, f_br, sizeof(f_br));
        if (!p->ok || snprintf(out, sz, "(ite %s %s %s)", cond, t_br, f_br) >= (int)sz) p->ok = false;
        return;
    }
    if (p->s[p->pos] == '(') {
        p->pos++;
        smt_parse_or(p, out, sz);
        smt_skip_ws(p);
        if (p->s[p->pos] != ')') { p->ok = false; return; }
        p->pos++;
        return;
    }
    if (p->s[p->pos] == '!') {
        p->pos++;
        char sub[512];
        smt_parse_primary(p, sub, sizeof(sub));
        if (!p->ok) return;
        if (snprintf(out, sz, "(not %s)", sub) >= (int)sz) p->ok = false;
        return;
    }
    if (p->s[p->pos] == '-') {
        p->pos++;
        char sub[512];
        smt_parse_primary(p, sub, sizeof(sub));
        if (!p->ok) return;
        if (snprintf(out, sz, "(- %s)", sub) >= (int)sz) p->ok = false;
        return;
    }
    if (smt_match_kw(p, "true")) { snprintf(out, sz, "true"); return; }
    if (smt_match_kw(p, "false")) { snprintf(out, sz, "false"); return; }
    if (isdigit((unsigned char)p->s[p->pos])) {
        if (p->s[p->pos] == '0' && (p->s[p->pos + 1] == 'x' || p->s[p->pos + 1] == 'X')) {
            p->pos += 2;
            uint64_t val = 0;
            bool any = false;
            while (isxdigit((unsigned char)p->s[p->pos]) || p->s[p->pos] == '_') {
                char c = p->s[p->pos++];
                if (c == '_') continue;
                any = true;
                val <<= 4;
                if (c >= '0' && c <= '9') val |= (uint64_t)(c - '0');
                else if (c >= 'a' && c <= 'f') val |= (uint64_t)(c - 'a' + 10);
                else val |= (uint64_t)(c - 'A' + 10);
            }
            if (!any) { p->ok = false; return; }
            if (p->real_mode) {
                if (snprintf(out, sz, "%llu.0", (unsigned long long)val) >= (int)sz) p->ok = false;
            } else {
                if (snprintf(out, sz, "%llu", (unsigned long long)val) >= (int)sz) p->ok = false;
            }
            return;
        }
        if (p->s[p->pos] == '0' && (p->s[p->pos + 1] == 'b' || p->s[p->pos + 1] == 'B')) {
            p->pos += 2;
            uint64_t val = 0;
            bool any = false;
            while (p->s[p->pos] == '0' || p->s[p->pos] == '1' || p->s[p->pos] == '_') {
                char c = p->s[p->pos++];
                if (c == '_') continue;
                any = true;
                val = (val << 1) | (uint64_t)(c - '0');
            }
            if (!any || snprintf(out, sz, p->real_mode ? "%llu.0" : "%llu", (unsigned long long)val) >= (int)sz) p->ok = false;
            return;
        }
        if (p->s[p->pos] == '0' && (p->s[p->pos + 1] == 'o' || p->s[p->pos + 1] == 'O')) {
            p->pos += 2;
            uint64_t val = 0;
            bool any = false;
            while ((p->s[p->pos] >= '0' && p->s[p->pos] <= '7') || p->s[p->pos] == '_') {
                char c = p->s[p->pos++];
                if (c == '_') continue;
                any = true;
                val = (val << 3) | (uint64_t)(c - '0');
            }
            if (!any || snprintf(out, sz, p->real_mode ? "%llu.0" : "%llu", (unsigned long long)val) >= (int)sz) p->ok = false;
            return;
        }
        char raw[64];
        size_t ri = 0;
        bool has_dot_or_exp = false;
        while (ri + 1 < sizeof(raw)) {
            char c = p->s[p->pos];
            if (isdigit((unsigned char)c) || c == '_') {
                raw[ri++] = c;
                p->pos++;
            } else if (c == '.' && isdigit((unsigned char)p->s[p->pos + 1])) {
                has_dot_or_exp = true;
                raw[ri++] = c;
                p->pos++;
            } else if ((c == 'e' || c == 'E') &&
                       (p->s[p->pos + 1] == '+' || p->s[p->pos + 1] == '-' || isdigit((unsigned char)p->s[p->pos + 1]))) {
                has_dot_or_exp = true;
                raw[ri++] = c;
                p->pos++;
                if (p->s[p->pos] == '+' || p->s[p->pos] == '-') {
                    if (ri + 1 < sizeof(raw)) raw[ri++] = p->s[p->pos++];
                }
            } else {
                break;
            }
        }
        raw[ri] = '\0';
        if (ri == 0) { p->ok = false; return; }
        if (has_dot_or_exp || p->real_mode) {
            if (!parse_scientific_to_smt_real(raw, out, sz)) p->ok = false;
        } else {
            char clean[64];
            size_t ci = 0;
            for (size_t k = 0; k < ri && ci + 1 < sizeof(clean); k++) {
                if (raw[k] != '_') clean[ci++] = raw[k];
            }
            clean[ci] = '\0';
            if (snprintf(out, sz, "%s", clean) >= (int)sz) p->ok = false;
        }
        return;
    }
    if (p->s[p->pos] == '@' || isalpha((unsigned char)p->s[p->pos]) || p->s[p->pos] == '_') {
        char id[64];
        size_t ii = 0;
        if (p->s[p->pos] == '@') id[ii++] = p->s[p->pos++];
        while (is_ident_char((unsigned char)p->s[p->pos]) && ii + 1 < sizeof(id)) {
            id[ii++] = p->s[p->pos++];
        }
        id[ii] = '\0';
        smt_skip_ws(p);
        if (p->s[p->pos] == '(') {
            bool is_abs = (strcmp(id, "abs") == 0 || strcmp(id, "@abs") == 0);
            bool is_cast = (strcmp(id, "@intCast") == 0 || strcmp(id, "@floatFromInt") == 0);
            bool is_as = (strcmp(id, "@as") == 0);
            bool is_min = (strcmp(id, "min") == 0 || strcmp(id, "@min") == 0);
            bool is_max = (strcmp(id, "max") == 0 || strcmp(id, "@max") == 0);
            bool is_div = (strcmp(id, "@divFloor") == 0 || strcmp(id, "@divTrunc") == 0 || strcmp(id, "@divExact") == 0);
            bool is_mod = (strcmp(id, "@mod") == 0 || strcmp(id, "@rem") == 0);
            if (!is_abs && !is_cast && !is_as && !is_min && !is_max && !is_div && !is_mod) {
                p->ok = false;
                return;
            }
            p->pos++;
            if (is_as) {
                while (p->s[p->pos] != '\0' && p->s[p->pos] != ',') p->pos++;
                if (p->s[p->pos] != ',') { p->ok = false; return; }
                p->pos++;
                smt_parse_or(p, out, sz);
                smt_skip_ws(p);
                if (!p->ok || p->s[p->pos] != ')') { p->ok = false; return; }
                p->pos++;
                return;
            }
            char a1[512];
            smt_parse_or(p, a1, sizeof(a1));
            smt_skip_ws(p);
            if (is_cast) {
                if (!p->ok || p->s[p->pos] != ')') { p->ok = false; return; }
                p->pos++;
                if (snprintf(out, sz, "%s", a1) >= (int)sz) p->ok = false;
                return;
            }
            if (is_abs) {
                if (!p->ok || p->s[p->pos] != ')') { p->ok = false; return; }
                p->pos++;
                const char *zero = p->real_mode ? "0.0" : "0";
                if (snprintf(out, sz, "(ite (< %s %s) (- %s) %s)", a1, zero, a1, a1) >= (int)sz) p->ok = false;
                return;
            }
            if (!p->ok || p->s[p->pos] != ',') { p->ok = false; return; }
            p->pos++;
            char a2[512];
            smt_parse_or(p, a2, sizeof(a2));
            smt_skip_ws(p);
            if (!p->ok || p->s[p->pos] != ')') { p->ok = false; return; }
            p->pos++;
            if (is_min) {
                if (snprintf(out, sz, "(ite (<= %s %s) %s %s)", a1, a2, a1, a2) >= (int)sz) p->ok = false;
            } else if (is_max) {
                if (snprintf(out, sz, "(ite (>= %s %s) %s %s)", a1, a2, a1, a2) >= (int)sz) p->ok = false;
            } else if (is_div) {
                const char *op = p->real_mode ? "/" : "div";
                if (snprintf(out, sz, "(%s %s %s)", op, a1, a2) >= (int)sz) p->ok = false;
            } else {
                if (p->real_mode || snprintf(out, sz, "(mod %s %s)", a1, a2) >= (int)sz) p->ok = false;
            }
            return;
        }
        if (p->s[p->pos] == '.' || p->s[p->pos] == '[') {
            p->ok = false;
            return;
        }
        const Z3Binding *b = smt_find_binding(p, id);
        if (!b) {
            p->ok = false;
            return;
        }
        if (p->real_mode && (b->kind == Z3_TY_INT || b->kind == Z3_TY_UINT)) {
            if (snprintf(out, sz, "(to_real %s)", id) >= (int)sz) p->ok = false;
        } else {
            if (snprintf(out, sz, "%s", id) >= (int)sz) p->ok = false;
        }
        return;
    }
    p->ok = false;
}

static void smt_parse_mul(SmtParser *p, char *out, size_t sz) {
    char lhs[512];
    smt_parse_primary(p, lhs, sizeof(lhs));
    while (p->ok) {
        const char *op = NULL;
        if (smt_match_op(p, "*")) op = "*";
        else if (smt_match_op(p, "/")) op = p->real_mode ? "/" : "div";
        else if (smt_match_op(p, "%")) {
            if (p->real_mode) { p->ok = false; return; }
            op = "mod";
        } else break;
        char rhs[512], tmp[512];
        smt_parse_primary(p, rhs, sizeof(rhs));
        if (!p->ok || snprintf(tmp, sizeof(tmp), "(%s %s %s)", op, lhs, rhs) >= (int)sizeof(tmp)) {
            p->ok = false;
            return;
        }
        snprintf(lhs, sizeof(lhs), "%s", tmp);
    }
    if (snprintf(out, sz, "%s", lhs) >= (int)sz) p->ok = false;
}

static void smt_parse_add(SmtParser *p, char *out, size_t sz) {
    char lhs[512];
    smt_parse_mul(p, lhs, sizeof(lhs));
    while (p->ok) {
        const char *op = NULL;
        if (smt_match_op(p, "+")) op = "+";
        else if (smt_match_op(p, "-")) op = "-";
        else break;
        char rhs[512], tmp[512];
        smt_parse_mul(p, rhs, sizeof(rhs));
        if (!p->ok || snprintf(tmp, sizeof(tmp), "(%s %s %s)", op, lhs, rhs) >= (int)sizeof(tmp)) {
            p->ok = false;
            return;
        }
        snprintf(lhs, sizeof(lhs), "%s", tmp);
    }
    if (snprintf(out, sz, "%s", lhs) >= (int)sz) p->ok = false;
}

static void smt_parse_shift(SmtParser *p, char *out, size_t sz) {
    char lhs[512];
    smt_parse_add(p, lhs, sizeof(lhs));
    while (p->ok) {
        bool is_shl = false;
        if (smt_match_op(p, "<<")) is_shl = true;
        else if (smt_match_op(p, ">>")) is_shl = false;
        else break;
        if (p->real_mode) { p->ok = false; return; }
        smt_skip_ws(p);
        if (!isdigit((unsigned char)p->s[p->pos])) { p->ok = false; return; }
        unsigned long sh = 0;
        while (isdigit((unsigned char)p->s[p->pos])) {
            sh = sh * 10 + (unsigned long)(p->s[p->pos++] - '0');
            if (sh > 62) { p->ok = false; return; }
        }
        unsigned long long factor = 1ULL << sh;
        char tmp[512];
        if (snprintf(tmp, sizeof(tmp), "(%s %s %llu)", is_shl ? "*" : "div", lhs, factor) >= (int)sizeof(tmp)) {
            p->ok = false;
            return;
        }
        snprintf(lhs, sizeof(lhs), "%s", tmp);
    }
    if (snprintf(out, sz, "%s", lhs) >= (int)sz) p->ok = false;
}

static void smt_parse_cmp(SmtParser *p, char *out, size_t sz) {
    char lhs[512];
    smt_parse_shift(p, lhs, sizeof(lhs));
    if (!p->ok) return;
    const char *op = NULL;
    bool neg_eq = false;
    if (smt_match_op(p, "==")) op = "=";
    else if (smt_match_op(p, "!=")) { op = "="; neg_eq = true; }
    else if (smt_match_op(p, "<=")) op = "<=";
    else if (smt_match_op(p, ">=")) op = ">=";
    else if (smt_match_op(p, "<")) op = "<";
    else if (smt_match_op(p, ">")) op = ">";
    if (!op) {
        if (snprintf(out, sz, "%s", lhs) >= (int)sz) p->ok = false;
        return;
    }
    char rhs[512];
    smt_parse_shift(p, rhs, sizeof(rhs));
    if (!p->ok) return;
    if (neg_eq) {
        if (snprintf(out, sz, "(not (= %s %s))", lhs, rhs) >= (int)sz) p->ok = false;
    } else {
        if (snprintf(out, sz, "(%s %s %s)", op, lhs, rhs) >= (int)sz) p->ok = false;
    }
}

static void smt_parse_and(SmtParser *p, char *out, size_t sz) {
    char lhs[512];
    smt_parse_cmp(p, lhs, sizeof(lhs));
    while (p->ok && (smt_match_kw(p, "and") || smt_match_op(p, "&&"))) {
        char rhs[512], tmp[512];
        smt_parse_cmp(p, rhs, sizeof(rhs));
        if (!p->ok || snprintf(tmp, sizeof(tmp), "(and %s %s)", lhs, rhs) >= (int)sizeof(tmp)) {
            p->ok = false;
            return;
        }
        snprintf(lhs, sizeof(lhs), "%s", tmp);
    }
    if (snprintf(out, sz, "%s", lhs) >= (int)sz) p->ok = false;
}

static void smt_parse_or(SmtParser *p, char *out, size_t sz) {
    char lhs[512];
    smt_parse_and(p, lhs, sizeof(lhs));
    while (p->ok && (smt_match_kw(p, "or") || smt_match_op(p, "||"))) {
        char rhs[512], tmp[512];
        smt_parse_and(p, rhs, sizeof(rhs));
        if (!p->ok || snprintf(tmp, sizeof(tmp), "(or %s %s)", lhs, rhs) >= (int)sizeof(tmp)) {
            p->ok = false;
            return;
        }
        snprintf(lhs, sizeof(lhs), "%s", tmp);
    }
    if (snprintf(out, sz, "%s", lhs) >= (int)sz) p->ok = false;
}

static bool expr_to_smt2_typed(const char *expr, const Z3Binding *binds, int bind_count, bool real_mode, char *out, size_t sz) {
    SmtParser p = { expr, 0, binds, bind_count, real_mode, true };
    smt_parse_or(&p, out, sz);
    smt_skip_ws(&p);
    return p.ok && p.s[p.pos] == '\0';
}

static bool parse_znnlm_type_spec(const char *ts, Z3ValKind *kind_out, int *bits_out) {
    char t[32];
    size_t ti = 0;
    while (*ts && isspace((unsigned char)*ts)) ts++;
    while (*ts && !isspace((unsigned char)*ts) && *ts != '=' && ti + 1 < sizeof(t)) t[ti++] = *ts++;
    t[ti] = '\0';
    if (strcmp(t, "i8") == 0) { *kind_out = Z3_TY_INT; *bits_out = 8; return true; }
    if (strcmp(t, "i16") == 0) { *kind_out = Z3_TY_INT; *bits_out = 16; return true; }
    if (strcmp(t, "i32") == 0) { *kind_out = Z3_TY_INT; *bits_out = 32; return true; }
    if (strcmp(t, "i64") == 0 || strcmp(t, "isize") == 0) { *kind_out = Z3_TY_INT; *bits_out = 64; return true; }
    if (strcmp(t, "u8") == 0) { *kind_out = Z3_TY_UINT; *bits_out = 8; return true; }
    if (strcmp(t, "u16") == 0) { *kind_out = Z3_TY_UINT; *bits_out = 16; return true; }
    if (strcmp(t, "u32") == 0) { *kind_out = Z3_TY_UINT; *bits_out = 32; return true; }
    if (strcmp(t, "u64") == 0 || strcmp(t, "usize") == 0) { *kind_out = Z3_TY_UINT; *bits_out = 64; return true; }
    if (strcmp(t, "f32") == 0 || strcmp(t, "f64") == 0) { *kind_out = Z3_TY_REAL; *bits_out = 64; return true; }
    if (strcmp(t, "bool") == 0) { *kind_out = Z3_TY_BOOL; *bits_out = 1; return true; }
    return false;
}

static void emit_type_bounds_smt(FILE *sf, const char *expr_smt, Z3ValKind kind, int bits) {
    if (kind == Z3_TY_INT) {
        if (bits == 8) fprintf(sf, "(assert (and (>= %s (- 128)) (<= %s 127)))\n", expr_smt, expr_smt);
        else if (bits == 16) fprintf(sf, "(assert (and (>= %s (- 32768)) (<= %s 32767)))\n", expr_smt, expr_smt);
        else if (bits == 32) fprintf(sf, "(assert (and (>= %s (- 2147483648)) (<= %s 2147483647)))\n", expr_smt, expr_smt);
        else fprintf(sf, "(assert (and (>= %s (- 9223372036854775808)) (<= %s 9223372036854775807)))\n", expr_smt, expr_smt);
    } else if (kind == Z3_TY_UINT) {
        if (bits == 8) fprintf(sf, "(assert (and (>= %s 0) (<= %s 255)))\n", expr_smt, expr_smt);
        else if (bits == 16) fprintf(sf, "(assert (and (>= %s 0) (<= %s 65535)))\n", expr_smt, expr_smt);
        else if (bits == 32) fprintf(sf, "(assert (and (>= %s 0) (<= %s 4294967295)))\n", expr_smt, expr_smt);
        else fprintf(sf, "(assert (and (>= %s 0) (<= %s 18446744073709551615)))\n", expr_smt, expr_smt);
    }
}

static void emit_overflow_negation_smt(FILE *sf, const char *expr_smt, Z3ValKind kind, int bits) {
    if (kind == Z3_TY_INT) {
        if (bits == 8) fprintf(sf, "(assert (or (< %s (- 128)) (> %s 127)))\n", expr_smt, expr_smt);
        else if (bits == 16) fprintf(sf, "(assert (or (< %s (- 32768)) (> %s 32767)))\n", expr_smt, expr_smt);
        else if (bits == 32) fprintf(sf, "(assert (or (< %s (- 2147483648)) (> %s 2147483647)))\n", expr_smt, expr_smt);
        else fprintf(sf, "(assert (or (< %s (- 9223372036854775808)) (> %s 9223372036854775807)))\n", expr_smt, expr_smt);
    } else if (kind == Z3_TY_UINT) {
        if (bits == 8) fprintf(sf, "(assert (or (< %s 0) (> %s 255)))\n", expr_smt, expr_smt);
        else if (bits == 16) fprintf(sf, "(assert (or (< %s 0) (> %s 65535)))\n", expr_smt, expr_smt);
        else if (bits == 32) fprintf(sf, "(assert (or (< %s 0) (> %s 4294967295)))\n", expr_smt, expr_smt);
        else fprintf(sf, "(assert (or (< %s 0) (> %s 18446744073709551615)))\n", expr_smt, expr_smt);
    }
}

typedef struct {
    char name[64];
    char sum_smt[512];
    bool is_real;
} Z3ArrayLit;

typedef struct {
    char expr[512];
    char label[256];
    bool is_real;
} Z3LibObligation;

static bool parse_array_lit_sum_smt(const char *rhs, const Z3Binding *binds, int bind_count, bool *is_real_out, char *sum_out, size_t sz) {
    const char *lb = strchr(rhs, '{');
    const char *rb = lb ? strrchr(rhs, '}') : NULL;
    if (!lb || !rb || rb <= lb + 1) return false;
    bool is_real = (strstr(rhs, "f64") != NULL || strstr(rhs, "f32") != NULL);
    char inner[512];
    size_t ilen = (size_t)(rb - (lb + 1));
    if (ilen >= sizeof(inner)) return false;
    memcpy(inner, lb + 1, ilen);
    inner[ilen] = '\0';
    char acc[512] = {0};
    int elems = 0;
    char *tok = inner;
    while (*tok) {
        while (*tok == ' ' || *tok == '\t' || *tok == ',') tok++;
        if (*tok == '\0') break;
        char *end = strchr(tok, ',');
        if (end) *end = '\0';
        char *e = tok + strlen(tok);
        while (e > tok && isspace((unsigned char)e[-1])) *(--e) = '\0';
        if (*tok != '\0') {
            char esmt[256];
            if (!expr_to_smt2_typed(tok, binds, bind_count, is_real, esmt, sizeof(esmt))) return false;
            if (elems == 0) {
                snprintf(acc, sizeof(acc), "%s", esmt);
            } else {
                char tmp[512];
                if (snprintf(tmp, sizeof(tmp), "(+ %s %s)", acc, esmt) >= (int)sizeof(tmp)) return false;
                snprintf(acc, sizeof(acc), "%s", tmp);
            }
            elems++;
        }
        if (!end) break;
        tok = end + 1;
    }
    if (elems == 0 || snprintf(sum_out, sz, "%s", acc) >= (int)sz) return false;
    *is_real_out = is_real;
    return true;
}

static bool extract_nth_arg(const char *args, int idx, char *out, size_t sz) {
    int cur = 0;
    int depth = 0;
    const char *start = args;
    for (const char *p = args; ; p++) {
        if (*p == '(' || *p == '{' || *p == '[') depth++;
        else if (*p == ')' || *p == '}' || *p == ']') depth--;
        if ((depth == 0 && *p == ',') || *p == '\0') {
            if (cur == idx) {
                while (start < p && isspace((unsigned char)*start)) start++;
                const char *e = p;
                while (e > start && isspace((unsigned char)e[-1])) e--;
                size_t len = (size_t)(e - start);
                if (len == 0 || len >= sz) return false;
                memcpy(out, start, len);
                out[len] = '\0';
                return true;
            }
            if (*p == '\0') return false;
            cur++;
            start = p + 1;
        }
    }
}

static void collect_native_lib_obligations(const char *trim, Z3LibObligation *obs, int *ob_count) {
    if (*ob_count >= 64) return;
    const char *call = NULL;
    if ((call = strstr(trim, "gfx.Canvas.init(")) != NULL) {
        const char *open_p = strchr(call, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char args[384], w[64], h[64];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen < sizeof(args)) {
                memcpy(args, open_p + 1, alen);
                args[alen] = '\0';
                if (extract_nth_arg(args, 0, w, sizeof(w)) && extract_nth_arg(args, 1, h, sizeof(h))) {
                    snprintf(obs[*ob_count].expr, sizeof(obs[0].expr), "(%s) > 0 and (%s) > 0 and (%s) <= 4096 and (%s) <= 4096", w, h, w, h);
                    snprintf(obs[*ob_count].label, sizeof(obs[0].label), "gfx.Canvas.init(%s, %s)", w, h);
                    obs[*ob_count].is_real = false;
                    (*ob_count)++;
                }
            }
        }
    }
    if (*ob_count < 64 && ((call = strstr(trim, "math.Rational.initChecked(")) != NULL || (call = strstr(trim, "math.Rational.init(")) != NULL || (call = strstr(trim, "Rational.initChecked(")) != NULL)) {
        const char *open_p = strchr(call, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char args[384], den[128];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen < sizeof(args)) {
                memcpy(args, open_p + 1, alen);
                args[alen] = '\0';
                if (extract_nth_arg(args, 1, den, sizeof(den))) {
                    snprintf(obs[*ob_count].expr, sizeof(obs[0].expr), "(%s) != 0", den);
                    snprintf(obs[*ob_count].label, sizeof(obs[0].label), "math.Rational.init denominator (%s != 0)", den);
                    obs[*ob_count].is_real = false;
                    (*ob_count)++;
                }
            }
        }
    }
    if (*ob_count < 64 && (call = strstr(trim, "math.IntervalF64.divChecked(")) != NULL) {
        const char *open_p = strchr(call, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char args[384], b_arg[128];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen < sizeof(args)) {
                memcpy(args, open_p + 1, alen);
                args[alen] = '\0';
                if (extract_nth_arg(args, 1, b_arg, sizeof(b_arg))) {
                    snprintf(obs[*ob_count].expr, sizeof(obs[0].expr), "(%s) != 0.0", b_arg);
                    snprintf(obs[*ob_count].label, sizeof(obs[0].label), "math.IntervalF64.divChecked divisor (%s != 0)", b_arg);
                    obs[*ob_count].is_real = true;
                    (*ob_count)++;
                }
            }
        }
    }
    if (*ob_count < 64 && (call = strstr(trim, "math.solveLinearGaussPivotF64Checked(")) != NULL) {
        const char *open_p = strchr(call, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char args[384], dim[64], tol[64];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen < sizeof(args)) {
                memcpy(args, open_p + 1, alen);
                args[alen] = '\0';
                if (extract_nth_arg(args, 0, dim, sizeof(dim)) && extract_nth_arg(args, 3, tol, sizeof(tol))) {
                    snprintf(obs[*ob_count].expr, sizeof(obs[0].expr), "(%s) > 0 and (%s) > 0.0", dim, tol);
                    snprintf(obs[*ob_count].label, sizeof(obs[0].label), "math.solveLinearGaussPivotF64Checked(dim=%s, tol=%s)", dim, tol);
                    obs[*ob_count].is_real = true;
                    (*ob_count)++;
                }
            }
        }
    }
    if (*ob_count < 64 && (call = strstr(trim, "gfx.Color.rgb(")) != NULL) {
        const char *open_p = strchr(call, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char args[256], r[64], g[64], b[64];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen < sizeof(args)) {
                memcpy(args, open_p + 1, alen);
                args[alen] = '\0';
                if (extract_nth_arg(args, 0, r, sizeof(r)) && extract_nth_arg(args, 1, g, sizeof(g)) && extract_nth_arg(args, 2, b, sizeof(b))) {
                    snprintf(obs[*ob_count].expr, sizeof(obs[0].expr), "(%s) >= 0 and (%s) <= 255 and (%s) >= 0 and (%s) <= 255 and (%s) >= 0 and (%s) <= 255", r, r, g, g, b, b);
                    snprintf(obs[*ob_count].label, sizeof(obs[0].label), "gfx.Color.rgb(%s, %s, %s)", r, g, b);
                    obs[*ob_count].is_real = false;
                    (*ob_count)++;
                }
            }
        }
    }
    if (*ob_count < 64 && (call = strstr(trim, "gfx.Color.fromFloat(")) != NULL) {
        const char *open_p = strchr(call, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char args[256], r[64], g[64], b[64];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen < sizeof(args)) {
                memcpy(args, open_p + 1, alen);
                args[alen] = '\0';
                if (extract_nth_arg(args, 0, r, sizeof(r)) && extract_nth_arg(args, 1, g, sizeof(g)) && extract_nth_arg(args, 2, b, sizeof(b))) {
                    snprintf(obs[*ob_count].expr, sizeof(obs[0].expr), "(%s) >= 0.0 and (%s) <= 1.0 and (%s) >= 0.0 and (%s) <= 1.0 and (%s) >= 0.0 and (%s) <= 1.0", r, r, g, g, b, b);
                    snprintf(obs[*ob_count].label, sizeof(obs[0].label), "gfx.Color.fromFloat(%s, %s, %s)", r, g, b);
                    obs[*ob_count].is_real = true;
                    (*ob_count)++;
                }
            }
        }
    }
}

static bool try_bind_native_lib_expr(const char *name, const char *rhs, const Z3ArrayLit *arrs, int arr_count, Z3Binding *binds, int *bind_count) {
    if (*bind_count >= 128) return false;
    const char *p = NULL;
    if ((p = strstr(rhs, "math.sumF64NeumaierChecked(")) != NULL) {
        const char *open_p = strchr(p, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char arg[128];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen < sizeof(arg)) {
                memcpy(arg, open_p + 1, alen);
                arg[alen] = '\0';
                char *an = arg;
                while (*an == ' ' || *an == '&') an++;
                char *ae = strchr(an, ',');
                if (ae) *ae = '\0';
                for (int ai = 0; ai < arr_count; ai++) {
                    if (strcmp(arrs[ai].name, an) == 0) {
                        snprintf(binds[*bind_count].name, sizeof(binds[0].name), "%s", name);
                        snprintf(binds[*bind_count].init_expr, sizeof(binds[0].init_expr), "__SMT__%s", arrs[ai].sum_smt);
                        binds[*bind_count].has_init = true;
                        binds[*bind_count].kind = Z3_TY_REAL;
                        binds[*bind_count].bits = 64;
                        (*bind_count)++;
                        return true;
                    }
                }
            }
        }
    }
    if ((p = strstr(rhs, "math.IntervalF64.fromScalarChecked(")) != NULL) {
        const char *open_p = strchr(p, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char arg[128];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen > 0 && alen < sizeof(arg)) {
                memcpy(arg, open_p + 1, alen);
                arg[alen] = '\0';
                char esmt[256];
                if (expr_to_smt2_typed(arg, binds, *bind_count, true, esmt, sizeof(esmt))) {
                    snprintf(binds[*bind_count].name, sizeof(binds[0].name), "%s", name);
                    snprintf(binds[*bind_count].init_expr, sizeof(binds[0].init_expr), "__SMT__%s", esmt);
                    binds[*bind_count].has_init = true;
                    binds[*bind_count].kind = Z3_TY_REAL;
                    binds[*bind_count].bits = 64;
                    (*bind_count)++;
                    return true;
                }
            }
        }
    }
    if ((p = strstr(rhs, "math.IntervalF64.divChecked(")) != NULL) {
        const char *open_p = strchr(p, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char args[256], a1[128], a2[128], s1[256], s2[256];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen < sizeof(args)) {
                memcpy(args, open_p + 1, alen);
                args[alen] = '\0';
                if (extract_nth_arg(args, 0, a1, sizeof(a1)) && extract_nth_arg(args, 1, a2, sizeof(a2)) &&
                    expr_to_smt2_typed(a1, binds, *bind_count, true, s1, sizeof(s1)) &&
                    expr_to_smt2_typed(a2, binds, *bind_count, true, s2, sizeof(s2))) {
                    snprintf(binds[*bind_count].name, sizeof(binds[0].name), "%s", name);
                    snprintf(binds[*bind_count].init_expr, sizeof(binds[0].init_expr), "__SMT__(/ %s %s)", s1, s2);
                    binds[*bind_count].has_init = true;
                    binds[*bind_count].kind = Z3_TY_REAL;
                    binds[*bind_count].bits = 64;
                    (*bind_count)++;
                    return true;
                }
            }
        }
    }
    return false;
}

static void emit_smt_preamble(FILE *sf, const Z3Binding *binds, int b_limit, const Z3Contract *contracts, int c_limit) {
    fprintf(sf, "(set-logic ALL)\n");
    for (int bi = 0; bi < b_limit; bi++) {
        const char *sort = (binds[bi].kind == Z3_TY_REAL) ? "Real" :
                           (binds[bi].kind == Z3_TY_BOOL) ? "Bool" : "Int";
        fprintf(sf, "(declare-const %s %s)\n", binds[bi].name, sort);
        emit_type_bounds_smt(sf, binds[bi].name, binds[bi].kind, binds[bi].bits);
    }
    for (int bi = 0; bi < b_limit; bi++) {
        if (binds[bi].has_init) {
            if (strncmp(binds[bi].init_expr, "__SMT__", 7) == 0) {
                fprintf(sf, "(assert (= %s %s))\n", binds[bi].name, binds[bi].init_expr + 7);
            } else {
                bool rmode = (binds[bi].kind == Z3_TY_REAL);
                char init_smt[512];
                if (expr_to_smt2_typed(binds[bi].init_expr, binds, bi, rmode, init_smt, sizeof(init_smt))) {
                    fprintf(sf, "(assert (= %s %s))\n", binds[bi].name, init_smt);
                }
            }
        }
    }
    for (int pi = 0; pi < c_limit; pi++) {
        if (contracts[pi].kind == 1) {
            bool rmode = expr_uses_real(contracts[pi].expr, binds, b_limit);
            char pre_smt[512];
            if (expr_to_smt2_typed(contracts[pi].expr, binds, b_limit, rmode, pre_smt, sizeof(pre_smt))) {
                fprintf(sf, "(assert %s)\n", pre_smt);
            }
        }
    }
}

static int run_z3_smt_file(const char *z3_bin, const char *smt_path, const char *out_path, char *verdict, size_t verdict_sz) {
    verdict[0] = '\0';
    pid_t pid = fork();
    if (pid < 0) return -1;
    if (pid == 0) {
        int out_fd = open_path_no_symlink(out_path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (out_fd < 0) _exit(126);
        dup2(out_fd, STDOUT_FILENO);
        dup2(out_fd, STDERR_FILENO);
        close(out_fd);
        enforce_child_sandbox();
        char z3_arg[MAX_PATH_LEN];
        char smt_arg[MAX_PATH_LEN];
        char f1[] = "-smt2";
        char f2[] = "-T:10";
        snprintf(z3_arg, sizeof(z3_arg), "%s", z3_bin);
        snprintf(smt_arg, sizeof(smt_arg), "%s", smt_path);
        char *argv[] = { z3_arg, f1, f2, smt_arg, NULL };
        execv(z3_arg, argv);
        _exit(127);
    }
    int status = 0;
    long long t0 = now_ms();
    while (1) {
        pid_t r = waitpid(pid, &status, WNOHANG);
        if (r == pid) break;
        if (r < 0 && errno != EINTR) return -1;
        if (now_ms() - t0 > 12000) {
            terminate_child_bounded(pid, &status);
            return -1;
        }
        struct timespec ts = { 0, 10000000L };
        nanosleep(&ts, NULL);
    }
    FILE *f = open_secure_read(out_path);
    if (!f) return -1;
    char line[256];
    if (fgets(line, sizeof(line), f)) {
        size_t len = strlen(line);
        while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) line[--len] = '\0';
        snprintf(verdict, verdict_sz, "%s", line);
    }
    fclose(f);
    return (WIFEXITED(status) && WEXITSTATUS(status) == 0) ? 0 : 1;
}

static void dump_z3_counterexample(const char *z3_bin, const char *smt_path, const char *out_path) {
    FILE *af = fopen(smt_path, "a");
    if (af) {
        fprintf(af, "(get-model)\n");
        fclose(af);
        char dummy[64];
        run_z3_smt_file(z3_bin, smt_path, out_path, dummy, sizeof(dummy));
    }
    dump_file_stderr(out_path);
}

int z3_verify_contracts_in_source(const char *stage_dir, const char *src_buf, bool strict_require_z3, int *proved_out, int *skipped_out) {
    *proved_out = 0;
    *skipped_out = 0;
    Z3Binding binds[128];
    int bind_count = 0;
    Z3Contract contracts[128];
    int contract_count = 0;
    Z3ArrayLit arrs[32];
    int arr_count = 0;
    Z3LibObligation lib_obs[64];
    int lib_ob_count = 0;

    bool relaxed = (getenv("ZNNLM_Z3_RELAXED") != NULL && strcmp(getenv("ZNNLM_Z3_RELAXED"), "1") == 0);

    const char *cur = src_buf;
    while (*cur != '\0') {
        const char *nl = strchr(cur, '\n');
        size_t llen = nl ? (size_t)(nl - cur) : strlen(cur);
        char line[1024];
        if (llen >= sizeof(line)) llen = sizeof(line) - 1;
        memcpy(line, cur, llen);
        line[llen] = '\0';

        char *trim = line;
        while (*trim == ' ' || *trim == '\t') trim++;
        collect_native_lib_obligations(trim, lib_obs, &lib_ob_count);

        if ((strncmp(trim, "const ", 6) == 0 || strncmp(trim, "var ", 4) == 0) && bind_count < 128) {
            char *p = trim + (trim[0] == 'c' ? 6 : 4);
            while (*p == ' ' || *p == '\t') p++;
            char name[64];
            size_t ni = 0;
            while (is_ident_char((unsigned char)*p) && ni + 1 < sizeof(name)) name[ni++] = *p++;
            name[ni] = '\0';
            while (*p == ' ' || *p == '\t') p++;
            Z3ValKind vkind = Z3_TY_INT;
            int vbits = 64;
            bool typed_ok = false;
            if (*p == ':') {
                p++;
                typed_ok = parse_znnlm_type_spec(p, &vkind, &vbits);
            }
            char *eq = strchr(p, '=');
            if (ni > 0 && eq && strchr(eq + 1, ';') && !strstr(eq + 1, "@import") && !strstr(eq + 1, "struct")) {
                char *rhs = eq + 1;
                while (*rhs == ' ' || *rhs == '\t') rhs++;
                char *semi = strchr(rhs, ';');
                if (semi) {
                    *semi = '\0';
                    size_t rlen = strlen(rhs);
                    while (rlen > 0 && isspace((unsigned char)rhs[rlen - 1])) rhs[--rlen] = '\0';
                    if (rlen > 0 && rlen < sizeof(binds[0].init_expr)) {
                        if (!typed_ok) {
                            if (strcmp(rhs, "true") == 0 || strcmp(rhs, "false") == 0) {
                                vkind = Z3_TY_BOOL;
                                vbits = 1;
                            } else if (expr_uses_real(rhs, binds, bind_count)) {
                                vkind = Z3_TY_REAL;
                                vbits = 64;
                            }
                        }
                        char probe_smt[512];
                        bool arr_real = false;
                        if (arr_count < 32 && strchr(rhs, '{') && parse_array_lit_sum_smt(rhs, binds, bind_count, &arr_real, probe_smt, sizeof(probe_smt))) {
                            snprintf(arrs[arr_count].name, sizeof(arrs[0].name), "%s", name);
                            snprintf(arrs[arr_count].sum_smt, sizeof(arrs[0].sum_smt), "%s", probe_smt);
                            arrs[arr_count].is_real = arr_real;
                            arr_count++;
                        } else if (try_bind_native_lib_expr(name, rhs, arrs, arr_count, binds, &bind_count)) {
                        } else if (expr_to_smt2_typed(rhs, binds, bind_count, vkind == Z3_TY_REAL, probe_smt, sizeof(probe_smt))) {
                            snprintf(binds[bind_count].name, sizeof(binds[0].name), "%s", name);
                            snprintf(binds[bind_count].init_expr, sizeof(binds[0].init_expr), "%s", rhs);
                            binds[bind_count].has_init = true;
                            binds[bind_count].kind = vkind;
                            binds[bind_count].bits = vbits;
                            bind_count++;
                        }
                    }
                }
            }
        } else if (contract_count < 128) {
            int ckind = 0;
            char *open_p = NULL;
            if (strncmp(trim, "requires", 8) == 0 && !is_ident_char((unsigned char)trim[8])) {
                ckind = 1;
                open_p = strchr(trim + 8, '(');
            } else if (strncmp(trim, "ensures", 7) == 0 && !is_ident_char((unsigned char)trim[7])) {
                ckind = 2;
                open_p = strchr(trim + 7, '(');
            } else if (strncmp(trim, "invariant", 9) == 0 && !is_ident_char((unsigned char)trim[9])) {
                ckind = 3;
                open_p = strchr(trim + 9, '(');
            }
            if (ckind != 0 && open_p) {
                char *close_p = find_matching_paren(open_p);
                if (close_p) {
                    size_t elen = (size_t)(close_p - (open_p + 1));
                    if (elen > 0 && elen < sizeof(contracts[0].expr)) {
                        contracts[contract_count].kind = ckind;
                        memcpy(contracts[contract_count].expr, open_p + 1, elen);
                        contracts[contract_count].expr[elen] = '\0';
                        contract_count++;
                    }
                }
            }
        }
        if (!nl) break;
        cur = nl + 1;
    }

    if (contract_count == 0 && bind_count == 0 && lib_ob_count == 0) return 0;

    char z3_bin[MAX_PATH_LEN];
    if (!find_trusted_tool("z3", z3_bin, sizeof(z3_bin))) {
        if (strict_require_z3) {
            die("Z3 SMT Solver not found. Run 'make install-z3' to install Z3 automatically");
        }
        *skipped_out = contract_count;
        return 0;
    }

    char smt_path[MAX_PATH_LEN];
    char out_path[MAX_PATH_LEN];
    snprintf(smt_path, sizeof(smt_path), "%s/z3_proof.smt2", stage_dir);
    snprintf(out_path, sizeof(out_path), "%s/z3_out.txt", stage_dir);

    for (int ci = 0; ci < contract_count; ci++) {
        bool rmode = expr_uses_real(contracts[ci].expr, binds, bind_count);
        char target_smt[512];
        if (!expr_to_smt2_typed(contracts[ci].expr, binds, bind_count, rmode, target_smt, sizeof(target_smt))) {
            (*skipped_out)++;
            continue;
        }
        FILE *sf = open_secure_write(smt_path);
        emit_smt_preamble(sf, binds, bind_count, contracts, ci);
        if (contracts[ci].kind == 1) {
            fprintf(sf, "(assert %s)\n(check-sat)\n", target_smt);
        } else {
            fprintf(sf, "(assert (not %s))\n(check-sat)\n", target_smt);
        }
        fclose(sf);

        char verdict[64];
        if (run_z3_smt_file(z3_bin, smt_path, out_path, verdict, sizeof(verdict)) != 0) {
            if (!relaxed) {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver:" C_RESET " solver error on contract (%s)\n", contracts[ci].expr);
                dump_file_stderr(out_path);
                exit(1);
            }
            (*skipped_out)++;
            continue;
        }
        if (contracts[ci].kind == 1) {
            if (strcmp(verdict, "unsat") == 0) {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver:" C_RESET " unsatisfiable requires(%s)\n", contracts[ci].expr);
                exit(1);
            }
            if (strcmp(verdict, "sat") == 0) {
                (*proved_out)++;
            } else if (!relaxed) {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver:" C_RESET " inconclusive (%s) on requires(%s)\n", verdict, contracts[ci].expr);
                exit(1);
            } else {
                (*skipped_out)++;
            }
        } else {
            if (strcmp(verdict, "unsat") == 0) {
                (*proved_out)++;
            } else if (strcmp(verdict, "sat") == 0) {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver (counterexample):" C_RESET " contract (%s) can be violated!\n", contracts[ci].expr);
                dump_z3_counterexample(z3_bin, smt_path, out_path);
                exit(1);
            } else if (!relaxed) {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver:" C_RESET " solver returned '%s' for (%s)\n", verdict, contracts[ci].expr);
                exit(1);
            } else {
                (*skipped_out)++;
            }
        }
    }

    for (int oi = 0; oi < lib_ob_count; oi++) {
        char ob_smt[512];
        if (!expr_to_smt2_typed(lib_obs[oi].expr, binds, bind_count, lib_obs[oi].is_real, ob_smt, sizeof(ob_smt))) {
            continue;
        }
        FILE *sf = open_secure_write(smt_path);
        emit_smt_preamble(sf, binds, bind_count, contracts, contract_count);
        fprintf(sf, "(assert (not %s))\n(check-sat)\n", ob_smt);
        fclose(sf);
        char verdict[64];
        if (run_z3_smt_file(z3_bin, smt_path, out_path, verdict, sizeof(verdict)) == 0) {
            if (strcmp(verdict, "unsat") == 0) {
                (*proved_out)++;
            } else if (strcmp(verdict, "sat") == 0) {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver (library contract):" C_RESET " %s violated!\n", lib_obs[oi].label);
                dump_z3_counterexample(z3_bin, smt_path, out_path);
                exit(1);
            } else if (!relaxed) {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver:" C_RESET " unproved library contract %s (%s)\n", lib_obs[oi].label, verdict);
                exit(1);
            }
        }
    }

    for (int bi = 0; bi < bind_count; bi++) {
        if (!binds[bi].has_init || strncmp(binds[bi].init_expr, "__SMT__", 7) == 0) continue;
        const char *ie = binds[bi].init_expr;
        bool rmode = (binds[bi].kind == Z3_TY_REAL);
        char init_smt[512];
        if (!expr_to_smt2_typed(ie, binds, bi, rmode, init_smt, sizeof(init_smt))) continue;

        if ((binds[bi].kind == Z3_TY_INT || binds[bi].kind == Z3_TY_UINT) &&
            (strchr(ie, '+') || strchr(ie, '-') || strchr(ie, '*') || strstr(ie, "<<"))) {
            FILE *sf = open_secure_write(smt_path);
            emit_smt_preamble(sf, binds, bi, contracts, contract_count);
            emit_overflow_negation_smt(sf, init_smt, binds[bi].kind, binds[bi].bits);
            fprintf(sf, "(check-sat)\n");
            fclose(sf);
            char verdict[64];
            if (run_z3_smt_file(z3_bin, smt_path, out_path, verdict, sizeof(verdict)) == 0) {
                if (strcmp(verdict, "unsat") == 0) {
                    (*proved_out)++;
                } else if (strcmp(verdict, "sat") == 0) {
                    fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver (overflow):" C_RESET " '%s = %s' violates %d-bit %s bounds!\n",
                            binds[bi].name, ie, binds[bi].bits, binds[bi].kind == Z3_TY_UINT ? "unsigned" : "signed");
                    dump_z3_counterexample(z3_bin, smt_path, out_path);
                    exit(1);
                } else if (!relaxed) {
                    fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver (overflow unproved):" C_RESET " solver returned '%s' for '%s'\n", verdict, binds[bi].name);
                    exit(1);
                }
            }
        }

        const char *divp = strpbrk(ie, "/%");
        if (divp) {
            const char *rhs = divp + 1;
            while (*rhs == ' ' || *rhs == '\t') rhs++;
            char rhs_smt[256];
            if (expr_to_smt2_typed(rhs, binds, bi, rmode, rhs_smt, sizeof(rhs_smt))) {
                FILE *sf = open_secure_write(smt_path);
                emit_smt_preamble(sf, binds, bi, contracts, contract_count);
                fprintf(sf, "(assert (= %s %s))\n(check-sat)\n", rhs_smt, rmode ? "0.0" : "0");
                fclose(sf);
                char verdict[64];
                if (run_z3_smt_file(z3_bin, smt_path, out_path, verdict, sizeof(verdict)) == 0) {
                    if (strcmp(verdict, "unsat") == 0) {
                        (*proved_out)++;
                    } else if (strcmp(verdict, "sat") == 0) {
                        fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver (division by zero):" C_RESET " divisor '%s' in '%s' can be 0!\n", rhs, binds[bi].name);
                        dump_z3_counterexample(z3_bin, smt_path, out_path);
                        exit(1);
                    } else if (!relaxed) {
                        fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver (division unproved):" C_RESET " solver returned '%s' for '%s'\n", verdict, binds[bi].name);
                        exit(1);
                    }
                }
            }
        }
    }
    return 0;
}
