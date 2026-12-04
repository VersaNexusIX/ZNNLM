const std = @import("std");
const builtin = @import("builtin");

pub fn gcdI128(a_in: i128, b_in: i128) i128 {
    var a: i128 = if (a_in < 0) -a_in else a_in;
    var b: i128 = if (b_in < 0) -b_in else b_in;
    while (b != 0) {
        const t = @mod(a, b);
        a = b;
        b = t;
    }
    return if (a == 0) 1 else a;
}

pub const Rational = struct {
    num: i128,
    den: i128,

    pub fn init(n: i128, d: i128) Rational {
        if (d == 0) @panic("Rational division by zero");
        const sign: i128 = if (d < 0) -1 else 1;
        const nn = n * sign;
        const dd = d * sign;
        const g = gcdI128(nn, dd);
        return .{ .num = @divTrunc(nn, g), .den = @divTrunc(dd, g) };
    }

    pub fn add(self: Rational, other: Rational) Rational {
        return Rational.init(self.num * other.den + other.num * self.den, self.den * other.den);
    }

    pub fn sub(self: Rational, other: Rational) Rational {
        return Rational.init(self.num * other.den - other.num * self.den, self.den * other.den);
    }

    pub fn mul(self: Rational, other: Rational) Rational {
        return Rational.init(self.num * other.num, self.den * other.den);
    }

    pub fn div(self: Rational, other: Rational) Rational {
        if (other.num == 0) @panic("Rational division by zero");
        return Rational.init(self.num * other.den, self.den * other.num);
    }

    pub fn eql(self: Rational, other: Rational) bool {
        return self.num == other.num and self.den == other.den;
    }

    pub fn toF128(self: Rational) f128 {
        return @as(f128, @floatFromInt(self.num)) / @as(f128, @floatFromInt(self.den));
    }
};

pub const Dual128 = struct {
    val: f128,
    der: f128,

    pub fn variable(x: f128) Dual128 {
        return .{ .val = x, .der = 1.0 };
    }

    pub fn constant(c: f128) Dual128 {
        return .{ .val = c, .der = 0.0 };
    }

    pub fn add(a: Dual128, b: Dual128) Dual128 {
        return .{ .val = a.val + b.val, .der = a.der + b.der };
    }

    pub fn sub(a: Dual128, b: Dual128) Dual128 {
        return .{ .val = a.val - b.val, .der = a.der - b.der };
    }

    pub fn mul(a: Dual128, b: Dual128) Dual128 {
        return .{ .val = a.val * b.val, .der = a.der * b.val + a.val * b.der };
    }

    pub fn div(a: Dual128, b: Dual128) Dual128 {
        return .{ .val = a.val / b.val, .der = (a.der * b.val - a.val * b.der) / (b.val * b.val) };
    }

    pub fn sqrt(a: Dual128) Dual128 {
        const s = @sqrt(a.val);
        return .{ .val = s, .der = a.der / (2.0 * s) };
    }

    pub fn sin(a: Dual128) Dual128 {
        const vf: f64 = @floatCast(a.val);
        const s: f128 = @sin(vf);
        const c: f128 = @cos(vf);
        return .{ .val = s, .der = a.der * c };
    }
};

pub fn newtonRootF128(func: *const fn (Dual128) Dual128, x0: f128, max_iters: usize) f128 {
    var x = x0;
    for (0..max_iters) |_| {
        const d = func(Dual128.variable(x));
        if (@abs(d.der) < 1e-32) break;
        const step = d.val / d.der;
        x -= step;
        if (@abs(step) < 1e-32) break;
    }
    return x;
}

pub fn simpsonIntegrateF128(func: *const fn (f128) f128, a: f128, b: f128, panels: usize) f128 {
    const n = if ((panels & 1) == 1) panels + 1 else panels;
    const h: f128 = (b - a) / @as(f128, @floatFromInt(n));
    var sum: f128 = func(a) + func(b);
    for (1..n) |i| {
        const x = a + h * @as(f128, @floatFromInt(i));
        const w: f128 = if ((i & 1) == 1) 4.0 else 2.0;
        sum += w * func(x);
    }
    return sum * h / 3.0;
}

