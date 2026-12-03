const std = @import("std");

pub const ZNNLM_ABI_MAGIC: u32 = 0x5A4E4E4C;
pub const MIN_SAFE_ADDR: usize = 4096;

pub const HeapOwner = enum(u32) {
    unknown = 0,
    zig_allocator = 1,
    nim_orc = 2,
    borrowed_readonly = 3,
};

pub const GuardError = error{
    NullPointer,
    InvalidLowAddress,
    MisalignedPointer,
    OutOfBounds,
    CorruptedAbiCanary,
    CrossHeapOwnershipViolation,
    NimRuntimeNotInitialized,
    UseAfterSink,
    NimLibraryException,
};

pub fn Distinct(comptime Tag: type, comptime T: type) type {
    return struct {
        value: T,
        pub const marker = Tag;

        pub inline fn wrap(v: T) @This() {
            return .{ .value = v };
        }

        pub inline fn unwrap(self: @This()) T {
            return self.value;
        }
    };
}

pub const UntrustedTag = struct {};
pub const SafeSqlTag = struct {};
pub const VerifiedUrlTag = struct {};
pub const CentsTag = struct {};

pub const UntrustedBytes = Distinct(UntrustedTag, []const u8);
pub const SafeSql = Distinct(SafeSqlTag, []const u8);
pub const VerifiedUrl = Distinct(VerifiedUrlTag, []const u8);
pub const Cents = Distinct(CentsTag, u64);

pub inline fn requires(condition: bool) void {
    if (!condition) @panic("ZNNLM contract requires violated");
}

pub inline fn ensures(condition: bool) void {
    if (!condition) @panic("ZNNLM contract ensures violated");
}

pub inline fn invariant(condition: bool) void {
    if (!condition) @panic("ZNNLM contract invariant violated");
}

pub inline fn old(value: anytype) @TypeOf(value) {
    return value;
}

pub fn validateRawAddress(comptime T: type, addr: usize) GuardError!void {
    if (addr == 0) return error.NullPointer;
    if (addr < MIN_SAFE_ADDR) return error.InvalidLowAddress;
    if (addr % @alignOf(T) != 0) return error.MisalignedPointer;
}

