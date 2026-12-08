const std = @import("std");
const builtin = @import("builtin");

const CLOCK_MONOTONIC_ID: c_int = switch (builtin.os.tag) {
    .macos => 6,
    .freebsd => 4,
    else => 1,
};

pub const Timespec = if (builtin.os.tag == .linux) std.os.linux.timespec else extern struct {
    sec: i64,
    nsec: c_long,
};

pub const MAX_SAFE_ALLOC_BYTES: usize = 256 * 1024 * 1024;
pub const AllocError = error{ InvalidSize, Overflow, LimitExceeded, OutOfMemory };

const MAX_SYS_EPOCHS: usize = 1024;

fn sysFutexWait(ptr: *std.atomic.Value(u32), expected: u32) void {
    if (builtin.os.tag == .linux) {
        _ = std.os.linux.syscall6(.futex, @intFromPtr(&ptr.raw), 128, expected, 0, 0, 0);
    } else {
        std.Thread.yield() catch std.atomic.spinLoopHint();
    }
}

fn sysFutexWakeAll(ptr: *std.atomic.Value(u32)) void {
    if (builtin.os.tag == .linux) {
        _ = std.os.linux.syscall3(.futex, @intFromPtr(&ptr.raw), 129, 0x7fffffff);
    }
}

const SysEpochSlot = struct {
    lock: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    epoch: u64 = 0,
    pins: u32 = 0,

    fn acquire(self: *SysEpochSlot) void {
        var spins: u32 = 0;
        while (self.lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
            if (spins < 64) {
                spins += 1;
                std.atomic.spinLoopHint();
            } else {
                sysFutexWait(&self.lock, 1);
            }
        }
    }

    fn release(self: *SysEpochSlot) void {
        self.lock.store(0, .release);
        sysFutexWakeAll(&self.lock);
    }
};

var sys_epoch_slots: [MAX_SYS_EPOCHS]SysEpochSlot = @splat(.{});
var next_sys_epoch: std.atomic.Value(u64) = std.atomic.Value(u64).init(1);

pub fn activeSysEpochCount() usize {
    var count: usize = 0;
    for (&sys_epoch_slots) |*s| {
        s.acquire();
        if (s.epoch != 0) count += 1;
        s.release();
    }
    return count;
}

fn registerSysEpoch() AllocError!struct { slot: usize, epoch: u64 } {
    const epoch = next_sys_epoch.fetchAdd(1, .acq_rel);
    if (epoch == 0) return error.Overflow;
    const start: usize = @intCast(epoch % MAX_SYS_EPOCHS);
    for (0..MAX_SYS_EPOCHS) |off| {
        const i = (start + off) % MAX_SYS_EPOCHS;
        const s = &sys_epoch_slots[i];
        s.acquire();
        if (s.epoch == 0 and s.pins == 0) {
            s.epoch = epoch;
            s.pins = 0;
            s.release();
            return .{ .slot = i, .epoch = epoch };
        }
        s.release();
    }
    return error.LimitExceeded;
}

fn pinSysEpoch(slot: usize, epoch: u64) bool {
    if (slot >= MAX_SYS_EPOCHS or epoch == 0) return false;
    const s = &sys_epoch_slots[slot];
    s.acquire();
    defer s.release();
    if (s.epoch != epoch or s.pins == std.math.maxInt(u32)) return false;
    s.pins += 1;
    return true;
}

fn unpinSysEpoch(slot: usize) void {
    if (slot >= MAX_SYS_EPOCHS) return;
    const s = &sys_epoch_slots[slot];
    s.acquire();
    if (s.pins == 0) {
        s.release();
        @panic("ZNNLM sys epoch pin underflow detected");
    }
    s.pins -= 1;
    s.release();
}

const RevokeStatus = enum {
    revoked,
    active_borrows,
    already_released,
};

