const std = @import("std");
const builtin = @import("builtin");

pub const MathError = error{
    DivisionByZero,
    Overflow,
    InvalidDomain,
    NonFiniteInput,
    InvalidPanels,
    PrecisionExceeded,
    SingularMatrix,
    InvalidDimension,
};

pub const IntervalF64 = struct {
    lo: f64,
    hi: f64,

    const EPS_ROUND: f64 = 2.220446049250313e-16;

    pub fn initChecked(lo: f64, hi: f64) MathError!IntervalF64 {
        if (!std.math.isFinite(lo) or !std.math.isFinite(hi) or lo > hi) return MathError.InvalidDomain;
        return .{ .lo = lo, .hi = hi };
    }

    pub fn fromScalarChecked(x: f64) MathError!IntervalF64 {
        if (!std.math.isFinite(x)) return MathError.NonFiniteInput;
        const pad = @max(@abs(x) * EPS_ROUND, 1e-300);
        return .{ .lo = x - pad, .hi = x + pad };
    }

    pub fn width(self: IntervalF64) f64 {
        return self.hi - self.lo;
    }

    pub fn midpoint(self: IntervalF64) f64 {
        return 0.5 * (self.lo + self.hi);
    }

    pub fn requirePrecision(self: IntervalF64, max_width: f64) MathError!void {
        if (!std.math.isFinite(max_width) or max_width < 0.0) return MathError.InvalidDomain;
        if (self.width() > max_width) return MathError.PrecisionExceeded;
    }

    pub fn addChecked(a: IntervalF64, b: IntervalF64) MathError!IntervalF64 {
        const raw_lo = a.lo + b.lo;
        const raw_hi = a.hi + b.hi;
        if (!std.math.isFinite(raw_lo) or !std.math.isFinite(raw_hi)) return MathError.Overflow;
        const pad = (@abs(raw_lo) + @abs(raw_hi)) * EPS_ROUND + 1e-300;
        return .{ .lo = raw_lo - pad, .hi = raw_hi + pad };
    }

    pub fn subChecked(a: IntervalF64, b: IntervalF64) MathError!IntervalF64 {
        return addChecked(a, .{ .lo = -b.hi, .hi = -b.lo });
    }

    pub fn mulChecked(a: IntervalF64, b: IntervalF64) MathError!IntervalF64 {
        const p1 = a.lo * b.lo;
        const p2 = a.lo * b.hi;
        const p3 = a.hi * b.lo;
        const p4 = a.hi * b.hi;
        const raw_lo = @min(@min(p1, p2), @min(p3, p4));
        const raw_hi = @max(@max(p1, p2), @max(p3, p4));
        if (!std.math.isFinite(raw_lo) or !std.math.isFinite(raw_hi)) return MathError.Overflow;
        const pad = (@abs(raw_lo) + @abs(raw_hi)) * EPS_ROUND + 1e-300;
        return .{ .lo = raw_lo - pad, .hi = raw_hi + pad };
    }

    pub fn divChecked(a: IntervalF64, b: IntervalF64) MathError!IntervalF64 {
        if (b.lo <= 0.0 and b.hi >= 0.0) return MathError.DivisionByZero;
        return mulChecked(a, .{ .lo = 1.0 / b.hi, .hi = 1.0 / b.lo });
    }
};

pub fn sumF64NeumaierChecked(vals: []const f64) MathError!f64 {
    var sum: f64 = 0.0;
    var comp: f64 = 0.0;
    for (vals) |v| {
        if (!std.math.isFinite(v)) return MathError.NonFiniteInput;
        const t = sum + v;
        if (@abs(sum) >= @abs(v)) {
            comp += (sum - t) + v;
        } else {
            comp += (v - t) + sum;
        }
        sum = t;
    }
    const res = sum + comp;
    if (!std.math.isFinite(res)) return MathError.Overflow;
    return res;
}

