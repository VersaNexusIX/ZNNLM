const std = @import("std");

pub const Timespec = extern struct {
    sec: i64,
    nsec: i64,
};

extern fn clock_gettime(clk_id: c_int, tp: *Timespec) callconv(.c) c_int;
extern fn malloc(size: usize) callconv(.c) ?*anyopaque;
extern fn free(ptr: ?*anyopaque) callconv(.c) void;

pub fn nowNs() u64 {
    var ts: Timespec = .{ .sec = 0, .nsec = 0 };
    _ = clock_gettime(1, &ts);
    return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
}

pub fn nowMs() f64 {
    return @as(f64, @floatFromInt(nowNs())) / 1_000_000.0;
}

pub fn alloc(comptime T: type, count: usize) [*]T {
    const bytes = std.math.mul(usize, count, @sizeOf(T)) catch @panic("sys.alloc overflow");
    const raw = malloc(bytes) orelse @panic("sys.alloc out of memory");
    return @ptrCast(@alignCast(raw));
}

pub fn dealloc(ptr: ?*anyopaque) void {
    free(ptr);
}

pub inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9E3779B97F4A7C15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

pub inline fn skipSpaces(buf: []const u8, count: usize) usize {
    var pos: usize = 0;
    var left = count;
    while (left > 0 and pos < buf.len) : (left -%= 1) {
        const found = std.mem.indexOfScalarPos(u8, buf, pos, ' ') orelse return buf.len;
        pos = found +% 1;
    }
    return pos;
}