pub fn SafePtr(comptime T: type) type {
    return struct {
        raw: *T,
        owner: HeapOwner,
        canary: u32 = ZNNLM_ABI_MAGIC,
        alive: bool = true,

        pub fn fromAddress(addr: usize, owner: HeapOwner) GuardError!@This() {
            try validateRawAddress(T, addr);
            return .{
                .raw = @ptrFromInt(addr),
                .owner = owner,
                .canary = ZNNLM_ABI_MAGIC,
                .alive = true,
            };
        }

        pub fn read(self: *const @This()) GuardError!T {
            if (self.canary != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            if (!self.alive) return error.UseAfterSink;
            try validateRawAddress(T, @intFromPtr(self.raw));
            return self.raw.*;
        }

        pub fn write(self: *@This(), value: T) GuardError!void {
            if (self.canary != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            if (!self.alive) return error.UseAfterSink;
            if (self.owner == .borrowed_readonly) return error.CrossHeapOwnershipViolation;
            try validateRawAddress(T, @intFromPtr(self.raw));
            self.raw.* = value;
        }
    };
}

pub fn AbiSlice(comptime T: type) type {
    return extern struct {
        addr: usize,
        len: usize,
        owner: u32,
        canary: u32,

        pub fn fromZigSlice(slice: []T) @This() {
            return .{
                .addr = if (slice.len == 0) 0 else @intFromPtr(slice.ptr),
                .len = slice.len,
                .owner = @intFromEnum(HeapOwner.zig_allocator),
                .canary = ZNNLM_ABI_MAGIC,
            };
        }

        pub fn verify(self: @This()) GuardError!void {
            if (self.canary != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            if (self.len > 0) try validateRawAddress(T, self.addr);
        }

        pub fn at(self: @This(), index: usize) GuardError!T {
            try self.verify();
            if (index >= self.len) return error.OutOfBounds;
            const base: [*]const T = @ptrFromInt(self.addr);
            return base[index];
        }

        pub fn assertOwner(self: @This(), expected: HeapOwner) GuardError!void {
            try self.verify();
            if (self.owner != @intFromEnum(expected)) return error.CrossHeapOwnershipViolation;
        }
    };
}

pub fn NimCallResult(comptime T: type) type {
    return extern struct {
        ok: bool,
        err_code: u32,
        canary: u32,
        value: T,

        pub fn unwrap(self: @This()) GuardError!T {
            if (self.canary != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            if (!self.ok) return error.NimLibraryException;
            return self.value;
        }
    };
}

pub const NimRuntimeGuard = struct {
    initialized: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

    pub fn initOnce(self: *NimRuntimeGuard, nim_main: *const fn () callconv(.c) void) void {
        if (!self.initialized.swap(true, .acq_rel)) {
            nim_main();
        }
    }

    pub fn ensureReady(self: *const NimRuntimeGuard) GuardError!void {
        if (!self.initialized.load(.acquire)) return error.NimRuntimeNotInitialized;
    }
};

pub fn LinearBuffer(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        items: []T,
        owner: HeapOwner = .zig_allocator,
        canary: u32 = ZNNLM_ABI_MAGIC,
        moved: bool = false,

        pub fn init(allocator: std.mem.Allocator, len: usize) !@This() {
            requires(len > 0);
            const slice = try allocator.alloc(T, len);
            return .{
                .allocator = allocator,
                .items = slice,
                .owner = .zig_allocator,
                .canary = ZNNLM_ABI_MAGIC,
                .moved = false,
            };
        }

        pub fn at(self: *const @This(), index: usize) GuardError!T {
            if (self.canary != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            if (self.moved) return error.UseAfterSink;
            if (index >= self.items.len) return error.OutOfBounds;
            return self.items[index];
        }

        pub fn toAbiSlice(self: *const @This()) GuardError!AbiSlice(T) {
            if (self.canary != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            if (self.moved) return error.UseAfterSink;
            return AbiSlice(T).fromZigSlice(self.items);
        }

        pub fn sink(self: *@This()) GuardError!@This() {
            if (self.canary != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            if (self.moved) return error.UseAfterSink;
            self.moved = true;
            return .{
                .allocator = self.allocator,
                .items = self.items,
                .owner = self.owner,
                .canary = ZNNLM_ABI_MAGIC,
                .moved = false,
            };
        }

        pub fn destroy(self: *@This()) void {
            if (self.canary == ZNNLM_ABI_MAGIC and !self.moved and self.owner == .zig_allocator) {
                self.allocator.free(self.items);
                self.moved = true;
                self.canary = 0;
            }
        }
    };
}

pub fn validateHttpsEgress(raw: UntrustedBytes, allowed_prefix: []const u8) error{BlockedEgressHost}!VerifiedUrl {
    const bytes = raw.unwrap();
    if (std.mem.indexOf(u8, bytes, "169.254.169.254") != null) return error.BlockedEgressHost;
    if (std.mem.indexOf(u8, bytes, "127.0.0.1") != null) return error.BlockedEgressHost;
    if (std.mem.indexOf(u8, bytes, "localhost") != null) return error.BlockedEgressHost;
    if (!std.mem.startsWith(u8, bytes, allowed_prefix)) return error.BlockedEgressHost;
    return VerifiedUrl.wrap(bytes);
}

pub fn transfer(from: *Cents, to: *Cents, amount: Cents) error{ InsufficientFunds, OverflowDetected }!void {
    const a = amount.unwrap();
    requires(a > 0);
    if (from.unwrap() < a) return error.InsufficientFunds;
    const old_from = old(from.unwrap());
    const old_to = old(to.unwrap());
    const next_to = std.math.add(u64, old_to, a) catch return error.OverflowDetected;
    from.* = Cents.wrap(old_from - a);
    to.* = Cents.wrap(next_to);
    ensures(from.unwrap() + to.unwrap() == old_from + old_to);
}
