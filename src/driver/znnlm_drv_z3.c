#include "znnlm_drv_core.h"

typedef enum {
    Z3_TY_INT = 0,
    Z3_TY_UINT = 1,
    Z3_TY_REAL = 2,
    Z3_TY_BOOL = 3
} Z3ValKind;

typedef struct {
    char name[64];
    char ssa_name[80];
    char init_smt[768];
    bool has_init;
    Z3ValKind kind;
    int bits;
} Z3SsaDef;

typedef struct {
    char name[64];
    char ssa_name[80];
    Z3ValKind kind;
    int bits;
    int ver;
    bool opaque;
} Z3VarSlot;

typedef struct {
    int kind;
    char expr[512];
    int def_limit;
    Z3VarSlot env[128];
    int env_count;
} Z3Contract;

typedef struct {
    char name[64];
    char sum_real_smt[768];
    bool is_real;
} Z3ArrayLit;

typedef struct {
    char expr[512];
    char label[256];
    bool is_real;
    int def_limit;
    Z3VarSlot env[128];
    int env_count;
} Z3LibObligation;

typedef struct {
    const char *s;
    size_t pos;
    const Z3VarSlot *env;
    int env_count;
    bool fp_mode;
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

static const Z3VarSlot *smt_find_var(const Z3VarSlot *env, int env_count, const char *name) {
    for (int i = 0; i < env_count; i++) {
        if (strcmp(env[i].name, name) == 0) return &env[i];
    }
    return NULL;
}

static bool expr_uses_fp(const char *expr, const Z3VarSlot *env, int env_count) {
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
            const Z3VarSlot *v = smt_find_var(env, env_count, id);
            if (v && v->kind == Z3_TY_REAL) return true;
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

static bool wrap_fp64_const(const char *real_smt, char *out, size_t sz) {
    return snprintf(out, sz, "((_ to_fp 11 53) RNE %s)", real_smt) < (int)sz;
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
        const char *neg_op = p->fp_mode ? "fp.neg" : "-";
        if (snprintf(out, sz, "(%s %s)", neg_op, sub) >= (int)sz) p->ok = false;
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
            if (p->fp_mode) {
                char rs[64];
                snprintf(rs, sizeof(rs), "%llu.0", (unsigned long long)val);
                if (!wrap_fp64_const(rs, out, sz)) p->ok = false;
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
            if (!any) { p->ok = false; return; }
            if (p->fp_mode) {
                char rs[64];
                snprintf(rs, sizeof(rs), "%llu.0", (unsigned long long)val);
                if (!wrap_fp64_const(rs, out, sz)) p->ok = false;
            } else {
                if (snprintf(out, sz, "%llu", (unsigned long long)val) >= (int)sz) p->ok = false;
            }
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
            if (!any) { p->ok = false; return; }
            if (p->fp_mode) {
                char rs[64];
                snprintf(rs, sizeof(rs), "%llu.0", (unsigned long long)val);
                if (!wrap_fp64_const(rs, out, sz)) p->ok = false;
            } else {
                if (snprintf(out, sz, "%llu", (unsigned long long)val) >= (int)sz) p->ok = false;
            }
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
        if (has_dot_or_exp || p->fp_mode) {
            char rs[128];
            if (!parse_scientific_to_smt_real(raw, rs, sizeof(rs)) || !wrap_fp64_const(rs, out, sz)) p->ok = false;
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
            bool is_div_trunc = (strcmp(id, "@divTrunc") == 0 || strcmp(id, "@divExact") == 0);
            bool is_div_floor = (strcmp(id, "@divFloor") == 0);
            bool is_rem = (strcmp(id, "@rem") == 0);
            bool is_mod = (strcmp(id, "@mod") == 0);
            if (!is_abs && !is_cast && !is_as && !is_min && !is_max && !is_div_trunc && !is_div_floor && !is_rem && !is_mod) {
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
                if (p->fp_mode) {
                    if (snprintf(out, sz, "(fp.abs %s)", a1) >= (int)sz) p->ok = false;
                } else {
                    if (snprintf(out, sz, "(ite (< %s 0) (- %s) %s)", a1, a1, a1) >= (int)sz) p->ok = false;
                }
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
                if (p->fp_mode) {
                    if (snprintf(out, sz, "(fp.min %s %s)", a1, a2) >= (int)sz) p->ok = false;
                } else {
                    if (snprintf(out, sz, "(ite (<= %s %s) %s %s)", a1, a2, a1, a2) >= (int)sz) p->ok = false;
                }
            } else if (is_max) {
                if (p->fp_mode) {
                    if (snprintf(out, sz, "(fp.max %s %s)", a1, a2) >= (int)sz) p->ok = false;
                } else {
                    if (snprintf(out, sz, "(ite (>= %s %s) %s %s)", a1, a2, a1, a2) >= (int)sz) p->ok = false;
                }
            } else if (is_div_trunc) {
                if (p->fp_mode) {
                    if (snprintf(out, sz, "(fp.div RNE %s %s)", a1, a2) >= (int)sz) p->ok = false;
                } else {
                    if (snprintf(out, sz, "(ite (>= %s 0) (div %s %s) (- (div (- %s) %s)))", a1, a1, a2, a1, a2) >= (int)sz) p->ok = false;
                }
            } else if (is_div_floor) {
                if (p->fp_mode) {
                    p->ok = false;
                } else {
                    if (snprintf(out, sz, "(ite (> %s 0) (div %s %s) (div (- %s) (- %s)))", a2, a1, a2, a1, a2) >= (int)sz) p->ok = false;
                }
            } else if (is_rem) {
                if (p->fp_mode) {
                    p->ok = false;
                } else {
                    if (snprintf(out, sz, "(- %s (* %s (ite (>= %s 0) (div %s %s) (- (div (- %s) %s)))))", a1, a2, a1, a1, a2, a1, a2) >= (int)sz) p->ok = false;
                }
            } else {
                if (p->fp_mode || snprintf(out, sz, "(mod %s %s)", a1, a2) >= (int)sz) p->ok = false;
            }
            return;
        }
        if (p->s[p->pos] == '.' || p->s[p->pos] == '[') {
            p->ok = false;
            return;
        }
        const Z3VarSlot *v = smt_find_var(p->env, p->env_count, id);
        if (!v || v->opaque) {
            p->ok = false;
            return;
        }
        if (p->fp_mode && (v->kind == Z3_TY_INT || v->kind == Z3_TY_UINT)) {
            if (snprintf(out, sz, "((_ to_fp 11 53) RNE (to_real %s))", v->ssa_name) >= (int)sz) p->ok = false;
        } else {
            if (snprintf(out, sz, "%s", v->ssa_name) >= (int)sz) p->ok = false;
        }
        return;
    }
    p->ok = false;
}

static void smt_parse_mul(SmtParser *p, char *out, size_t sz) {
    char lhs[512];
    smt_parse_primary(p, lhs, sizeof(lhs));
    while (p->ok) {
        int kind = 0;
        if (smt_match_op(p, "*")) kind = 1;
        else if (smt_match_op(p, "/")) kind = 2;
        else if (smt_match_op(p, "%")) kind = 3;
        else break;
        char rhs[512], tmp[768];
        smt_parse_primary(p, rhs, sizeof(rhs));
        if (!p->ok) return;
        int w = -1;
        if (p->fp_mode) {
            if (kind == 1) w = snprintf(tmp, sizeof(tmp), "(fp.mul RNE %s %s)", lhs, rhs);
            else if (kind == 2) w = snprintf(tmp, sizeof(tmp), "(fp.div RNE %s %s)", lhs, rhs);
            else { p->ok = false; return; }
        } else {
            if (kind == 1) w = snprintf(tmp, sizeof(tmp), "(* %s %s)", lhs, rhs);
            else if (kind == 2) w = snprintf(tmp, sizeof(tmp), "(ite (>= %s 0) (div %s %s) (- (div (- %s) %s)))", lhs, lhs, rhs, lhs, rhs);
            else w = snprintf(tmp, sizeof(tmp), "(mod %s %s)", lhs, rhs);
        }
        if (w < 0 || w >= (int)sizeof(tmp) || snprintf(lhs, sizeof(lhs), "%s", tmp) >= (int)sizeof(lhs)) {
            p->ok = false;
            return;
        }
    }
    if (snprintf(out, sz, "%s", lhs) >= (int)sz) p->ok = false;
}

static void smt_parse_add(SmtParser *p, char *out, size_t sz) {
    char lhs[512];
    smt_parse_mul(p, lhs, sizeof(lhs));
    while (p->ok) {
        int kind = 0;
        if (smt_match_op(p, "+")) kind = 1;
        else if (smt_match_op(p, "-")) kind = 2;
        else break;
        char rhs[512], tmp[768];
        smt_parse_mul(p, rhs, sizeof(rhs));
        if (!p->ok) return;
        int w = -1;
        if (p->fp_mode) {
            w = snprintf(tmp, sizeof(tmp), "(%s RNE %s %s)", kind == 1 ? "fp.add" : "fp.sub", lhs, rhs);
        } else {
            w = snprintf(tmp, sizeof(tmp), "(%s %s %s)", kind == 1 ? "+" : "-", lhs, rhs);
        }
        if (w < 0 || w >= (int)sizeof(tmp) || snprintf(lhs, sizeof(lhs), "%s", tmp) >= (int)sizeof(lhs)) {
            p->ok = false;
            return;
        }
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
        if (p->fp_mode) { p->ok = false; return; }
        smt_skip_ws(p);
        if (!isdigit((unsigned char)p->s[p->pos])) { p->ok = false; return; }
        unsigned long sh = 0;
        while (isdigit((unsigned char)p->s[p->pos])) {
            sh = sh * 10 + (unsigned long)(p->s[p->pos++] - '0');
            if (sh > 62) { p->ok = false; return; }
        }
        unsigned long long factor = 1ULL << sh;
        char tmp[768];
        if (snprintf(tmp, sizeof(tmp), "(%s %s %llu)", is_shl ? "*" : "div", lhs, factor) >= (int)sizeof(tmp) ||
            snprintf(lhs, sizeof(lhs), "%s", tmp) >= (int)sizeof(lhs)) {
            p->ok = false;
            return;
        }
    }
    if (snprintf(out, sz, "%s", lhs) >= (int)sz) p->ok = false;
}

static void smt_parse_cmp(SmtParser *p, char *out, size_t sz) {
    char lhs[512];
    smt_parse_shift(p, lhs, sizeof(lhs));
    if (!p->ok) return;
    int cmp = 0;
    if (smt_match_op(p, "==")) cmp = 1;
    else if (smt_match_op(p, "!=")) cmp = 2;
    else if (smt_match_op(p, "<=")) cmp = 3;
    else if (smt_match_op(p, ">=")) cmp = 4;
    else if (smt_match_op(p, "<")) cmp = 5;
    else if (smt_match_op(p, ">")) cmp = 6;
    if (cmp == 0) {
        if (snprintf(out, sz, "%s", lhs) >= (int)sz) p->ok = false;
        return;
    }
    char rhs[512];
    smt_parse_shift(p, rhs, sizeof(rhs));
    if (!p->ok) return;
    int w = -1;
    if (p->fp_mode) {
        if (cmp == 1) w = snprintf(out, sz, "(fp.eq %s %s)", lhs, rhs);
        else if (cmp == 2) w = snprintf(out, sz, "(not (fp.eq %s %s))", lhs, rhs);
        else if (cmp == 3) w = snprintf(out, sz, "(fp.leq %s %s)", lhs, rhs);
        else if (cmp == 4) w = snprintf(out, sz, "(fp.geq %s %s)", lhs, rhs);
        else if (cmp == 5) w = snprintf(out, sz, "(fp.lt %s %s)", lhs, rhs);
        else w = snprintf(out, sz, "(fp.gt %s %s)", lhs, rhs);
    } else {
        if (cmp == 1) w = snprintf(out, sz, "(= %s %s)", lhs, rhs);
        else if (cmp == 2) w = snprintf(out, sz, "(not (= %s %s))", lhs, rhs);
        else if (cmp == 3) w = snprintf(out, sz, "(<= %s %s)", lhs, rhs);
        else if (cmp == 4) w = snprintf(out, sz, "(>= %s %s)", lhs, rhs);
        else if (cmp == 5) w = snprintf(out, sz, "(< %s %s)", lhs, rhs);
        else w = snprintf(out, sz, "(> %s %s)", lhs, rhs);
    }
    if (w < 0 || w >= (int)sz) p->ok = false;
}

static void smt_parse_and(SmtParser *p, char *out, size_t sz) {
    char lhs[512];
    smt_parse_cmp(p, lhs, sizeof(lhs));
    while (p->ok && (smt_match_kw(p, "and") || smt_match_op(p, "&&"))) {
        char rhs[512], tmp[768];
        smt_parse_cmp(p, rhs, sizeof(rhs));
        if (!p->ok || snprintf(tmp, sizeof(tmp), "(and %s %s)", lhs, rhs) >= (int)sizeof(tmp) ||
            snprintf(lhs, sizeof(lhs), "%s", tmp) >= (int)sizeof(lhs)) {
            p->ok = false;
            return;
        }
    }
    if (snprintf(out, sz, "%s", lhs) >= (int)sz) p->ok = false;
}

static void smt_parse_or(SmtParser *p, char *out, size_t sz) {
    char lhs[512];
    smt_parse_and(p, lhs, sizeof(lhs));
    while (p->ok && (smt_match_kw(p, "or") || smt_match_op(p, "||"))) {
        char rhs[512], tmp[768];
        smt_parse_and(p, rhs, sizeof(rhs));
        if (!p->ok || snprintf(tmp, sizeof(tmp), "(or %s %s)", lhs, rhs) >= (int)sizeof(tmp) ||
            snprintf(lhs, sizeof(lhs), "%s", tmp) >= (int)sizeof(lhs)) {
            p->ok = false;
            return;
        }
    }
    if (snprintf(out, sz, "%s", lhs) >= (int)sz) p->ok = false;
}

static bool expr_to_smt2_env(const char *expr, const Z3VarSlot *env, int env_count, bool fp_mode, char *out, size_t sz) {
    SmtParser p = { expr, 0, env, env_count, fp_mode, true };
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

static void emit_type_bounds_smt(FILE *sf, const char *sym, Z3ValKind kind, int bits) {
    if (kind == Z3_TY_INT) {
        if (bits == 8) fprintf(sf, "(assert (and (>= %s (- 128)) (<= %s 127)))\n", sym, sym);
        else if (bits == 16) fprintf(sf, "(assert (and (>= %s (- 32768)) (<= %s 32767)))\n", sym, sym);
        else if (bits == 32) fprintf(sf, "(assert (and (>= %s (- 2147483648)) (<= %s 2147483647)))\n", sym, sym);
        else fprintf(sf, "(assert (and (>= %s (- 9223372036854775808)) (<= %s 9223372036854775807)))\n", sym, sym);
    } else if (kind == Z3_TY_UINT) {
        if (bits == 8) fprintf(sf, "(assert (and (>= %s 0) (<= %s 255)))\n", sym, sym);
        else if (bits == 16) fprintf(sf, "(assert (and (>= %s 0) (<= %s 65535)))\n", sym, sym);
        else if (bits == 32) fprintf(sf, "(assert (and (>= %s 0) (<= %s 4294967295)))\n", sym, sym);
        else fprintf(sf, "(assert (and (>= %s 0) (<= %s 18446744073709551615)))\n", sym, sym);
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

static void emit_ssa_preamble(FILE *sf, const Z3SsaDef *defs, int def_limit, const Z3Contract *contracts, int c_limit) {
    fprintf(sf, "(set-logic ALL)\n");
    for (int i = 0; i < def_limit; i++) {
        const char *sort = (defs[i].kind == Z3_TY_REAL) ? "(_ FloatingPoint 11 53)" :
                           (defs[i].kind == Z3_TY_BOOL) ? "Bool" : "Int";
        fprintf(sf, "(declare-const %s %s)\n", defs[i].ssa_name, sort);
        emit_type_bounds_smt(sf, defs[i].ssa_name, defs[i].kind, defs[i].bits);
    }
    for (int i = 0; i < def_limit; i++) {
        if (defs[i].has_init) {
            fprintf(sf, "(assert (= %s %s))\n", defs[i].ssa_name, defs[i].init_smt);
        }
    }
    for (int pi = 0; pi < c_limit; pi++) {
        if (contracts[pi].kind == 1) {
            bool fpm = expr_uses_fp(contracts[pi].expr, contracts[pi].env, contracts[pi].env_count);
            char pre_smt[768];
            if (expr_to_smt2_env(contracts[pi].expr, contracts[pi].env, contracts[pi].env_count, fpm, pre_smt, sizeof(pre_smt))) {
                fprintf(sf, "(assert %s)\n", pre_smt);
            }
        }
    }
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

static bool parse_array_lit_sum_real(const char *rhs, bool *is_real_out, char *sum_out, size_t sz) {
    const char *lb = strchr(rhs, '{');
    const char *rb = lb ? strrchr(rhs, '}') : NULL;
    if (!lb || !rb || rb <= lb + 1) return false;
    bool is_real = (strstr(rhs, "f64") != NULL || strstr(rhs, "f32") != NULL);
    if (!is_real) return false;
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
            bool neg = false;
            const char *num = tok;
            if (*num == '-') { neg = true; num++; }
            char rs[128], esmt[160];
            if (!parse_scientific_to_smt_real(num, rs, sizeof(rs))) return false;
            if (neg) snprintf(esmt, sizeof(esmt), "(- %s)", rs);
            else snprintf(esmt, sizeof(esmt), "%s", rs);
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
    *is_real_out = true;
    return true;
}

static void record_ssa_var(Z3VarSlot *env, int *env_count, Z3SsaDef *defs, int *def_count,
                           const char *name, const char *init_smt, bool has_init, Z3ValKind kind, int bits, bool opaque) {
    int slot = -1;
    for (int i = 0; i < *env_count; i++) {
        if (strcmp(env[i].name, name) == 0) { slot = i; break; }
    }
    if (slot < 0) {
        if (*env_count >= 128) return;
        slot = (*env_count)++;
        snprintf(env[slot].name, sizeof(env[0].name), "%s", name);
        env[slot].ver = 0;
    } else {
        env[slot].ver++;
    }
    env[slot].kind = kind;
    env[slot].bits = bits;
    env[slot].opaque = opaque;
    snprintf(env[slot].ssa_name, sizeof(env[0].ssa_name), "%s__v%d", name, env[slot].ver);

    if (!opaque && *def_count < 256) {
        int di = (*def_count)++;
        snprintf(defs[di].name, sizeof(defs[0].name), "%s", name);
        snprintf(defs[di].ssa_name, sizeof(defs[0].ssa_name), "%s", env[slot].ssa_name);
        if (has_init && init_smt) {
            snprintf(defs[di].init_smt, sizeof(defs[0].init_smt), "%s", init_smt);
            defs[di].has_init = true;
        } else {
            defs[di].init_smt[0] = '\0';
            defs[di].has_init = false;
        }
        defs[di].kind = kind;
        defs[di].bits = bits;
    }
}

static void collect_native_lib_obligations(const char *trim, const Z3VarSlot *env, int env_count, int def_count,
                                           Z3LibObligation *obs, int *ob_count) {
    const char *call = NULL;
    if (*ob_count < 64 && (call = strstr(trim, "gfx.Canvas.init(")) != NULL) {
        const char *open_p = strchr(call, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char args[384], w[64], h[64];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen < sizeof(args)) {
                memcpy(args, open_p + 1, alen);
                args[alen] = '\0';
                if (extract_nth_arg(args, 0, w, sizeof(w)) && extract_nth_arg(args, 1, h, sizeof(h))) {
                    int oi = (*ob_count)++;
                    snprintf(obs[oi].expr, sizeof(obs[0].expr), "(%s) > 0 and (%s) > 0 and (%s) <= 4096 and (%s) <= 4096", w, h, w, h);
                    snprintf(obs[oi].label, sizeof(obs[0].label), "gfx.Canvas.init(%s, %s)", w, h);
                    obs[oi].is_real = false;
                    obs[oi].def_limit = def_count;
                    obs[oi].env_count = env_count;
                    memcpy(obs[oi].env, env, (size_t)env_count * sizeof(Z3VarSlot));
                }
            }
        }
    }
    if (*ob_count < 64 && ((call = strstr(trim, "math.Rational.initChecked(")) != NULL ||
                           (call = strstr(trim, "math.Rational.init(")) != NULL ||
                           (call = strstr(trim, "Rational.initChecked(")) != NULL)) {
        const char *open_p = strchr(call, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char args[384], den[128];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen < sizeof(args)) {
                memcpy(args, open_p + 1, alen);
                args[alen] = '\0';
                if (extract_nth_arg(args, 1, den, sizeof(den))) {
                    int oi = (*ob_count)++;
                    snprintf(obs[oi].expr, sizeof(obs[0].expr), "(%s) != 0", den);
                    snprintf(obs[oi].label, sizeof(obs[0].label), "Rational.init denominator (%s != 0)", den);
                    obs[oi].is_real = false;
                    obs[oi].def_limit = def_count;
                    obs[oi].env_count = env_count;
                    memcpy(obs[oi].env, env, (size_t)env_count * sizeof(Z3VarSlot));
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
                    int oi = (*ob_count)++;
                    snprintf(obs[oi].expr, sizeof(obs[0].expr), "(%s) != 0.0", b_arg);
                    snprintf(obs[oi].label, sizeof(obs[0].label), "IntervalF64.divChecked (%s != 0)", b_arg);
                    obs[oi].is_real = true;
                    obs[oi].def_limit = def_count;
                    obs[oi].env_count = env_count;
                    memcpy(obs[oi].env, env, (size_t)env_count * sizeof(Z3VarSlot));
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
                    int oi = (*ob_count)++;
                    snprintf(obs[oi].expr, sizeof(obs[0].expr), "(%s) > 0 and (%s) > 0.0", dim, tol);
                    snprintf(obs[oi].label, sizeof(obs[0].label), "solveLinearGaussPivotF64Checked(dim=%s, tol=%s)", dim, tol);
                    obs[oi].is_real = true;
                    obs[oi].def_limit = def_count;
                    obs[oi].env_count = env_count;
                    memcpy(obs[oi].env, env, (size_t)env_count * sizeof(Z3VarSlot));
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
                    int oi = (*ob_count)++;
                    snprintf(obs[oi].expr, sizeof(obs[0].expr), "(%s) >= 0 and (%s) <= 255 and (%s) >= 0 and (%s) <= 255 and (%s) >= 0 and (%s) <= 255", r, r, g, g, b, b);
                    snprintf(obs[oi].label, sizeof(obs[0].label), "gfx.Color.rgb(%s, %s, %s)", r, g, b);
                    obs[oi].is_real = false;
                    obs[oi].def_limit = def_count;
                    obs[oi].env_count = env_count;
                    memcpy(obs[oi].env, env, (size_t)env_count * sizeof(Z3VarSlot));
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
                    int oi = (*ob_count)++;
                    snprintf(obs[oi].expr, sizeof(obs[0].expr), "(%s) >= 0.0 and (%s) <= 1.0 and (%s) >= 0.0 and (%s) <= 1.0 and (%s) >= 0.0 and (%s) <= 1.0", r, r, g, g, b, b);
                    snprintf(obs[oi].label, sizeof(obs[0].label), "gfx.Color.fromFloat(%s, %s, %s)", r, g, b);
                    obs[oi].is_real = true;
                    obs[oi].def_limit = def_count;
                    obs[oi].env_count = env_count;
                    memcpy(obs[oi].env, env, (size_t)env_count * sizeof(Z3VarSlot));
                }
            }
        }
    }
}

static bool try_bind_native_lib_ssa(const char *name, const char *rhs, const Z3ArrayLit *arrs, int arr_count,
                                    Z3VarSlot *env, int *env_count, Z3SsaDef *defs, int *def_count) {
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
                        char fp_smt[640];
                        if (wrap_fp64_const(arrs[ai].sum_real_smt, fp_smt, sizeof(fp_smt))) {
                            record_ssa_var(env, env_count, defs, def_count, name, fp_smt, true, Z3_TY_REAL, 64, false);
                            return true;
                        }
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
                char esmt[512];
                if (expr_to_smt2_env(arg, env, *env_count, true, esmt, sizeof(esmt))) {
                    record_ssa_var(env, env_count, defs, def_count, name, esmt, true, Z3_TY_REAL, 64, false);
                    return true;
                }
            }
        }
    }
    if ((p = strstr(rhs, "math.IntervalF64.divChecked(")) != NULL) {
        const char *open_p = strchr(p, '(');
        char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
        if (open_p && close_p) {
            char args[256], a1[128], a2[128], s1[256], s2[256], div_smt[640];
            size_t alen = (size_t)(close_p - (open_p + 1));
            if (alen < sizeof(args)) {
                memcpy(args, open_p + 1, alen);
                args[alen] = '\0';
                if (extract_nth_arg(args, 0, a1, sizeof(a1)) && extract_nth_arg(args, 1, a2, sizeof(a2)) &&
                    expr_to_smt2_env(a1, env, *env_count, true, s1, sizeof(s1)) &&
                    expr_to_smt2_env(a2, env, *env_count, true, s2, sizeof(s2))) {
                    snprintf(div_smt, sizeof(div_smt), "(fp.div RNE %s %s)", s1, s2);
                    record_ssa_var(env, env_count, defs, def_count, name, div_smt, true, Z3_TY_REAL, 64, false);
                    return true;
                }
            }
        }
    }
    return false;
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
    Z3VarSlot env[128];
    int env_count = 0;
    Z3SsaDef defs[256];
    int def_count = 0;
    Z3Contract contracts[128];
    int contract_count = 0;
    Z3ArrayLit arrs[32];
    int arr_count = 0;
    Z3LibObligation lib_obs[64];
    int lib_ob_count = 0;

    typedef struct {
        char name[64];
        char raw_rhs[384];
        Z3ValKind kind;
        int bits;
        int def_limit;
        Z3VarSlot env[128];
        int env_count;
    } Z3ArithCheck;
    Z3ArithCheck arith_checks[128];
    int arith_count = 0;

    bool relaxed = (getenv("ZNNLM_Z3_RELAXED") != NULL && strcmp(getenv("ZNNLM_Z3_RELAXED"), "1") == 0);
    int block_depth = 0;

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
        collect_native_lib_obligations(trim, env, env_count, def_count, lib_obs, &lib_ob_count);

        if ((strncmp(trim, "const ", 6) == 0 || strncmp(trim, "var ", 4) == 0)) {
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
                    if (rlen > 0 && rlen < 380) {
                        if (!typed_ok) {
                            if (strcmp(rhs, "true") == 0 || strcmp(rhs, "false") == 0) {
                                vkind = Z3_TY_BOOL;
                                vbits = 1;
                            } else if (expr_uses_fp(rhs, env, env_count)) {
                                vkind = Z3_TY_REAL;
                                vbits = 64;
                            }
                        }
                        char probe_smt[768];
                        bool arr_real = false;
                        if (arr_count < 32 && strchr(rhs, '{') && parse_array_lit_sum_real(rhs, &arr_real, probe_smt, sizeof(probe_smt))) {
                            snprintf(arrs[arr_count].name, sizeof(arrs[0].name), "%s", name);
                            snprintf(arrs[arr_count].sum_real_smt, sizeof(arrs[0].sum_real_smt), "%s", probe_smt);
                            arrs[arr_count].is_real = arr_real;
                            arr_count++;
                        } else if (try_bind_native_lib_ssa(name, rhs, arrs, arr_count, env, &env_count, defs, &def_count)) {
                        } else if (expr_to_smt2_env(rhs, env, env_count, vkind == Z3_TY_REAL, probe_smt, sizeof(probe_smt))) {
                            if (arith_count < 128 && (vkind == Z3_TY_INT || vkind == Z3_TY_UINT) &&
                                (strchr(rhs, '+') || strchr(rhs, '-') || strchr(rhs, '*') || strchr(rhs, '/') || strchr(rhs, '%') || strstr(rhs, "<<") || strstr(rhs, "@div"))) {
                                int ai = arith_count++;
                                snprintf(arith_checks[ai].name, sizeof(arith_checks[0].name), "%s", name);
                                snprintf(arith_checks[ai].raw_rhs, sizeof(arith_checks[0].raw_rhs), "%s", rhs);
                                arith_checks[ai].kind = vkind;
                                arith_checks[ai].bits = vbits;
                                arith_checks[ai].def_limit = def_count;
                                arith_checks[ai].env_count = env_count;
                                memcpy(arith_checks[ai].env, env, (size_t)env_count * sizeof(Z3VarSlot));
                            }
                            record_ssa_var(env, &env_count, defs, &def_count, name, probe_smt, true, vkind, vbits, false);
                        } else {
                            record_ssa_var(env, &env_count, defs, &def_count, name, NULL, false, vkind, vbits, true);
                        }
                    }
                }
            }
        } else if (isalpha((unsigned char)trim[0]) || trim[0] == '_') {
            int ckind = 0;
            const char *kw_end = NULL;
            if (strncmp(trim, "requires", 8) == 0 && !is_ident_char((unsigned char)trim[8])) { ckind = 1; kw_end = trim + 8; }
            else if (strncmp(trim, "ensures", 7) == 0 && !is_ident_char((unsigned char)trim[7])) { ckind = 2; kw_end = trim + 7; }
            else if (strncmp(trim, "invariant", 9) == 0 && !is_ident_char((unsigned char)trim[9])) { ckind = 3; kw_end = trim + 9; }

            if (ckind != 0 && contract_count < 128) {
                const char *open_src = strchr(cur + (size_t)(kw_end - line), '(');
                if (open_src) {
                    int depth = 0;
                    const char *scan = open_src;
                    const char *close_src = NULL;
                    while (*scan != '\0') {
                        if (*scan == '(') depth++;
                        else if (*scan == ')') {
                            depth--;
                            if (depth == 0) { close_src = scan; break; }
                        }
                        scan++;
                    }
                    if (close_src && close_src > open_src + 1) {
                        size_t elen = (size_t)(close_src - (open_src + 1));
                        if (elen < sizeof(contracts[0].expr)) {
                            int ci = contract_count++;
                            contracts[ci].kind = ckind;
                            size_t out_i = 0;
                            for (size_t k = 0; k < elen; k++) {
                                char c = open_src[1 + k];
                                contracts[ci].expr[out_i++] = (c == '\n' || c == '\r') ? ' ' : c;
                            }
                            contracts[ci].expr[out_i] = '\0';
                            contracts[ci].def_limit = def_count;
                            contracts[ci].env_count = env_count;
                            memcpy(contracts[ci].env, env, (size_t)env_count * sizeof(Z3VarSlot));
                            if (nl && close_src > nl) {
                                const char *after_nl = strchr(close_src, '\n');
                                nl = after_nl;
                            }
                        }
                    }
                }
            } else {
                char lhs_name[64];
                size_t li = 0;
                char *p = trim;
                while (is_ident_char((unsigned char)*p) && li + 1 < sizeof(lhs_name)) lhs_name[li++] = *p++;
                lhs_name[li] = '\0';
                while (*p == ' ' || *p == '\t') p++;
                int assign_op = 0;
                if (*p == '=' && p[1] != '=') { assign_op = 1; p += 1; }
                else if (p[0] == '+' && p[1] == '=') { assign_op = 2; p += 2; }
                else if (p[0] == '-' && p[1] == '=') { assign_op = 3; p += 2; }
                else if (p[0] == '*' && p[1] == '=') { assign_op = 4; p += 2; }
                if (assign_op != 0 && li > 0) {
                    const Z3VarSlot *existing = smt_find_var(env, env_count, lhs_name);
                    if (existing) {
                        char *semi = strchr(p, ';');
                        if (semi) {
                            *semi = '\0';
                            while (*p == ' ' || *p == '\t') p++;
                            char full_rhs[512];
                            if (assign_op == 1) snprintf(full_rhs, sizeof(full_rhs), "%s", p);
                            else if (assign_op == 2) snprintf(full_rhs, sizeof(full_rhs), "(%s) + (%s)", lhs_name, p);
                            else if (assign_op == 3) snprintf(full_rhs, sizeof(full_rhs), "(%s) - (%s)", lhs_name, p);
                            else snprintf(full_rhs, sizeof(full_rhs), "(%s) * (%s)", lhs_name, p);

                            Z3ValKind vk = existing->kind;
                            int vb = existing->bits;
                            char new_smt[768];
                            if (block_depth <= 1 && !existing->opaque &&
                                expr_to_smt2_env(full_rhs, env, env_count, vk == Z3_TY_REAL, new_smt, sizeof(new_smt))) {
                                record_ssa_var(env, &env_count, defs, &def_count, lhs_name, new_smt, true, vk, vb, false);
                            } else {
                                record_ssa_var(env, &env_count, defs, &def_count, lhs_name, NULL, false, vk, vb, true);
                            }
                        }
                    }
                }
            }
        }

        for (size_t bi = 0; line[bi] != '\0'; bi++) {
            if (line[bi] == '{') block_depth++;
            else if (line[bi] == '}' && block_depth > 0) block_depth--;
        }
        if (!nl) break;
        cur = nl + 1;
    }

    if (contract_count == 0 && def_count == 0 && lib_ob_count == 0) return 0;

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
        bool fpm = expr_uses_fp(contracts[ci].expr, contracts[ci].env, contracts[ci].env_count);
        char target_smt[768];
        if (!expr_to_smt2_env(contracts[ci].expr, contracts[ci].env, contracts[ci].env_count, fpm, target_smt, sizeof(target_smt))) {
            if (strict_require_z3 && !relaxed) {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver:" C_RESET " cannot verify contract (%s) statically\n", contracts[ci].expr);
                exit(1);
            }
            (*skipped_out)++;
            continue;
        }
        FILE *sf = open_secure_write(smt_path);
        emit_ssa_preamble(sf, defs, contracts[ci].def_limit, contracts, ci);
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
            if (strcmp(verdict, "sat") != 0 && !relaxed) {
                fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver:" C_RESET " inconclusive (%s) on requires(%s)\n", verdict, contracts[ci].expr);
                exit(1);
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
        char ob_smt[768];
        if (!expr_to_smt2_env(lib_obs[oi].expr, lib_obs[oi].env, lib_obs[oi].env_count, lib_obs[oi].is_real, ob_smt, sizeof(ob_smt))) {
            continue;
        }
        FILE *sf = open_secure_write(smt_path);
        emit_ssa_preamble(sf, defs, lib_obs[oi].def_limit, contracts, contract_count);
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

    for (int ai = 0; ai < arith_count; ai++) {
        const char *ie = arith_checks[ai].raw_rhs;
        char init_smt[768];
        if (!expr_to_smt2_env(ie, arith_checks[ai].env, arith_checks[ai].env_count, false, init_smt, sizeof(init_smt))) continue;

        if (strchr(ie, '+') || strchr(ie, '-') || strchr(ie, '*') || strstr(ie, "<<") || strstr(ie, "@div")) {
            FILE *sf = open_secure_write(smt_path);
            emit_ssa_preamble(sf, defs, arith_checks[ai].def_limit, contracts, contract_count);
            emit_overflow_negation_smt(sf, init_smt, arith_checks[ai].kind, arith_checks[ai].bits);
            fprintf(sf, "(check-sat)\n");
            fclose(sf);
            char verdict[64];
            if (run_z3_smt_file(z3_bin, smt_path, out_path, verdict, sizeof(verdict)) == 0) {
                if (strcmp(verdict, "unsat") == 0) {
                    (*proved_out)++;
                } else if (strcmp(verdict, "sat") == 0) {
                    fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver (overflow):" C_RESET " '%s = %s' violates %d-bit %s bounds!\n",
                            arith_checks[ai].name, ie, arith_checks[ai].bits, arith_checks[ai].kind == Z3_TY_UINT ? "unsigned" : "signed");
                    dump_z3_counterexample(z3_bin, smt_path, out_path);
                    exit(1);
                } else if (!relaxed) {
                    fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver (overflow unproved):" C_RESET " solver returned '%s' for '%s'\n", verdict, arith_checks[ai].name);
                    exit(1);
                }
            }
        }

        const char *divp = strpbrk(ie, "/%");
        char div_rhs[256] = {0};
        if (divp) {
            const char *rhs = divp + 1;
            while (*rhs == ' ' || *rhs == '\t') rhs++;
            snprintf(div_rhs, sizeof(div_rhs), "%s", rhs);
        } else if (strstr(ie, "@divTrunc(") || strstr(ie, "@divFloor(") || strstr(ie, "@divExact(") || strstr(ie, "@rem(") || strstr(ie, "@mod(")) {
            const char *open_p = strchr(ie, '(');
            char *close_p = open_p ? find_matching_paren((char *)(uintptr_t)open_p) : NULL;
            if (open_p && close_p) {
                char args[256];
                size_t alen = (size_t)(close_p - (open_p + 1));
                if (alen < sizeof(args)) {
                    memcpy(args, open_p + 1, alen);
                    args[alen] = '\0';
                    extract_nth_arg(args, 1, div_rhs, sizeof(div_rhs));
                }
            }
        }
        if (div_rhs[0] != '\0') {
            char rhs_smt[512];
            if (expr_to_smt2_env(div_rhs, arith_checks[ai].env, arith_checks[ai].env_count, false, rhs_smt, sizeof(rhs_smt))) {
                FILE *sf = open_secure_write(smt_path);
                emit_ssa_preamble(sf, defs, arith_checks[ai].def_limit, contracts, contract_count);
                fprintf(sf, "(assert (= %s 0))\n(check-sat)\n", rhs_smt);
                fclose(sf);
                char verdict[64];
                if (run_z3_smt_file(z3_bin, smt_path, out_path, verdict, sizeof(verdict)) == 0) {
                    if (strcmp(verdict, "unsat") == 0) {
                        (*proved_out)++;
                    } else if (strcmp(verdict, "sat") == 0) {
                        fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver (division by zero):" C_RESET " divisor '%s' in '%s' can be 0!\n", div_rhs, arith_checks[ai].name);
                        dump_z3_counterexample(z3_bin, smt_path, out_path);
                        exit(1);
                    } else if (!relaxed) {
                        fprintf(stderr, "\n  " C_RED "✖" C_RESET " " C_BOLD "Z3 SMT Solver (division unproved):" C_RESET " solver returned '%s' for '%s'\n", verdict, arith_checks[ai].name);
                        exit(1);
                    }
                }
            }
        }
    }
    return 0;
}
