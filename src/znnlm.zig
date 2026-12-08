const std = @import("std");
const builtin = @import("builtin");

pub const EffectFlag = enum(u8) {
    pure = 0,
    alloc = 1 << 0,
    io = 1 << 1,
    ffi_audit = 1 << 2,
};

pub const EffectMask = packed struct(u8) {
    alloc: bool = false,
    io: bool = false,
    ffi_audit: bool = false,
    _reserved: u5 = 0,

    pub fn isPure(self: EffectMask) bool {
        return !self.alloc and !self.io and !self.ffi_audit;
    }

    pub fn allows(self: EffectMask, required: EffectMask) bool {
        if (required.alloc and !self.alloc) return false;
        if (required.io and !self.io) return false;
        if (required.ffi_audit and !self.ffi_audit) return false;
        return true;
    }
};

pub const ProofStatus = enum {
    unverified,
    z3_bounds_and_overflow_proved,
    audited_assume,
};

var proof_seal_key: [32]u8 = undefined;
var proof_seal_state: std.atomic.Value(u64) = std.atomic.Value(u64).init(0);

fn currentProofPid() i32 {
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

fn packProofSealState(status: u2, pid: i32) u64 {
    return (@as(u64, status) << 32) | @as(u64, @as(u32, @bitCast(pid)));
}

fn getProofSealKey() *const [32]u8 {
    const pid = currentProofPid();
    const ready = packProofSealState(2, pid);
    if (proof_seal_state.load(.acquire) == ready) {
        return &proof_seal_key;
    }
    const init_tok = packProofSealState(1, pid);
    while (true) {
        const cur = proof_seal_state.load(.acquire);
        if (cur == ready) return &proof_seal_key;
        if (cur != init_tok and proof_seal_state.cmpxchgStrong(cur, init_tok, .acq_rel, .acquire) == null) {
            fillOsRandom(&proof_seal_key);
            proof_seal_state.store(ready, .release);
            return &proof_seal_key;
        }
        std.Thread.yield() catch std.atomic.spinLoopHint();
    }
}

fn computeProofMac(obligation_hash: [32]u8, status: ProofStatus, covers_bounds: bool, covers_overflow: bool) [32]u8 {
    var mac: [32]u8 = undefined;
    var h = std.crypto.auth.hmac.sha2.HmacSha256.init(getProofSealKey());
    h.update("prf\x00");
    h.update(&obligation_hash);
    const meta = [_]u8{
        @intFromEnum(status),
        @intFromBool(covers_bounds),
        @intFromBool(covers_overflow),
    };
    h.update(&meta);
    h.final(&mac);
    return mac;
}

fn isZeroHash(h: [32]u8) bool {
    var acc: u8 = 0;
    for (h) |b| acc |= b;
    return acc == 0;
}

pub const ProofCertificate = struct {
    obligation_hash: [32]u8,
    status: ProofStatus,
    covers_bounds: bool,
    covers_overflow: bool,
    mac: [32]u8 = @splat(0),

    fn issue(obligation_hash: [32]u8, status: ProofStatus, covers_bounds: bool, covers_overflow: bool) ProofCertificate {
        return .{
            .obligation_hash = obligation_hash,
            .status = status,
            .covers_bounds = covers_bounds,
            .covers_overflow = covers_overflow,
            .mac = computeProofMac(obligation_hash, status, covers_bounds, covers_overflow),
        };
    }

    pub fn permitsRuntimeElision(self: ProofCertificate) bool {
        if (isZeroHash(self.obligation_hash)) return false;
        const expected = computeProofMac(self.obligation_hash, self.status, self.covers_bounds, self.covers_overflow);
        if (!std.crypto.timing_safe.eql([32]u8, self.mac, expected)) return false;
        return self.status == .z3_bounds_and_overflow_proved and self.covers_bounds and self.covers_overflow;
    }
};

pub const StrictSafetyProfile = struct {
    min_valid_address: usize = 4096,
    allow_release_fast: bool = false,
    require_bounds_check: bool = true,
    require_alignment_check: bool = true,
    require_nim_main_guard: bool = true,
    forbid_cross_heap_free: bool = true,

    pub fn validate(self: StrictSafetyProfile) error{WeakSafetyProfile}!void {
        if (self.allow_release_fast or !self.require_bounds_check or !self.require_alignment_check or !self.require_nim_main_guard or !self.forbid_cross_heap_free or self.min_valid_address < 4096) {
            return error.WeakSafetyProfile;
        }
    }
};

pub const SandboxPolicy = struct {
    allow_net: bool = false,
    allow_shell: bool = false,
    allow_unsafe_assume: bool = false,

    pub fn enforceFailClosed(self: SandboxPolicy) error{SandboxPolicyViolation}!void {
        if (self.allow_net or self.allow_shell or self.allow_unsafe_assume) return error.SandboxPolicyViolation;
    }
};

pub const FfiBoundaryContract = struct {
    in_ffi_audit_module: bool,
    has_non_null_requires: bool,
    has_length_bound_requires: bool,
    has_owner_tag: bool,

    pub fn verify(self: FfiBoundaryContract) error{UnsafeFfiBoundary}!void {
        if (!self.in_ffi_audit_module or !self.has_non_null_requires or !self.has_length_bound_requires or !self.has_owner_tag) {
            return error.UnsafeFfiBoundary;
        }
    }
};

pub fn isValidSha256Hex(digest: []const u8) bool {
    if (digest.len != 64) return false;
    for (digest) |c| {
        const is_hex = (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F');
        if (!is_hex) return false;
    }
    return true;
}

pub fn verifyPackageDigestSha256(payload: []const u8, expected_hex: []const u8) error{ WeakOrInvalidDigest, DigestMismatch }!void {
    if (!isValidSha256Hex(expected_hex)) return error.WeakOrInvalidDigest;
    var expected: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&expected, expected_hex) catch return error.WeakOrInvalidDigest;
    var actual: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(payload, &actual, .{});
    if (!std.crypto.timing_safe.eql([32]u8, actual, expected)) return error.DigestMismatch;
}

pub fn enforceZnnlmCompilerGates(profile: StrictSafetyProfile, policy: SandboxPolicy) !void {
    try profile.validate();
    try policy.enforceFailClosed();
}

fn isDisallowedOptimizeValue(val: []const u8) bool {
    return !(std.ascii.eqlIgnoreCase(val, "Debug") or
        std.ascii.eqlIgnoreCase(val, "ReleaseSafe") or
        std.ascii.eqlIgnoreCase(val, "safe"));
}

fn isDisallowedLinkerZArg(val: []const u8) bool {
    return std.ascii.eqlIgnoreCase(val, "execstack") or
        std.ascii.eqlIgnoreCase(val, "norelro") or
        std.ascii.eqlIgnoreCase(val, "lazy") or
        std.ascii.eqlIgnoreCase(val, "notext");
}

fn stripZPrefix(tok: []const u8) []const u8 {
    if (!std.mem.startsWith(u8, tok, "-z") or tok.len <= 2) return tok;
    const rest = tok[2..];
    return if (rest.len > 0 and rest[0] == '=') rest[1..] else rest;
}

fn stripLeadingDashes(tok: []const u8) []const u8 {
    if (std.mem.startsWith(u8, tok, "--")) return tok[2..];
    if (std.mem.startsWith(u8, tok, "-")) return tok[1..];
    return tok;
}

fn isDisallowedLinkerToken(tok: []const u8) bool {
    if (tok.len == 0 or tok[0] == '@') return true;
    const z_val = stripZPrefix(tok);
    const bare = stripLeadingDashes(tok);
    return isDisallowedLinkerZArg(z_val) or
        std.ascii.indexOfIgnoreCase(tok, "no-pie") != null or
        std.ascii.indexOfIgnoreCase(tok, "nopie") != null or
        std.ascii.indexOfIgnoreCase(tok, "no_pie") != null or
        std.ascii.indexOfIgnoreCase(tok, "static") != null or
        std.ascii.indexOfIgnoreCase(tok, "dynamic-linker") != null or
        std.ascii.indexOfIgnoreCase(tok, "rpath") != null or
        std.ascii.indexOfIgnoreCase(tok, "runpath") != null or
        std.ascii.indexOfIgnoreCase(tok, "image-base") != null or
        std.ascii.startsWithIgnoreCase(bare, "wrap") or
        std.ascii.startsWithIgnoreCase(bare, "defsym") or
        std.ascii.startsWithIgnoreCase(bare, "init") or
        std.ascii.startsWithIgnoreCase(bare, "fini") or
        std.ascii.startsWithIgnoreCase(bare, "entry") or
        std.ascii.startsWithIgnoreCase(bare, "version-script") or
        std.ascii.startsWithIgnoreCase(bare, "dynamic-list") or
        std.ascii.startsWithIgnoreCase(bare, "script") or
        std.ascii.startsWithIgnoreCase(bare, "plugin") or
        std.mem.startsWith(u8, tok, "-e") or
        std.mem.startsWith(u8, tok, "-R") or
        std.ascii.startsWithIgnoreCase(bare, "library-path") or
        std.ascii.startsWithIgnoreCase(bare, "sysroot") or
        std.mem.startsWith(u8, tok, "-L") or
        std.mem.startsWith(u8, tok, "-I") or
        std.mem.startsWith(u8, tok, "-T") or
        std.mem.startsWith(u8, tok, "-l:") or
        std.ascii.startsWithIgnoreCase(bare, "library") or
        std.ascii.startsWithIgnoreCase(bare, "just-symbols");
}

fn isDisallowedWlArg(arg: []const u8) bool {
    var it = std.mem.splitScalar(u8, arg[4..], ',');
    while (it.next()) |tok| {
        if (isDisallowedLinkerToken(tok) or isDisallowedSafetyFlag(tok)) return true;
    }
    return false;
}

fn isDisallowedWpArg(arg: []const u8) bool {
    var it = std.mem.splitScalar(u8, arg[4..], ',');
    while (it.next()) |tok| {
        if (tok.len == 0 or tok[0] == '@' or
            std.mem.indexOf(u8, tok, "_FORTIFY_SOURCE") != null or
            std.mem.startsWith(u8, tok, "-include") or
            std.mem.startsWith(u8, tok, "-imacros") or
            std.mem.startsWith(u8, tok, "-isystem") or
            std.mem.startsWith(u8, tok, "-iquote") or
            std.mem.startsWith(u8, tok, "-idirafter") or
            std.mem.startsWith(u8, tok, "-I"))
        {
            return true;
        }
    }
    return false;
}

fn isDisallowedSafetyFlag(arg: []const u8) bool {
    if (arg.len > 1 and arg[0] == '@') return true;
    if (std.mem.eql(u8, arg, "-fno-stack-check") or
        std.mem.eql(u8, arg, "-fno-stack-protector") or
        std.mem.eql(u8, arg, "-fno-stack-protector-strong") or
        std.mem.eql(u8, arg, "-fno-stack-protector-all") or
        std.mem.eql(u8, arg, "-fstack-protector=none") or
        std.mem.eql(u8, arg, "-fstack-protector=0") or
        std.mem.eql(u8, arg, "-fno-stack-clash-protection") or
        std.mem.startsWith(u8, arg, "-fplugin=") or
        std.mem.startsWith(u8, arg, "-fpass-plugin=") or
        std.mem.startsWith(u8, arg, "-fplugin-arg-") or
        std.mem.startsWith(u8, arg, "-fuse-ld=") or
        std.mem.eql(u8, arg, "--ld-path") or
        std.mem.startsWith(u8, arg, "--ld-path=") or
        std.mem.eql(u8, arg, "-specs") or
        std.mem.eql(u8, arg, "--specs") or
        std.mem.startsWith(u8, arg, "-specs=") or
        std.mem.startsWith(u8, arg, "--specs=") or
        std.mem.eql(u8, arg, "-rpath") or
        std.mem.eql(u8, arg, "--rpath") or
        std.mem.startsWith(u8, arg, "-rpath=") or
        std.mem.startsWith(u8, arg, "--rpath=") or
        std.mem.startsWith(u8, arg, "-R") or
        std.mem.startsWith(u8, arg, "-T") or
        std.mem.eql(u8, arg, "--script") or
        std.mem.startsWith(u8, arg, "--script=") or
        std.mem.eql(u8, arg, "-script") or
        std.mem.startsWith(u8, arg, "-script=") or
        std.mem.eql(u8, arg, "--config") or
        std.mem.startsWith(u8, arg, "--config=") or
        std.ascii.startsWithIgnoreCase(arg, "-plugin") or
        std.ascii.startsWithIgnoreCase(arg, "--plugin") or
        std.ascii.startsWithIgnoreCase(arg, "-wrap") or
        std.ascii.startsWithIgnoreCase(arg, "--wrap") or
        std.ascii.startsWithIgnoreCase(arg, "-defsym") or
        std.ascii.startsWithIgnoreCase(arg, "--defsym") or
        std.ascii.startsWithIgnoreCase(arg, "-init") or
        std.ascii.startsWithIgnoreCase(arg, "--init") or
        std.ascii.startsWithIgnoreCase(arg, "-fini") or
        std.ascii.startsWithIgnoreCase(arg, "--fini") or
        std.ascii.startsWithIgnoreCase(arg, "-version-script") or
        std.ascii.startsWithIgnoreCase(arg, "-dynamic-list") or
        std.mem.eql(u8, arg, "--zig-lib-dir") or
        std.mem.startsWith(u8, arg, "--zig-lib-dir=") or
        std.mem.eql(u8, arg, "--build-runner") or
        std.mem.startsWith(u8, arg, "--build-runner=") or
        std.mem.eql(u8, arg, "--build-file") or
        std.mem.startsWith(u8, arg, "--build-file=") or
        std.mem.eql(u8, arg, "--test-runner") or
        std.mem.startsWith(u8, arg, "--test-runner=") or
        std.mem.eql(u8, arg, "--test-cmd") or
        std.mem.startsWith(u8, arg, "--test-cmd=") or
        std.mem.eql(u8, arg, "--test-cmd-bin") or
        std.mem.eql(u8, arg, "--listen") or
        std.mem.startsWith(u8, arg, "--listen=") or
        std.mem.eql(u8, arg, "-dynamic-linker") or
        std.mem.startsWith(u8, arg, "-dynamic-linker=") or
        std.mem.eql(u8, arg, "--dynamic-linker") or
        std.mem.startsWith(u8, arg, "--dynamic-linker=") or
        std.mem.eql(u8, arg, "-fallow-so-scripts") or
        std.mem.eql(u8, arg, "-fno-compiler-rt") or
        std.mem.startsWith(u8, arg, "-Wa,") or
        std.mem.eql(u8, arg, "-fcf-protection=none") or
        std.mem.eql(u8, arg, "-mbranch-protection=none") or
        std.mem.eql(u8, arg, "-e") or
        std.mem.startsWith(u8, arg, "-e=") or
        std.mem.eql(u8, arg, "-fentry") or
        std.mem.startsWith(u8, arg, "-fentry=") or
        std.mem.eql(u8, arg, "-fno-entry") or
        std.mem.eql(u8, arg, "--no-entry") or
        std.ascii.startsWithIgnoreCase(arg, "--entry") or
        std.ascii.startsWithIgnoreCase(arg, "--version-script") or
        std.ascii.startsWithIgnoreCase(arg, "--dynamic-list") or
        std.mem.startsWith(u8, arg, "-Xlinker=") or
        std.mem.startsWith(u8, arg, "-B") or
        std.mem.eql(u8, arg, "-static") or
        std.mem.eql(u8, arg, "-static-pie") or
        std.mem.startsWith(u8, arg, "-Xclang") or
        std.mem.startsWith(u8, arg, "-Xpreprocessor") or
        std.mem.startsWith(u8, arg, "-Xassembler") or
        std.mem.startsWith(u8, arg, "-mllvm") or
        std.mem.startsWith(u8, arg, "-imacros") or
        std.mem.startsWith(u8, arg, "-include") or
        std.mem.eql(u8, arg, "-fno-sanitize-c") or
        std.ascii.eqlIgnoreCase(arg, "-fsanitize-c=off") or
        std.ascii.eqlIgnoreCase(arg, "-fsanitize-c=none") or
        std.ascii.eqlIgnoreCase(arg, "-fsanitize-c=0") or
        std.mem.startsWith(u8, arg, "-fno-sanitize=") or
        std.mem.startsWith(u8, arg, "-fno-sanitize-trap") or
        std.mem.startsWith(u8, arg, "-fno-sanitize-recover") or
        std.ascii.eqlIgnoreCase(arg, "-fsanitize-trap=none") or
        std.mem.eql(u8, arg, "-fno-sanitize-undefined-trap-on-error") or
        std.mem.eql(u8, arg, "-L") or
        std.mem.startsWith(u8, arg, "-L") or
        std.mem.eql(u8, arg, "--library-path") or
        std.mem.startsWith(u8, arg, "--library-path=") or
        std.mem.eql(u8, arg, "--library-directory") or
        std.mem.startsWith(u8, arg, "--library-directory=") or
        std.mem.eql(u8, arg, "--libc") or
        std.mem.startsWith(u8, arg, "--libc=") or
        std.mem.eql(u8, arg, "-feach-lib-rpath") or
        std.mem.eql(u8, arg, "--cache-dir") or
        std.mem.startsWith(u8, arg, "--cache-dir=") or
        std.mem.eql(u8, arg, "--global-cache-dir") or
        std.mem.startsWith(u8, arg, "--global-cache-dir=") or
        std.mem.eql(u8, arg, "-no-dynamic-linker") or
        std.mem.eql(u8, arg, "--no-dynamic-linker") or
        std.mem.eql(u8, arg, "-I") or
        std.mem.startsWith(u8, arg, "-I") or
        std.mem.eql(u8, arg, "--no-dynamicbase") or
        std.ascii.eqlIgnoreCase(arg, "--no-nxcompat") or
        std.ascii.eqlIgnoreCase(arg, "--disable-nxcompat") or
        std.ascii.eqlIgnoreCase(arg, "--disable-dynamicbase") or
        std.mem.eql(u8, arg, "-isystem") or
        std.mem.startsWith(u8, arg, "-isystem") or
        std.mem.eql(u8, arg, "-iwithsysroot") or
        std.mem.startsWith(u8, arg, "-iwithsysroot") or
        std.mem.eql(u8, arg, "-idirafter") or
        std.mem.startsWith(u8, arg, "-idirafter") or
        std.mem.eql(u8, arg, "-iquote") or
        std.mem.startsWith(u8, arg, "-iquote") or
        std.mem.eql(u8, arg, "-iframework") or
        std.mem.startsWith(u8, arg, "-iframework") or
        std.mem.eql(u8, arg, "-iframeworkwithsysroot") or
        std.mem.startsWith(u8, arg, "-iframeworkwithsysroot") or
        std.mem.eql(u8, arg, "-F") or
        std.mem.startsWith(u8, arg, "-F") or
        std.mem.eql(u8, arg, "-pagezero_size") or
        std.mem.startsWith(u8, arg, "-pagezero_size=") or
        std.mem.eql(u8, arg, "--sysroot") or
        std.mem.startsWith(u8, arg, "--sysroot=") or
        std.mem.eql(u8, arg, "-isysroot") or
        std.mem.startsWith(u8, arg, "-isysroot") or
        std.mem.eql(u8, arg, "-nostdlib") or
        std.mem.eql(u8, arg, "-nodefaultlibs") or
        std.mem.eql(u8, arg, "-nostartfiles") or
        std.mem.eql(u8, arg, "-fno-ubsan-rt") or
        std.mem.eql(u8, arg, "-fsingle-threaded") or
        std.ascii.eqlIgnoreCase(arg, "-fno-pie") or
        std.ascii.eqlIgnoreCase(arg, "-fno-pic") or
        std.ascii.eqlIgnoreCase(arg, "-no-pie") or
        std.ascii.eqlIgnoreCase(arg, "--no-pie") or
        std.ascii.eqlIgnoreCase(arg, "-nopie") or
        std.mem.eql(u8, arg, "-U_FORTIFY_SOURCE") or
        std.mem.eql(u8, arg, "-D_FORTIFY_SOURCE=0") or
        std.mem.eql(u8, arg, "-D_FORTIFY_SOURCE=") or
        std.mem.eql(u8, arg, "-fallow-shlib-undefined") or
        std.mem.eql(u8, arg, "--allow-shlib-undefined") or
        std.mem.eql(u8, arg, "-allow-shlib-undefined") or
        std.mem.eql(u8, arg, "--dep") or
        std.mem.startsWith(u8, arg, "--dep=") or
        std.mem.startsWith(u8, arg, "-M") or
        std.mem.eql(u8, arg, "-cflags") or
        std.mem.eql(u8, arg, "-rcflags") or
        std.mem.eql(u8, arg, "-rcincludes") or
        std.mem.eql(u8, arg, "--disable-new-dtags") or
        std.mem.eql(u8, arg, "--disable-auto-image-base") or
        std.mem.eql(u8, arg, "--entitlements") or
        std.mem.startsWith(u8, arg, "--entitlements=") or
        std.mem.eql(u8, arg, "--global-base") or
        std.mem.startsWith(u8, arg, "--global-base=") or
        std.mem.eql(u8, arg, "--image-base") or
        std.mem.startsWith(u8, arg, "--image-base=") or
        std.mem.eql(u8, arg, "-image-base") or
        std.mem.startsWith(u8, arg, "-image-base=") or
        std.mem.eql(u8, arg, "-needed-l") or
        std.mem.startsWith(u8, arg, "-needed-l") or
        std.mem.eql(u8, arg, "-needed_library") or
        std.mem.eql(u8, arg, "--needed-library") or
        std.mem.startsWith(u8, arg, "--needed-library=") or
        std.mem.eql(u8, arg, "-needed_framework") or
        std.mem.eql(u8, arg, "-weak-l") or
        std.mem.startsWith(u8, arg, "-weak-l") or
        std.mem.eql(u8, arg, "-weak_library") or
        std.mem.eql(u8, arg, "-weak_framework") or
        std.mem.eql(u8, arg, "-force_load") or
        std.mem.eql(u8, arg, "-framework"))
    {
        return true;
    }
    if (std.mem.startsWith(u8, arg, "-Wl,")) {
        return isDisallowedWlArg(arg);
    }
    if (std.mem.startsWith(u8, arg, "-Wp,")) {
        return isDisallowedWpArg(arg);
    }
    if (std.mem.startsWith(u8, arg, "-z") and arg.len > 2) {
        return isDisallowedLinkerZArg(stripZPrefix(arg));
    }
    return false;
}

fn isDisallowedDefineArg(def: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(def, "release-fast") or std.ascii.eqlIgnoreCase(def, "release-small")) return true;
    if (std.ascii.startsWithIgnoreCase(def, "release-fast=")) return !std.ascii.eqlIgnoreCase(def["release-fast=".len..], "false");
    if (std.ascii.startsWithIgnoreCase(def, "release-small=")) return !std.ascii.eqlIgnoreCase(def["release-small=".len..], "false");
    if (std.ascii.startsWithIgnoreCase(def, "release=")) return isDisallowedOptimizeValue(def["release=".len..]);
    if (std.ascii.startsWithIgnoreCase(def, "optimize=")) return isDisallowedOptimizeValue(def["optimize=".len..]);
    if (std.mem.eql(u8, def, "_FORTIFY_SOURCE") or std.mem.startsWith(u8, def, "_FORTIFY_SOURCE=")) {
        return !(std.mem.eql(u8, def, "_FORTIFY_SOURCE=2") or std.mem.eql(u8, def, "_FORTIFY_SOURCE=3"));
    }
    return false;
}