pub fn dotF64CompensatedChecked(a: []const f64, b: []const f64) MathError!f64 {
    if (a.len != b.len) return MathError.InvalidDimension;
    var sum: f64 = 0.0;
    var comp: f64 = 0.0;
    for (0..a.len) |i| {
        if (!std.math.isFinite(a[i]) or !std.math.isFinite(b[i])) return MathError.NonFiniteInput;
        const p = a[i] * b[i];
        const err_p = @mulAdd(f64, a[i], b[i], -p);
        const t = sum + p;
        const z = t - sum;
        const err_s = (sum - (t - z)) + (p - z);
        sum = t;
        comp += err_s + err_p;
    }
    const res = sum + comp;
    if (!std.math.isFinite(res)) return MathError.Overflow;
    return res;
}

pub fn gemmF64SimdChecked(n: usize, a: []const f64, b: []const f64, c: []f64) MathError!void {
    if (n == 0 or n > 2048) return MathError.InvalidDimension;
    const nn = std.math.mul(usize, n, n) catch return MathError.InvalidDimension;
    if (a.len < nn or b.len < nn or c.len < nn) return MathError.InvalidDimension;
    const V2f = @Vector(2, f64);
    for (0..nn) |i| {
        if (!std.math.isFinite(a[i]) or !std.math.isFinite(b[i])) return MathError.NonFiniteInput;
        c[i] = 0.0;
    }
    for (0..n) |i| {
        const rc = i * n;
        for (0..n) |k| {
            const aik = a[rc + k];
            const va: V2f = @splat(aik);
            const rb = k * n;
            var j: usize = 0;
            while (j + 1 < n) : (j += 2) {
                const vc = V2f{ c[rc + j], c[rc + j + 1] };
                const vb = V2f{ b[rb + j], b[rb + j + 1] };
                const vr = @mulAdd(V2f, va, vb, vc);
                c[rc + j] = vr[0];
                c[rc + j + 1] = vr[1];
            }
            if (j < n) c[rc + j] = @mulAdd(f64, aik, b[rb + j], c[rc + j]);
        }
    }
    for (0..nn) |i| {
        if (!std.math.isFinite(c[i])) return MathError.Overflow;
    }
}

pub fn solveLinearGaussPivotF64Checked(comptime N: usize, a_in: [N][N]f64, b_in: [N]f64, max_residual: f64) MathError![N]f64 {
    if (!std.math.isFinite(max_residual) or max_residual <= 0.0) return MathError.InvalidDomain;
    var a = a_in;
    var b = b_in;
    for (0..N) |i| {
        if (!std.math.isFinite(b[i])) return MathError.NonFiniteInput;
        for (0..N) |j| {
            if (!std.math.isFinite(a[i][j])) return MathError.NonFiniteInput;
        }
    }
    for (0..N) |col| {
        var piv = col;
        var max_v = @abs(a[col][col]);
        for (col + 1..N) |row| {
            const v = @abs(a[row][col]);
            if (v > max_v) {
                max_v = v;
                piv = row;
            }
        }
        if (max_v < 1e-14) return MathError.SingularMatrix;
        if (piv != col) {
            const tmp_row = a[col];
            a[col] = a[piv];
            a[piv] = tmp_row;
            const tmp_b = b[col];
            b[col] = b[piv];
            b[piv] = tmp_b;
        }
        const diag = a[col][col];
        for (col + 1..N) |row| {
            const factor = a[row][col] / diag;
            a[row][col] = 0.0;
            for (col + 1..N) |k| a[row][k] -= factor * a[col][k];
            b[row] -= factor * b[col];
        }
    }
    var x: [N]f64 = @splat(0.0);
    var ri: usize = N;
    while (ri > 0) {
        ri -= 1;
        var s = b[ri];
        for (ri + 1..N) |k| s -= a[ri][k] * x[k];
        x[ri] = s / a[ri][ri];
        if (!std.math.isFinite(x[ri])) return MathError.Overflow;
    }
    for (0..N) |i| {
        const ax_i = try dotF64CompensatedChecked(&a_in[i], &x);
        if (@abs(ax_i - b_in[i]) > max_residual) return MathError.PrecisionExceeded;
    }
    return x;
}