fn revokeSysEpoch(slot: usize, expected_epoch: u64) RevokeStatus {
    if (slot >= MAX_SYS_EPOCHS or expected_epoch == 0) return .already_released;
    const s = &sys_epoch_slots[slot];
    s.acquire();
    defer s.release();
    if (s.epoch != expected_epoch) return .already_released;
    if (s.pins != 0) return .active_borrows;
    s.epoch = 0;
    s.pins = 0;
    return .revoked;
}

pub fn nowNs() u64 {
    var ts: Timespec = .{ .sec = 0, .nsec = 0 };
    if (builtin.os.tag == .linux) {
        if (std.os.linux.clock_gettime(.MONOTONIC, &ts) != 0 or ts.sec < 0 or ts.nsec < 0) return 0;
    } else {
        const c_clock_gettime = struct {
            extern fn clock_gettime(clk_id: c_int, tp: *Timespec) callconv(.c) c_int;
        }.clock_gettime;
        if (c_clock_gettime(CLOCK_MONOTONIC_ID, &ts) != 0 or ts.sec < 0 or ts.nsec < 0) return 0;
    }
    const sec_ns = std.math.mul(u64, @intCast(ts.sec), 1_000_000_000) catch return 0;
    return std.math.add(u64, sec_ns, @intCast(ts.nsec)) catch return 0;
}

pub fn nowMs() f64 {
    return @as(f64, @floatFromInt(nowNs())) / 1_000_000.0;
}

var sys_stripe_locks: [64]std.atomic.Value(u32) = @splat(std.atomic.Value(u32).init(0));

fn lockSysStripe(addr: usize) usize {
    const idx = (addr >> 6) & 63;
    var spins: u32 = 0;
    while (sys_stripe_locks[idx].cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        if (spins < 64) {
            spins += 1;
            std.atomic.spinLoopHint();
        } else {
            sysFutexWait(&sys_stripe_locks[idx], 1);
        }
    }
    return idx;
}

fn unlockSysStripe(idx: usize) void {
    sys_stripe_locks[idx].store(0, .release);
    sysFutexWakeAll(&sys_stripe_locks[idx]);
}

fn isSafeZeroInitPod(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .int, .float, .bool => true,
        .array => |a| isSafeZeroInitPod(a.child),
        .@"struct" => |s| blk: {
            if (s.layout != .@"extern" and s.layout != .@"packed") break :blk false;
            inline for (s.fields) |f| {
                if (!isSafeZeroInitPod(f.type)) break :blk false;
            }
            break :blk true;
        },
        else => false,
    };
}

pub fn OwnedSlice(comptime T: type) type {
    comptime {
        if (!isSafeZeroInitPod(T)) @compileError("OwnedSlice requires a zero-initializable POD type");
    }
    return struct {
        allocator: std.mem.Allocator,
        buf: ?[]T,
        epoch_slot: usize,
        epoch: u64,

        pub fn len(self: *const @This()) usize {
            if (!pinSysEpoch(self.epoch_slot, self.epoch)) return 0;
            defer unpinSysEpoch(self.epoch_slot);
            const b = self.buf orelse return 0;
            return b.len;
        }

        pub fn at(self: *const @This(), index: usize) error{ Released, OutOfBounds }!T {
            if (!pinSysEpoch(self.epoch_slot, self.epoch)) return error.Released;
            defer unpinSysEpoch(self.epoch_slot);
            const b = self.buf orelse return error.Released;
            if (index >= b.len) return error.OutOfBounds;
            const stripe = lockSysStripe(@intFromPtr(&b[index]));
            defer unlockSysStripe(stripe);
            return b[index];
        }

        pub fn set(self: *@This(), index: usize, value: T) error{ Released, OutOfBounds }!void {
            if (!pinSysEpoch(self.epoch_slot, self.epoch)) return error.Released;
            defer unpinSysEpoch(self.epoch_slot);
            const b = self.buf orelse return error.Released;
            if (index >= b.len) return error.OutOfBounds;
            const stripe = lockSysStripe(@intFromPtr(&b[index]));
            defer unlockSysStripe(stripe);
            b[index] = value;
        }

        pub fn releaseChecked(self: *@This()) error{ ActiveBorrows, Released }!void {
            switch (revokeSysEpoch(self.epoch_slot, self.epoch)) {
                .revoked => {},
                .active_borrows => return error.ActiveBorrows,
                .already_released => return error.Released,
            }
            const b = self.buf orelse return;
            self.buf = null;
            std.crypto.secureZero(u8, std.mem.sliceAsBytes(b));
            self.allocator.free(b);
        }
    };
}