const blocked_env_vars = [_][:0]const u8{
    "ZIG_LIB_DIR",
    "ZIG_LIBC",
    "ZIG_GLOBAL_CACHE_DIR",
    "ZIG_LOCAL_CACHE_DIR",
    "ZIG_BUILD_RUNNER",
    "ZIG_IS_DETECTING_LIBC_PATHS",
    "XDG_CACHE_HOME",
    "LD_PRELOAD",
    "LD_LIBRARY_PATH",
    "LD_AUDIT",
    "LD_RUN_PATH",
    "LD_DYNAMIC_WEAK",
    "LD_PROFILE",
    "LD_PROFILE_OUTPUT",
    "DYLD_INSERT_LIBRARIES",
    "DYLD_LIBRARY_PATH",
    "DYLD_FRAMEWORK_PATH",
    "DYLD_FALLBACK_LIBRARY_PATH",
    "GCONV_PATH",
    "GCC_EXEC_PREFIX",
    "COMPILER_PATH",
    "CC",
    "CXX",
    "CFLAGS",
    "CXXFLAGS",
    "CPPFLAGS",
    "LDFLAGS",
    "CPATH",
    "C_INCLUDE_PATH",
    "CPLUS_INCLUDE_PATH",
    "OBJC_INCLUDE_PATH",
    "OBJCPLUS_INCLUDE_PATH",
    "LIBRARY_PATH",
};

