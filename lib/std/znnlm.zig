const std = @import("std");
const builtin = @import("builtin");

const FUTEX_WAIT_PRIVATE: usize = 128;
const FUTEX_WAKE_PRIVATE: usize = 129;

fn onceWait(state: *const std.atomic.Value(u32), expect: u32) void {
    if (builtin.os.tag == .linux) {
        _ = std.os.linux.syscall6(.futex, @intFromPtr(&state.raw), FUTEX_WAIT_PRIVATE, @as(usize, expect), 0, 0, 0);
    } else {
        std.Thread.yield() catch std.atomic.spinLoopHint();
    }
}

fn onceWakeAll(state: *const std.atomic.Value(u32)) void {
    if (builtin.os.tag == .linux) {
        _ = std.os.linux.syscall3(.futex, @intFromPtr(&state.raw), FUTEX_WAKE_PRIVATE, std.math.maxInt(u32));
    }
}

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

var seal_key: [32]u8 = undefined;
var seal_key_state = std.atomic.Value(u64).init(0);
pub const MAX_ACTIVE_EPOCHS: usize = 4096;

const EpochSlot = struct {
    lock: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    epoch: u64 = 0,
    pins: u32 = 0,

    fn acquire(self: *EpochSlot) void {
        var spins: u32 = 0;
        while (self.lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
            if (spins < 64) {
                spins += 1;
                std.atomic.spinLoopHint();
            } else {
                onceWait(&self.lock, 1);
            }
        }
    }

    fn release(self: *EpochSlot) void {
        self.lock.store(0, .release);
        onceWakeAll(&self.lock);
    }
};

const EPOCH_SLOT_BITS: u6 = 12;
const EPOCH_SLOT_MASK: u64 = (@as(u64, 1) << EPOCH_SLOT_BITS) - 1;
var next_buffer_epoch = std.atomic.Value(u64).init(1);
var active_epoch_slots: [MAX_ACTIVE_EPOCHS]EpochSlot = @splat(.{});

fn packBufferEpoch(slot: usize, gen: u64) u64 {
    return (gen << EPOCH_SLOT_BITS) | (@as(u64, @intCast(slot)) & EPOCH_SLOT_MASK);
}

pub fn activeEpochCount() usize {
    var count: usize = 0;
    for (&active_epoch_slots) |*s| {
        s.acquire();
        if (s.epoch != 0) count += 1;
        s.release();
    }
    return count;
}

fn registerBufferEpoch() GuardError!struct { slot: usize, epoch: u64 } {
    const gen = next_buffer_epoch.fetchAdd(1, .acq_rel);
    const gen_shift: u6 = @intCast(64 - @as(u32, EPOCH_SLOT_BITS));
    if (gen == 0 or (gen >> gen_shift) != 0) return error.OutOfBounds;
    const start: usize = @intCast(gen % MAX_ACTIVE_EPOCHS);
    for (0..MAX_ACTIVE_EPOCHS) |off| {
        const i = (start + off) % MAX_ACTIVE_EPOCHS;
        const s = &active_epoch_slots[i];
        s.acquire();
        if (s.epoch == 0 and s.pins == 0) {
            const packed_epoch = packBufferEpoch(i, gen);
            s.epoch = packed_epoch;
            s.pins = 0;
            s.release();
            return .{ .slot = i, .epoch = packed_epoch };
        }
        s.release();
    }
    return error.OutOfBounds;
}

fn pinBufferEpoch(epoch: u64) ?usize {
    if (epoch == 0) return null;
    const slot: usize = @intCast(epoch & EPOCH_SLOT_MASK);
    if (slot >= MAX_ACTIVE_EPOCHS) return null;
    const s = &active_epoch_slots[slot];
    s.acquire();
    defer s.release();
    if (s.epoch == epoch and s.pins < std.math.maxInt(u32)) {
        s.pins += 1;
        return slot;
    }
    return null;
}

fn unpinBufferEpochChecked(slot: usize, epoch: u64) bool {
    if (slot >= MAX_ACTIVE_EPOCHS or epoch == 0) return false;
    const s = &active_epoch_slots[slot];
    s.acquire();
    defer s.release();
    if (s.epoch != epoch or s.pins == 0) return false;
    s.pins -= 1;
    return true;
}

fn unpinBufferEpoch(slot: usize) void {
    if (slot >= MAX_ACTIVE_EPOCHS) return;
    const s = &active_epoch_slots[slot];
    s.acquire();
    if (s.pins == 0) {
        s.release();
        @panic("ZNNLM epoch pin underflow detected");
    }
    s.pins -= 1;
    s.release();
}

const EpochRevokeStatus = enum {
    revoked,
    active_pins,
    already_revoked,
};

fn revokeBufferEpoch(slot: usize, expected_epoch: u64) EpochRevokeStatus {
    if (slot >= MAX_ACTIVE_EPOCHS or expected_epoch == 0) return .already_revoked;
    const s = &active_epoch_slots[slot];
    s.acquire();
    defer s.release();
    if (s.epoch != expected_epoch) return .already_revoked;
    if (s.pins != 0) return .active_pins;
    s.epoch = 0;
    s.pins = 0;
    return .revoked;
}

fn isBufferEpochActive(epoch: u64) bool {
    const slot = pinBufferEpoch(epoch) orelse return false;
    unpinBufferEpoch(slot);
    return true;
}

