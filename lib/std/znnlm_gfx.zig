const std = @import("std");

pub const GfxError = error{
    InvalidDimensions,
    BufferTooSmall,
    NonFiniteCamera,
};

pub const MAX_CANVAS_DIM: usize = 4096;

pub const Color = struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8 = 255,

    pub fn rgb(r: u8, g: u8, b: u8) Color {
        return .{ .r = r, .g = g, .b = b, .a = 255 };
    }

    pub fn fromFloat(r: f32, g: f32, b: f32) Color {
        const cr = @max(0.0, @min(1.0, r));
        const cg = @max(0.0, @min(1.0, g));
        const cb = @max(0.0, @min(1.0, b));
        return .{
            .r = @intFromFloat(cr * 255.0 + 0.5),
            .g = @intFromFloat(cg * 255.0 + 0.5),
            .b = @intFromFloat(cb * 255.0 + 0.5),
            .a = 255,
        };
    }
};

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }

    pub fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }

    pub fn scale(a: Vec3, s: f32) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }

    pub fn dot(a: Vec3, b: Vec3) f32 {
        return a.x * b.x + a.y * b.y + a.z * b.z;
    }

    pub fn normalize(a: Vec3) Vec3 {
        const len2 = dot(a, a);
        if (len2 <= 1e-12) return .{ .x = 0.0, .y = 0.0, .z = 1.0 };
        const inv = 1.0 / @sqrt(len2);
        return scale(a, inv);
    }
};