fn hasBlockedEnvVar() bool {
    inline for (blocked_env_vars) |name| {
        if (std.process.hasEnvVarConstant(name)) return true;
    }
    return false;
}

fn isAllowedSubcommand(cmd: []const u8) bool {
    return std.mem.eql(u8, cmd, "build-obj") or
        std.mem.eql(u8, cmd, "build-exe") or
        std.mem.eql(u8, cmd, "build-lib") or
        std.mem.eql(u8, cmd, "ast-check") or
        std.mem.eql(u8, cmd, "test") or
        std.mem.eql(u8, cmd, "version");
}

fn isDisallowedSubcommandArg(cmd: []const u8) bool {
    if (cmd.len == 0 or cmd[0] == '-') return false;
    if (std.mem.indexOfScalar(u8, cmd, '/') != null or std.mem.indexOfScalar(u8, cmd, '\\') != null) return false;
    if (std.mem.eql(u8, cmd, "zig") or std.mem.eql(u8, cmd, "znnlm")) return false;
    return !isAllowedSubcommand(cmd);
}

pub fn parseAndEnforceArgs(args: []const []const u8) !void {
    if (hasBlockedEnvVar()) {
        return error.SandboxPolicyViolation;
    }
    if (args.len > 1 and args[0].len > 0 and args[0][0] != '-' and args[1].len > 0 and args[1][0] != '-') {
        if (!isAllowedSubcommand(args[1])) return error.SandboxPolicyViolation;
    } else if (args.len >= 1 and isDisallowedSubcommandArg(args[0])) {
        return error.SandboxPolicyViolation;
    }
    var profile = StrictSafetyProfile{};
    var policy = SandboxPolicy{};
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (isDisallowedSafetyFlag(arg)) profile.allow_release_fast = true;
        if (std.mem.startsWith(u8, arg, "-O")) {
            const raw_val = if (arg.len > 2) arg[2..] else if (i + 1 < args.len) args[i + 1] else "";
            const val = if (raw_val.len > 0 and raw_val[0] == '=') raw_val[1..] else raw_val;
            if (isDisallowedOptimizeValue(val)) profile.allow_release_fast = true;
        } else if (std.mem.startsWith(u8, arg, "-D")) {
            const def = if (arg.len > 2) arg[2..] else if (i + 1 < args.len) args[i + 1] else "";
            if (isDisallowedDefineArg(def)) profile.allow_release_fast = true;
        } else if (std.mem.eql(u8, arg, "-U") and i + 1 < args.len) {
            if (std.mem.eql(u8, args[i + 1], "_FORTIFY_SOURCE")) profile.allow_release_fast = true;
        } else if (std.mem.startsWith(u8, arg, "--release=")) {
            if (isDisallowedOptimizeValue(arg["--release=".len..])) profile.allow_release_fast = true;
        } else if (std.mem.eql(u8, arg, "--release")) {
            profile.allow_release_fast = true;
        } else if (std.mem.startsWith(u8, arg, "--optimize=")) {
            if (isDisallowedOptimizeValue(arg["--optimize=".len..])) profile.allow_release_fast = true;
        } else if (std.mem.eql(u8, arg, "--optimize")) {
            const val = if (i + 1 < args.len) args[i + 1] else "";
            if (isDisallowedOptimizeValue(val)) profile.allow_release_fast = true;
        } else if (std.mem.eql(u8, arg, "--allow-net") or std.mem.startsWith(u8, arg, "--allow-net=")) {
            if (!std.ascii.eqlIgnoreCase(arg, "--allow-net=false")) policy.allow_net = true;
        } else if (std.mem.eql(u8, arg, "--allow-shell") or std.mem.startsWith(u8, arg, "--allow-shell=")) {
            if (!std.ascii.eqlIgnoreCase(arg, "--allow-shell=false")) policy.allow_shell = true;
        } else if (std.mem.eql(u8, arg, "--allow-unsafe-assume") or std.mem.startsWith(u8, arg, "--allow-unsafe-assume=")) {
            if (!std.ascii.eqlIgnoreCase(arg, "--allow-unsafe-assume=false")) policy.allow_unsafe_assume = true;
        } else if ((std.mem.eql(u8, arg, "-z") or std.mem.eql(u8, arg, "-Xlinker")) and i + 1 < args.len) {
            if (isDisallowedLinkerToken(args[i + 1]) or isDisallowedSafetyFlag(args[i + 1])) {
                profile.allow_release_fast = true;
            }
        }
    }
    try enforceZnnlmCompilerGates(profile, policy);
}