pub fn gcdI128Checked(a_in: i128, b_in: i128) MathError!i128 {
    var a: u128 = @abs(a_in);
    var b: u128 = @abs(b_in);
    while (b != 0) {
        const t = a % b;
        a = b;
        b = t;
    }
    if (a == 0) return 1;
    if (a > @as(u128, std.math.maxInt(i128))) return error.Overflow;
    return @intCast(a);
}

pub fn gcdI128(a_in: i128, b_in: i128) i128 {
    return gcdI128Checked(a_in, b_in) catch @panic("gcdI128 overflow");
}

pub const Rational = struct {
    num: i128,
    den: i128,

    pub fn initChecked(n: i128, d: i128) MathError!Rational {
        if (d == 0) return error.DivisionByZero;
        const nn = if (d < 0) (std.math.negate(n) catch return error.Overflow) else n;
        const dd = if (d < 0) (std.math.negate(d) catch return error.Overflow) else d;
        const g = try gcdI128Checked(nn, dd);
        return .{ .num = @divTrunc(nn, g), .den = @divTrunc(dd, g) };
    }

    pub fn init(n: i128, d: i128) Rational {
        return initChecked(n, d) catch @panic("Rational invalid or overflow");
    }

    pub fn addChecked(self: Rational, other: Rational) MathError!Rational {
        const a = std.math.mul(i128, self.num, other.den) catch return error.Overflow;
        const b = std.math.mul(i128, other.num, self.den) catch return error.Overflow;
        const num = std.math.add(i128, a, b) catch return error.Overflow;
        const den = std.math.mul(i128, self.den, other.den) catch return error.Overflow;
        return Rational.initChecked(num, den);
    }

    pub fn add(self: Rational, other: Rational) Rational {
        return self.addChecked(other) catch @panic("Rational add overflow");
    }

    pub fn subChecked(self: Rational, other: Rational) MathError!Rational {
        const a = std.math.mul(i128, self.num, other.den) catch return error.Overflow;
        const b = std.math.mul(i128, other.num, self.den) catch return error.Overflow;
        const num = std.math.sub(i128, a, b) catch return error.Overflow;
        const den = std.math.mul(i128, self.den, other.den) catch return error.Overflow;
        return Rational.initChecked(num, den);
    }

    pub fn sub(self: Rational, other: Rational) Rational {
        return self.subChecked(other) catch @panic("Rational sub overflow");
    }

    pub fn mulChecked(self: Rational, other: Rational) MathError!Rational {
        const num = std.math.mul(i128, self.num, other.num) catch return error.Overflow;
        const den = std.math.mul(i128, self.den, other.den) catch return error.Overflow;
        return Rational.initChecked(num, den);
    }

    pub fn mul(self: Rational, other: Rational) Rational {
        return self.mulChecked(other) catch @panic("Rational mul overflow");
    }

    pub fn divChecked(self: Rational, other: Rational) MathError!Rational {
        if (other.num == 0) return error.DivisionByZero;
        const num = std.math.mul(i128, self.num, other.den) catch return error.Overflow;
        const den = std.math.mul(i128, self.den, other.num) catch return error.Overflow;
        return Rational.initChecked(num, den);
    }

    pub fn div(self: Rational, other: Rational) Rational {
        return self.divChecked(other) catch @panic("Rational div invalid");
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

    pub fn divChecked(a: Dual128, b: Dual128) MathError!Dual128 {
        if (!std.math.isFinite(a.val) or !std.math.isFinite(a.der) or
            !std.math.isFinite(b.val) or !std.math.isFinite(b.der))
        {
            return error.NonFiniteInput;
        }
        const denom = b.val * b.val;
        if (b.val == 0.0 or denom == 0.0) return error.DivisionByZero;
        const val = a.val / b.val;
        const der = (a.der * b.val - a.val * b.der) / denom;
        if (!std.math.isFinite(val) or !std.math.isFinite(der)) return error.Overflow;
        return .{ .val = val, .der = der };
    }

    pub fn div(a: Dual128, b: Dual128) Dual128 {
        return divChecked(a, b) catch @panic("Dual128 invalid division");
    }

    pub fn sqrtChecked(a: Dual128) MathError!Dual128 {
        if (!std.math.isFinite(a.val) or !std.math.isFinite(a.der)) return error.NonFiniteInput;
        if (a.val <= 0.0) return error.InvalidDomain;
        const s = @sqrt(a.val);
        const der = a.der / (2.0 * s);
        if (!std.math.isFinite(s) or !std.math.isFinite(der)) return error.Overflow;
        return .{ .val = s, .der = der };
    }

    pub fn sqrt(a: Dual128) Dual128 {
        return sqrtChecked(a) catch @panic("Dual128 invalid sqrt domain");
    }

    pub fn sinChecked(a: Dual128) MathError!Dual128 {
        if (!std.math.isFinite(a.val) or !std.math.isFinite(a.der) or @abs(a.val) > @as(f128, std.math.floatMax(f64))) {
            return error.NonFiniteInput;
        }
        const vf: f64 = @floatCast(a.val);
        const s: f128 = @sin(vf);
        const c: f128 = @cos(vf);
        const der = a.der * c;
        if (!std.math.isFinite(s) or !std.math.isFinite(der)) return error.Overflow;
        return .{ .val = s, .der = der };
    }

    pub fn sin(a: Dual128) Dual128 {
        return sinChecked(a) catch @panic("Dual128 non-finite sin input");
    }
};

pub const MAX_NEWTON_ITERS: usize = 10_000;
pub const MAX_SIMPSON_PANELS: usize = 10_000_000;

pub fn newtonRootF128Checked(func: *const fn (Dual128) Dual128, x0: f128, max_iters: usize) MathError!f128 {
    if (!std.math.isFinite(x0)) return error.NonFiniteInput;
    var x = x0;
    const iters = @min(max_iters, MAX_NEWTON_ITERS);
    for (0..iters) |_| {
        const d = func(Dual128.variable(x));
        if (!std.math.isFinite(d.val) or !std.math.isFinite(d.der)) return error.NonFiniteInput;
        if (@abs(d.der) < 1e-32) return error.DivisionByZero;
        const step = d.val / d.der;
        if (!std.math.isFinite(step)) return error.NonFiniteInput;
        x -= step;
        if (@abs(step) < 1e-32) return x;
    }
    return error.InvalidDomain;
}

pub fn newtonRootF128(func: *const fn (Dual128) Dual128, x0: f128, max_iters: usize) f128 {
    return newtonRootF128Checked(func, x0, max_iters) catch @panic("newtonRootF128 invalid input or non-convergence");
}

pub fn simpsonIntegrateF128Checked(func: *const fn (f128) f128, a: f128, b: f128, panels: usize) MathError!f128 {
    if (!std.math.isFinite(a) or !std.math.isFinite(b)) return error.NonFiniteInput;
    if (panels == 0 or panels > MAX_SIMPSON_PANELS) return error.InvalidPanels;
    const n = if ((panels & 1) == 1) panels + 1 else panels;
    const nf: f128 = @floatFromInt(n);
    const h: f128 = (b / nf) - (a / nf);
    if (!std.math.isFinite(h)) return error.NonFiniteInput;
    const fa = func(a);
    const fb = func(b);
    if (!std.math.isFinite(fa) or !std.math.isFinite(fb)) return error.NonFiniteInput;
    var sum: f128 = fa + fb;
    if (!std.math.isFinite(sum)) return error.Overflow;
    for (1..n) |i| {
        const x = a + h * @as(f128, @floatFromInt(i));
        const fx = func(x);
        if (!std.math.isFinite(fx)) return error.NonFiniteInput;
        const w: f128 = if ((i & 1) == 1) 4.0 else 2.0;
        sum += w * fx;
        if (!std.math.isFinite(sum)) return error.Overflow;
    }
    const res = sum * h / 3.0;
    if (!std.math.isFinite(res)) return error.Overflow;
    return res;
}

pub fn simpsonIntegrateF128(func: *const fn (f128) f128, a: f128, b: f128, panels: usize) f128 {
    return simpsonIntegrateF128Checked(func, a, b, panels) catch @panic("simpsonIntegrateF128 invalid input");
}

pub const LinearResult = struct {
    forward_error: ?f64 = null,
    relative_residual: f64,
};

pub fn solveLinearF128Checked(comptime N: usize, a_in: [N][N]f128, b_in: [N]f128, x_out: *[N]f128) error{ NonFiniteInput, SingularMatrix }!LinearResult {
    var a_inf: f128 = 0.0;
    var b_inf: f128 = 0.0;
    for (0..N) |i| {
        if (!std.math.isFinite(b_in[i])) return error.NonFiniteInput;
        var rsum: f128 = 0.0;
        for (0..N) |j| {
            if (!std.math.isFinite(a_in[i][j])) return error.NonFiniteInput;
            rsum += @abs(a_in[i][j]);
        }
        if (rsum > a_inf) a_inf = rsum;
        const ab = @abs(b_in[i]);
        if (ab > b_inf) b_inf = ab;
    }
    var a = a_in;
    var b = b_in;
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
        if (!std.math.isFinite(best) or !std.math.isFinite(diag) or best == 0.0 or diag == 0.0) {
            return error.SingularMatrix;
        }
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
        const val = s / a[idx][idx];
        if (!std.math.isFinite(val)) return error.SingularMatrix;
        x_out[idx] = val;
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
    const denom = a_inf * x_inf + b_inf;
    const rel: f64 = if (denom == 0.0) 0.0 else @floatCast(res_inf / denom);
    if (!std.math.isFinite(rel)) return error.SingularMatrix;
    return .{ .forward_error = null, .relative_residual = rel };
}

pub fn solveLinearF128(comptime N: usize, a_in: [N][N]f128, b_in: [N]f128, x_out: *[N]f128) LinearResult {
    return solveLinearF128Checked(N, a_in, b_in, x_out) catch @panic("Singular or non-finite matrix in solveLinearF128");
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

pub fn fftInPlaceChecked(buf: []Complex64, inverse: bool) error{InvalidLength}!void {
    const n = buf.len;
    if (n <= 1) return;
    if ((n & (n - 1)) != 0) return error.InvalidLength;
    fftInPlace(buf, inverse);
}

pub fn fftInPlace(buf: []Complex64, inverse: bool) void {
    const n = buf.len;
    if (n <= 1) return;
    if ((n & (n - 1)) != 0) @panic("fftInPlace requires power-of-two length");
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

inline fn ctMask(cond: u64) u64 {
    var m: u64 = 0 -% (cond & 1);
    asm volatile ("" : [m] "+r" (m));
    return m;
}

inline fn cmovLimbs(cond: u64, dst: *[4]u64, src: [4]u64) void {
    const mask = ctMask(cond);
    dst[0] = (dst[0] & ~mask) | (src[0] & mask);
    dst[1] = (dst[1] & ~mask) | (src[1] & mask);
    dst[2] = (dst[2] & ~mask) | (src[2] & mask);
    dst[3] = (dst[3] & ~mask) | (src[3] & mask);
}

fn condSubP25519(a: [4]u64) [4]u64 {
    var diff: [4]u64 = undefined;
    defer std.crypto.secureZero(u64, &diff);
    var borrow: u1 = 0;
    inline for (0..4) |i| {
        const s1 = @subWithOverflow(a[i], P25519_LIMBS[i]);
        const s2 = @subWithOverflow(s1[0], @as(u64, borrow));
        diff[i] = s2[0];
        borrow = s1[1] | s2[1];
    }
    var out = a;
    cmovLimbs(@as(u64, 1 - borrow), &out, diff);
    return out;
}

pub fn reduceMod25519ConstTime(a_in: [4]u64) [4]u64 {
    var r = condSubP25519(a_in);
    r = condSubP25519(r);
    return r;
}

fn asLimb4(v: anytype) [4]u64 {
    const T = @TypeOf(v);
    if (T == [4]u64) return v;
    if (T == *const [4]u64 or T == *[4]u64) return v.*;
    @compileError("expected [4]u64 or *const [4]u64");
}

pub fn mulMod25519Fast(a_in: anytype, b_in: anytype) [4]u64 {
    var a = reduceMod25519ConstTime(asLimb4(a_in));
    var b = reduceMod25519ConstTime(asLimb4(b_in));
    var wide: [8]u64 = .{ 0, 0, 0, 0, 0, 0, 0, 0 };
    defer {
        std.crypto.secureZero(u64, &a);
        std.crypto.secureZero(u64, &b);
        std.crypto.secureZero(u64, &wide);
    }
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
    defer std.crypto.secureZero(u64, &r);
    var carry: u128 = 0;
    inline for (0..4) |i| {
        const v: u128 = @as(u128, wide[i]) +% (@as(u128, wide[i + 4]) *% 38) +% carry;
        r[i] = @truncate(v);
        carry = v >> 64;
    }
    inline for (0..2) |_| {
        var c2: u128 = carry *% 38;
        inline for (0..4) |i| {
            const v: u128 = @as(u128, r[i]) +% c2;
            r[i] = @truncate(v);
            c2 = v >> 64;
        }
        carry = c2;
    }
    return reduceMod25519ConstTime(r);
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
            while (data.len - i >= 8) : (i += 8) {
                const w = std.mem.readInt(u64, data[i..][0..8], .little);
                c = asm ("crc32cx %[out:w], %[in:w], %[val:x]"
                    : [out] "=r" (-> u32),
                    : [in] "r" (c),
                      [val] "r" (w),
                );
            }
            while (i < data.len) : (i += 1) {
                const b: u32 = data[i];
                c = asm ("crc32cb %[out:w], %[in:w], %[val:w]"
                    : [out] "=r" (-> u32),
                    : [in] "r" (c),
                      [val] "r" (b),
                );
            }
            return ~c;
        }
        while (data.len - i >= 8) : (i += 8) {
            const lo = std.mem.readInt(u32, data[i..][0..4], .little);
            const hi = std.mem.readInt(u32, data[i + 4 ..][0..4], .little);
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
        while (i < data.len) : (i += 1) {
            c = self.tbl[0][(c ^ data[i]) & 0xFF] ^ (c >> 8);
        }
        return ~c;
    }
};

pub fn powMod25519Fast(base_in: anytype, exp_in: anytype) [4]u64 {
    var res = [4]u64{ 1, 0, 0, 0 };
    var base = reduceMod25519ConstTime(asLimb4(base_in));
    var exp = asLimb4(exp_in);
    defer {
        std.crypto.secureZero(u64, &base);
        std.crypto.secureZero(u64, &exp);
    }
    for (0..256) |_| {
        var prod = mulMod25519Fast(&res, &base);
        cmovLimbs(exp[0] & 1, &res, prod);
        std.crypto.secureZero(u64, &prod);
        base = mulMod25519Fast(&base, &base);
        exp[0] = (exp[0] >> 1) | (exp[1] << 63);
        exp[1] = (exp[1] >> 1) | (exp[2] << 63);
        exp[2] = (exp[2] >> 1) | (exp[3] << 63);
        exp[3] >>= 1;
    }
    return res;
}


pub inline fn parseU64Checked(buf: []const u8, pos: *usize) ?u64 {
    var v: u64 = 0;
    var p = pos.*;
    var digits: usize = 0;
    while (p < buf.len) : (p += 1) {
        const c = buf[p];
        if (c < '0' or c > '9') break;
        const d: u64 = c - '0';
        const mul = std.math.mul(u64, v, 10) catch return null;
        v = std.math.add(u64, mul, d) catch return null;
        digits += 1;
    }
    if (digits == 0) return null;
    pos.* = p;
    return v;
}

pub const ParseU64Error = error{ EmptyInput, Overflow };

pub inline fn parseU64Strict(buf: []const u8, pos: *usize) ParseU64Error!u64 {
    var v: u64 = 0;
    var p = pos.*;
    var digits: usize = 0;
    while (p < buf.len) : (p += 1) {
        const c = buf[p];
        if (c < '0' or c > '9') break;
        const d: u64 = c - '0';
        const mul = std.math.mul(u64, v, 10) catch return error.Overflow;
        v = std.math.add(u64, mul, d) catch return error.Overflow;
        digits += 1;
    }
    if (digits == 0) return error.EmptyInput;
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
        while (run < max_run and src[i + run] == b) : (run += 1) {}
        if (run >= 3) {
            if (2 > dst.len - o) return null;
            dst[o] = @intCast(0x80 | run);
            dst[o + 1] = b;
            o += 2;
            i += run;
        } else {
            const lit_start = i;
            var lit: usize = 0;
            const max_lit = @min(@as(usize, 127), n - i);
            while (lit < max_lit) {
                const cur = i + lit;
                if (n - cur >= 3 and src[cur] == src[cur + 1] and src[cur] == src[cur + 2]) break;
                lit += 1;
            }
            if (lit == 0 or 1 + lit > dst.len - o) return null;
            dst[o] = @intCast(lit);
            o += 1;
            @memcpy(dst[o .. o + lit], src[lit_start .. lit_start + lit]);
            o += lit;
            i += lit;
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
        i += 1;
        if ((tag & 0x80) != 0) {
            const run: usize = tag & 0x7F;
            if (run == 0 or i >= n or run > dst.len - o) return null;
            const b = src[i];
            i += 1;
            @memset(dst[o .. o + run], b);
            o += run;
        } else {
            const lit: usize = tag;
            if (lit == 0 or lit > n - i or lit > dst.len - o) return null;
            @memcpy(dst[o .. o + lit], src[i .. i + lit]);
            i += lit;
            o += lit;
        }
    }
    return o;
}

test "Rational, Curve25519 modular arithmetic, and RLE safety" {
    const a = try Rational.initChecked(1, 2);
    const b = try Rational.initChecked(1, 3);
    const sum = try a.addChecked(b);
    try std.testing.expect(sum.eql(try Rational.initChecked(5, 6)));
    try std.testing.expectError(error.DivisionByZero, Rational.initChecked(1, 0));
    const one = [4]u64{ 1, 0, 0, 0 };
    const seven = [4]u64{ 7, 0, 0, 0 };
    const prod = mulMod25519Fast(&one, &seven);
    try std.testing.expectEqual(@as(u64, 7), prod[0]);
    const src = "AAAABBBCC";
    var comp: [64]u8 = undefined;
    var decomp: [64]u8 = undefined;
    const clen = rleCompressSafe(src, &comp) orelse return error.TestUnexpectedResult;
    const dlen = rleDecompressSafe(comp[0..clen], &decomp) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings(src, decomp[0..dlen]);
    const no_root = struct {
        fn f(x: Dual128) Dual128 {
            return Dual128.add(Dual128.mul(x, x), Dual128.constant(1.0));
        }
    }.f;
    try std.testing.expectError(error.NonFiniteInput, newtonRootF128Checked(no_root, std.math.nan(f128), 8));
    try std.testing.expectError(error.InvalidDomain, newtonRootF128Checked(no_root, 2.0, 8));
    try std.testing.expectError(error.NonFiniteInput, Dual128.divChecked(.{ .val = 1.0, .der = std.math.nan(f128) }, Dual128.constant(2.0)));
    try std.testing.expectError(error.DivisionByZero, Dual128.divChecked(Dual128.constant(1.0), Dual128.constant(1e-3000)));
    try std.testing.expectError(error.NonFiniteInput, Dual128.sqrtChecked(.{ .val = 4.0, .der = std.math.nan(f128) }));
    try std.testing.expectError(error.NonFiniteInput, Dual128.sinChecked(.{ .val = 1.0, .der = std.math.nan(f128) }));
    const nan_fn = struct {
        fn eval(_: f128) f128 {
            return std.math.nan(f128);
        }
    }.eval;
    try std.testing.expectError(error.NonFiniteInput, simpsonIntegrateF128Checked(nan_fn, 0.0, 1.0, 4));
}