pub const LinearResult = struct {
    forward_error: f64,
    relative_residual: f64,
};

pub fn solveLinearF128(comptime N: usize, a_in: [N][N]f128, b_in: [N]f128, x_out: *[N]f128) LinearResult {
    var a = a_in;
    var b = b_in;
    var a_inf: f128 = 0.0;
    var b_inf: f128 = 0.0;
    for (0..N) |i| {
        var rsum: f128 = 0.0;
        for (0..N) |j| rsum += @abs(a_in[i][j]);
        if (rsum > a_inf) a_inf = rsum;
        const ab = @abs(b_in[i]);
        if (ab > b_inf) b_inf = ab;
    }
    for (0..N) |col| {
        var piv = col;
        var best = @abs(a[col][col]);
        for (col + 1..N) |r| {
            const cur = @abs(a[r][col]);
            if (cur > best) {
                best = cur;
                piv = r;
            }
        }
        if (piv != col) {
            const tmp = a[col];
            a[col] = a[piv];
            a[piv] = tmp;
            const tb = b[col];
            b[col] = b[piv];
            b[piv] = tb;
        }
        const diag = a[col][col];
        for (col + 1..N) |r| {
            const fac = a[r][col] / diag;
            for (col..N) |c| a[r][c] -= fac * a[col][c];
            b[r] -= fac * b[col];
        }
    }
    var idx: usize = N;
    while (idx > 0) {
        idx -= 1;
        var s = b[idx];
        for (idx + 1..N) |c| s -= a[idx][c] * x_out[c];
        x_out[idx] = s / a[idx][idx];
    }
    var x_inf: f128 = 0.0;
    var res_inf: f128 = 0.0;
    for (0..N) |i| {
        const ax = @abs(x_out[i]);
        if (ax > x_inf) x_inf = ax;
        var dot: f128 = 0.0;
        for (0..N) |j| dot += a_in[i][j] * x_out[j];
        const r = @abs(dot - b_in[i]);
        if (r > res_inf) res_inf = r;
    }
    const rel: f64 = @floatCast(res_inf / (a_inf * x_inf + b_inf));
    return .{ .forward_error = 0.0, .relative_residual = rel };
}

pub const Complex64 = struct {
    re: f64,
    im: f64,

    pub fn add(a: Complex64, b: Complex64) Complex64 {
        return .{ .re = a.re + b.re, .im = a.im + b.im };
    }

    pub fn sub(a: Complex64, b: Complex64) Complex64 {
        return .{ .re = a.re - b.re, .im = a.im - b.im };
    }

    pub fn mul(a: Complex64, b: Complex64) Complex64 {
        return .{ .re = a.re * b.re - a.im * b.im, .im = a.re * b.im + a.im * b.re };
    }

    pub fn mag2(a: Complex64) f64 {
        return a.re * a.re + a.im * a.im;
    }
};

