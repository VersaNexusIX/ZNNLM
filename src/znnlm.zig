const std = @import("std");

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

pub const ProofCertificate = struct {
    obligation_hash: [32]u8,
    status: ProofStatus,
    covers_bounds: bool,
    covers_overflow: bool,

    pub fn permitsRuntimeElision(self: ProofCertificate) bool {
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
        if (self.allow_net or self.allow_shell) return error.SandboxPolicyViolation;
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
    var actual: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(payload, &actual, .{});
    const actual_hex = std.fmt.bytesToHex(actual, .lower);
    if (!std.mem.eql(u8, &actual_hex, expected_hex)) return error.DigestMismatch;
}