pub fn allocZeroedChecked(comptime T: type, allocator: std.mem.Allocator, count: usize) AllocError!OwnedSlice(T) {
    comptime {
        if (!isSafeZeroInitPod(T)) @compileError("allocZeroedChecked requires a zero-initializable POD type");
    }
    if (count == 0 or @sizeOf(T) == 0) return error.InvalidSize;
    const bytes = std.math.mul(usize, count, @sizeOf(T)) catch return error.Overflow;
    if (bytes > MAX_SAFE_ALLOC_BYTES) return error.LimitExceeded;
    const reg = try registerSysEpoch();
    errdefer _ = revokeSysEpoch(reg.slot, reg.epoch);
    const mem = allocator.alloc(T, count) catch return error.OutOfMemory;
    @memset(std.mem.sliceAsBytes(mem), 0);
    return .{ .allocator = allocator, .buf = mem, .epoch_slot = reg.slot, .epoch = reg.epoch };
}

fn fillOsRandom(buf: []u8) void {
    if (buf.len == 0) return;
    if (builtin.os.tag == .linux) {
        var off: usize = 0;
        while (off < buf.len) {
            const rc = std.os.linux.getrandom(buf.ptr + off, buf.len - off, 0);
            const signed: isize = @bitCast(rc);
            if (signed < 0) {
                if (signed == -4) continue;
                @panic("ZNNLM OS getrandom failed");
            }
            if (rc == 0) @panic("ZNNLM OS getrandom returned zero bytes");
            off += rc;
        }
        return;
    }
    if (builtin.os.tag == .macos or builtin.os.tag == .freebsd or builtin.os.tag == .netbsd or builtin.os.tag == .openbsd) {
        const bsd = struct {
            extern fn arc4random_buf(ptr: [*]u8, nbytes: usize) callconv(.c) void;
        };
        bsd.arc4random_buf(buf.ptr, buf.len);
        return;
    }
    if (builtin.os.tag == .windows) {
        const win = struct {
            extern "bcrypt" fn BCryptGenRandom(hAlgorithm: ?*anyopaque, pbBuffer: [*]u8, cbBuffer: u32, dwFlags: u32) callconv(.winapi) i32;
        };
        var off: usize = 0;
        while (off < buf.len) {
            const chunk: u32 = @intCast(@min(buf.len - off, 0x4000_0000));
            if (win.BCryptGenRandom(null, buf.ptr + off, chunk, 2) < 0) @panic("ZNNLM Windows CSPRNG failed");
            off += chunk;
        }
        return;
    }
    if (@hasDecl(std.crypto, "random")) {
        std.crypto.random.bytes(buf);
        return;
    }
    @panic("ZNNLM OS CSPRNG unavailable");
}

pub fn randomBytes(out: []u8) void {
    fillOsRandom(out);
}

pub inline fn insecureSplitmix64(state: *u64) u64 {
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

test "OwnedSlice lifecycle and double release" {
    var slice = try allocZeroedChecked(u64, std.testing.allocator, 8);
    try slice.set(0, 42);
    try std.testing.expectEqual(@as(u64, 42), try slice.at(0));
    try std.testing.expectError(error.OutOfBounds, slice.at(8));
    try slice.releaseChecked();
    try std.testing.expectError(error.Released, slice.releaseChecked());
    try std.testing.expectError(error.Released, slice.at(0));
}