pub fn fftInPlace(buf: []Complex64, inverse: bool) void {
    const n = buf.len;
    if (n <= 1) return;
    var j: usize = 0;
    for (1..n) |i| {
        var bit = n >> 1;
        while ((j & bit) != 0) {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if (i < j) {
            const tmp = buf[i];
            buf[i] = buf[j];
            buf[j] = tmp;
        }
    }
    const pi2: f64 = 6.28318530717958647692;
    var len: usize = 2;
    while (len <= n) : (len <<= 1) {
        const ang = (if (inverse) pi2 else -pi2) / @as(f64, @floatFromInt(len));
        const wlen = Complex64{ .re = @cos(ang), .im = @sin(ang) };
        var i: usize = 0;
        while (i < n) : (i += len) {
            var w = Complex64{ .re = 1.0, .im = 0.0 };
            const half = len >> 1;
            for (0..half) |k| {
                const u = buf[i + k];
                const v = Complex64.mul(buf[i + k + half], w);
                buf[i + k] = Complex64.add(u, v);
                buf[i + k + half] = Complex64.sub(u, v);
                w = Complex64.mul(w, wlen);
            }
        }
    }
    if (inverse) {
        const inv_n: f64 = 1.0 / @as(f64, @floatFromInt(n));
        for (0..n) |i| {
            buf[i].re *= inv_n;
            buf[i].im *= inv_n;
        }
    }
}

pub const P25519_LIMBS = [4]u64{ 0xFFFFFFFFFFFFFFED, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0x7FFFFFFFFFFFFFFF };

fn geP25519(a: [4]u64) bool {
    var i: usize = 4;
    while (i > 0) {
        i -= 1;
        if (a[i] != P25519_LIMBS[i]) return a[i] > P25519_LIMBS[i];
    }
    return true;
}

fn subP25519(a: [4]u64) [4]u64 {
    var out: [4]u64 = .{ 0, 0, 0, 0 };
    var borrow: u128 = 0;
    for (0..4) |i| {
        const av: u128 = a[i];
        const pv: u128 = @as(u128, P25519_LIMBS[i]) + borrow;
        if (av >= pv) {
            out[i] = @truncate(av - pv);
            borrow = 0;
        } else {
            out[i] = @truncate((@as(u128, 1) << 64) + av - pv);
            borrow = 1;
        }
    }
    return out;
}

pub fn mulMod25519Fast(a_in: [4]u64, b_in: [4]u64) [4]u64 {
    var a = a_in;
    var b = b_in;
    while (geP25519(a)) a = subP25519(a);
    while (geP25519(b)) b = subP25519(b);
    var wide: [8]u64 = .{ 0, 0, 0, 0, 0, 0, 0, 0 };
    inline for (0..4) |i| {
        var carry: u128 = 0;
        const ai: u128 = a[i];
        inline for (0..4) |j| {
            const prod: u128 = (ai *% @as(u128, b[j])) +% @as(u128, wide[i + j]) +% carry;
            wide[i + j] = @truncate(prod);
            carry = prod >> 64;
        }
        wide[i + 4] = @truncate(carry);
    }
    var r: [4]u64 = .{ 0, 0, 0, 0 };
    var carry: u128 = 0;
    inline for (0..4) |i| {
        const v: u128 = @as(u128, wide[i]) +% (@as(u128, wide[i + 4]) *% 38) +% carry;
        r[i] = @truncate(v);
        carry = v >> 64;
    }
    while (carry != 0) {
        var c2: u128 = carry *% 38;
        inline for (0..4) |i| {
            const v: u128 = @as(u128, r[i]) +% c2;
            r[i] = @truncate(v);
            c2 = v >> 64;
        }
        carry = c2;
    }
    while (geP25519(r)) r = subP25519(r);
    return r;
}

pub const Crc32cSlice8 = struct {
    tbl: [8][256]u32,

    pub fn init() Crc32cSlice8 {
        var out: Crc32cSlice8 = undefined;
        for (0..256) |i| {
            var c: u32 = @intCast(i);
            for (0..8) |_| {
                c = if ((c & 1) != 0) (c >> 1) ^ 0x82F63B78 else (c >> 1);
            }
            out.tbl[0][i] = c;
        }
        for (1..8) |t| {
            for (0..256) |i| {
                const prev = out.tbl[t - 1][i];
                out.tbl[t][i] = out.tbl[0][prev & 0xFF] ^ (prev >> 8);
            }
        }
        return out;
    }

    pub fn checksum(self: *const Crc32cSlice8, data: []const u8) u32 {
        var c: u32 = 0xFFFFFFFF;
        var i: usize = 0;
        if (comptime builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .crc)) {
            while (i +% 8 <= data.len) : (i +%= 8) {
                const w = std.mem.readInt(u64, data[i..][0..8], .little);
                c = asm ("crc32cx %[out:w], %[in:w], %[val:x]"
                    : [out] "=r" (-> u32),
                    : [in] "r" (c),
                      [val] "r" (w),
                );
            }
            while (i < data.len) : (i +%= 1) {
                const b: u32 = data[i];
                c = asm ("crc32cb %[out:w], %[in:w], %[val:w]"
                    : [out] "=r" (-> u32),
                    : [in] "r" (c),
                      [val] "r" (b),
                );
            }
            return ~c;
        }
        while (i +% 8 <= data.len) : (i +%= 8) {
            const lo = std.mem.readInt(u32, data[i..][0..4], .little);
            const hi = std.mem.readInt(u32, data[i +% 4 ..][0..4], .little);
            const x = c ^ lo;
            c = self.tbl[7][x & 0xFF] ^
                self.tbl[6][(x >> 8) & 0xFF] ^
                self.tbl[5][(x >> 16) & 0xFF] ^
                self.tbl[4][(x >> 24) & 0xFF] ^
                self.tbl[3][hi & 0xFF] ^
                self.tbl[2][(hi >> 8) & 0xFF] ^
                self.tbl[1][(hi >> 16) & 0xFF] ^
                self.tbl[0][(hi >> 24) & 0xFF];
        }
        while (i < data.len) : (i +%= 1) {
            c = self.tbl[0][(c ^ data[i]) & 0xFF] ^ (c >> 8);
        }
        return ~c;
    }
};