pub const Canvas = struct {
    width: usize,
    height: usize,
    pixels: []Color,
    depth: ?[]f32,

    pub fn init(width: usize, height: usize, pixels: []Color, depth: ?[]f32) GfxError!Canvas {
        if (width == 0 or height == 0 or width > MAX_CANVAS_DIM or height > MAX_CANVAS_DIM) {
            return GfxError.InvalidDimensions;
        }
        const total = std.math.mul(usize, width, height) catch return GfxError.InvalidDimensions;
        if (pixels.len < total) return GfxError.BufferTooSmall;
        if (depth) |db| {
            if (db.len < total) return GfxError.BufferTooSmall;
        }
        return .{
            .width = width,
            .height = height,
            .pixels = pixels[0..total],
            .depth = if (depth) |db| db[0..total] else null,
        };
    }

    pub fn clear(self: *Canvas, c: Color) void {
        for (self.pixels) |*p| p.* = c;
        if (self.depth) |db| {
            for (db) |*z| z.* = 1.0e30;
        }
    }

    pub fn setPixel(self: *Canvas, x: isize, y: isize, c: Color) void {
        if (x < 0 or y < 0) return;
        const ux: usize = @intCast(x);
        const uy: usize = @intCast(y);
        if (ux >= self.width or uy >= self.height) return;
        self.pixels[uy * self.width + ux] = c;
    }

    pub fn setPixelDepth(self: *Canvas, x: usize, y: usize, z: f32, c: Color) void {
        if (x >= self.width or y >= self.height) return;
        const idx = y * self.width + x;
        if (self.depth) |db| {
            if (z >= db[idx]) return;
            db[idx] = z;
        }
        self.pixels[idx] = c;
    }

    pub fn fillRect(self: *Canvas, x0: isize, y0: isize, w: isize, h: isize, c: Color) void {
        if (w <= 0 or h <= 0) return;
        var y = y0;
        while (y < y0 + h) : (y += 1) {
            var x = x0;
            while (x < x0 + w) : (x += 1) {
                self.setPixel(x, y, c);
            }
        }
    }

    pub fn drawLine(self: *Canvas, x0_in: isize, y0_in: isize, x1: isize, y1: isize, c: Color) void {
        var x0 = x0_in;
        var y0 = y0_in;
        const dx: isize = @intCast(@abs(x1 - x0));
        const dy: isize = -@as(isize, @intCast(@abs(y1 - y0)));
        const sx: isize = if (x0 < x1) 1 else -1;
        const sy: isize = if (y0 < y1) 1 else -1;
        var err = dx + dy;
        while (true) {
            self.setPixel(x0, y0, c);
            if (x0 == x1 and y0 == y1) break;
            const e2 = 2 * err;
            if (e2 >= dy) {
                err += dy;
                x0 += sx;
            }
            if (e2 <= dx) {
                err += dx;
                y0 += sy;
            }
        }
    }

    pub fn fillTriangleDepth(
        self: *Canvas,
        x0: f32,
        y0: f32,
        z0: f32,
        x1: f32,
        y1: f32,
        z1: f32,
        x2: f32,
        y2: f32,
        z2: f32,
        c: Color,
    ) void {
        const min_x_f = @max(0.0, @min(x0, @min(x1, x2)));
        const min_y_f = @max(0.0, @min(y0, @min(y1, y2)));
        const max_x_f = @min(@as(f32, @floatFromInt(self.width - 1)), @max(x0, @max(x1, x2)));
        const max_y_f = @min(@as(f32, @floatFromInt(self.height - 1)), @max(y0, @max(y1, y2)));
        if (max_x_f < min_x_f or max_y_f < min_y_f) return;
        const denom = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2);
        if (@abs(denom) < 1e-6) return;
        const inv_d = 1.0 / denom;
        const x_start: usize = @intFromFloat(min_x_f);
        const y_start: usize = @intFromFloat(min_y_f);
        const x_end: usize = @intFromFloat(max_x_f);
        const y_end: usize = @intFromFloat(max_y_f);
        var y = y_start;
        while (y <= y_end) : (y += 1) {
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            var x = x_start;
            while (x <= x_end) : (x += 1) {
                const px = @as(f32, @floatFromInt(x)) + 0.5;
                const w0 = ((y1 - y2) * (px - x2) + (x2 - x1) * (py - y2)) * inv_d;
                const w1 = ((y2 - y0) * (px - x2) + (x0 - x2) * (py - y2)) * inv_d;
                const w2 = 1.0 - w0 - w1;
                if (w0 >= 0.0 and w1 >= 0.0 and w2 >= 0.0) {
                    const z = w0 * z0 + w1 * z1 + w2 * z2;
                    self.setPixelDepth(x, y, z, c);
                }
            }
        }
    }

    pub fn renderRaytracedSphere(self: *Canvas, light_dir_in: Vec3, accent: Color) void {
        const light = Vec3.normalize(light_dir_in);
        const fw: f32 = @floatFromInt(self.width);
        const fh: f32 = @floatFromInt(self.height);
        const aspect = fw / fh;
        const center = Vec3{ .x = 0.0, .y = 0.0, .z = 2.6 };
        const radius: f32 = 1.05;
        const r2 = radius * radius;
        const ar = @as(f32, @floatFromInt(accent.r)) / 255.0;
        const ag = @as(f32, @floatFromInt(accent.g)) / 255.0;
        const ab = @as(f32, @floatFromInt(accent.b)) / 255.0;

        for (0..self.height) |y| {
            const ny = 1.0 - 2.0 * ((@as(f32, @floatFromInt(y)) + 0.5) / fh);
            for (0..self.width) |x| {
                const nx = (2.0 * ((@as(f32, @floatFromInt(x)) + 0.5) / fw) - 1.0) * aspect;
                const rd = Vec3.normalize(.{ .x = nx, .y = ny, .z = 1.8 });
                const oc = Vec3.scale(center, -1.0);
                const b = Vec3.dot(oc, rd);
                const c_val = Vec3.dot(oc, oc) - r2;
                const disc = b * b - c_val;
                if (disc >= 0.0) {
                    const t = -b - @sqrt(disc);
                    if (t > 0.0) {
                        const hit = Vec3.scale(rd, t);
                        const norm = Vec3.normalize(Vec3.sub(hit, center));
                        const diff = @max(0.0, Vec3.dot(norm, light));
                        const half_v = Vec3.normalize(Vec3.sub(light, rd));
                        const nh = @max(0.0, Vec3.dot(norm, half_v));
                        const spec = nh * nh * nh * nh * nh * nh * nh * nh * 0.75;
                        const rim = @max(0.0, 1.0 - @max(0.0, -Vec3.dot(norm, rd)));
                        const rim_s = rim * rim * 0.45;
                        const cr = 0.08 + diff * (0.25 + 0.65 * ar) + spec + rim_s * ar;
                        const cg = 0.08 + diff * (0.25 + 0.65 * ag) + spec + rim_s * ag;
                        const cb = 0.09 + diff * (0.25 + 0.65 * ab) + spec + rim_s * ab;
                        self.setPixelDepth(x, y, t, Color.fromFloat(cr, cg, cb));
                        continue;
                    }
                }
                const bg = 0.04 + 0.06 * @max(0.0, ny + 0.5);
                self.setPixelDepth(x, y, 1.0e20, Color.fromFloat(bg, bg, bg + 0.02));
            }
        }
    }

    pub fn renderAnsiHalfBlock(self: *const Canvas) void {
        var y: usize = 0;
        while (y + 1 < self.height) : (y += 2) {
            std.debug.print("  ", .{});
            for (0..self.width) |x| {
                const top = self.pixels[y * self.width + x];
                const bot = self.pixels[(y + 1) * self.width + x];
                std.debug.print("\x1b[38;2;{d};{d};{d}m\x1b[48;2;{d};{d};{d}m\xe2\x96\x80", .{
                    top.r, top.g, top.b, bot.r, bot.g, bot.b,
                });
            }
            std.debug.print("\x1b[0m\n", .{});
        }
    }
};