fn currentSealPid() i32 {
    return switch (builtin.os.tag) {
        .linux => std.os.linux.getpid(),
        .macos, .freebsd, .netbsd, .openbsd => @intCast(std.posix.system.getpid()),
        .windows => @bitCast(std.os.windows.GetCurrentProcessId()),
        else => 0,
    };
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

fn packSealState(status: u2, pid: i32) u64 {
    return (@as(u64, status) << 32) | @as(u64, @as(u32, @bitCast(pid)));
}

fn getSealKey() *const [32]u8 {
    const pid = currentSealPid();
    const ready = packSealState(2, pid);
    if (seal_key_state.load(.acquire) == ready) {
        return &seal_key;
    }
    const init_tok = packSealState(1, pid);
    while (true) {
        const cur = seal_key_state.load(.acquire);
        if (cur == ready) return &seal_key;
        if (cur != init_tok and seal_key_state.cmpxchgStrong(cur, init_tok, .acq_rel, .acquire) == null) {
            fillOsRandom(&seal_key);
            seal_key_state.store(ready, .release);
            return &seal_key;
        }
        std.Thread.yield() catch std.atomic.spinLoopHint();
    }
}

fn computeTrustMac(comptime Tag: type, bytes: []const u8) [32]u8 {
    var mac: [32]u8 = undefined;
    var h = std.crypto.auth.hmac.sha2.HmacSha256.init(getSealKey());
    h.update(@typeName(Tag));
    h.update(&[_]u8{0});
    h.update(bytes);
    h.final(&mac);
    return mac;
}

pub fn TrustedDistinct(comptime Tag: type) type {
    return struct {
        buf: [2048]u8,
        len: usize,
        mac: [32]u8,
        pub const marker = Tag;

        fn wrapInternal(v: []const u8) error{BlockedEgressHost}!@This() {
            if (v.len > 2048) return error.BlockedEgressHost;
            var out: @This() = .{
                .buf = @splat(0),
                .len = v.len,
                .mac = computeTrustMac(Tag, v),
            };
            @memcpy(out.buf[0..v.len], v);
            return out;
        }

        pub fn unwrap(self: *const @This()) error{InvalidTrustSeal}![]const u8 {
            if (self.len > self.buf.len) return error.InvalidTrustSeal;
            const slice = self.buf[0..self.len];
            const expected = computeTrustMac(Tag, slice);
            if (!std.crypto.timing_safe.eql([32]u8, self.mac, expected)) return error.InvalidTrustSeal;
            return slice;
        }
    };
}

pub const UntrustedBytes = Distinct(UntrustedTag, []const u8);
pub const SafeSql = TrustedDistinct(SafeSqlTag);
pub const VerifiedUrl = TrustedDistinct(VerifiedUrlTag);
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

fn computePtrMac(comptime T: type, addr: usize, owner: HeapOwner, epoch: u64, alive: bool) [32]u8 {
    var mac: [32]u8 = undefined;
    var h = std.crypto.auth.hmac.sha2.HmacSha256.init(getSealKey());
    var buf: [37]u8 = undefined;
    @memcpy(buf[0..4], "ptr\x00");
    std.mem.writeInt(u64, buf[4..12], @intCast(addr), .big);
    std.mem.writeInt(u32, buf[12..16], @intFromEnum(owner), .big);
    std.mem.writeInt(u64, buf[16..24], @sizeOf(T), .big);
    std.mem.writeInt(u32, buf[24..28], @alignOf(T), .big);
    std.mem.writeInt(u64, buf[28..36], epoch, .big);
    buf[36] = @intFromBool(alive);
    h.update(&buf);
    h.update(@typeName(T));
    h.final(&mac);
    return mac;
}

var ptr_stripe_locks: [64]std.atomic.Value(u32) = @splat(std.atomic.Value(u32).init(0));

fn lockPtrStripe(addr: usize) usize {
    const idx = (addr >> 6) & 63;
    var spins: u32 = 0;
    while (ptr_stripe_locks[idx].cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        if (spins < 64) {
            spins += 1;
            std.atomic.spinLoopHint();
        } else {
            onceWait(&ptr_stripe_locks[idx], 1);
        }
    }
    return idx;
}

fn unlockPtrStripe(idx: usize) void {
    ptr_stripe_locks[idx].store(0, .release);
    onceWakeAll(&ptr_stripe_locks[idx]);
}

export fn znnlm_lock_ptr_stripe(addr: usize) callconv(.c) usize {
    return lockPtrStripe(addr);
}

export fn znnlm_unlock_ptr_stripe(idx: usize) callconv(.c) void {
    if (idx < ptr_stripe_locks.len) unlockPtrStripe(idx);
}

pub fn SafePtr(comptime T: type) type {
    return struct {
        raw: *T,
        owner: HeapOwner,
        epoch: u64,
        canary: u32 = ZNNLM_ABI_MAGIC,
        alive: bool = true,
        mac: [32]u8,

        fn fromAddressInternal(addr: usize, owner: HeapOwner, epoch: u64) GuardError!@This() {
            if (epoch == 0) return error.UseAfterSink;
            try validateRawAddress(T, addr);
            return .{
                .raw = @ptrFromInt(addr),
                .owner = owner,
                .epoch = epoch,
                .canary = ZNNLM_ABI_MAGIC,
                .alive = true,
                .mac = computePtrMac(T, addr, owner, epoch, true),
            };
        }

        pub fn read(self: *const @This()) GuardError!T {
            if (self.canary != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            if (!self.alive) return error.UseAfterSink;
            const slot = pinBufferEpoch(self.epoch) orelse return error.UseAfterSink;
            defer unpinBufferEpoch(slot);
            const addr = @intFromPtr(self.raw);
            if (!std.crypto.timing_safe.eql([32]u8, self.mac, computePtrMac(T, addr, self.owner, self.epoch, self.alive))) {
                return error.CorruptedAbiCanary;
            }
            try validateRawAddress(T, addr);
            const stripe = lockPtrStripe(addr);
            defer unlockPtrStripe(stripe);
            return self.raw.*;
        }

        pub fn write(self: *@This(), value: T) GuardError!void {
            if (self.canary != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            if (!self.alive) return error.UseAfterSink;
            if (self.owner == .borrowed_readonly) return error.CrossHeapOwnershipViolation;
            const slot = pinBufferEpoch(self.epoch) orelse return error.UseAfterSink;
            defer unpinBufferEpoch(slot);
            const addr = @intFromPtr(self.raw);
            if (!std.crypto.timing_safe.eql([32]u8, self.mac, computePtrMac(T, addr, self.owner, self.epoch, self.alive))) {
                return error.CorruptedAbiCanary;
            }
            try validateRawAddress(T, addr);
            const stripe = lockPtrStripe(addr);
            defer unlockPtrStripe(stripe);
            self.raw.* = value;
        }
    };
}

fn isSafePodType(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .bool => true,
        .int => |info| info.bits == 8 or info.bits == 16 or info.bits == 32 or info.bits == 64 or info.bits == 128,
        .float => |info| info.bits == 32 or info.bits == 64,
        .array => |a| a.len > 0 and isSafePodType(a.child),
        .@"struct" => |s| blk: {
            if (s.layout != .@"extern") break :blk false;
            inline for (s.fields) |f| {
                if (!isSafePodType(f.type)) break :blk false;
            }
            break :blk true;
        },
        else => false,
    };
}

fn fnvMix32(h: u32, v: u32) u32 {
    return (h ^ v) *% 0x01000193;
}

fn abiTypeKind(comptime T: type) u32 {
    const res = comptime blk: {
        if (!isSafePodType(T)) break :blk @as(u32, 0);
        var h: u32 = 0x811c9dc5;
        switch (@typeInfo(T)) {
            .bool => h = fnvMix32(h, 1),
            .int => |info| {
                h = fnvMix32(h, if (info.signedness == .signed) 2 else 3);
                h = fnvMix32(h, @as(u32, info.bits));
            },
            .float => |info| {
                h = fnvMix32(h, 4);
                h = fnvMix32(h, @as(u32, info.bits));
            },
            .array => |a| {
                h = fnvMix32(h, 5);
                h = fnvMix32(h, @as(u32, @intCast(a.len)));
                h = fnvMix32(h, abiTypeKind(a.child));
            },
            .@"struct" => |s| {
                h = fnvMix32(h, 6);
                h = fnvMix32(h, @as(u32, @intCast(@sizeOf(T))));
                h = fnvMix32(h, @as(u32, @intCast(@alignOf(T))));
                h = fnvMix32(h, @as(u32, @intCast(s.fields.len)));
                for (s.fields) |f| {
                    h = fnvMix32(h, @as(u32, @intCast(@offsetOf(T, f.name))));
                    h = fnvMix32(h, @as(u32, @intCast(@sizeOf(f.type))));
                    h = fnvMix32(h, @as(u32, @intCast(@alignOf(f.type))));
                    h = fnvMix32(h, abiTypeKind(f.type));
                }
            },
            else => break :blk @as(u32, 0),
        }
        break :blk if (h == 0) @as(u32, 1) else h;
    };
    return res;
}

fn computeSliceMac(addr: usize, len: usize, elem_size: usize, elem_align: u32, type_kind: u32, owner: u32, epoch: u64) [32]u8 {
    var mac: [32]u8 = undefined;
    var h = std.crypto.auth.hmac.sha2.HmacSha256.init(getSealKey());
    var buf: [48]u8 = undefined;
    @memcpy(buf[0..4], "slc\x00");
    std.mem.writeInt(u64, buf[4..12], @intCast(addr), .big);
    std.mem.writeInt(u64, buf[12..20], @intCast(len), .big);
    std.mem.writeInt(u64, buf[20..28], @intCast(elem_size), .big);
    std.mem.writeInt(u32, buf[28..32], elem_align, .big);
    std.mem.writeInt(u32, buf[32..36], type_kind, .big);
    std.mem.writeInt(u32, buf[36..40], owner, .big);
    std.mem.writeInt(u64, buf[40..48], epoch, .big);
    h.update(&buf);
    h.final(&mac);
    return mac;
}

export fn znnlm_pin_slice_mac(addr: usize, len: usize, elem_size: usize, elem_align: u32, type_kind: u32, owner: u32, epoch: u64, mac_ptr: ?*const [32]u8) callconv(.c) i32 {
    const mac = mac_ptr orelse return -1;
    if (type_kind == 0) return -1;
    const slot = pinBufferEpoch(epoch) orelse return -1;
    const expected = computeSliceMac(addr, len, elem_size, elem_align, type_kind, owner, epoch);
    if (!std.crypto.timing_safe.eql([32]u8, mac.*, expected)) {
        unpinBufferEpoch(slot);
        return -1;
    }
    return @intCast(slot);
}

export fn znnlm_unpin_slice_checked(slot: i32, epoch: u64) callconv(.c) bool {
    if (slot < 0 or epoch == 0) return false;
    return unpinBufferEpochChecked(@intCast(slot), epoch);
}

export fn znnlm_verify_slice_mac(addr: usize, len: usize, elem_size: usize, elem_align: u32, type_kind: u32, owner: u32, epoch: u64, mac_ptr: ?*const [32]u8) callconv(.c) bool {
    const slot = znnlm_pin_slice_mac(addr, len, elem_size, elem_align, type_kind, owner, epoch, mac_ptr);
    if (slot < 0) return false;
    return znnlm_unpin_slice_checked(slot, epoch);
}

comptime {
    _ = znnlm_pin_slice_mac;
    _ = znnlm_unpin_slice_checked;
    _ = znnlm_verify_slice_mac;
}

pub fn AbiSlice(comptime T: type) type {
    comptime {
        if (abiTypeKind(T) == 0) @compileError("AbiSlice forbids pointer or non-data element types");
    }
    return extern struct {
        addr: usize,
        len: usize,
        elem_size: usize,
        elem_align: u32,
        type_kind: u32,
        owner: u32,
        canary: u32,
        epoch: u64,
        mac: [32]u8,

        fn fromLinearSlice(slice: []T, epoch: u64) @This() {
            const addr: usize = if (slice.len == 0) 0 else @intFromPtr(slice.ptr);
            const owner: u32 = @intFromEnum(HeapOwner.zig_allocator);
            const tk = abiTypeKind(T);
            return .{
                .addr = addr,
                .len = slice.len,
                .elem_size = @sizeOf(T),
                .elem_align = @alignOf(T),
                .type_kind = tk,
                .owner = owner,
                .canary = ZNNLM_ABI_MAGIC,
                .epoch = epoch,
                .mac = computeSliceMac(addr, slice.len, @sizeOf(T), @alignOf(T), tk, owner, epoch),
            };
        }

        fn verifyAndPin(self: @This()) GuardError!usize {
            if (self.canary != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            if (self.elem_size != @sizeOf(T) or self.elem_align != @alignOf(T) or self.type_kind != abiTypeKind(T)) {
                return error.CorruptedAbiCanary;
            }
            const slot = pinBufferEpoch(self.epoch) orelse return error.UseAfterSink;
            const expected = computeSliceMac(self.addr, self.len, self.elem_size, self.elem_align, self.type_kind, self.owner, self.epoch);
            if (!std.crypto.timing_safe.eql([32]u8, self.mac, expected)) {
                unpinBufferEpoch(slot);
                return error.CorruptedAbiCanary;
            }
            if (self.len > 0) {
                validateRawAddress(T, self.addr) catch |e| {
                    unpinBufferEpoch(slot);
                    return e;
                };
                const byte_len = std.math.mul(usize, self.len, @sizeOf(T)) catch {
                    unpinBufferEpoch(slot);
                    return error.OutOfBounds;
                };
                _ = std.math.add(usize, self.addr, byte_len) catch {
                    unpinBufferEpoch(slot);
                    return error.OutOfBounds;
                };
            }
            return slot;
        }

        pub fn verify(self: @This()) GuardError!void {
            const slot = try self.verifyAndPin();
            unpinBufferEpoch(slot);
        }

        pub fn at(self: @This(), index: usize) GuardError!T {
            const slot = try self.verifyAndPin();
            defer unpinBufferEpoch(slot);
            if (index >= self.len) return error.OutOfBounds;
            const base: [*]const T = @ptrFromInt(self.addr);
            const stripe = lockPtrStripe(@intFromPtr(&base[index]));
            defer unlockPtrStripe(stripe);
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
    state: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),

    pub fn initOnce(self: *NimRuntimeGuard, nim_main: *const fn () callconv(.c) void) void {
        if (self.state.load(.acquire) == 2) return;
        if (self.state.cmpxchgStrong(0, 1, .acq_rel, .acquire) == null) {
            nim_main();
            self.state.store(2, .release);
            onceWakeAll(&self.state);
            return;
        }
        while (self.state.load(.acquire) != 2) onceWait(&self.state, 1);
    }

    pub fn ensureReady(self: *const NimRuntimeGuard) GuardError!void {
        if (self.state.load(.acquire) != 2) return error.NimRuntimeNotInitialized;
    }
};

pub fn LinearBuffer(comptime T: type) type {
    comptime {
        if (!isSafePodType(T)) @compileError("LinearBuffer requires a zero-initializable POD type");
    }
    return struct {
        allocator: std.mem.Allocator,
        items: []T,
        owner: HeapOwner = .zig_allocator,
        epoch_slot: usize,
        epoch: u64,
        canary: std.atomic.Value(u32) = std.atomic.Value(u32).init(ZNNLM_ABI_MAGIC),
        active_borrows: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),

        const MOVED_BIT: u32 = 0x8000_0000;
        const CLOSING_BIT: u32 = 0x4000_0000;
        const COUNT_MASK: u32 = 0x3FFF_FFFF;
        pub const MAX_LINEAR_BUFFER_BYTES: usize = 256 * 1024 * 1024;

        pub fn init(allocator: std.mem.Allocator, len: usize) !@This() {
            if (len == 0 or @sizeOf(T) == 0) return error.OutOfBounds;
            const total_bytes = std.math.mul(usize, len, @sizeOf(T)) catch return error.OutOfBounds;
            if (total_bytes > MAX_LINEAR_BUFFER_BYTES) return error.OutOfBounds;
            const reg = try registerBufferEpoch();
            errdefer _ = revokeBufferEpoch(reg.slot, reg.epoch);
            const slice = try allocator.alloc(T, len);
            @memset(std.mem.sliceAsBytes(slice), 0);
            return .{
                .allocator = allocator,
                .items = slice,
                .epoch_slot = reg.slot,
                .epoch = reg.epoch,
                .owner = .zig_allocator,
                .canary = std.atomic.Value(u32).init(ZNNLM_ABI_MAGIC),
                .active_borrows = std.atomic.Value(u32).init(0),
            };
        }

        pub fn at(self: *@This(), index: usize) GuardError!T {
            if (self.canary.load(.acquire) != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            const slot = pinBufferEpoch(self.epoch) orelse return error.UseAfterSink;
            defer unpinBufferEpoch(slot);
            while (true) {
                const cur = self.active_borrows.load(.acquire);
                if ((cur & MOVED_BIT) != 0) return error.UseAfterSink;
                if ((cur & CLOSING_BIT) != 0) return error.CrossHeapOwnershipViolation;
                if ((cur & COUNT_MASK) == COUNT_MASK) return error.OutOfBounds;
                if (self.active_borrows.cmpxchgWeak(cur, cur + 1, .acq_rel, .acquire) == null) break;
            }
            defer _ = self.active_borrows.fetchSub(1, .acq_rel);
            if (index >= self.items.len) return error.OutOfBounds;
            const stripe = lockPtrStripe(@intFromPtr(&self.items[index]));
            defer unlockPtrStripe(stripe);
            return self.items[index];
        }

        pub fn withAbiSlice(self: *@This(), comptime R: type, callback: *const fn (AbiSlice(T)) R) GuardError!R {
            if (self.canary.load(.acquire) != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            const slot = pinBufferEpoch(self.epoch) orelse return error.UseAfterSink;
            defer unpinBufferEpoch(slot);
            while (true) {
                const cur = self.active_borrows.load(.acquire);
                if ((cur & MOVED_BIT) != 0) return error.UseAfterSink;
                if ((cur & CLOSING_BIT) != 0) return error.CrossHeapOwnershipViolation;
                if ((cur & COUNT_MASK) == COUNT_MASK) return error.OutOfBounds;
                if (self.active_borrows.cmpxchgWeak(cur, cur + 1, .acq_rel, .acquire) == null) break;
            }
            defer _ = self.active_borrows.fetchSub(1, .acq_rel);
            return callback(AbiSlice(T).fromLinearSlice(self.items, self.epoch));
        }

        pub fn elemPtr(self: *@This(), index: usize) GuardError!SafePtr(T) {
            if (self.canary.load(.acquire) != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            const slot = pinBufferEpoch(self.epoch) orelse return error.UseAfterSink;
            defer unpinBufferEpoch(slot);
            while (true) {
                const cur = self.active_borrows.load(.acquire);
                if ((cur & MOVED_BIT) != 0) return error.UseAfterSink;
                if ((cur & CLOSING_BIT) != 0) return error.CrossHeapOwnershipViolation;
                if ((cur & COUNT_MASK) == COUNT_MASK) return error.OutOfBounds;
                if (self.active_borrows.cmpxchgWeak(cur, cur + 1, .acq_rel, .acquire) == null) break;
            }
            defer _ = self.active_borrows.fetchSub(1, .acq_rel);
            if (index >= self.items.len) return error.OutOfBounds;
            return SafePtr(T).fromAddressInternal(@intFromPtr(&self.items[index]), self.owner, self.epoch);
        }

        pub fn sink(self: *@This()) GuardError!@This() {
            if (self.canary.load(.acquire) != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            const prev = self.active_borrows.cmpxchgStrong(0, CLOSING_BIT, .acq_rel, .acquire);
            if (prev) |cur| {
                if ((cur & MOVED_BIT) != 0) return error.UseAfterSink;
                return error.CrossHeapOwnershipViolation;
            }
            const next_reg = registerBufferEpoch() catch |err| {
                self.active_borrows.store(0, .release);
                return err;
            };
            switch (revokeBufferEpoch(self.epoch_slot, self.epoch)) {
                .revoked => {},
                .active_pins => {
                    _ = revokeBufferEpoch(next_reg.slot, next_reg.epoch);
                    self.active_borrows.store(0, .release);
                    return error.CrossHeapOwnershipViolation;
                },
                .already_revoked => {
                    _ = revokeBufferEpoch(next_reg.slot, next_reg.epoch);
                    self.active_borrows.store(MOVED_BIT, .release);
                    return error.UseAfterSink;
                },
            }
            self.active_borrows.store(MOVED_BIT, .release);
            return .{
                .allocator = self.allocator,
                .items = self.items,
                .owner = self.owner,
                .epoch_slot = next_reg.slot,
                .epoch = next_reg.epoch,
                .canary = std.atomic.Value(u32).init(ZNNLM_ABI_MAGIC),
                .active_borrows = std.atomic.Value(u32).init(0),
            };
        }

        pub fn destroy(self: *@This()) GuardError!void {
            if (self.canary.load(.acquire) != ZNNLM_ABI_MAGIC) return error.CorruptedAbiCanary;
            if (self.owner != .zig_allocator) return error.CrossHeapOwnershipViolation;
            const prev = self.active_borrows.cmpxchgStrong(0, CLOSING_BIT, .acq_rel, .acquire);
            if (prev) |cur| {
                if ((cur & MOVED_BIT) != 0) return error.UseAfterSink;
                return error.CrossHeapOwnershipViolation;
            }
            switch (revokeBufferEpoch(self.epoch_slot, self.epoch)) {
                .revoked => {},
                .active_pins => {
                    self.active_borrows.store(0, .release);
                    return error.CrossHeapOwnershipViolation;
                },
                .already_revoked => {
                    self.active_borrows.store(MOVED_BIT, .release);
                    return error.UseAfterSink;
                },
            }
            self.active_borrows.store(MOVED_BIT, .release);
            self.canary.store(0, .release);
            std.crypto.secureZero(u8, std.mem.sliceAsBytes(self.items));
            self.allocator.free(self.items);
        }
    };
}

pub fn isBlockedIpv4(octets: [4]u8) bool {
    if (octets[0] == 0 or octets[0] == 10 or octets[0] == 127) return true;
    if (octets[0] == 100 and octets[1] >= 64 and octets[1] <= 127) return true;
    if (octets[0] == 169 and octets[1] == 254) return true;
    if (octets[0] == 172 and octets[1] >= 16 and octets[1] <= 31) return true;
    if (octets[0] == 192 and octets[1] == 0 and (octets[2] == 0 or octets[2] == 2)) return true;
    if (octets[0] == 192 and octets[1] == 88 and octets[2] == 99) return true;
    if (octets[0] == 192 and octets[1] == 168) return true;
    if (octets[0] == 198 and (octets[1] == 18 or octets[1] == 19)) return true;
    if (octets[0] == 198 and octets[1] == 51 and octets[2] == 100) return true;
    if (octets[0] == 203 and octets[1] == 0 and octets[2] == 113) return true;
    if (octets[0] >= 224) return true;
    return false;
}

pub fn isBlockedIpv6(b: [16]u8) bool {
    const is_loopback = std.mem.allEqual(u8, b[0..15], 0) and b[15] == 1;
    const is_unspec = std.mem.allEqual(u8, &b, 0);
    const is_ula = (b[0] & 0xFE) == 0xFC;
    const is_link_local = b[0] == 0xFE and (b[1] & 0xC0) == 0x80;
    const is_site_local = b[0] == 0xFE and (b[1] & 0xC0) == 0xC0;
    const is_multicast = b[0] == 0xFF;
    const is_discard = b[0] == 0x01 and b[1] == 0x00 and std.mem.allEqual(u8, b[2..8], 0);
    const is_doc = b[0] == 0x20 and b[1] == 0x01 and b[2] == 0x0D and b[3] == 0xB8;
    const is_teredo = b[0] == 0x20 and b[1] == 0x01 and b[2] == 0x00 and b[3] == 0x00;
    const is_v4_compat = std.mem.allEqual(u8, b[0..12], 0);
    const is_v4_mapped = std.mem.allEqual(u8, b[0..10], 0) and b[10] == 0xFF and b[11] == 0xFF;
    const is_v4_trans = std.mem.allEqual(u8, b[0..8], 0) and b[8] == 0xFF and b[9] == 0xFF and b[10] == 0x00 and b[11] == 0x00;
    const is_nat64_wk = b[0] == 0x00 and b[1] == 0x64 and b[2] == 0xFF and b[3] == 0x9B and std.mem.allEqual(u8, b[4..12], 0);
    const is_nat64_local = b[0] == 0x00 and b[1] == 0x64 and b[2] == 0xFF and b[3] == 0x9B and b[4] == 0x00 and b[5] == 0x01;
    const is_6to4 = b[0] == 0x20 and b[1] == 0x02;
    const is_benchmark = b[0] == 0x20 and b[1] == 0x01 and b[2] == 0x00 and b[3] == 0x02 and b[4] == 0x00 and b[5] == 0x00;
    const is_orchid = b[0] == 0x20 and b[1] == 0x01 and b[2] == 0x00 and ((b[3] & 0xF0) == 0x10 or (b[3] & 0xF0) == 0x20);
    const is_doc_9637 = b[0] == 0x3F and b[1] == 0xFF and (b[2] & 0xF0) == 0x00;

    if (is_v4_compat) return true;
    if (is_v4_mapped or is_v4_trans or is_nat64_wk) {
        return isBlockedIpv4(b[12..16].*);
    }
    if (is_6to4) {
        return isBlockedIpv4(b[2..6].*);
    }
    return is_loopback or is_unspec or is_ula or is_link_local or is_site_local or
        is_multicast or is_discard or is_doc or is_doc_9637 or is_teredo or
        is_nat64_local or is_benchmark or is_orchid;
}

fn extractUnencodedComponent(comp: std.Uri.Component) error{BlockedEgressHost}![]const u8 {
    const s = switch (comp) {
        .raw => |r| r,
        .percent_encoded => |p| p,
    };
    if (std.mem.indexOfScalar(u8, s, '%') != null) return error.BlockedEgressHost;
    return s;
}

fn hasSafeQueryOrFragment(comp: ?std.Uri.Component) bool {
    const c = comp orelse return true;
    const s = switch (c) {
        .raw => |r| r,
        .percent_encoded => |p| p,
    };
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] == '%') {
            if (i + 2 >= s.len) return false;
            const hi = std.fmt.charToDigit(s[i + 1], 16) catch return false;
            const lo = std.fmt.charToDigit(s[i + 2], 16) catch return false;
            const byte: u8 = (@as(u8, @intCast(hi)) << 4) | @as(u8, @intCast(lo));
            if (byte < 0x20 or byte == 0x7f) return false;
            i += 2;
        }
    }
    return true;
}

fn verifyPinnedTarget(url: *const VerifiedUrl, sni_host: []const u8, port: u16) error{ InvalidTrustSeal, BlockedEgressHost }!void {
    const raw_url = try url.unwrap();
    const uri = std.Uri.parse(raw_url) catch return error.BlockedEgressHost;
    const host_comp = uri.host orelse return error.BlockedEgressHost;
    const host = try extractUnencodedComponent(host_comp);
    const expected_port = uri.port orelse 443;
    if (!std.ascii.eqlIgnoreCase(host, sni_host) or port != expected_port) {
        return error.BlockedEgressHost;
    }
}

fn computeEndpointMac(sni_host: []const u8, port: u16, ipv4: ?[4]u8, ipv6: ?[16]u8) [32]u8 {
    var mac: [32]u8 = undefined;
    var h = std.crypto.auth.hmac.sha2.HmacSha256.init(getSealKey());
    h.update(@typeName(PinnedEndpoint));
    var len_buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &len_buf, sni_host.len, .big);
    h.update(&len_buf);
    h.update(sni_host);
    var port_buf: [2]u8 = undefined;
    std.mem.writeInt(u16, &port_buf, port, .big);
    h.update(&port_buf);
    if (ipv4) |ip| {
        h.update(&[_]u8{4});
        h.update(&ip);
    } else if (ipv6) |ip| {
        h.update(&[_]u8{6});
        h.update(&ip);
    } else {
        h.update(&[_]u8{0});
    }
    h.final(&mac);
    return mac;
}

pub const PinnedEndpoint = struct {
    sni_buf: [256]u8,
    sni_len: usize,
    port: u16,
    ipv4: ?[4]u8 = null,
    ipv6: ?[16]u8 = null,
    mac: [32]u8,

    pub fn sniHost(self: *const PinnedEndpoint) error{ InvalidTrustSeal, BlockedEgressHost }![]const u8 {
        try self.verify();
        return self.sni_buf[0..self.sni_len];
    }

    pub fn pinIpv4(url: *const VerifiedUrl, sni_host: []const u8, port: u16, ip: [4]u8) error{ InvalidTrustSeal, BlockedEgressHost }!PinnedEndpoint {
        if (sni_host.len == 0 or sni_host.len > 256) return error.BlockedEgressHost;
        try verifyPinnedTarget(url, sni_host, port);
        if (isBlockedIpv4(ip)) return error.BlockedEgressHost;
        var out: PinnedEndpoint = .{
            .sni_buf = @splat(0),
            .sni_len = sni_host.len,
            .port = port,
            .ipv4 = ip,
            .mac = computeEndpointMac(sni_host, port, ip, null),
        };
        @memcpy(out.sni_buf[0..sni_host.len], sni_host);
        return out;
    }

    pub fn pinIpv6(url: *const VerifiedUrl, sni_host: []const u8, port: u16, ip: [16]u8) error{ InvalidTrustSeal, BlockedEgressHost }!PinnedEndpoint {
        if (sni_host.len == 0 or sni_host.len > 256) return error.BlockedEgressHost;
        try verifyPinnedTarget(url, sni_host, port);
        if (isBlockedIpv6(ip)) return error.BlockedEgressHost;
        var out: PinnedEndpoint = .{
            .sni_buf = @splat(0),
            .sni_len = sni_host.len,
            .port = port,
            .ipv6 = ip,
            .mac = computeEndpointMac(sni_host, port, null, ip),
        };
        @memcpy(out.sni_buf[0..sni_host.len], sni_host);
        return out;
    }

    pub fn verify(self: *const PinnedEndpoint) error{ InvalidTrustSeal, BlockedEgressHost }!void {
        if (self.sni_len == 0 or self.sni_len > self.sni_buf.len) return error.InvalidTrustSeal;
        if ((self.ipv4 == null) == (self.ipv6 == null)) return error.InvalidTrustSeal;
        if (self.ipv4) |ip| {
            if (isBlockedIpv4(ip)) return error.BlockedEgressHost;
        }
        if (self.ipv6) |ip| {
            if (isBlockedIpv6(ip)) return error.BlockedEgressHost;
        }
        const expected = computeEndpointMac(self.sni_buf[0..self.sni_len], self.port, self.ipv4, self.ipv6);
        if (!std.crypto.timing_safe.eql([32]u8, self.mac, expected)) return error.InvalidTrustSeal;
    }
};

fn isNumericHostCandidate(host: []const u8) bool {
    var parts = std.mem.splitScalar(u8, host, '.');
    var count: usize = 0;
    while (parts.next()) |seg| {
        if (seg.len == 0) return true;
        count += 1;
        for (seg) |c| {
            if (!(std.ascii.isHex(c) or c == 'x' or c == 'X')) return false;
        }
    }
    return count > 0;
}

fn isPrivateOrLoopbackHost(host: []const u8) bool {
    if (host.len == 0 or host[host.len - 1] == '.') return true;
    if (std.ascii.eqlIgnoreCase(host, "localhost") or
        std.ascii.endsWithIgnoreCase(host, ".localhost") or
        std.ascii.endsWithIgnoreCase(host, ".internal") or
        std.ascii.endsWithIgnoreCase(host, ".local") or
        std.ascii.endsWithIgnoreCase(host, ".home.arpa") or
        std.ascii.eqlIgnoreCase(host, "metadata.goog"))
    {
        return true;
    }
    if (std.mem.indexOfScalar(u8, host, '.') == null) return true;
    if (host[0] == '[' or std.mem.indexOfScalar(u8, host, ':') != null) return true;
    var parts = std.mem.splitScalar(u8, host, '.');
    var octets: [4]u8 = undefined;
    var idx: usize = 0;
    var is_ipv4 = true;
    while (parts.next()) |seg| {
        if (idx >= 4 or seg.len == 0) {
            is_ipv4 = false;
            break;
        }
        if (seg.len > 1 and seg[0] == '0') return true;
        const v = std.fmt.parseUnsigned(u8, seg, 10) catch {
            is_ipv4 = false;
            break;
        };
        octets[idx] = v;
        idx += 1;
    }
    if (is_ipv4 and idx == 4) return isBlockedIpv4(octets);
    if (isNumericHostCandidate(host)) return true;
    return false;
}

fn hasCleanPathSegments(path: []const u8) bool {
    if (path.len == 0 or path[0] != '/') return false;
    var it = std.mem.splitScalar(u8, path[1..], '/');
    while (it.next()) |seg| {
        if (seg.len == 0 and it.peek() != null) return false;
        if (std.mem.eql(u8, seg, ".") or std.mem.eql(u8, seg, "..")) return false;
        if (std.mem.indexOfScalar(u8, seg, '\\') != null) return false;
    }
    return true;
}

fn pathMatchesPrefix(actual: []const u8, expected: []const u8) bool {
    if (!hasCleanPathSegments(actual)) return false;
    if (!std.mem.startsWith(u8, actual, expected)) return false;
    if (actual.len == expected.len) return true;
    if (expected[expected.len - 1] == '/') return true;
    return actual[expected.len] == '/';
}

pub fn validateHttpsEgress(raw: UntrustedBytes, allowed_host_or_prefix: []const u8) error{BlockedEgressHost}!VerifiedUrl {
    const bytes = raw.unwrap();
    if (bytes.len == 0) return error.BlockedEgressHost;
    for (bytes) |c| {
        if (c <= 0x20 or c >= 0x7f) return error.BlockedEgressHost;
    }
    const uri = std.Uri.parse(bytes) catch return error.BlockedEgressHost;
    if (!std.ascii.eqlIgnoreCase(uri.scheme, "https")) return error.BlockedEgressHost;
    if (uri.user != null or uri.password != null) return error.BlockedEgressHost;
    const host_comp = uri.host orelse return error.BlockedEgressHost;
    const host = try extractUnencodedComponent(host_comp);
    if (isPrivateOrLoopbackHost(host)) return error.BlockedEgressHost;

    var expected_host = allowed_host_or_prefix;
    var expected_port: u16 = 443;
    var expected_path: []const u8 = "";
    if (std.ascii.startsWithIgnoreCase(allowed_host_or_prefix, "https://")) {
        const allow_uri = std.Uri.parse(allowed_host_or_prefix) catch return error.BlockedEgressHost;
        const allow_comp = allow_uri.host orelse return error.BlockedEgressHost;
        expected_host = try extractUnencodedComponent(allow_comp);
        if (allow_uri.port) |ap| expected_port = ap;
        expected_path = try extractUnencodedComponent(allow_uri.path);
    }
    if (expected_host.len == 0 or !std.ascii.eqlIgnoreCase(host, expected_host)) {
        return error.BlockedEgressHost;
    }
    const actual_port = uri.port orelse 443;
    if (actual_port != expected_port) return error.BlockedEgressHost;
    if (!hasSafeQueryOrFragment(uri.query) or !hasSafeQueryOrFragment(uri.fragment)) {
        return error.BlockedEgressHost;
    }
    const actual_path = try extractUnencodedComponent(uri.path);
    if (actual_path.len > 0 and !hasCleanPathSegments(actual_path)) return error.BlockedEgressHost;
    if (expected_path.len > 0 and !std.mem.eql(u8, expected_path, "/")) {
        if (!pathMatchesPrefix(actual_path, expected_path)) return error.BlockedEgressHost;
    }
    return try VerifiedUrl.wrapInternal(bytes);
}

pub fn transfer(from: *Cents, to: *Cents, amount: Cents) error{ InsufficientFunds, OverflowDetected, SameAccount }!void {
    const a = amount.unwrap();
    if (a == 0) return error.InsufficientFunds;
    if (from == to) return error.SameAccount;
    if (from.unwrap() < a) return error.InsufficientFunds;
    const old_from = old(from.unwrap());
    const old_to = old(to.unwrap());
    const next_to = std.math.add(u64, old_to, a) catch return error.OverflowDetected;
    from.* = Cents.wrap(old_from - a);
    to.* = Cents.wrap(next_to);
    ensures(@as(u128, from.unwrap()) + @as(u128, to.unwrap()) == @as(u128, old_from) + @as(u128, old_to));
}

test "LinearBuffer, AbiSlice type fingerprint, and HTTPS egress validation" {
    var buf = try LinearBuffer(u32).init(std.testing.allocator, 4);
    try std.testing.expectEqual(@as(u32, 0), try buf.at(0));
    try std.testing.expectError(error.OutOfBounds, buf.at(4));
    try buf.destroy();
    try std.testing.expectError(error.CorruptedAbiCanary, buf.destroy());
    var buf2 = try LinearBuffer(u32).init(std.testing.allocator, 4);
    const old_ptr = try buf2.elemPtr(0);
    var moved = try buf2.sink();
    try std.testing.expectError(error.UseAfterSink, old_ptr.read());
    try std.testing.expectError(error.UseAfterSink, buf2.destroy());
    try moved.destroy();
    const PairU64 = extern struct { a: u64, b: u64 };
    const PairF64 = extern struct { x: f64, y: f64 };
    try std.testing.expect(abiTypeKind([2]i32) != abiTypeKind([2]f32));
    try std.testing.expect(abiTypeKind(PairU64) != abiTypeKind(PairF64));
    try std.testing.expect(isBlockedIpv4(.{ 127, 0, 0, 1 }));
    try std.testing.expect(isBlockedIpv4(.{ 169, 254, 169, 254 }));
    try std.testing.expect(!isBlockedIpv4(.{ 1, 1, 1, 1 }));
    try std.testing.expectError(error.BlockedEgressHost, validateHttpsEgress(UntrustedBytes.wrap("http://example.com"), "example.com"));
    const heap_url = try std.testing.allocator.dupe(u8, "https://api.example.com/v1");
    const ok_url = try validateHttpsEgress(UntrustedBytes.wrap(heap_url), "api.example.com");
    std.testing.allocator.free(heap_url);
    try std.testing.expectEqualStrings("https://api.example.com/v1", try ok_url.unwrap());
    try std.testing.expectEqual(@as(u32, 0), abiTypeKind(u0));
    try std.testing.expectEqual(@as(u32, 0), abiTypeKind(u1));
    try std.testing.expectEqual(@as(u32, 0), abiTypeKind(u7));
    try std.testing.expect(abiTypeKind(u8) != abiTypeKind(i8));
    var ep = try PinnedEndpoint.pinIpv4(&ok_url, "api.example.com", 443, .{ 93, 184, 216, 34 });
    try std.testing.expectEqualStrings("api.example.com", try ep.sniHost());
    ep.sni_buf[0] = 'x';
    try std.testing.expectError(error.InvalidTrustSeal, ep.sniHost());
}