test "parseAndEnforceArgs rejects bypass flags" {
    const blocked = [_][]const []const u8{
        &.{"-fentry=custom"},
        &.{"-fno-entry"},
        &.{"-Wl,-nopie"},
        &.{"-Wl,-no_pie"},
        &.{ "-Xlinker", "-nopie" },
        &.{"-O"},
        &.{"-O3"},
        &.{"--config=evil.cfg"},
        &.{"-plugin=evil.so"},
        &.{"-fsanitize-c=off"},
        &.{"-L/tmp"},
        &.{"--sysroot=/tmp"},
        &.{"-Wl,-L/tmp"},
        &.{"-nostdlib"},
        &.{"-fsanitize-trap=none"},
        &.{ "--library-directory", "/tmp" },
        &.{ "--libc", "/tmp/libc.txt" },
        &.{"-feach-lib-rpath"},
        &.{"--no-dynamic-linker"},
        &.{ "--build-runner", "/tmp/runner.zig" },
        &.{ "--build-file", "/tmp/build.zig" },
        &.{ "--cache-dir", "/tmp/cache" },
        &.{ "--global-cache-dir", "/tmp/gcache" },
        &.{"-no-dynamic-linker"},
        &.{"-I/tmp/inc"},
        &.{"--no-dynamicbase"},
        &.{ "-pagezero_size", "0x100" },
        &.{ "-isystem", "/tmp" },
        &.{ "-idirafter", "/tmp" },
        &.{"-F/tmp"},
        &.{"-Wp,-I,/tmp"},
        &.{"--no-nxcompat"},
        &.{"--no-entry"},
        &.{"-isysroot/tmp"},
        &.{"--release"},
        &.{ "--release", "safe" },
        &.{"--optimize"},
        &.{ "--test-cmd", "/bin/sh" },
        &.{ "--test-runner", "/tmp/r.zig" },
        &.{"--test-cmd-bin"},
        &.{"--listen=-"},
        &.{ "-z", "notext" },
        &.{"-Wl,-z,notext"},
        &.{"-fallow-shlib-undefined"},
        &.{"--allow-shlib-undefined"},
        &.{"-allow-shlib-undefined"},
        &.{ "--dep", "evil" },
        &.{"-Mroot=/tmp/evil.zig"},
        &.{ "-cflags", "-O3" },
        &.{"--disable-new-dtags"},
        &.{"-Wl,--no-dynamicbase"},
        &.{"-Wl,--no-nxcompat"},
        &.{"-Wl,--disable-new-dtags"},
        &.{"-Wl,-pagezero_size,0x100"},
        &.{"--image-base=0x400000"},
        &.{"-Wl,-l:/tmp/libx.so"},
        &.{ "-Xlinker", "--just-symbols=/tmp/s" },
    };
    for (blocked) |argv| {
        try std.testing.expectError(error.WeakSafetyProfile, parseAndEnforceArgs(argv));
    }
    try std.testing.expectError(error.SandboxPolicyViolation, parseAndEnforceArgs(&.{ "zig", "fetch", "https://example.com" }));
    try std.testing.expectError(error.SandboxPolicyViolation, parseAndEnforceArgs(&.{ "fetch", "https://example.com" }));
    try parseAndEnforceArgs(&.{ "-O", "ReleaseSafe" });
    try parseAndEnforceArgs(&.{ "-O", "Debug" });
    const zero_cert = ProofCertificate{
        .obligation_hash = @splat(0),
        .status = .z3_bounds_and_overflow_proved,
        .covers_bounds = true,
        .covers_overflow = true,
    };
    try std.testing.expect(!zero_cert.permitsRuntimeElision());
}