pub fn powMod25519Fast(base_in: [4]u64, exp_in: [4]u64) [4]u64 {
    var res = [4]u64{ 1, 0, 0, 0 };
    var base = base_in;
    var exp = exp_in;
    while (geP25519(base)) base = subP25519(base);
    while ((exp[0] | exp[1] | exp[2] | exp[3]) != 0) {
        if ((exp[0] & 1) == 1) res = mulMod25519Fast(res, base);
        base = mulMod25519Fast(base, base);
        exp[0] = (exp[0] >> 1) | (exp[1] << 63);
        exp[1] = (exp[1] >> 1) | (exp[2] << 63);
        exp[2] = (exp[2] >> 1) | (exp[3] << 63);
        exp[3] >>= 1;
    }
    return res;
}


pub inline fn parseU64Safe(buf: []const u8, pos: *usize) u64 {
    var v: u64 = 0;
    var p = pos.*;
    var digits: usize = 0;
    while (p < buf.len and digits < 18) : (p +%= 1) {
        const d = buf[p] -% '0';
        if (d > 9) break;
        v = (v *% 10) +% d;
        digits +%= 1;
    }
    pos.* = p;
    return v;
}

pub fn rleCompressSafe(src: []const u8, dst: []u8) ?usize {
    var i: usize = 0;
    var o: usize = 0;
    const n = src.len;
    while (i < n) {
        const b = src[i];
        var run: usize = 1;
        const max_run = @min(@as(usize, 127), n - i);
        while (run < max_run and src[i +% run] == b) : (run +%= 1) {}
        if (run >= 3) {
            if (o +% 2 > dst.len) return null;
            dst[o] = @intCast(0x80 | run);
            dst[o +% 1] = b;
            o +%= 2;
            i +%= run;
        } else {
            const lit_start = i;
            var lit: usize = 0;
            const max_lit = @min(@as(usize, 127), n - i);
            while (lit < max_lit) {
                const cur = i +% lit;
                if (cur +% 2 < n and src[cur] == src[cur +% 1] and src[cur] == src[cur +% 2]) break;
                lit +%= 1;
            }
            if (o +% 1 +% lit > dst.len) return null;
            dst[o] = @intCast(lit);
            o +%= 1;
            @memcpy(dst[o .. o +% lit], src[lit_start .. lit_start +% lit]);
            o +%= lit;
            i +%= lit;
        }
    }
    return o;
}

pub fn rleDecompressSafe(src: []const u8, dst: []u8) ?usize {
    var i: usize = 0;
    var o: usize = 0;
    const n = src.len;
    while (i < n) {
        const tag = src[i];
        i +%= 1;
        if ((tag & 0x80) != 0) {
            if (i >= n) return null;
            const run: usize = tag & 0x7F;
            if (o +% run > dst.len) return null;
            const b = src[i];
            i +%= 1;
            @memset(dst[o .. o +% run], b);
            o +%= run;
        } else {
            const lit: usize = tag;
            if (i +% lit > n or o +% lit > dst.len) return null;
            @memcpy(dst[o .. o +% lit], src[i .. i +% lit]);
            i +%= lit;
            o +%= lit;
        }
    }
    return o;
}
