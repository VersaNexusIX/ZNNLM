const std = @import("std");
const builtin = @import("builtin");

extern fn dlopen(filename: [*:0]const u8, flags: c_int) callconv(.c) ?*anyopaque;
extern fn dlsym(handle: *anyopaque, symbol: [*:0]const u8) callconv(.c) ?*anyopaque;
extern fn dlclose(handle: *anyopaque) callconv(.c) c_int;
extern fn sysconf(name: c_int) callconv(.c) c_long;
extern fn getenv(name: [*:0]const u8) callconv(.c) ?[*:0]const u8;
extern fn unsetenv(name: [*:0]const u8) callconv(.c) c_int;
extern fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) callconv(.c) c_int;

var gpu_loader_env_unsafe = std.atomic.Value(bool).init(false);

const LinuxStatx = struct {
    uid: u32 = 0,
    gid: u32 = 0,
    mode: u32 = 0,
};

fn parseLinuxStatRaw(raw: *const [256]u8, out: *LinuxStatx) void {
    if (builtin.cpu.arch == .x86_64) {
        out.mode = std.mem.readInt(u32, raw[24..28], .little);
        out.uid = std.mem.readInt(u32, raw[28..32], .little);
        out.gid = std.mem.readInt(u32, raw[32..36], .little);
    } else if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64) {
        out.mode = std.mem.readInt(u32, raw[16..20], .little);
        out.uid = std.mem.readInt(u32, raw[24..28], .little);
        out.gid = std.mem.readInt(u32, raw[28..32], .little);
    } else {
        out.uid = std.mem.readInt(u32, raw[20..24], .little);
        out.gid = std.mem.readInt(u32, raw[24..28], .little);
        out.mode = std.mem.readInt(u16, raw[28..30], .little);
    }
}

fn linuxFstat(fd: std.os.linux.fd_t, out: *LinuxStatx) bool {
    if (fd < 0) return false;
    const fd_u: usize = @intCast(fd);
    var raw: [256]u8 = @splat(0);
    if (builtin.cpu.arch == .x86_64 or builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64) {
        const rc = std.os.linux.syscall2(.fstat, fd_u, @intFromPtr(&raw));
        if (!linuxSyscallOk(rc)) return false;
        parseLinuxStatRaw(&raw, out);
        return true;
    }
    const empty: [*:0]const u8 = "";
    const rc = std.os.linux.syscall5(.statx, fd_u, @intFromPtr(empty), 0x1000, 0x07ff, @intFromPtr(&raw));
    if (!linuxSyscallOk(rc)) return false;
    parseLinuxStatRaw(&raw, out);
    return true;
}

fn linuxFstatatNoFollow(dfd: std.os.linux.fd_t, base: [*:0]const u8, out: *LinuxStatx) bool {
    const dfd_u: usize = @bitCast(@as(isize, dfd));
    var raw: [256]u8 = @splat(0);
    if (builtin.cpu.arch == .x86_64 or builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64) {
        const fstatat_sys = if (@hasField(std.os.linux.SYS, "fstatat")) std.os.linux.SYS.fstatat else std.os.linux.SYS.newfstatat;
        const rc = std.os.linux.syscall4(fstatat_sys, dfd_u, @intFromPtr(base), @intFromPtr(&raw), 0x0100);
        if (!linuxSyscallOk(rc)) return false;
        parseLinuxStatRaw(&raw, out);
        return true;
    }
    const rc = std.os.linux.syscall5(.statx, dfd_u, @intFromPtr(base), 0x0100, 0x07ff, @intFromPtr(&raw));
    if (!linuxSyscallOk(rc)) return false;
    parseLinuxStatRaw(&raw, out);
    return true;
}

fn linuxSyscallOk(rc: usize) bool {
    const signed: isize = @bitCast(rc);
    return signed >= 0 or signed < -4095;
}

fn linuxSyscallErrno(rc: usize) u16 {
    const signed: isize = @bitCast(rc);
    if (signed < 0 and signed >= -4095) return @intCast(-signed);
    return 0;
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

fn isSafeTermuxFile(path: [*:0]const u8) bool {
    if (builtin.os.tag != .linux) return false;
    const flags: std.os.linux.O = .{ .ACCMODE = .RDONLY, .NOFOLLOW = true, .CLOEXEC = true };
    const rc = std.os.linux.openat(std.os.linux.AT.FDCWD, path, flags, 0);
    if (!linuxSyscallOk(rc)) return false;
    const fd: std.os.linux.fd_t = @intCast(rc);
    defer _ = std.os.linux.close(fd);
    var st: LinuxStatx = undefined;
    if (!linuxFstat(fd, &st)) return false;
    if ((st.mode & 0o170000) != 0o100000) return false;
    const me = std.os.linux.geteuid();
    const my_gid = std.os.linux.getegid();
    if (st.uid != 0 and st.uid != me) return false;
    if ((st.mode & 0o002) != 0) return false;
    if ((st.mode & 0o020) != 0 and !(st.uid == me and st.gid == my_gid)) return false;
    return true;
}

fn isAllowedTermuxEntry(entry: []const u8, allow_file: bool) bool {
    const p1 = "/data/data/com.termux/files/usr/lib";
    const p2 = "/data/user/0/com.termux/files/usr/lib";
    const allowed_files = [_][*:0]const u8{
        "/data/data/com.termux/files/usr/lib/libtermux-exec.so",
        "/data/user/0/com.termux/files/usr/lib/libtermux-exec.so",
        "/data/data/com.termux/files/usr/lib/libtermux-exec-ld-preload.so",
        "/data/user/0/com.termux/files/usr/lib/libtermux-exec-ld-preload.so",
    };
    if (entry.len == 0) return false;
    if (!allow_file) {
        return std.mem.eql(u8, entry, p1) or std.mem.eql(u8, entry, p2);
    }
    for (allowed_files) |af| {
        if (std.mem.eql(u8, entry, std.mem.span(af))) return isSafeTermuxFile(af);
    }
    return false;
}

fn isAllowedTermuxLoaderList(name: []const u8, val: []const u8) bool {
    const is_preload = std.mem.eql(u8, name, "LD_PRELOAD");
    var count: usize = 0;
    if (is_preload) {
        var it = std.mem.tokenizeAny(u8, val, ": \t");
        while (it.next()) |part| {
            if (!isAllowedTermuxEntry(part, true)) return false;
            count += 1;
        }
        return count > 0;
    }
    var it = std.mem.splitScalar(u8, val, ':');
    while (it.next()) |part| {
        if (!isAllowedTermuxEntry(part, false)) return false;
        count += 1;
    }
    return count > 0;
}

fn hasUnsafeDynamicLoaderEnv() bool {
    const blocked = [_][*:0]const u8{
        "LD_PRELOAD",
        "LD_LIBRARY_PATH",
        "LD_AUDIT",
        "LD_RUN_PATH",
        "LD_DYNAMIC_WEAK",
        "LD_PROFILE",
        "LD_PROFILE_OUTPUT",
        "GCONV_PATH",
    };
    for (blocked) |name| {
        if (getenv(name)) |val| {
            const s = std.mem.span(val);
            if (s.len == 0) continue;
            if (builtin.abi == .android) {
                const n = std.mem.span(name);
                if ((std.mem.eql(u8, n, "LD_PRELOAD") or std.mem.eql(u8, n, "LD_LIBRARY_PATH")) and
                    isAllowedTermuxLoaderList(n, s))
                {
                    continue;
                }
            }
            return true;
        }
    }
    return false;
}

var gpu_env_sanitized = std.atomic.Value(u32).init(0);
var gpu_seal_key: [32]u8 = undefined;
var gpu_seal_state = std.atomic.Value(u64).init(0);

fn currentGpuPid() i32 {
    return switch (builtin.os.tag) {
        .linux => std.os.linux.getpid(),
        .macos, .freebsd, .netbsd, .openbsd => @intCast(std.posix.system.getpid()),
        .windows => @bitCast(std.os.windows.GetCurrentProcessId()),
        else => 0,
    };
}

fn packGpuSealState(status: u2, pid: i32) u64 {
    return (@as(u64, status) << 32) | @as(u64, @as(u32, @bitCast(pid)));
}

fn getGpuSealKey() *const [32]u8 {
    const pid = currentGpuPid();
    const ready = packGpuSealState(2, pid);
    if (gpu_seal_state.load(.acquire) == ready) {
        return &gpu_seal_key;
    }
    const init_tok = packGpuSealState(1, pid);
    while (true) {
        const cur = gpu_seal_state.load(.acquire);
        if (cur == ready) return &gpu_seal_key;
        if (cur != init_tok and gpu_seal_state.cmpxchgStrong(cur, init_tok, .acq_rel, .acquire) == null) {
            fillOsRandom(&gpu_seal_key);
            gpu_seal_state.store(ready, .release);
            return &gpu_seal_key;
        }
        std.Thread.yield() catch std.atomic.spinLoopHint();
    }
}

fn sanitizeGpuLoaderEnv() void {
    if (hasUnsafeDynamicLoaderEnv()) gpu_loader_env_unsafe.store(true, .release);
    const vars = [_][*:0]const u8{
        "VK_ICD_FILENAMES",
        "VK_DRIVER_FILES",
        "VK_ADD_DRIVER_FILES",
        "VK_LAYER_PATH",
        "VK_ADD_LAYER_PATH",
        "VK_IMPLICIT_LAYER_PATH",
        "VK_INSTANCE_LAYERS",
        "VK_LOADER_LAYERS_ENABLE",
        "VK_LOADER_LAYERS_ALLOW",
        "VK_LOADER_DRIVERS_SELECT",
        "VK_LOADER_DRIVERS_DISABLE",
        "VK_LOADER_DEBUG",
        "OCL_ICD_VENDORS",
        "OCL_ICD_FILENAMES",
        "OPENCL_VENDOR_PATH",
        "OPENCL_ICD_PATH",
        "LIBGL_DRIVERS_PATH",
        "MESA_LOADER_DRIVER_OVERRIDE",
        "GALLIUM_DRIVER",
        "CUDA_INJECTION64_PATH",
        "HSA_TOOLS_LIB",
        "ROCP_TOOL_LIB",
        "ROCM_PATH",
        "HIP_PATH",
        "XDG_DATA_HOME",
        "XDG_DATA_DIRS",
        "XDG_CONFIG_HOME",
        "XDG_CONFIG_DIRS",
        "LD_PROFILE",
        "LD_PROFILE_OUTPUT",
    };
    for (vars) |v| _ = unsetenv(v);
    _ = setenv("VK_LOADER_LAYERS_DISABLE", "~all~", 1);
    _ = setenv("XDG_DATA_HOME", "/nonexistent", 1);
    _ = setenv("XDG_CONFIG_HOME", "/nonexistent", 1);
    _ = setenv("XDG_CONFIG_DIRS", "/etc/xdg", 1);
    _ = setenv("XDG_DATA_DIRS", "/usr/share", 1);
}

fn isSingleThreadedLinux() bool {
    if (builtin.os.tag != .linux) return true;
    const at_fdcwd: usize = @bitCast(@as(isize, -100));
    const path: [*:0]const u8 = "/proc/self/status";
    const fd_rc: isize = @bitCast(std.os.linux.syscall4(.openat, at_fdcwd, @intFromPtr(path), 0, 0));
    if (fd_rc < 0) return false;
    const fd: usize = @intCast(fd_rc);
    defer _ = std.os.linux.syscall1(.close, fd);
    var buf: [2048]u8 = undefined;
    const n_rc: isize = @bitCast(std.os.linux.syscall3(.read, fd, @intFromPtr(&buf), buf.len));
    if (n_rc <= 0) return false;
    const data = buf[0..@intCast(n_rc)];
    const needle = "Threads:";
    var i: usize = 0;
    while (i + needle.len <= data.len) : (i += 1) {
        if ((i == 0 or data[i - 1] == '\n') and std.mem.eql(u8, data[i .. i + needle.len], needle)) {
            var j = i + needle.len;
            while (j < data.len and (data[j] == ' ' or data[j] == '\t')) : (j += 1) {}
            if (j < data.len and data[j] == '1') {
                const next = j + 1;
                if (next == data.len or data[next] == '\n' or data[next] == '\r') return true;
            }
            return false;
        }
    }
    return false;
}

pub fn initGpuEnvSingleThreaded() void {
    if (gpu_env_sanitized.load(.acquire) == 2) return;
    if (gpu_env_sanitized.cmpxchgStrong(0, 1, .acq_rel, .acquire) == null) {
        if (!isSingleThreadedLinux()) {
            gpu_env_sanitized.store(0, .release);
            futexWake(&gpu_env_sanitized, std.math.maxInt(u32));
            return;
        }
        sanitizeGpuLoaderEnv();
        gpu_env_sanitized.store(2, .release);
        futexWake(&gpu_env_sanitized, std.math.maxInt(u32));
        return;
    }
    while (true) {
        const st = gpu_env_sanitized.load(.acquire);
        if (st == 2 or st == 0) return;
        futexWait(&gpu_env_sanitized, 1);
    }
}
const FUTEX_WAIT_PRIVATE: usize = 128;
const FUTEX_WAKE_PRIVATE: usize = 129;
const PosixTimespec = if (builtin.os.tag == .linux) std.os.linux.timespec else extern struct { sec: isize, nsec: isize };
extern fn nanosleep(req: *const PosixTimespec, rem: ?*PosixTimespec) callconv(.c) c_int;

fn futexWait(ptr: *const std.atomic.Value(u32), expect: u32) void {
    if (builtin.os.tag == .linux) {
        _ = std.os.linux.syscall6(.futex, @intFromPtr(&ptr.raw), FUTEX_WAIT_PRIVATE, @as(usize, expect), 0, 0, 0);
    } else {
        const ts = PosixTimespec{ .sec = 0, .nsec = 50_000 };
        _ = nanosleep(&ts, null);
    }
}

fn futexWake(ptr: *const std.atomic.Value(u32), max_waiters: u32) void {
    if (builtin.os.tag == .linux) {
        _ = std.os.linux.syscall3(.futex, @intFromPtr(&ptr.raw), FUTEX_WAKE_PRIVATE, @as(usize, max_waiters));
    }
}
extern fn pthread_create(thread: *usize, attr: ?*const anyopaque, start_routine: *const fn (?*anyopaque) callconv(.c) ?*anyopaque, arg: ?*anyopaque) callconv(.c) c_int;
extern fn pthread_join(thread: usize, retval: ?*?*anyopaque) callconv(.c) c_int;

const RTLD_NOW_LOCAL: c_int = if (builtin.abi == .android and @sizeOf(usize) == 4) 0 else 2;
const SC_NPROCESSORS_ONLN: c_int = if (builtin.os.tag == .macos or builtin.os.tag == .freebsd) 58 else if (builtin.abi == .android) 97 else 84;
pub const MAX_SAFE_BUFFER_BYTES: u64 = 256 * 1024 * 1024;
pub const MAX_SAFE_SPIRV_WORDS: usize = 262_144;
pub const MAX_SAFE_ROUNDS: u32 = 1_000_000;
pub const MAX_SAFE_WORKGROUPS: u32 = 65_535;
pub const SPIRV_MAGIC: u32 = 0x07230203;
pub const GPU_FENCE_TIMEOUT_NS: u64 = 10_000_000_000;

pub const V4u = @Vector(4, u32);
pub const V4s = @Vector(4, u5);
pub const V4f = @Vector(4, f32);

pub fn cpuCount() usize {
    const aff = std.Thread.getCpuCount() catch 1;
    const sc = sysconf(SC_NPROCESSORS_ONLN);
    const onln: usize = if (sc > 0 and sc <= 256) @intCast(sc) else 1;
    return @max(1, @min(@max(aff, onln), 32));
}

fn loadFn(comptime T: type, handle: *anyopaque, sym_name: [*:0]const u8) ?T {
    const p = dlsym(handle, sym_name) orelse return null;
    return @as(T, @ptrCast(@alignCast(p)));
}

fn lockAtomic(lock: *std.atomic.Value(u32)) void {
    while (lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        futexWait(lock, 1);
    }
}

fn unlockAtomic(lock: *std.atomic.Value(u32)) void {
    lock.store(0, .release);
    futexWake(lock, 1);
}

fn openRootTrustedDir(dir_slice: []const u8) ?std.os.linux.fd_t {
    if (dir_slice.len == 0 or dir_slice[0] != '/') return null;
    const dir_flags: std.os.linux.O = .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .NOFOLLOW = true, .CLOEXEC = true };
    const rc_root = std.os.linux.openat(std.os.linux.AT.FDCWD, "/", dir_flags, 0);
    if (!linuxSyscallOk(rc_root)) return null;
    var dfd: std.os.linux.fd_t = @intCast(rc_root);
    var it = std.mem.splitScalar(u8, dir_slice[1..], '/');
    while (it.next()) |seg| {
        if (seg.len == 0) continue;
        if (seg.len >= 255 or std.mem.eql(u8, seg, ".") or std.mem.eql(u8, seg, "..")) {
            _ = std.os.linux.close(dfd);
            return null;
        }
        var seg_z: [256]u8 = undefined;
        @memcpy(seg_z[0..seg.len], seg);
        seg_z[seg.len] = 0;
        const rc_next = std.os.linux.openat(dfd, @ptrCast(&seg_z), dir_flags, 0);
        _ = std.os.linux.close(dfd);
        if (!linuxSyscallOk(rc_next)) return null;
        dfd = @intCast(rc_next);
        var st: LinuxStatx = undefined;
        if (!linuxFstat(dfd, &st) or st.uid != 0 or (st.mode & 0o022) != 0) {
            _ = std.os.linux.close(dfd);
            return null;
        }
    }
    return dfd;
}

fn isAndroidTrustedSyslibPrefix(slice: []const u8) bool {
    if (std.mem.indexOf(u8, slice, "..") != null or std.mem.indexOf(u8, slice, "//") != null) return false;
    return std.mem.startsWith(u8, slice, "/system/lib64/") or
        std.mem.startsWith(u8, slice, "/system/vendor/lib64/") or
        std.mem.startsWith(u8, slice, "/vendor/lib64/");
}

fn verifyAndroidSysAncestors(slice: []const u8) bool {
    const slash = std.mem.lastIndexOfScalar(u8, slice, '/') orelse return false;
    if (slash == 0 or slash >= 511) return false;
    var anc: [512]u8 = undefined;
    @memcpy(anc[0..slash], slice[0..slash]);
    anc[slash] = 0;
    var i: usize = 1;
    while (i <= slash) : (i += 1) {
        if (i == slash or anc[i] == '/') {
            const saved = anc[i];
            anc[i] = 0;
            var ast: LinuxStatx = undefined;
            if (!linuxFstatatNoFollow(std.os.linux.AT.FDCWD, @ptrCast(&anc), &ast)) return false;
            const kind = ast.mode & 0o170000;
            const cur = anc[0..i];
            const is_vendor_link = (kind == 0o120000 and (std.mem.eql(u8, cur, "/vendor") or std.mem.eql(u8, cur, "/system/vendor")));
            if (ast.uid != 0) return false;
            if (!is_vendor_link and (kind != 0o040000 or (ast.mode & 0o022) != 0)) return false;
            anc[i] = saved;
        }
    }
    return true;
}

fn openAndroidTrustedSyslibFd(path: [*:0]const u8, slice: []const u8, slash: usize) ?std.os.linux.fd_t {
    if (!isAndroidTrustedSyslibPrefix(slice)) return null;
    if (!verifyAndroidSysAncestors(slice)) return null;
    const flags: std.os.linux.O = .{ .ACCMODE = .RDONLY, .NOFOLLOW = true, .CLOEXEC = true };
    var rc_open = std.os.linux.openat(std.os.linux.AT.FDCWD, path, flags, 0);
    if (linuxSyscallErrno(rc_open) == @intFromEnum(std.os.linux.E.LOOP)) {
        var lst: LinuxStatx = undefined;
        if (!linuxFstatatNoFollow(std.os.linux.AT.FDCWD, path, &lst)) return null;
        if ((lst.mode & 0o170000) != 0o120000 or lst.uid != 0) return null;
        var link_buf: [512]u8 = undefined;
        const rlen = std.os.linux.readlinkat(std.os.linux.AT.FDCWD, path, &link_buf, link_buf.len - 1);
        if (!linuxSyscallOk(rlen) or rlen == 0 or rlen >= link_buf.len - 1) return null;
        link_buf[rlen] = 0;
        const target = link_buf[0..rlen];
        if (target[0] == '/') {
            if (!isAndroidTrustedSyslibPrefix(target) or !verifyAndroidSysAncestors(target)) return null;
            rc_open = std.os.linux.openat(std.os.linux.AT.FDCWD, @ptrCast(&link_buf), flags, 0);
        } else {
            if (std.mem.indexOfScalar(u8, target, '/') != null) return null;
            var resolved: [512]u8 = undefined;
            const rslice = std.fmt.bufPrint(resolved[0 .. resolved.len - 1], "{s}/{s}", .{ slice[0..slash], target }) catch return null;
            resolved[rslice.len] = 0;
            if (!isAndroidTrustedSyslibPrefix(rslice)) return null;
            rc_open = std.os.linux.openat(std.os.linux.AT.FDCWD, @ptrCast(&resolved), flags, 0);
        }
    }
    if (!linuxSyscallOk(rc_open)) return null;
    return @intCast(rc_open);
}

fn isPosixUnixHost() bool {
    return builtin.os.tag == .macos or builtin.os.tag == .freebsd or builtin.os.tag == .openbsd or builtin.os.tag == .netbsd;
}

fn openPosixTrustedSharedObject(path: [*:0]const u8, slice: []const u8, slash: usize) ?*anyopaque {
    if (comptime !isPosixUnixHost()) return null;
    if (std.mem.indexOf(u8, slice, "..") != null or std.mem.indexOf(u8, slice, "//") != null) return null;
    const dfd = std.posix.openat(std.posix.AT.FDCWD, "/", .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0) catch return null;
    var cur_dfd = dfd;
    var it = std.mem.splitScalar(u8, slice[1..slash], '/');
    while (it.next()) |seg| {
        if (seg.len == 0) continue;
        if (seg.len >= 255 or std.mem.eql(u8, seg, ".") or std.mem.eql(u8, seg, "..")) {
            std.posix.close(cur_dfd);
            return null;
        }
        const next_dfd = std.posix.openat(cur_dfd, seg, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .NOFOLLOW = true, .CLOEXEC = true }, 0) catch {
            std.posix.close(cur_dfd);
            return null;
        };
        std.posix.close(cur_dfd);
        cur_dfd = next_dfd;
        const dst = std.posix.fstat(cur_dfd) catch {
            std.posix.close(cur_dfd);
            return null;
        };
        if (dst.uid != 0 or (dst.mode & 0o022) != 0) {
            std.posix.close(cur_dfd);
            return null;
        }
    }
    defer std.posix.close(cur_dfd);
    const fd = std.posix.openat(cur_dfd, slice[slash + 1 ..], .{ .ACCMODE = .RDONLY, .NOFOLLOW = true, .CLOEXEC = true }, 0) catch return null;
    defer std.posix.close(fd);
    const st = std.posix.fstat(fd) catch return null;
    if ((st.mode & 0o170000) != 0o100000 or st.uid != 0 or (st.mode & 0o022) != 0) return null;
    return dlopen(path, RTLD_NOW_LOCAL);
}

fn openTrustedSharedObject(path: [*:0]const u8) ?*anyopaque {
    if (builtin.os.tag != .linux and !isPosixUnixHost()) return null;
    if (gpu_env_sanitized.load(.acquire) != 2) return null;
    if (gpu_loader_env_unsafe.load(.acquire) or hasUnsafeDynamicLoaderEnv()) return null;
    const slice = std.mem.span(path);
    const slash = std.mem.lastIndexOfScalar(u8, slice, '/') orelse return null;
    if (slash == 0 or slash >= 511) return null;
    if (comptime isPosixUnixHost()) {
        return openPosixTrustedSharedObject(path, slice, slash);
    }
    const base: [*:0]const u8 = @ptrCast(slice.ptr + slash + 1);
    const fd: std.os.linux.fd_t = blk: {
        if (builtin.abi == .android) {
            break :blk openAndroidTrustedSyslibFd(path, slice, slash) orelse return null;
        }
        const dfd = openRootTrustedDir(slice[0..slash]) orelse return null;
        defer _ = std.os.linux.close(dfd);
        const flags: std.os.linux.O = .{ .ACCMODE = .RDONLY, .NOFOLLOW = true, .CLOEXEC = true };
        var rc_open = std.os.linux.openat(dfd, base, flags, 0);
        if (linuxSyscallErrno(rc_open) == @intFromEnum(std.os.linux.E.LOOP)) {
            var lst: LinuxStatx = undefined;
            if (!linuxFstatatNoFollow(dfd, base, &lst)) return null;
            if ((lst.mode & 0o170000) != 0o120000 or lst.uid != 0) return null;
            var link_buf: [512]u8 = undefined;
            const rlen = std.os.linux.readlinkat(dfd, base, &link_buf, link_buf.len - 1);
            if (!linuxSyscallOk(rlen) or rlen == 0 or rlen >= link_buf.len - 1) return null;
            link_buf[rlen] = 0;
            const target = link_buf[0..rlen];
            if (target[0] == '/') {
                const tslash = std.mem.lastIndexOfScalar(u8, target, '/') orelse return null;
                if (tslash == 0) return null;
                const tdfd = openRootTrustedDir(target[0..tslash]) orelse return null;
                defer _ = std.os.linux.close(tdfd);
                rc_open = std.os.linux.openat(tdfd, @ptrCast(link_buf[tslash + 1 ..].ptr), flags, 0);
            } else {
                if (std.mem.indexOfScalar(u8, target, '/') != null) return null;
                rc_open = std.os.linux.openat(dfd, @ptrCast(&link_buf), flags, 0);
            }
        }
        if (!linuxSyscallOk(rc_open)) return null;
        break :blk @intCast(rc_open);
    };
    defer _ = std.os.linux.close(fd);
    var st: LinuxStatx = undefined;
    if (!linuxFstat(fd, &st)) return null;
    if ((st.mode & 0o170000) != 0o100000) return null;
    if (st.uid != 0) return null;
    if ((st.mode & 0o022) != 0) return null;
    if (builtin.abi == .android) {
        if (dlopen(path, RTLD_NOW_LOCAL)) |h| return h;
        const base_slice = slice[slash + 1 ..];
        if (std.mem.eql(u8, base_slice, "libvulkan.so") or std.mem.eql(u8, base_slice, "libGLESv2.so") or
            std.mem.eql(u8, base_slice, "libOpenCL.so") or std.mem.eql(u8, base_slice, "libPVROCL.so"))
        {
            return dlopen(base, RTLD_NOW_LOCAL);
        }
        return null;
    }
    var fd_path_buf: [64]u8 = undefined;
    const fd_slice = std.fmt.bufPrint(fd_path_buf[0 .. fd_path_buf.len - 1], "/proc/self/fd/{d}", .{fd}) catch return null;
    fd_path_buf[fd_slice.len] = 0;
    const fd_path: [*:0]const u8 = @ptrCast(&fd_path_buf);
    return dlopen(fd_path, RTLD_NOW_LOCAL);
}

fn hasWin32SystemSymbol(dll_name: [*:0]const u8, sym_name: [*:0]const u8) bool {
    if (comptime builtin.os.tag != .windows) return false;
    const w = struct {
        extern "kernel32" fn LoadLibraryExA(lpLibFileName: [*:0]const u8, hFile: ?*anyopaque, dwFlags: u32) callconv(.winapi) ?*anyopaque;
        extern "kernel32" fn GetProcAddress(hModule: *anyopaque, lpProcName: [*:0]const u8) callconv(.winapi) ?*anyopaque;
        extern "kernel32" fn FreeLibrary(hLibModule: *anyopaque) callconv(.winapi) i32;
    };
    const h = w.LoadLibraryExA(dll_name, null, 0x0000_0800) orelse return false;
    const p = w.GetProcAddress(h, sym_name);
    _ = w.FreeLibrary(h);
    return p != null;
}

fn hasSymbol(paths: []const [*:0]const u8, sym_name: [*:0]const u8) bool {
    if (comptime builtin.os.tag == .windows) {
        for (paths) |p| {
            if (hasWin32SystemSymbol(p, sym_name)) return true;
        }
        return false;
    }
    for (paths) |p| {
        if (openTrustedSharedObject(p)) |h| {
            const s = dlsym(h, sym_name);
            _ = dlclose(h);
            if (s != null) return true;
        }
    }
    return false;
}

pub const MultiGpuInventory = struct {
    vulkan: bool,
    opencl: bool,
    opengl: bool = false,
    cuda: bool,
    rocm: bool,
    metal: bool = false,
    dx12: bool = false,
    cpu_cores: usize,
};

pub fn probeAllDrivers() MultiGpuInventory {
    if (comptime builtin.os.tag == .windows) {
        const wvk = [_][*:0]const u8{"vulkan-1.dll"};
        const wcl = [_][*:0]const u8{"OpenCL.dll"};
        const wgl = [_][*:0]const u8{"opengl32.dll"};
        const wcu = [_][*:0]const u8{"nvcuda.dll"};
        const whip = [_][*:0]const u8{"amdhip64.dll"};
        const wdx = [_][*:0]const u8{"d3d12.dll"};
        return .{
            .vulkan = hasSymbol(&wvk, "vkCreateInstance"),
            .opencl = hasSymbol(&wcl, "clGetPlatformIDs"),
            .opengl = hasSymbol(&wgl, "glGetString"),
            .cuda = hasSymbol(&wcu, "cuInit"),
            .rocm = hasSymbol(&whip, "hipGetDeviceCount"),
            .metal = false,
            .dx12 = hasSymbol(&wdx, "D3D12CreateDevice"),
            .cpu_cores = cpuCount(),
        };
    }
    const vk = if (builtin.abi == .android)
        [_][*:0]const u8{ "/system/lib64/libvulkan.so", "/system/vendor/lib64/libvulkan.so", "/vendor/lib64/libvulkan.so" }
    else if (builtin.os.tag == .macos)
        [_][*:0]const u8{ "/opt/homebrew/lib/libvulkan.1.dylib", "/usr/local/lib/libvulkan.1.dylib" }
    else
        [_][*:0]const u8{ "/usr/lib/x86_64-linux-gnu/libvulkan.so.1", "/usr/lib/aarch64-linux-gnu/libvulkan.so.1", "/usr/lib/riscv64-linux-gnu/libvulkan.so.1", "/usr/lib/arm-linux-gnueabihf/libvulkan.so.1", "/usr/lib64/libvulkan.so.1", "/usr/lib/libvulkan.so.1", "/usr/local/lib/libvulkan.so.1" };
    const cl = if (builtin.abi == .android)
        [_][*:0]const u8{ "/system/lib64/libOpenCL.so", "/system/lib64/libPVROCL.so" }
    else if (builtin.os.tag == .macos)
        [_][*:0]const u8{"/System/Library/Frameworks/OpenCL.framework/OpenCL"}
    else
        [_][*:0]const u8{ "/usr/lib/x86_64-linux-gnu/libOpenCL.so.1", "/usr/lib/aarch64-linux-gnu/libOpenCL.so.1", "/usr/lib/riscv64-linux-gnu/libOpenCL.so.1", "/usr/lib/arm-linux-gnueabihf/libOpenCL.so.1", "/usr/lib64/libOpenCL.so.1", "/usr/lib/libOpenCL.so.1", "/usr/local/lib/libOpenCL.so.1", "/usr/lib/aarch64-linux-gnu/libPVROCL.so", "/usr/lib/riscv64-linux-gnu/libPVROCL.so", "/usr/lib/libPVROCL.so", "/usr/lib/aarch64-linux-gnu/libmali.so", "/usr/lib/libmali.so" };
    const gl = if (builtin.abi == .android)
        [_][*:0]const u8{"/system/lib64/libGLESv2.so"}
    else if (builtin.os.tag == .macos)
        [_][*:0]const u8{"/System/Library/Frameworks/OpenGL.framework/OpenGL"}
    else
        [_][*:0]const u8{ "/usr/lib/x86_64-linux-gnu/libGL.so.1", "/usr/lib/aarch64-linux-gnu/libGL.so.1", "/usr/lib/riscv64-linux-gnu/libGL.so.1", "/usr/lib64/libGL.so.1", "/usr/lib/libGL.so.1", "/usr/local/lib/libGL.so.1", "/usr/lib/aarch64-linux-gnu/libGLESv2.so.2", "/usr/lib/riscv64-linux-gnu/libGLESv2.so.2", "/usr/lib/libGLESv2.so.2" };
    const cu = [_][*:0]const u8{ "/usr/lib/x86_64-linux-gnu/libcuda.so.1", "/usr/lib/aarch64-linux-gnu/libcuda.so.1", "/usr/lib64/libcuda.so.1", "/usr/lib/libcuda.so.1" };
    const hip = [_][*:0]const u8{ "/opt/rocm/lib/libamdhip64.so", "/usr/lib/x86_64-linux-gnu/libamdhip64.so", "/usr/lib64/libamdhip64.so" };
    const metal_paths = [_][*:0]const u8{"/System/Library/Frameworks/Metal.framework/Metal"};
    return .{
        .vulkan = hasSymbol(&vk, "vkCreateInstance"),
        .opencl = hasSymbol(&cl, "clGetPlatformIDs"),
        .opengl = hasSymbol(&gl, "glGetString"),
        .cuda = if (builtin.os.tag == .macos) false else hasSymbol(&cu, "cuInit"),
        .rocm = if (builtin.os.tag == .macos) false else hasSymbol(&hip, "hipGetDeviceCount"),
        .metal = if (builtin.os.tag == .macos) hasSymbol(&metal_paths, "MTLCreateSystemDefaultDevice") else false,
        .cpu_cores = cpuCount(),
    };
}

pub fn validateSpirv(words: []const u32) bool {
    if (words.len < 5 or words.len > MAX_SAFE_SPIRV_WORDS) return false;
    if (words[0] != SPIRV_MAGIC) return false;
    const major = (words[1] >> 16) & 0xFF;
    const minor = (words[1] >> 8) & 0xFF;
    if (major != 1 or minor > 6) return false;
    if (words[3] == 0 or words[4] != 0) return false;
    var i: usize = 5;
    while (i < words.len) {
        const wc: usize = words[i] >> 16;
        if (wc == 0 or wc > words.len - i) return false;
        i += wc;
    }
    return i == words.len;
}

pub fn validateBufferSize(count: usize, elem_bytes: usize) ?u64 {
    const total = std.math.mul(u64, @intCast(count), @intCast(elem_bytes)) catch return null;
    if (total == 0 or total > MAX_SAFE_BUFFER_BYTES) return null;
    return total;
}

pub const WorkloadClass = enum(u8) {
    integer_alu = 1,
    fp32_compute = 2,
    memory_bound = 3,
};

pub const ExecutionTarget = enum(u8) {
    cpu_single = 1,
    cpu_simd_parallel = 2,
    gpu_vulkan = 3,
};

pub const WorkloadSpec = struct {
    item_count: usize,
    ops_per_item: u32,
    transfer_bytes: usize,
    class: WorkloadClass,
    pipeline_warm: bool,
    working_set_bytes: u64 = 0,
};

pub const PlanDecision = struct {
    target: ExecutionTarget,
    est_single_us: f64,
    est_parallel_us: f64,
    est_gpu_us: f64,
    est_gpu_transfer_us: f64 = 0.0,
    est_gpu_kernel_us: f64 = 0.0,
    reason: []const u8,

    pub fn label(self: PlanDecision) []const u8 {
        return switch (self.target) {
            .cpu_single => "CPU_SINGLE",
            .cpu_simd_parallel => "CPU_SIMD_PARALLEL",
            .gpu_vulkan => "GPU_VULKAN",
        };
    }
};

pub const ExecutionPlanner = struct {
    cpu_cores: usize,
    gpu_ready: bool,
    gpu_is_hardware: bool,
    gpu_healthy: bool,
    cpu_load_factor: f64,
    gpu_load_factor: f64,
    gpu_mem_budget_bytes: u64,
    cpu_mem_budget_bytes: u64,
    pool_wake_us: f64,
    pcie_bytes_per_us: f64,
    cpu_scale: [3]f64,
    gpu_scale: [3]f64,
    samples: [3]u32,

    pub fn init(cpu_cores: usize, gpu_ready: bool, gpu_is_hardware: bool) ExecutionPlanner {
        return .{
            .cpu_cores = @max(1, cpu_cores),
            .gpu_ready = gpu_ready,
            .gpu_is_hardware = gpu_is_hardware,
            .gpu_healthy = gpu_ready,
            .cpu_load_factor = 1.0,
            .gpu_load_factor = 1.0,
            .gpu_mem_budget_bytes = MAX_SAFE_BUFFER_BYTES,
            .cpu_mem_budget_bytes = MAX_SAFE_BUFFER_BYTES * 2,
            .pool_wake_us = 350.0,
            .pcie_bytes_per_us = 1800.0,
            .cpu_scale = .{ 1.0, 1.0, 1.0 },
            .gpu_scale = .{ 1.0, 1.0, 1.0 },
            .samples = .{ 0, 0, 0 },
        };
    }

    fn classIndex(class: WorkloadClass) usize {
        return switch (class) {
            .integer_alu => 0,
            .fp32_compute => 1,
            .memory_bound => 2,
        };
    }

    pub fn updateConditions(self: *ExecutionPlanner, cpu_load: f64, gpu_load: f64, gpu_mem_avail_bytes: u64, gpu_healthy: bool) void {
        self.cpu_load_factor = if (std.math.isFinite(cpu_load)) @max(1.0, @min(8.0, cpu_load)) else 1.0;
        self.gpu_load_factor = if (std.math.isFinite(gpu_load)) @max(1.0, @min(8.0, gpu_load)) else 1.0;
        self.gpu_mem_budget_bytes = @min(gpu_mem_avail_bytes, MAX_SAFE_BUFFER_BYTES);
        self.gpu_healthy = gpu_healthy and self.gpu_ready;
    }

    pub fn observeClass(self: *ExecutionPlanner, class: WorkloadClass, target: ExecutionTarget, predicted_us: f64, actual_us: f64) void {
        if (!std.math.isFinite(predicted_us) or !std.math.isFinite(actual_us)) return;
        if (predicted_us <= 1.0 or actual_us <= 0.1) return;
        const idx = classIndex(class);
        const ratio = @max(0.20, @min(5.0, actual_us / predicted_us));
        const alpha: f64 = if (self.samples[idx] < 4) 0.45 else 0.25;
        switch (target) {
            .gpu_vulkan => self.gpu_scale[idx] = self.gpu_scale[idx] * (1.0 - alpha) + ratio * alpha,
            .cpu_single, .cpu_simd_parallel => self.cpu_scale[idx] = self.cpu_scale[idx] * (1.0 - alpha) + ratio * alpha,
        }
        self.samples[idx] +|= 1;
    }

    pub fn observe(self: *ExecutionPlanner, target: ExecutionTarget, predicted_us: f64, actual_us: f64) void {
        self.observeClass(.integer_alu, target, predicted_us, actual_us);
        self.observeClass(.fp32_compute, target, predicted_us, actual_us);
        self.observeClass(.memory_bound, target, predicted_us, actual_us);
    }

    pub fn select(self: ExecutionPlanner, spec: WorkloadSpec) PlanDecision {
        const idx = classIndex(spec.class);
        const total_ops: f64 = @as(f64, @floatFromInt(spec.item_count)) * @as(f64, @floatFromInt(spec.ops_per_item));
        const xfer_bytes: f64 = @floatFromInt(spec.transfer_bytes);
        const req_mem: u64 = if (spec.working_set_bytes > 0) spec.working_set_bytes else @as(u64, @intCast(spec.transfer_bytes));
        const eff_cores: f64 = @floatFromInt(@min(self.cpu_cores, 8));

        const cpu_rate_mops: f64 = switch (spec.class) {
            .integer_alu => 1150.0,
            .fp32_compute => 580.0,
            .memory_bound => 420.0,
        };
        const simd_gain: f64 = switch (spec.class) {
            .integer_alu => 2.5,
            .fp32_compute => 3.2,
            .memory_bound => 1.25,
        };
        const gpu_rate_mops: f64 = switch (spec.class) {
            .integer_alu => 7500.0,
            .fp32_compute => 18500.0,
            .memory_bound => 3600.0,
        };
        const xfer_weight: f64 = switch (spec.class) {
            .integer_alu => 1.15,
            .fp32_compute => 1.0,
            .memory_bound => 1.6,
        };

        const est_single_us = (total_ops / cpu_rate_mops) * self.cpu_scale[idx] * self.cpu_load_factor;
        const par_work_us = (total_ops / (cpu_rate_mops * simd_gain * eff_cores)) * self.cpu_scale[idx] * self.cpu_load_factor;
        const est_parallel_us = if (self.cpu_cores > 1) (self.pool_wake_us + par_work_us) else est_single_us;
        const est_cpu_best_us = @min(est_single_us, est_parallel_us);

        const gpu_mem_ok = (req_mem <= (self.gpu_mem_budget_bytes * 4) / 5);
        const gpu_eligible = self.gpu_ready and self.gpu_is_hardware and self.gpu_healthy and gpu_mem_ok;
        const gpu_dispatch_us: f64 = if (spec.pipeline_warm) 1400.0 else 45000.0;
        const est_gpu_transfer_us: f64 = (xfer_bytes * xfer_weight) / @max(self.pcie_bytes_per_us, 100.0);
        const est_gpu_kernel_us: f64 = (total_ops / gpu_rate_mops) * self.gpu_scale[idx] * self.gpu_load_factor;
        const est_gpu_us: f64 = if (gpu_eligible)
            (gpu_dispatch_us + est_gpu_transfer_us + est_gpu_kernel_us)
        else
            1.0e12;

        if (gpu_eligible and (est_gpu_us * 1.05) < est_cpu_best_us) {
            return .{
                .target = .gpu_vulkan,
                .est_single_us = est_single_us,
                .est_parallel_us = est_parallel_us,
                .est_gpu_us = est_gpu_us,
                .est_gpu_transfer_us = est_gpu_transfer_us,
                .est_gpu_kernel_us = est_gpu_kernel_us,
                .reason = "total GPU latency (dispatch+transfer+kernel) beats CPU",
            };
        }
        if (est_single_us <= est_parallel_us) {
            return .{
                .target = .cpu_single,
                .est_single_us = est_single_us,
                .est_parallel_us = est_parallel_us,
                .est_gpu_us = est_gpu_us,
                .est_gpu_transfer_us = est_gpu_transfer_us,
                .est_gpu_kernel_us = est_gpu_kernel_us,
                .reason = "single-thread latency beats thread-pool wake and GPU transfer cost",
            };
        }
        const par_reason: []const u8 = if (!self.gpu_is_hardware or !self.gpu_ready)
            "no hardware GPU; using SIMD multi-core pool"
        else if (!self.gpu_healthy)
            "GPU unhealthy/throttled; falling back to SIMD multi-core pool"
        else if (!gpu_mem_ok)
            "working set exceeds safe GPU memory budget; using SIMD pool"
        else
            "SIMD multi-core pool beats total GPU latency (transfer+dispatch+kernel)";
        return .{
            .target = .cpu_simd_parallel,
            .est_single_us = est_single_us,
            .est_parallel_us = est_parallel_us,
            .est_gpu_us = est_gpu_us,
            .est_gpu_transfer_us = est_gpu_transfer_us,
            .est_gpu_kernel_us = est_gpu_kernel_us,
            .reason = par_reason,
        };
    }
};

pub fn arx32Simd4(in_v: V4u, rounds: u32) V4u {
    const safe_rounds = @min(rounds, MAX_SAFE_ROUNDS);
    var s: V4u = in_v ^ @as(V4u, @splat(0x9E3779B9));
    var k: V4u = @splat(0x85EBCA6B);
    const sh13: V4s = @splat(13);
    const sh19: V4s = @splat(19);
    const sh17: V4s = @splat(17);
    const sh7: V4s = @splat(7);
    const sh25: V4s = @splat(25);
    const mul_c: V4u = @splat(0x27D4EB2D);
    for (0..safe_rounds) |_| {
        s = ((s << sh13) | (s >> sh19)) +% k;
        s ^= (s >> sh17);
        k = ((k << sh7) | (k >> sh25)) ^ s;
        s *%= mul_c;
    }
    return s;
}

pub fn fp32PolySimd4(x: V4f, rounds: u32) V4f {
    const c05: V4f = @splat(0.5);
    const c025: V4f = @splat(0.25);
    const c285: V4f = @splat(2.85);
    const c1: V4f = @splat(1.0);
    const c001: V4f = @splat(0.01);
    const c005: V4f = @splat(0.05);
    const safe_rounds = @min(rounds, MAX_SAFE_ROUNDS);
    var y: V4f = x * c05 + c025;
    const x001: V4f = x * c001;
    for (0..safe_rounds) |_| {
        const yn = (c285 * y * (c1 - y)) + x001;
        y = yn / (c1 + c005 * yn * yn);
    }
    return y;
}

pub const WorkerFn = *const fn (worker_id: usize, num_workers: usize, ctx: ?*anyopaque) u64;

const PoolSlot = struct {
    pool: *ThreadPoolState,
    worker_id: usize,
};

const ThreadPoolState = struct {
    num_threads: std.atomic.Value(usize),
    tids: [32]usize,
    slots: [32]PoolSlot,
    results: [32]u64,
    epoch: std.atomic.Value(u32),
    done: std.atomic.Value(u32),
    stop: std.atomic.Value(u32),
    dispatch_lock: std.atomic.Value(u32),
    active_fn: ?WorkerFn,
    active_ctx: ?*anyopaque,
    allocator: ?std.mem.Allocator = null,
    ref_count: std.atomic.Value(u32) = std.atomic.Value(u32).init(1),
    seal: [32]u8 = @splat(0),

    const POOL_CLOSING_BIT: u32 = 0x8000_0000;
    const POOL_REF_MASK: u32 = 0x7FFF_FFFF;

    fn acquireRef(self: *ThreadPoolState) bool {
        while (true) {
            const cur = self.ref_count.load(.acquire);
            if ((cur & POOL_CLOSING_BIT) != 0 or (cur & POOL_REF_MASK) == 0 or (cur & POOL_REF_MASK) == POOL_REF_MASK) return false;
            if (self.ref_count.cmpxchgWeak(cur, cur + 1, .acq_rel, .acquire) == null) return true;
        }
    }

    fn releaseRef(self: *ThreadPoolState) void {
        const prev = self.ref_count.fetchSub(1, .acq_rel);
        if ((prev & POOL_REF_MASK) == 1) {
            const alloc = self.allocator;
            const claimed = self.deinitClaimed();
            if (claimed) {
                if (alloc) |a| a.destroy(self);
            }
        }
    }

    fn computePoolMac(self: *const ThreadPoolState) [32]u8 {
        var mac: [32]u8 = undefined;
        var h = std.crypto.auth.hmac.sha2.HmacSha256.init(getGpuSealKey());
        var hdr: [20]u8 = undefined;
        @memcpy(hdr[0..4], "tpl\x00");
        std.mem.writeInt(u64, hdr[4..12], @as(u64, @intFromPtr(self)), .big);
        const nthreads = self.num_threads.load(.acquire);
        std.mem.writeInt(u64, hdr[12..20], @as(u64, nthreads), .big);
        h.update(&hdr);
        var entry: [16]u8 = undefined;
        const bound = @min(nthreads, self.tids.len);
        for (1..bound) |i| {
            std.mem.writeInt(u64, entry[0..8], @as(u64, self.tids[i]), .big);
            std.mem.writeInt(u64, entry[8..16], @as(u64, self.slots[i].worker_id), .big);
            h.update(&entry);
        }
        h.final(&mac);
        return mac;
    }

    fn verifyPoolSeal(self: *const ThreadPoolState) bool {
        return std.crypto.timing_safe.eql([32]u8, self.seal, self.computePoolMac());
    }

    fn initInternal(self: *ThreadPoolState, requested_threads: usize) void {
        const hw = cpuCount();
        const threads = @max(1, @min(if (requested_threads == 0) hw else requested_threads, 32));
        self.num_threads = std.atomic.Value(usize).init(1);
        self.tids = std.mem.zeroes([32]usize);
        self.results = std.mem.zeroes([32]u64);
        self.epoch = std.atomic.Value(u32).init(0);
        self.done = std.atomic.Value(u32).init(0);
        self.stop = std.atomic.Value(u32).init(0);
        self.dispatch_lock = std.atomic.Value(u32).init(1);
        self.active_fn = null;
        self.active_ctx = null;

        var active_count: usize = threads;
        for (1..threads) |i| {
            self.slots[i] = .{ .pool = self, .worker_id = i };
            if (pthread_create(&self.tids[i], null, poolLoop, &self.slots[i]) != 0) {
                active_count = i;
                break;
            }
        }
        self.num_threads.store(active_count, .release);
        self.dispatch_lock.store(0, .release);
        futexWake(&self.dispatch_lock, 1);
    }

    fn createState(allocator: std.mem.Allocator, requested_threads: usize) !*ThreadPoolState {
        const pool = try allocator.create(ThreadPoolState);
        pool.initInternal(requested_threads);
        pool.allocator = allocator;
        pool.ref_count = std.atomic.Value(u32).init(1);
        pool.seal = pool.computePoolMac();
        return pool;
    }

    fn poolLoop(raw: ?*anyopaque) callconv(.c) ?*anyopaque {
        const slot: *PoolSlot = @ptrCast(@alignCast(raw orelse @panic("null slot")));
        const pool = slot.pool;
        var seen: u32 = 0;
        while (true) {
            var spins: u32 = 0;
            var cur_epoch = pool.epoch.load(.acquire);
            while (cur_epoch == seen) {
                if (pool.stop.load(.acquire) != 0) return null;
                if (spins < 128) {
                    spins += 1;
                } else {
                    futexWait(&pool.epoch, seen);
                }
                cur_epoch = pool.epoch.load(.acquire);
            }
            if (pool.stop.load(.acquire) != 0) return null;
            seen = cur_epoch;
            const nthreads = pool.num_threads.load(.acquire);
            const expected: u32 = @intCast(nthreads - 1);
            if (pool.active_fn) |f| {
                if (slot.worker_id < pool.results.len) {
                    pool.results[slot.worker_id] = f(slot.worker_id, nthreads, pool.active_ctx);
                }
            }
            if (pool.done.fetchAdd(1, .release) + 1 >= expected) {
                futexWake(&pool.done, 1);
            }
        }
    }

    fn dispatchCheckedLocked(self: *ThreadPoolState, func: WorkerFn, ctx: ?*anyopaque) ?u64 {
        while (self.dispatch_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
            futexWait(&self.dispatch_lock, 1);
        }
        defer {
            self.dispatch_lock.store(0, .release);
            futexWake(&self.dispatch_lock, 1);
        }
        if (!self.verifyPoolSeal()) return null;
        if (self.stop.load(.acquire) != 0) return null;
        const nthreads = self.num_threads.load(.acquire);
        if (nthreads == 0 or nthreads > self.tids.len) return null;
        if (nthreads == 1) return func(0, 1, ctx);
        self.active_fn = func;
        self.active_ctx = ctx;
        self.done.store(0, .release);
        _ = self.epoch.fetchAdd(1, .release);
        futexWake(&self.epoch, @intCast(nthreads));

        var acc = func(0, nthreads, ctx);
        const expected: u32 = @intCast(nthreads - 1);
        var spins: u32 = 0;
        while (true) {
            const cur = self.done.load(.acquire);
            if (cur >= expected) break;
            if (spins < 128) {
                spins += 1;
            } else {
                futexWait(&self.done, cur);
            }
        }
        for (1..nthreads) |i| {
            acc ^= self.results[i];
        }
        return acc;
    }

    fn deinitClaimed(self: *ThreadPoolState) bool {
        while (self.dispatch_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
            futexWait(&self.dispatch_lock, 1);
        }
        defer {
            self.dispatch_lock.store(0, .release);
            futexWake(&self.dispatch_lock, 1);
        }
        if (!self.verifyPoolSeal()) return false;
        const nthreads = self.num_threads.load(.acquire);
        if (nthreads > self.tids.len) return false;
        if (self.stop.swap(1, .acq_rel) != 0) return false;
        self.seal = @splat(0);
        _ = self.epoch.fetchAdd(1, .release);
        futexWake(&self.epoch, @intCast(nthreads));
        for (1..nthreads) |i| {
            if (self.tids[i] != 0) {
                _ = pthread_join(self.tids[i], null);
                self.tids[i] = 0;
            }
        }
        return true;
    }

};

fn nextHandleTag56(prev_tag: u56) u56 {
    while (true) {
        var buf: [8]u8 = undefined;
        fillOsRandom(&buf);
        const raw = std.mem.readInt(u64, &buf, .little);
        const tag: u56 = @truncate(raw);
        if (tag != 0 and tag != prev_tag) return tag;
    }
}

const MAX_POOLS: usize = 32;
const PoolEntry = struct {
    prev_tag: u56 = 0,
    tag: u56 = 0,
    state: ?*ThreadPoolState = null,
};
var pool_table: [MAX_POOLS]PoolEntry = @splat(.{});
var pool_table_lock: std.atomic.Value(u32) = std.atomic.Value(u32).init(0);

pub const ThreadPool = enum(u64) {
    _,

    fn pack(slot: usize, tag: u56) ThreadPool {
        return @enumFromInt((@as(u64, tag) << 8) | @as(u64, @intCast(slot & 0xFF)));
    }

    fn unpack(self: ThreadPool) ?struct { slot: usize, tag: u56 } {
        const raw = @intFromEnum(self);
        const slot: usize = @intCast(raw & 0xFF);
        const tag: u56 = @intCast(raw >> 8);
        if (slot >= MAX_POOLS or tag == 0) return null;
        return .{ .slot = slot, .tag = tag };
    }

    pub fn initPinned(allocator: std.mem.Allocator, requested_threads: usize) !ThreadPool {
        lockAtomic(&pool_table_lock);
        var has_free = false;
        for (&pool_table) |*entry| {
            if (entry.state == null) {
                has_free = true;
                break;
            }
        }
        unlockAtomic(&pool_table_lock);
        if (!has_free) return error.OutOfMemory;

        const st = try ThreadPoolState.createState(allocator, requested_threads);
        lockAtomic(&pool_table_lock);
        for (&pool_table, 0..) |*entry, idx| {
            if (entry.state == null) {
                const tag = nextHandleTag56(entry.prev_tag);
                entry.prev_tag = tag;
                entry.tag = tag;
                entry.state = st;
                unlockAtomic(&pool_table_lock);
                return pack(idx, tag);
            }
        }
        unlockAtomic(&pool_table_lock);
        _ = st.deinitClaimed();
        allocator.destroy(st);
        return error.OutOfMemory;
    }

    pub fn initPinnedDefault(requested_threads: usize) !ThreadPool {
        return initPinned(std.heap.page_allocator, requested_threads);
    }

    pub fn dispatchChecked(self: ThreadPool, func: WorkerFn, ctx: ?*anyopaque) ?u64 {
        const parts = self.unpack() orelse return null;
        lockAtomic(&pool_table_lock);
        const entry = &pool_table[parts.slot];
        const st = if (entry.tag != 0 and entry.tag == parts.tag) entry.state else null;
        const ok = if (st) |p| p.acquireRef() else false;
        unlockAtomic(&pool_table_lock);
        if (!ok) return null;
        const pool = st.?;
        defer pool.releaseRef();
        return pool.dispatchCheckedLocked(func, ctx);
    }

    pub fn dispatch(self: ThreadPool, func: WorkerFn, ctx: ?*anyopaque) u64 {
        return self.dispatchChecked(func, ctx) orelse @panic("ThreadPool stopped");
    }

    pub fn dispatchTyped(
        self: ThreadPool,
        comptime Ctx: type,
        comptime worker: fn (usize, usize, *const Ctx) u64,
        ctx: *const Ctx,
    ) u64 {
        const Adapter = struct {
            fn run(wid: usize, nw: usize, raw: ?*anyopaque) u64 {
                const typed: *const Ctx = @ptrCast(@alignCast(raw orelse @panic("null ctx")));
                return worker(wid, nw, typed);
            }
        };
        return self.dispatch(Adapter.run, @constCast(@ptrCast(ctx)));
    }

    pub fn destroy(self: ThreadPool) void {
        const parts = self.unpack() orelse return;
        lockAtomic(&pool_table_lock);
        const entry = &pool_table[parts.slot];
        const st = if (entry.tag != 0 and entry.tag == parts.tag) entry.state else null;
        if (st != null) {
            entry.tag = 0;
            entry.state = null;
        }
        unlockAtomic(&pool_table_lock);
        if (st) |pool| {
            const prev = pool.ref_count.fetchOr(ThreadPoolState.POOL_CLOSING_BIT, .acq_rel);
            if ((prev & ThreadPoolState.POOL_CLOSING_BIT) != 0) return;
            pool.releaseRef();
        }
    }

    pub fn destroyPinnedDefault(self: ThreadPool) void {
        self.destroy();
    }

    pub fn activeSlotCount() usize {
        lockAtomic(&pool_table_lock);
        defer unlockAtomic(&pool_table_lock);
        var count: usize = 0;
        for (pool_table) |entry| {
            if (entry.tag != 0 and entry.state != null) count += 1;
        }
        return count;
    }
};

const VkInstanceCreateInfo = extern struct {
    sType: u32 = 1,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
    pApplicationInfo: ?*const anyopaque = null,
    enabledLayerCount: u32 = 0,
    ppEnabledLayerNames: ?*const anyopaque = null,
    enabledExtensionCount: u32 = 0,
    ppEnabledExtensionNames: ?*const anyopaque = null,
};

const VkQueueFamilyProperties = extern struct {
    queueFlags: u32,
    queueCount: u32,
    timestampValidBits: u32,
    minImageTransferGranularityW: u32,
    minImageTransferGranularityH: u32,
    minImageTransferGranularityD: u32,
};

const VkDeviceQueueCreateInfo = extern struct {
    sType: u32 = 2,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
    queueFamilyIndex: u32,
    queueCount: u32 = 1,
    pQueuePriorities: *const f32,
};

const VkDeviceCreateInfo = extern struct {
    sType: u32 = 3,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
    queueCreateInfoCount: u32 = 1,
    pQueueCreateInfos: *const VkDeviceQueueCreateInfo,
    enabledLayerCount: u32 = 0,
    ppEnabledLayerNames: ?*const anyopaque = null,
    enabledExtensionCount: u32 = 0,
    ppEnabledExtensionNames: ?*const anyopaque = null,
    pEnabledFeatures: ?*const anyopaque = null,
};

const VkShaderModuleCreateInfo = extern struct {
    sType: u32 = 16,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
    codeSize: usize,
    pCode: [*]const u32,
};

const VkBufferCreateInfo = extern struct {
    sType: u32 = 12,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
    size: u64,
    usage: u32 = 0x80,
    sharingMode: u32 = 0,
    queueFamilyIndexCount: u32 = 0,
    pQueueFamilyIndices: ?*const u32 = null,
};

const VkMemoryRequirements = extern struct {
    size: u64,
    alignment: u64,
    memoryTypeBits: u32,
};

const VkMemoryType = extern struct {
    propertyFlags: u32,
    heapIndex: u32,
};

const VkMemoryHeap = extern struct {
    size: u64,
    flags: u32,
};

const VkPhysicalDeviceMemoryProperties = extern struct {
    memoryTypeCount: u32,
    memoryTypes: [32]VkMemoryType,
    memoryHeapCount: u32,
    memoryHeaps: [16]VkMemoryHeap,
};

const VkMemoryAllocateInfo = extern struct {
    sType: u32 = 5,
    pNext: ?*const anyopaque = null,
    allocationSize: u64,
    memoryTypeIndex: u32,
};

const VkDescriptorSetLayoutBinding = extern struct {
    binding: u32,
    descriptorType: u32 = 7,
    descriptorCount: u32 = 1,
    stageFlags: u32 = 0x20,
    pImmutableSamplers: ?*const anyopaque = null,
};

const VkDescriptorSetLayoutCreateInfo = extern struct {
    sType: u32 = 32,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
    bindingCount: u32,
    pBindings: [*]const VkDescriptorSetLayoutBinding,
};

const VkDescriptorPoolSize = extern struct {
    type: u32 = 7,
    descriptorCount: u32,
};

const VkDescriptorPoolCreateInfo = extern struct {
    sType: u32 = 33,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
    maxSets: u32 = 1,
    poolSizeCount: u32 = 1,
    pPoolSizes: *const VkDescriptorPoolSize,
};

const VkDescriptorSetAllocateInfo = extern struct {
    sType: u32 = 34,
    pNext: ?*const anyopaque = null,
    descriptorPool: u64,
    descriptorSetCount: u32 = 1,
    pSetLayouts: *const u64,
};

const VkDescriptorBufferInfo = extern struct {
    buffer: u64,
    offset: u64 = 0,
    range: u64,
};

const VkWriteDescriptorSet = extern struct {
    sType: u32 = 35,
    pNext: ?*const anyopaque = null,
    dstSet: u64,
    dstBinding: u32,
    dstArrayElement: u32 = 0,
    descriptorCount: u32 = 1,
    descriptorType: u32 = 7,
    pImageInfo: ?*const anyopaque = null,
    pBufferInfo: *const VkDescriptorBufferInfo,
    pTexelBufferView: ?*const anyopaque = null,
};

const VkPipelineLayoutCreateInfo = extern struct {
    sType: u32 = 30,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
    setLayoutCount: u32 = 1,
    pSetLayouts: *const u64,
    pushConstantRangeCount: u32 = 0,
    pPushConstantRanges: ?*const anyopaque = null,
};

const VkPipelineShaderStageCreateInfo = extern struct {
    sType: u32 = 18,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
    stage: u32 = 0x20,
    module: u64,
    pName: [*:0]const u8 = "main",
    pSpecializationInfo: ?*const anyopaque = null,
};

const VkComputePipelineCreateInfo = extern struct {
    sType: u32 = 29,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
    stage: VkPipelineShaderStageCreateInfo,
    layout: u64,
    basePipelineHandle: u64 = 0,
    basePipelineIndex: i32 = -1,
};

const VkCommandPoolCreateInfo = extern struct {
    sType: u32 = 39,
    pNext: ?*const anyopaque = null,
    flags: u32 = 2,
    queueFamilyIndex: u32,
};

const VkCommandBufferAllocateInfo = extern struct {
    sType: u32 = 40,
    pNext: ?*const anyopaque = null,
    commandPool: u64,
    level: u32 = 0,
    commandBufferCount: u32 = 1,
};

const VkCommandBufferBeginInfo = extern struct {
    sType: u32 = 42,
    pNext: ?*const anyopaque = null,
    flags: u32 = 1,
    pInheritanceInfo: ?*const anyopaque = null,
};

const VkQueryPoolCreateInfo = extern struct {
    sType: u32 = 11,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
    queryType: u32 = 2,
    queryCount: u32 = 2,
    pipelineStatistics: u32 = 0,
};

const VkFenceCreateInfo = extern struct {
    sType: u32 = 8,
    pNext: ?*const anyopaque = null,
    flags: u32 = 0,
};

const VkSubmitInfo = extern struct {
    sType: u32 = 4,
    pNext: ?*const anyopaque = null,
    waitSemaphoreCount: u32 = 0,
    pWaitSemaphores: ?*const u64 = null,
    pWaitDstStageMask: ?*const u32 = null,
    commandBufferCount: u32 = 1,
    pCommandBuffers: *const ?*anyopaque,
    signalSemaphoreCount: u32 = 0,
    pSignalSemaphores: ?*const u64 = null,
};

const FnCreateInstance = *const fn (*const VkInstanceCreateInfo, ?*const anyopaque, *?*anyopaque) callconv(.c) i32;
const FnDestroyInstance = *const fn (?*anyopaque, ?*const anyopaque) callconv(.c) void;
const FnEnumPhys = *const fn (?*anyopaque, *u32, ?[*]?*anyopaque) callconv(.c) i32;
const FnGetPhysProps = *const fn (?*anyopaque, [*]u8) callconv(.c) void;
const FnGetQueueFamProps = *const fn (?*anyopaque, *u32, ?[*]VkQueueFamilyProperties) callconv(.c) void;
const FnGetMemProps = *const fn (?*anyopaque, *VkPhysicalDeviceMemoryProperties) callconv(.c) void;
const FnCreateDevice = *const fn (?*anyopaque, *const VkDeviceCreateInfo, ?*const anyopaque, *?*anyopaque) callconv(.c) i32;
const FnDestroyDevice = *const fn (?*anyopaque, ?*const anyopaque) callconv(.c) void;
const FnDeviceWaitIdle = *const fn (?*anyopaque) callconv(.c) i32;
const FnGetDeviceQueue = *const fn (?*anyopaque, u32, u32, *?*anyopaque) callconv(.c) void;
const FnCreateShaderModule = *const fn (?*anyopaque, *const VkShaderModuleCreateInfo, ?*const anyopaque, *u64) callconv(.c) i32;
const FnDestroyHandle = *const fn (?*anyopaque, u64, ?*const anyopaque) callconv(.c) void;
const FnCreateBuffer = *const fn (?*anyopaque, *const VkBufferCreateInfo, ?*const anyopaque, *u64) callconv(.c) i32;
const FnGetBufMemReq = *const fn (?*anyopaque, u64, *VkMemoryRequirements) callconv(.c) void;
const FnAllocMem = *const fn (?*anyopaque, *const VkMemoryAllocateInfo, ?*const anyopaque, *u64) callconv(.c) i32;
const FnBindBufMem = *const fn (?*anyopaque, u64, u64, u64) callconv(.c) i32;
const FnMapMem = *const fn (?*anyopaque, u64, u64, u64, u32, *?*anyopaque) callconv(.c) i32;
const FnUnmapMem = *const fn (?*anyopaque, u64) callconv(.c) void;
const FnCreateDSL = *const fn (?*anyopaque, *const VkDescriptorSetLayoutCreateInfo, ?*const anyopaque, *u64) callconv(.c) i32;
const FnCreateDP = *const fn (?*anyopaque, *const VkDescriptorPoolCreateInfo, ?*const anyopaque, *u64) callconv(.c) i32;
const FnAllocDS = *const fn (?*anyopaque, *const VkDescriptorSetAllocateInfo, *u64) callconv(.c) i32;
const FnUpdateDS = *const fn (?*anyopaque, u32, [*]const VkWriteDescriptorSet, u32, ?*const anyopaque) callconv(.c) void;
const FnCreatePipeLayout = *const fn (?*anyopaque, *const VkPipelineLayoutCreateInfo, ?*const anyopaque, *u64) callconv(.c) i32;
const FnCreateCompPipes = *const fn (?*anyopaque, u64, u32, *const VkComputePipelineCreateInfo, ?*const anyopaque, *u64) callconv(.c) i32;
const FnCreateCmdPool = *const fn (?*anyopaque, *const VkCommandPoolCreateInfo, ?*const anyopaque, *u64) callconv(.c) i32;
const FnAllocCmdBufs = *const fn (?*anyopaque, *const VkCommandBufferAllocateInfo, *?*anyopaque) callconv(.c) i32;
const FnResetCmdBuf = *const fn (?*anyopaque, u32) callconv(.c) i32;
const FnCreateQueryPool = *const fn (?*anyopaque, *const VkQueryPoolCreateInfo, ?*const anyopaque, *u64) callconv(.c) i32;
const FnBeginCmdBuf = *const fn (?*anyopaque, *const VkCommandBufferBeginInfo) callconv(.c) i32;
const FnEndCmdBuf = *const fn (?*anyopaque) callconv(.c) i32;
const FnCmdResetQP = *const fn (?*anyopaque, u64, u32, u32) callconv(.c) void;
const FnCmdWriteTs = *const fn (?*anyopaque, u32, u64, u32) callconv(.c) void;
const FnCmdBindPipe = *const fn (?*anyopaque, u32, u64) callconv(.c) void;
const FnCmdBindDS = *const fn (?*anyopaque, u32, u64, u32, u32, *const u64, u32, ?*const u32) callconv(.c) void;
const FnCmdDispatch = *const fn (?*anyopaque, u32, u32, u32) callconv(.c) void;
const FnCreateFence = *const fn (?*anyopaque, *const VkFenceCreateInfo, ?*const anyopaque, *u64) callconv(.c) i32;
const FnResetFences = *const fn (?*anyopaque, u32, *const u64) callconv(.c) i32;
const FnQueueSubmit = *const fn (?*anyopaque, u32, *const VkSubmitInfo, u64) callconv(.c) i32;
const FnWaitForFences = *const fn (?*anyopaque, u32, *const u64, u32, u64) callconv(.c) i32;
const FnGetQPResults = *const fn (?*anyopaque, u64, u32, u32, usize, *anyopaque, u64, u32) callconv(.c) i32;

const BufferAlloc = struct {
    buf: u64,
    mem: u64,
    mapped: ?*anyopaque,
    size_bytes: u64 = 0,
};

pub const DispatchMetrics = struct {
    ok: bool,
    gpu_timestamp_ms: f64,
    timestamp_valid: bool,
};

const MAX_GPU_SESSIONS: usize = 256;
var gpu_session_epochs: [MAX_GPU_SESSIONS]std.atomic.Value(u64) = @splat(std.atomic.Value(u64).init(0));
var next_gpu_session_epoch: std.atomic.Value(u64) = std.atomic.Value(u64).init(1);

fn registerGpuSessionEpoch() ?struct { slot: usize, epoch: u64 } {
    const epoch = next_gpu_session_epoch.fetchAdd(1, .acq_rel);
    if (epoch == 0) return null;
    for (0..MAX_GPU_SESSIONS) |i| {
        if (gpu_session_epochs[i].cmpxchgStrong(0, epoch, .acq_rel, .acquire) == null) {
            return .{ .slot = i, .epoch = epoch };
        }
    }
    return null;
}

fn isGpuSessionEpochActive(slot: usize, epoch: u64) bool {
    return slot < MAX_GPU_SESSIONS and epoch != 0 and gpu_session_epochs[slot].load(.acquire) == epoch;
}

fn revokeGpuSessionEpoch(slot: usize, epoch: u64) bool {
    if (slot >= MAX_GPU_SESSIONS or epoch == 0) return false;
    return gpu_session_epochs[slot].cmpxchgStrong(epoch, 0, .acq_rel, .acquire) == null;
}

fn computeSessionMac(sess: *const VulkanSessionState) [32]u8 {
    var mac: [32]u8 = undefined;
    var h = std.crypto.auth.hmac.sha2.HmacSha256.init(getGpuSealKey());
    const vals = [_]u64{
        @as(u64, @intFromPtr(sess)),
        @as(u64, sess.session_slot),
        sess.session_epoch,
        @as(u64, @intFromPtr(sess.vk)),
        sess.capacity_bytes,
        sess.smod,
        sess.b_in.buf,
        sess.b_in.mem,
        @as(u64, @intFromPtr(sess.b_in.mapped)),
        sess.b_in.size_bytes,
        sess.b_out.buf,
        sess.b_out.mem,
        @as(u64, @intFromPtr(sess.b_out.mapped)),
        sess.b_out.size_bytes,
        sess.b_par.buf,
        sess.b_par.mem,
        @as(u64, @intFromPtr(sess.b_par.mapped)),
        sess.b_par.size_bytes,
        sess.dsl,
        sess.dp,
        sess.dset,
        sess.playout,
        sess.pipe,
        sess.cpool,
        @as(u64, @intFromPtr(sess.cb)),
        sess.fence,
        sess.qpool,
    };
    var buf: [vals.len * 8]u8 = undefined;
    for (vals, 0..) |v, idx| {
        std.mem.writeInt(u64, buf[idx * 8 ..][0..8], v, .big);
    }
    h.update(&buf);
    h.final(&mac);
    return mac;
}

const VulkanSessionState = struct {
    vk: *VulkanComputeState,
    session_lock: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    ready: bool,
    poisoned: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    capacity_bytes: u64,
    smod: u64,
    b_in: BufferAlloc,
    b_out: BufferAlloc,
    b_par: BufferAlloc,
    dsl: u64,
    dp: u64,
    dset: u64,
    playout: u64,
    pipe: u64,
    cpool: u64,
    cb: ?*anyopaque,
    qpool: u64,
    fence: u64,
    session_slot: usize = 0,
    session_epoch: u64 = 0,
    allocator: ?std.mem.Allocator = null,
    ref_count: std.atomic.Value(u32) = std.atomic.Value(u32).init(1),
    seal: [32]u8 = @splat(0),

    const SESS_CLOSING_BIT: u32 = 0x8000_0000;
    const SESS_REF_MASK: u32 = 0x7FFF_FFFF;

    fn acquireRef(self: *VulkanSessionState) bool {
        while (true) {
            const cur = self.ref_count.load(.acquire);
            if ((cur & SESS_CLOSING_BIT) != 0 or (cur & SESS_REF_MASK) == 0 or (cur & SESS_REF_MASK) == SESS_REF_MASK) return false;
            if (self.ref_count.cmpxchgWeak(cur, cur + 1, .acq_rel, .acquire) == null) return true;
        }
    }

    fn releaseRef(self: *VulkanSessionState) void {
        const prev = self.ref_count.fetchSub(1, .acq_rel);
        if ((prev & SESS_REF_MASK) == 1) {
            const alloc = self.allocator;
            if (self.deinitClaimed()) {
                if (alloc) |a| a.destroy(self);
            }
        }
    }

    fn verifySeal(self: *const VulkanSessionState) bool {
        return isGpuSessionEpochActive(self.session_slot, self.session_epoch) and
            std.crypto.timing_safe.eql([32]u8, self.seal, computeSessionMac(self));
    }

    fn dispatchLocked(
        self: *VulkanSessionState,
        in_bytes: []const u8,
        out_bytes: []u8,
        count: u32,
        rounds: u32,
    ) DispatchMetrics {
        while (self.session_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
            futexWait(&self.session_lock, 1);
        }
        defer {
            self.session_lock.store(0, .release);
            futexWake(&self.session_lock, 1);
        }
        if (!self.verifySeal()) {
            return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        }
        const req_bytes = std.math.mul(u64, @as(u64, count), 4) catch return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        const groups_u64: u64 = (@as(u64, count) + 63) / 64;
        if (!self.ready or self.poisoned.load(.acquire) or count == 0 or rounds > MAX_SAFE_ROUNDS or groups_u64 > MAX_SAFE_WORKGROUPS or in_bytes.len != req_bytes or out_bytes.len != req_bytes or req_bytes > self.capacity_bytes) {
            return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        }
        const vk = self.vk;
        if (!vk.verifySeal()) {
            return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        }
        const dst_in: [*]u8 = @ptrCast(self.b_in.mapped orelse return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false });
        @memcpy(dst_in[0..in_bytes.len], in_bytes);

        const par_u32: [*]u32 = @ptrCast(@alignCast(self.b_par.mapped orelse return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false }));
        par_u32[0] = count;
        par_u32[1] = rounds;
        par_u32[2] = 0;
        par_u32[3] = 0;

        if (vk.fnResetFences.?(vk.dev, 1, &self.fence) != 0) return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        if (vk.fnResetCmdBuf.?(self.cb, 0) != 0) return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };

        const cbbi = VkCommandBufferBeginInfo{};
        if (vk.fnBeginCmdBuf.?(self.cb, &cbbi) != 0) return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        if (self.qpool != 0) {
            vk.fnCmdResetQP.?(self.cb, self.qpool, 0, 2);
            vk.fnCmdWriteTs.?(self.cb, 1, self.qpool, 0);
        }
        vk.fnCmdBindPipe.?(self.cb, 1, self.pipe);
        vk.fnCmdBindDS.?(self.cb, 1, self.playout, 0, 1, &self.dset, 0, null);
        const groups: u32 = @intCast((@as(u64, count) + 63) / 64);
        vk.fnCmdDispatch.?(self.cb, groups, 1, 1);
        if (self.qpool != 0) {
            vk.fnCmdWriteTs.?(self.cb, 0x2000, self.qpool, 1);
        }
        if (vk.fnEndCmdBuf.?(self.cb) != 0) return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };

        if (vk.device_lost.load(.acquire)) return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        const si = VkSubmitInfo{ .pCommandBuffers = &self.cb };
        lockAtomic(&vk.queue_lock);
        const submit_rc = vk.fnQueueSubmit.?(vk.queue, 1, &si, self.fence);
        unlockAtomic(&vk.queue_lock);
        if (submit_rc != 0) return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        if (vk.fnWaitForFences.?(vk.dev, 1, &self.fence, 1, GPU_FENCE_TIMEOUT_NS) != 0) {
            self.poisoned.store(true, .release);
            return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        }

        var gpu_ms: f64 = 0.0;
        var ts_ok = false;
        if (self.qpool != 0) {
            var ts: [2]u64 = .{ 0, 0 };
            if (vk.fnGetQPResults.?(vk.dev, self.qpool, 0, 2, 16, &ts, 8, 3) == 0 and ts[1] >= ts[0]) {
                const delta_ns: f64 = @as(f64, @floatFromInt(ts[1] - ts[0])) * @as(f64, vk.timestamp_period_ns);
                gpu_ms = delta_ns / 1_000_000.0;
                ts_ok = true;
            }
        }

        const src_out: [*]const u8 = @ptrCast(self.b_out.mapped orelse return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false });
        @memcpy(out_bytes, src_out[0..out_bytes.len]);
        return .{ .ok = true, .gpu_timestamp_ms = gpu_ms, .timestamp_valid = ts_ok };
    }

    fn deinitUnsealed(self: *VulkanSessionState) void {
        while (self.session_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
            futexWait(&self.session_lock, 1);
        }
        defer {
            self.session_lock.store(0, .release);
            futexWake(&self.session_lock, 1);
        }
        self.deinitLocked();
    }

    fn deinitClaimed(self: *VulkanSessionState) bool {
        while (self.session_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
            futexWait(&self.session_lock, 1);
        }
        defer {
            self.session_lock.store(0, .release);
            futexWake(&self.session_lock, 1);
        }
        if (!self.ready) return false;
        if (!self.verifySeal() or !self.vk.verifySeal()) {
            self.ready = false;
            return false;
        }
        if (!revokeGpuSessionEpoch(self.session_slot, self.session_epoch)) {
            self.ready = false;
            return false;
        }
        self.seal = @splat(0);
        self.deinitLocked();
        return true;
    }

    fn deinitLocked(self: *VulkanSessionState) void {
        if (!self.ready) return;
        const vk = self.vk;
        if (self.poisoned.load(.acquire)) {
            if (vk.fnDeviceWaitIdle) |wait_idle| {
                lockAtomic(&vk.queue_lock);
                const idle_rc = wait_idle(vk.dev);
                unlockAtomic(&vk.queue_lock);
                if (idle_rc != 0) {
                    vk.device_lost.store(true, .release);
                    self.ready = false;
                    _ = vk.releaseSessionRef();
                    return;
                }
            } else {
                vk.device_lost.store(true, .release);
                self.ready = false;
                _ = vk.releaseSessionRef();
                return;
            }
        }
        if (self.fence != 0) vk.fnDestroyFence.?(vk.dev, self.fence, null);
        if (self.qpool != 0) vk.fnDestroyQueryPool.?(vk.dev, self.qpool, null);
        if (self.cpool != 0) vk.fnDestroyCmdPool.?(vk.dev, self.cpool, null);
        if (self.pipe != 0) vk.fnDestroyPipeline.?(vk.dev, self.pipe, null);
        if (self.playout != 0) vk.fnDestroyPipeLayout.?(vk.dev, self.playout, null);
        if (self.dp != 0) vk.fnDestroyDP.?(vk.dev, self.dp, null);
        if (self.dsl != 0) vk.fnDestroyDSL.?(vk.dev, self.dsl, null);
        vk.destroyMappedBuffer(self.b_par);
        vk.destroyMappedBuffer(self.b_out);
        vk.destroyMappedBuffer(self.b_in);
        if (self.smod != 0) vk.fnDestroyShaderModule.?(vk.dev, self.smod, null);
        self.ready = false;
        _ = vk.releaseSessionRef();
    }
};

const SessEntry = struct {
    prev_tag: u56 = 0,
    tag: u56 = 0,
    state: ?*VulkanSessionState = null,
};
var sess_table: [MAX_GPU_SESSIONS]SessEntry = @splat(.{});
var sess_table_lock: std.atomic.Value(u32) = std.atomic.Value(u32).init(0);

pub const VulkanSession = enum(u64) {
    _,

    fn pack(slot: usize, tag: u56) VulkanSession {
        return @enumFromInt((@as(u64, tag) << 8) | @as(u64, @intCast(slot & 0xFF)));
    }

    fn unpack(self: VulkanSession) ?struct { slot: usize, tag: u56 } {
        const raw = @intFromEnum(self);
        const slot: usize = @intCast(raw & 0xFF);
        const tag: u56 = @intCast(raw >> 8);
        if (slot >= MAX_GPU_SESSIONS or tag == 0) return null;
        return .{ .slot = slot, .tag = tag };
    }

    fn registerHandle(st: *VulkanSessionState) ?VulkanSession {
        lockAtomic(&sess_table_lock);
        for (&sess_table, 0..) |*entry, idx| {
            if (entry.state == null) {
                const tag = nextHandleTag56(entry.prev_tag);
                entry.prev_tag = tag;
                entry.tag = tag;
                entry.state = st;
                unlockAtomic(&sess_table_lock);
                return pack(idx, tag);
            }
        }
        unlockAtomic(&sess_table_lock);
        return null;
    }

    pub fn dispatch(
        self: VulkanSession,
        in_bytes: []const u8,
        out_bytes: []u8,
        count: u32,
        rounds: u32,
    ) DispatchMetrics {
        const parts = self.unpack() orelse return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        lockAtomic(&sess_table_lock);
        const entry = &sess_table[parts.slot];
        const st = if (entry.tag != 0 and entry.tag == parts.tag) entry.state else null;
        const ok = if (st) |s| s.acquireRef() else false;
        unlockAtomic(&sess_table_lock);
        if (!ok) return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        const sess = st.?;
        defer sess.releaseRef();
        return sess.dispatchLocked(in_bytes, out_bytes, count, rounds);
    }

    pub fn dispatchU32(self: VulkanSession, in_u32: []const u32, out_u32: []u32, rounds: u32) DispatchMetrics {
        if (in_u32.len != out_u32.len or in_u32.len == 0 or in_u32.len > MAX_SAFE_BUFFER_BYTES / @sizeOf(u32)) {
            return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        }
        return self.dispatch(std.mem.sliceAsBytes(in_u32), std.mem.sliceAsBytes(out_u32), @intCast(in_u32.len), rounds);
    }

    pub fn dispatchF32(self: VulkanSession, in_f32: []const f32, out_f32: []f32, rounds: u32) DispatchMetrics {
        if (in_f32.len != out_f32.len or in_f32.len == 0 or in_f32.len > MAX_SAFE_BUFFER_BYTES / @sizeOf(f32)) {
            return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        }
        return self.dispatch(std.mem.sliceAsBytes(in_f32), std.mem.sliceAsBytes(out_f32), @intCast(in_f32.len), rounds);
    }

    pub fn destroy(self: VulkanSession) void {
        const parts = self.unpack() orelse return;
        lockAtomic(&sess_table_lock);
        const entry = &sess_table[parts.slot];
        const st = if (entry.tag != 0 and entry.tag == parts.tag) entry.state else null;
        if (st != null) {
            entry.tag = 0;
            entry.state = null;
        }
        unlockAtomic(&sess_table_lock);
        if (st) |sess| {
            const prev = sess.ref_count.fetchOr(VulkanSessionState.SESS_CLOSING_BIT, .acq_rel);
            if ((prev & VulkanSessionState.SESS_CLOSING_BIT) != 0) return;
            sess.releaseRef();
        }
    }

    pub fn destroyDefault(self: VulkanSession) void {
        self.destroy();
    }

    pub fn activeSlotCount() usize {
        lockAtomic(&sess_table_lock);
        defer unlockAtomic(&sess_table_lock);
        var count: usize = 0;
        for (sess_table) |entry| {
            if (entry.tag != 0 and entry.state != null) count += 1;
        }
        return count;
    }

    pub fn deinit(self: VulkanSession) void {
        self.destroyDefault();
    }
};

const MAX_GPU_COMPUTES: usize = 64;
var gpu_compute_epochs: [MAX_GPU_COMPUTES]std.atomic.Value(u64) = @splat(std.atomic.Value(u64).init(0));
var next_gpu_compute_epoch: std.atomic.Value(u64) = std.atomic.Value(u64).init(1);

fn registerGpuComputeEpoch() ?struct { slot: usize, epoch: u64 } {
    const epoch = next_gpu_compute_epoch.fetchAdd(1, .acq_rel);
    if (epoch == 0) return null;
    for (0..MAX_GPU_COMPUTES) |i| {
        if (gpu_compute_epochs[i].cmpxchgStrong(0, epoch, .acq_rel, .acquire) == null) {
            return .{ .slot = i, .epoch = epoch };
        }
    }
    return null;
}

fn isGpuComputeEpochActive(slot: usize, epoch: u64) bool {
    return slot < MAX_GPU_COMPUTES and epoch != 0 and gpu_compute_epochs[slot].load(.acquire) == epoch;
}

fn revokeGpuComputeEpoch(slot: usize, epoch: u64) bool {
    if (slot >= MAX_GPU_COMPUTES or epoch == 0) return false;
    return gpu_compute_epochs[slot].cmpxchgStrong(epoch, 0, .acq_rel, .acquire) == null;
}

const VulkanComputeState = struct {
    ready: bool,
    is_hardware: bool,
    active_sessions: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    queue_lock: std.atomic.Value(u32) = std.atomic.Value(u32).init(0),
    device_lost: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    lib: ?*anyopaque,
    inst: ?*anyopaque,
    phys: ?*anyopaque,
    dev: ?*anyopaque,
    queue: ?*anyopaque,
    queue_family: u32,
    timestamp_valid_bits: u32,
    timestamp_period_ns: f32,
    api_major: u32,
    api_minor: u32,
    api_patch: u32,
    device_type: u32,
    name_buf: [256]u8,
    name_len: usize,
    mem_props: VkPhysicalDeviceMemoryProperties,

    fnDestroyInstance: ?FnDestroyInstance,
    fnDestroyDevice: ?FnDestroyDevice,
    fnDeviceWaitIdle: ?FnDeviceWaitIdle,
    fnCreateShaderModule: ?FnCreateShaderModule,
    fnDestroyShaderModule: ?FnDestroyHandle,
    fnCreateBuffer: ?FnCreateBuffer,
    fnDestroyBuffer: ?FnDestroyHandle,
    fnGetBufMemReq: ?FnGetBufMemReq,
    fnAllocMem: ?FnAllocMem,
    fnFreeMem: ?FnDestroyHandle,
    fnBindBufMem: ?FnBindBufMem,
    fnMapMem: ?FnMapMem,
    fnUnmapMem: ?FnUnmapMem,
    fnCreateDSL: ?FnCreateDSL,
    fnDestroyDSL: ?FnDestroyHandle,
    fnCreateDP: ?FnCreateDP,
    fnDestroyDP: ?FnDestroyHandle,
    fnAllocDS: ?FnAllocDS,
    fnUpdateDS: ?FnUpdateDS,
    fnCreatePipeLayout: ?FnCreatePipeLayout,
    fnDestroyPipeLayout: ?FnDestroyHandle,
    fnCreateCompPipes: ?FnCreateCompPipes,
    fnDestroyPipeline: ?FnDestroyHandle,
    fnCreateCmdPool: ?FnCreateCmdPool,
    fnDestroyCmdPool: ?FnDestroyHandle,
    fnAllocCmdBufs: ?FnAllocCmdBufs,
    fnResetCmdBuf: ?FnResetCmdBuf,
    fnCreateQueryPool: ?FnCreateQueryPool,
    fnDestroyQueryPool: ?FnDestroyHandle,
    fnBeginCmdBuf: ?FnBeginCmdBuf,
    fnEndCmdBuf: ?FnEndCmdBuf,
    fnCmdResetQP: ?FnCmdResetQP,
    fnCmdWriteTs: ?FnCmdWriteTs,
    fnCmdBindPipe: ?FnCmdBindPipe,
    fnCmdBindDS: ?FnCmdBindDS,
    fnCmdDispatch: ?FnCmdDispatch,
    fnCreateFence: ?FnCreateFence,
    fnResetFences: ?FnResetFences,
    fnDestroyFence: ?FnDestroyHandle,
    fnQueueSubmit: ?FnQueueSubmit,
    fnWaitForFences: ?FnWaitForFences,
    fnGetQPResults: ?FnGetQPResults,
    allocator: ?std.mem.Allocator = null,
    compute_slot: usize = 0,
    compute_epoch: u64 = 0,
    ref_count: std.atomic.Value(u32) = std.atomic.Value(u32).init(1),
    seal: [32]u8 = @splat(0),

    fn computeComputeMac(self: *const VulkanComputeState) [32]u8 {
        var mac: [32]u8 = undefined;
        var h = std.crypto.auth.hmac.sha2.HmacSha256.init(getGpuSealKey());
        const vals = [_]u64{
            @as(u64, @intFromPtr(self)),
            @as(u64, self.compute_slot),
            self.compute_epoch,
            @as(u64, @intFromPtr(self.lib)),
            @as(u64, @intFromPtr(self.inst)),
            @as(u64, @intFromPtr(self.phys)),
            @as(u64, @intFromPtr(self.dev)),
            @as(u64, @intFromPtr(self.queue)),
            self.queue_family,
            self.device_type,
            @as(u64, self.name_len),
            self.timestamp_valid_bits,
            @as(u64, @as(u32, @bitCast(self.timestamp_period_ns))),
            self.mem_props.memoryTypeCount,
            @as(u64, @intFromPtr(self.fnDestroyInstance)),
            @as(u64, @intFromPtr(self.fnDestroyDevice)),
            @as(u64, @intFromPtr(self.fnDeviceWaitIdle)),
            @as(u64, @intFromPtr(self.fnCreateShaderModule)),
            @as(u64, @intFromPtr(self.fnDestroyShaderModule)),
            @as(u64, @intFromPtr(self.fnCreateBuffer)),
            @as(u64, @intFromPtr(self.fnDestroyBuffer)),
            @as(u64, @intFromPtr(self.fnGetBufMemReq)),
            @as(u64, @intFromPtr(self.fnAllocMem)),
            @as(u64, @intFromPtr(self.fnFreeMem)),
            @as(u64, @intFromPtr(self.fnBindBufMem)),
            @as(u64, @intFromPtr(self.fnMapMem)),
            @as(u64, @intFromPtr(self.fnUnmapMem)),
            @as(u64, @intFromPtr(self.fnCreateDSL)),
            @as(u64, @intFromPtr(self.fnDestroyDSL)),
            @as(u64, @intFromPtr(self.fnCreateDP)),
            @as(u64, @intFromPtr(self.fnDestroyDP)),
            @as(u64, @intFromPtr(self.fnAllocDS)),
            @as(u64, @intFromPtr(self.fnUpdateDS)),
            @as(u64, @intFromPtr(self.fnCreatePipeLayout)),
            @as(u64, @intFromPtr(self.fnDestroyPipeLayout)),
            @as(u64, @intFromPtr(self.fnCreateCompPipes)),
            @as(u64, @intFromPtr(self.fnDestroyPipeline)),
            @as(u64, @intFromPtr(self.fnCreateCmdPool)),
            @as(u64, @intFromPtr(self.fnDestroyCmdPool)),
            @as(u64, @intFromPtr(self.fnAllocCmdBufs)),
            @as(u64, @intFromPtr(self.fnResetCmdBuf)),
            @as(u64, @intFromPtr(self.fnCreateQueryPool)),
            @as(u64, @intFromPtr(self.fnDestroyQueryPool)),
            @as(u64, @intFromPtr(self.fnBeginCmdBuf)),
            @as(u64, @intFromPtr(self.fnEndCmdBuf)),
            @as(u64, @intFromPtr(self.fnCmdResetQP)),
            @as(u64, @intFromPtr(self.fnCmdWriteTs)),
            @as(u64, @intFromPtr(self.fnCmdBindPipe)),
            @as(u64, @intFromPtr(self.fnCmdBindDS)),
            @as(u64, @intFromPtr(self.fnCmdDispatch)),
            @as(u64, @intFromPtr(self.fnCreateFence)),
            @as(u64, @intFromPtr(self.fnResetFences)),
            @as(u64, @intFromPtr(self.fnDestroyFence)),
            @as(u64, @intFromPtr(self.fnQueueSubmit)),
            @as(u64, @intFromPtr(self.fnWaitForFences)),
            @as(u64, @intFromPtr(self.fnGetQPResults)),
        };
        var buf: [vals.len * 8]u8 = undefined;
        for (vals, 0..) |v, idx| {
            std.mem.writeInt(u64, buf[idx * 8 ..][0..8], v, .big);
        }
        h.update(&buf);
        h.final(&mac);
        return mac;
    }

    fn verifySeal(self: *const VulkanComputeState) bool {
        return isGpuComputeEpochActive(self.compute_slot, self.compute_epoch) and
            std.crypto.timing_safe.eql([32]u8, self.seal, self.computeComputeMac());
    }

    fn empty() VulkanComputeState {
        return .{
            .ready = false,
            .is_hardware = false,
            .lib = null,
            .inst = null,
            .phys = null,
            .dev = null,
            .queue = null,
            .queue_family = 0,
            .timestamp_valid_bits = 0,
            .timestamp_period_ns = 1.0,
            .api_major = 0,
            .api_minor = 0,
            .api_patch = 0,
            .device_type = 0,
            .name_buf = std.mem.zeroes([256]u8),
            .name_len = 0,
            .mem_props = std.mem.zeroes(VkPhysicalDeviceMemoryProperties),
            .fnDestroyInstance = null,
            .fnDestroyDevice = null,
            .fnDeviceWaitIdle = null,
            .fnCreateShaderModule = null,
            .fnDestroyShaderModule = null,
            .fnCreateBuffer = null,
            .fnDestroyBuffer = null,
            .fnGetBufMemReq = null,
            .fnAllocMem = null,
            .fnFreeMem = null,
            .fnBindBufMem = null,
            .fnMapMem = null,
            .fnUnmapMem = null,
            .fnCreateDSL = null,
            .fnDestroyDSL = null,
            .fnCreateDP = null,
            .fnDestroyDP = null,
            .fnAllocDS = null,
            .fnUpdateDS = null,
            .fnCreatePipeLayout = null,
            .fnDestroyPipeLayout = null,
            .fnCreateCompPipes = null,
            .fnDestroyPipeline = null,
            .fnCreateCmdPool = null,
            .fnDestroyCmdPool = null,
            .fnAllocCmdBufs = null,
            .fnResetCmdBuf = null,
            .fnCreateQueryPool = null,
            .fnDestroyQueryPool = null,
            .fnBeginCmdBuf = null,
            .fnEndCmdBuf = null,
            .fnCmdResetQP = null,
            .fnCmdWriteTs = null,
            .fnCmdBindPipe = null,
            .fnCmdBindDS = null,
            .fnCmdDispatch = null,
            .fnCreateFence = null,
            .fnResetFences = null,
            .fnDestroyFence = null,
            .fnQueueSubmit = null,
            .fnWaitForFences = null,
            .fnGetQPResults = null,
        };
    }

    fn deviceName(self: *const VulkanComputeState) []const u8 {
        const safe_len = @min(self.name_len, self.name_buf.len);
        if (safe_len == 0) return "None";
        return self.name_buf[0..safe_len];
    }

    fn typeLabel(self: *const VulkanComputeState) []const u8 {
        return switch (self.device_type) {
            1 => "INTEGRATED_GPU",
            2 => "DISCRETE_GPU",
            3 => "VIRTUAL_GPU",
            4 => "CPU",
            else => "OTHER",
        };
    }

    fn readU32LE(raw: *const [1024]u8, off: usize) u32 {
        return std.mem.readInt(u32, raw[off..][0..4], .little);
    }

    fn deviceRank(dtype: u32) u32 {
        return switch (dtype) {
            2 => 4,
            1 => 3,
            3 => 2,
            4 => 1,
            else => 0,
        };
    }

    fn tryLoadPath(path: [*:0]const u8) VulkanComputeState {
        var out = VulkanComputeState.empty();
        const lib = openTrustedSharedObject(path) orelse return out;
        out.lib = lib;

        const fnCreateInst = loadFn(FnCreateInstance, lib, "vkCreateInstance") orelse return out;
        const fnEnumPhys = loadFn(FnEnumPhys, lib, "vkEnumeratePhysicalDevices") orelse return out;
        const fnGetProps = loadFn(FnGetPhysProps, lib, "vkGetPhysicalDeviceProperties") orelse return out;
        const fnGetQF = loadFn(FnGetQueueFamProps, lib, "vkGetPhysicalDeviceQueueFamilyProperties") orelse return out;
        const fnGetMem = loadFn(FnGetMemProps, lib, "vkGetPhysicalDeviceMemoryProperties") orelse return out;
        const fnCreateDev = loadFn(FnCreateDevice, lib, "vkCreateDevice") orelse return out;
        const fnGetQueue = loadFn(FnGetDeviceQueue, lib, "vkGetDeviceQueue") orelse return out;

        out.fnDestroyInstance = loadFn(FnDestroyInstance, lib, "vkDestroyInstance") orelse return out;
        out.fnDestroyDevice = loadFn(FnDestroyDevice, lib, "vkDestroyDevice") orelse return out;
        out.fnDeviceWaitIdle = loadFn(FnDeviceWaitIdle, lib, "vkDeviceWaitIdle");
        out.fnCreateShaderModule = loadFn(FnCreateShaderModule, lib, "vkCreateShaderModule") orelse return out;
        out.fnDestroyShaderModule = loadFn(FnDestroyHandle, lib, "vkDestroyShaderModule") orelse return out;
        out.fnCreateBuffer = loadFn(FnCreateBuffer, lib, "vkCreateBuffer") orelse return out;
        out.fnDestroyBuffer = loadFn(FnDestroyHandle, lib, "vkDestroyBuffer") orelse return out;
        out.fnGetBufMemReq = loadFn(FnGetBufMemReq, lib, "vkGetBufferMemoryRequirements") orelse return out;
        out.fnAllocMem = loadFn(FnAllocMem, lib, "vkAllocateMemory") orelse return out;
        out.fnFreeMem = loadFn(FnDestroyHandle, lib, "vkFreeMemory") orelse return out;
        out.fnBindBufMem = loadFn(FnBindBufMem, lib, "vkBindBufferMemory") orelse return out;
        out.fnMapMem = loadFn(FnMapMem, lib, "vkMapMemory") orelse return out;
        out.fnUnmapMem = loadFn(FnUnmapMem, lib, "vkUnmapMemory") orelse return out;
        out.fnCreateDSL = loadFn(FnCreateDSL, lib, "vkCreateDescriptorSetLayout") orelse return out;
        out.fnDestroyDSL = loadFn(FnDestroyHandle, lib, "vkDestroyDescriptorSetLayout") orelse return out;
        out.fnCreateDP = loadFn(FnCreateDP, lib, "vkCreateDescriptorPool") orelse return out;
        out.fnDestroyDP = loadFn(FnDestroyHandle, lib, "vkDestroyDescriptorPool") orelse return out;
        out.fnAllocDS = loadFn(FnAllocDS, lib, "vkAllocateDescriptorSets") orelse return out;
        out.fnUpdateDS = loadFn(FnUpdateDS, lib, "vkUpdateDescriptorSets") orelse return out;
        out.fnCreatePipeLayout = loadFn(FnCreatePipeLayout, lib, "vkCreatePipelineLayout") orelse return out;
        out.fnDestroyPipeLayout = loadFn(FnDestroyHandle, lib, "vkDestroyPipelineLayout") orelse return out;
        out.fnCreateCompPipes = loadFn(FnCreateCompPipes, lib, "vkCreateComputePipelines") orelse return out;
        out.fnDestroyPipeline = loadFn(FnDestroyHandle, lib, "vkDestroyPipeline") orelse return out;
        out.fnCreateCmdPool = loadFn(FnCreateCmdPool, lib, "vkCreateCommandPool") orelse return out;
        out.fnDestroyCmdPool = loadFn(FnDestroyHandle, lib, "vkDestroyCommandPool") orelse return out;
        out.fnAllocCmdBufs = loadFn(FnAllocCmdBufs, lib, "vkAllocateCommandBuffers") orelse return out;
        out.fnResetCmdBuf = loadFn(FnResetCmdBuf, lib, "vkResetCommandBuffer") orelse return out;
        out.fnCreateQueryPool = loadFn(FnCreateQueryPool, lib, "vkCreateQueryPool") orelse return out;
        out.fnDestroyQueryPool = loadFn(FnDestroyHandle, lib, "vkDestroyQueryPool") orelse return out;
        out.fnBeginCmdBuf = loadFn(FnBeginCmdBuf, lib, "vkBeginCommandBuffer") orelse return out;
        out.fnEndCmdBuf = loadFn(FnEndCmdBuf, lib, "vkEndCommandBuffer") orelse return out;
        out.fnCmdResetQP = loadFn(FnCmdResetQP, lib, "vkCmdResetQueryPool") orelse return out;
        out.fnCmdWriteTs = loadFn(FnCmdWriteTs, lib, "vkCmdWriteTimestamp") orelse return out;
        out.fnCmdBindPipe = loadFn(FnCmdBindPipe, lib, "vkCmdBindPipeline") orelse return out;
        out.fnCmdBindDS = loadFn(FnCmdBindDS, lib, "vkCmdBindDescriptorSets") orelse return out;
        out.fnCmdDispatch = loadFn(FnCmdDispatch, lib, "vkCmdDispatch") orelse return out;
        out.fnCreateFence = loadFn(FnCreateFence, lib, "vkCreateFence") orelse return out;
        out.fnResetFences = loadFn(FnResetFences, lib, "vkResetFences") orelse return out;
        out.fnDestroyFence = loadFn(FnDestroyHandle, lib, "vkDestroyFence") orelse return out;
        out.fnQueueSubmit = loadFn(FnQueueSubmit, lib, "vkQueueSubmit") orelse return out;
        out.fnWaitForFences = loadFn(FnWaitForFences, lib, "vkWaitForFences") orelse return out;
        out.fnGetQPResults = loadFn(FnGetQPResults, lib, "vkGetQueryPoolResults") orelse return out;

        const ci = VkInstanceCreateInfo{};
        var inst: ?*anyopaque = null;
        if (fnCreateInst(&ci, null, &inst) != 0 or inst == null) return out;
        out.inst = inst;

        var dcnt: u32 = 0;
        if (fnEnumPhys(inst, &dcnt, null) != 0 or dcnt == 0) return out;
        var devs: [8]?*anyopaque = .{ null, null, null, null, null, null, null, null };
        var cap: u32 = @min(dcnt, 8);
        if (fnEnumPhys(inst, &cap, &devs) != 0 or cap == 0) return out;

        var best_dev: ?*anyopaque = null;
        var best_rank: u32 = 0;
        var best_qfam: u32 = 0;
        var best_ts_bits: u32 = 0;
        var best_raw: [1024]u8 align(8) = std.mem.zeroes([1024]u8);

        for (0..cap) |i| {
            const d = devs[i] orelse continue;
            var raw: [1024]u8 align(8) = std.mem.zeroes([1024]u8);
            fnGetProps(d, &raw);
            const dtype = readU32LE(&raw, 16);
            const rank = deviceRank(dtype);

            var qcnt: u32 = 0;
            fnGetQF(d, &qcnt, null);
            if (qcnt == 0) continue;
            var qprops: [16]VkQueueFamilyProperties = std.mem.zeroes([16]VkQueueFamilyProperties);
            var qcap: u32 = @min(qcnt, 16);
            fnGetQF(d, &qcap, &qprops);

            var found_qf = false;
            var picked_qf: u32 = 0;
            var picked_ts: u32 = 0;
            for (0..qcap) |qi| {
                if ((qprops[qi].queueFlags & 2) != 0) {
                    found_qf = true;
                    picked_qf = @intCast(qi);
                    picked_ts = qprops[qi].timestampValidBits;
                    if ((qprops[qi].queueFlags & 1) == 0) break;
                }
            }
            if (found_qf and (best_dev == null or rank > best_rank)) {
                best_dev = d;
                best_rank = rank;
                best_qfam = picked_qf;
                best_ts_bits = picked_ts;
                best_raw = raw;
            }
        }

        const VkPhysPropsHead = extern struct {
            apiVersion: u32,
            driverVersion: u32,
            vendorID: u32,
            deviceID: u32,
            deviceType: u32,
            deviceName: [256]u8,
            pipelineCacheUUID: [16]u8,
        };
        const LIMITS_OFFSET: comptime_int = ((@sizeOf(VkPhysPropsHead) + 7) / 8) * 8;
        const TIMESTAMP_PERIOD_OFFSET: comptime_int = LIMITS_OFFSET + 424;
        comptime {
            if (@offsetOf(VkPhysPropsHead, "deviceType") != 16) @compileError("VkPhysicalDeviceProperties ABI mismatch");
            if (@offsetOf(VkPhysPropsHead, "deviceName") != 20) @compileError("VkPhysicalDeviceProperties ABI mismatch");
            if (LIMITS_OFFSET != 296 or TIMESTAMP_PERIOD_OFFSET != 720) @compileError("VkPhysicalDeviceLimits ABI mismatch");
        }
        const phys = best_dev orelse return out;
        const api_ver = readU32LE(&best_raw, @offsetOf(VkPhysPropsHead, "apiVersion"));
        const dtype = readU32LE(&best_raw, @offsetOf(VkPhysPropsHead, "deviceType"));
        const tp_bits = readU32LE(&best_raw, TIMESTAMP_PERIOD_OFFSET);
        const tp_f32: f32 = @bitCast(tp_bits);

        out.phys = phys;
        out.queue_family = best_qfam;
        out.timestamp_valid_bits = best_ts_bits;
        out.timestamp_period_ns = if (tp_f32 > 0.0 and tp_f32 < 1_000_000.0) tp_f32 else 1.0;
        out.api_major = (api_ver >> 22) & 0x7F;
        out.api_minor = (api_ver >> 12) & 0x3FF;
        out.api_patch = api_ver & 0xFFF;
        out.device_type = dtype;
        out.is_hardware = (dtype == 1 or dtype == 2);

        var nlen: usize = 0;
        while (nlen < 255 and best_raw[20 + nlen] != 0) : (nlen += 1) {
            out.name_buf[nlen] = best_raw[20 + nlen];
        }
        out.name_len = nlen;
        fnGetMem(phys, &out.mem_props);

        const prio: f32 = 1.0;
        const qci = VkDeviceQueueCreateInfo{ .queueFamilyIndex = best_qfam, .pQueuePriorities = &prio };
        const dci = VkDeviceCreateInfo{ .pQueueCreateInfos = &qci };
        var dev: ?*anyopaque = null;
        if (fnCreateDev(phys, &dci, null, &dev) != 0 or dev == null) return out;
        out.dev = dev;

        var queue: ?*anyopaque = null;
        fnGetQueue(dev, best_qfam, 0, &queue);
        if (queue == null) return out;
        out.queue = queue;
        out.ready = true;
        out.seal = out.computeComputeMac();
        return out;
    }

    fn initInternal() VulkanComputeState {
        const paths = if (builtin.abi == .android)
            [_][*:0]const u8{
                "/system/lib64/libvulkan.so",
                "/system/vendor/lib64/libvulkan.so",
                "/vendor/lib64/libvulkan.so",
            }
        else if (builtin.os.tag == .macos)
            [_][*:0]const u8{
                "/opt/homebrew/lib/libvulkan.1.dylib",
                "/usr/local/lib/libvulkan.1.dylib",
            }
        else
            [_][*:0]const u8{
                "/usr/lib/x86_64-linux-gnu/libvulkan.so.1",
                "/usr/lib/aarch64-linux-gnu/libvulkan.so.1",
                "/usr/lib/riscv64-linux-gnu/libvulkan.so.1",
                "/usr/lib/arm-linux-gnueabihf/libvulkan.so.1",
                "/usr/lib64/libvulkan.so.1",
                "/usr/lib/libvulkan.so.1",
                "/usr/local/lib/libvulkan.so.1",
            };
        var fallback = VulkanComputeState.empty();
        for (paths) |p| {
            var cand = tryLoadPath(p);
            if (cand.ready) {
                if (cand.is_hardware) {
                    if (fallback.ready) fallback.deinitUnsealed();
                    return cand;
                }
                if (!fallback.ready) {
                    fallback = cand;
                } else {
                    cand.deinitUnsealed();
                }
            } else {
                cand.deinitUnsealed();
            }
        }
        fallback.seal = fallback.computeComputeMac();
        return fallback;
    }

    const CLOSING_BIT: u32 = 0x8000_0000;
    const SESSION_MASK: u32 = 0x7FFF_FFFF;

    fn acquireSessionRef(self: *VulkanComputeState) bool {
        while (true) {
            const cur = self.active_sessions.load(.acquire);
            if ((cur & CLOSING_BIT) != 0) return false;
            if ((cur & SESSION_MASK) == SESSION_MASK) return false;
            if (self.active_sessions.cmpxchgWeak(cur, cur + 1, .acq_rel, .acquire) == null) return true;
        }
    }

    fn releaseSessionRef(self: *VulkanComputeState) bool {
        while (true) {
            const cur = self.active_sessions.load(.acquire);
            const count = cur & SESSION_MASK;
            if (count == 0) return false;
            const next = (cur & CLOSING_BIT) | (count - 1);
            if (self.active_sessions.cmpxchgWeak(cur, next, .acq_rel, .acquire) == null) return true;
        }
    }

    fn deinitUnsealed(self: *VulkanComputeState) void {
        if (self.dev != null and self.fnDestroyDevice != null) {
            self.fnDestroyDevice.?(self.dev, null);
        }
        if (self.inst != null and self.fnDestroyInstance != null) {
            self.fnDestroyInstance.?(self.inst, null);
        }
        if (self.lib != null) _ = dlclose(self.lib.?);
        self.dev = null;
        self.inst = null;
        self.lib = null;
        self.ready = false;
    }

    fn deinitChecked(self: *VulkanComputeState) error{ ActiveSessionsRemaining, DeviceLost, CorruptedSeal }!void {
        if (!self.verifySeal()) {
            self.ready = false;
            return error.CorruptedSeal;
        }
        if (self.active_sessions.cmpxchgStrong(0, CLOSING_BIT, .acq_rel, .acquire) != null) {
            return error.ActiveSessionsRemaining;
        }
        if (!revokeGpuComputeEpoch(self.compute_slot, self.compute_epoch)) {
            self.ready = false;
            return error.CorruptedSeal;
        }
        if (self.device_lost.load(.acquire)) {
            self.dev = null;
            self.inst = null;
            self.lib = null;
            self.ready = false;
            self.seal = @splat(0);
            return error.DeviceLost;
        }
        if (self.dev != null) {
            if (self.fnDeviceWaitIdle) |wait_idle| {
                lockAtomic(&self.queue_lock);
                const rc = wait_idle(self.dev);
                unlockAtomic(&self.queue_lock);
                if (rc != 0) {
                    self.device_lost.store(true, .release);
                    self.dev = null;
                    self.inst = null;
                    self.lib = null;
                    self.ready = false;
                    self.seal = @splat(0);
                    return error.DeviceLost;
                }
            }
            self.fnDestroyDevice.?(self.dev, null);
        }
        if (self.inst != null) self.fnDestroyInstance.?(self.inst, null);
        if (self.lib != null) _ = dlclose(self.lib.?);
        self.dev = null;
        self.inst = null;
        self.lib = null;
        self.ready = false;
        self.seal = @splat(0);
    }

    fn createState(allocator: std.mem.Allocator) !*VulkanComputeState {
        const reg = registerGpuComputeEpoch() orelse return error.OutOfMemory;
        errdefer _ = revokeGpuComputeEpoch(reg.slot, reg.epoch);
        const vk = try allocator.create(VulkanComputeState);
        vk.* = VulkanComputeState.initInternal();
        vk.allocator = allocator;
        vk.compute_slot = reg.slot;
        vk.compute_epoch = reg.epoch;
        vk.seal = vk.computeComputeMac();
        return vk;
    }

    fn acquireComputeRef(self: *VulkanComputeState) bool {
        while (true) {
            const cur = self.ref_count.load(.acquire);
            if ((cur & CLOSING_BIT) != 0 or (cur & SESSION_MASK) == 0 or (cur & SESSION_MASK) == SESSION_MASK) return false;
            if (self.ref_count.cmpxchgWeak(cur, cur + 1, .acq_rel, .acquire) == null) return true;
        }
    }

    fn releaseComputeRef(self: *VulkanComputeState) void {
        _ = self.ref_count.fetchSub(1, .acq_rel);
    }

    fn findMemType(self: *const VulkanComputeState, bits: u32, flags: u32) ?u32 {
        const limit: usize = @min(self.mem_props.memoryTypeCount, 32);
        for (0..limit) |i| {
            const idx: u5 = @intCast(i);
            if ((bits & (@as(u32, 1) << idx)) != 0 and (self.mem_props.memoryTypes[i].propertyFlags & flags) == flags) {
                return @intCast(i);
            }
        }
        return null;
    }

    fn createMappedBuffer(self: *const VulkanComputeState, size_bytes: u64) ?BufferAlloc {
        if (size_bytes == 0 or size_bytes > MAX_SAFE_BUFFER_BYTES) return null;
        const bci = VkBufferCreateInfo{ .size = size_bytes };
        var buf: u64 = 0;
        if (self.fnCreateBuffer.?(self.dev, &bci, null, &buf) != 0) return null;
        var mr = std.mem.zeroes(VkMemoryRequirements);
        self.fnGetBufMemReq.?(self.dev, buf, &mr);
        if (mr.size < size_bytes or mr.size > MAX_SAFE_BUFFER_BYTES + (16 * 1024 * 1024)) {
            self.fnDestroyBuffer.?(self.dev, buf, null);
            return null;
        }
        const mt = self.findMemType(mr.memoryTypeBits, 6) orelse {
            self.fnDestroyBuffer.?(self.dev, buf, null);
            return null;
        };
        const mai = VkMemoryAllocateInfo{ .allocationSize = mr.size, .memoryTypeIndex = mt };
        var mem: u64 = 0;
        if (self.fnAllocMem.?(self.dev, &mai, null, &mem) != 0) {
            self.fnDestroyBuffer.?(self.dev, buf, null);
            return null;
        }
        if (self.fnBindBufMem.?(self.dev, buf, mem, 0) != 0) {
            self.fnFreeMem.?(self.dev, mem, null);
            self.fnDestroyBuffer.?(self.dev, buf, null);
            return null;
        }
        var mapped: ?*anyopaque = null;
        if (self.fnMapMem.?(self.dev, mem, 0, size_bytes, 0, &mapped) != 0 or mapped == null) {
            self.fnFreeMem.?(self.dev, mem, null);
            self.fnDestroyBuffer.?(self.dev, buf, null);
            return null;
        }
        return .{ .buf = buf, .mem = mem, .mapped = mapped, .size_bytes = size_bytes };
    }

    fn destroyMappedBuffer(self: *const VulkanComputeState, ba: BufferAlloc) void {
        if (ba.mem != 0) {
            if (ba.mapped) |ptr| {
                if (ba.size_bytes > 0 and ba.size_bytes <= MAX_SAFE_BUFFER_BYTES) {
                    const slice: [*]u8 = @ptrCast(ptr);
                    std.crypto.secureZero(u8, slice[0..@intCast(ba.size_bytes)]);
                }
                self.fnUnmapMem.?(self.dev, ba.mem);
            }
            self.fnFreeMem.?(self.dev, ba.mem, null);
        }
        if (ba.buf != 0) self.fnDestroyBuffer.?(self.dev, ba.buf, null);
    }

    pub fn isApprovedSpirv(words: []const u32) bool {
        if (!validateSpirv(words)) return false;
        return std.mem.eql(u32, words, &SPV_ARX32) or std.mem.eql(u32, words, &SPV_FP32_POLY);
    }

    fn createSessionState(self: *VulkanComputeState, allocator: std.mem.Allocator, spv_words: []const u32, capacity_bytes: u64) !?*VulkanSessionState {
        if (!self.acquireComputeRef()) return null;
        defer self.releaseComputeRef();
        if (!self.ready or !self.verifySeal() or self.device_lost.load(.acquire) or !isApprovedSpirv(spv_words) or capacity_bytes == 0 or capacity_bytes > MAX_SAFE_BUFFER_BYTES) {
            return null;
        }
        if (!self.acquireSessionRef()) return null;
        const reg = registerGpuSessionEpoch() orelse {
            _ = self.releaseSessionRef();
            return null;
        };

        const smci = VkShaderModuleCreateInfo{ .codeSize = spv_words.len * @sizeOf(u32), .pCode = spv_words.ptr };
        var smod: u64 = 0;
        if (self.fnCreateShaderModule.?(self.dev, &smci, null, &smod) != 0) {
            _ = revokeGpuSessionEpoch(reg.slot, reg.epoch);
            _ = self.releaseSessionRef();
            return null;
        }

        const b_in = self.createMappedBuffer(capacity_bytes) orelse {
            self.fnDestroyShaderModule.?(self.dev, smod, null);
            _ = revokeGpuSessionEpoch(reg.slot, reg.epoch);
            _ = self.releaseSessionRef();
            return null;
        };
        const b_out = self.createMappedBuffer(capacity_bytes) orelse {
            self.destroyMappedBuffer(b_in);
            self.fnDestroyShaderModule.?(self.dev, smod, null);
            _ = revokeGpuSessionEpoch(reg.slot, reg.epoch);
            _ = self.releaseSessionRef();
            return null;
        };
        const b_par = self.createMappedBuffer(16) orelse {
            self.destroyMappedBuffer(b_out);
            self.destroyMappedBuffer(b_in);
            self.fnDestroyShaderModule.?(self.dev, smod, null);
            _ = revokeGpuSessionEpoch(reg.slot, reg.epoch);
            _ = self.releaseSessionRef();
            return null;
        };

        const sess = allocator.create(VulkanSessionState) catch |err| {
            self.destroyMappedBuffer(b_par);
            self.destroyMappedBuffer(b_out);
            self.destroyMappedBuffer(b_in);
            self.fnDestroyShaderModule.?(self.dev, smod, null);
            _ = revokeGpuSessionEpoch(reg.slot, reg.epoch);
            _ = self.releaseSessionRef();
            return err;
        };
        sess.* = .{
            .vk = self,
            .ready = true,
            .capacity_bytes = capacity_bytes,
            .smod = smod,
            .b_in = b_in,
            .b_out = b_out,
            .b_par = b_par,
            .dsl = 0,
            .dp = 0,
            .dset = 0,
            .playout = 0,
            .pipe = 0,
            .cpool = 0,
            .cb = null,
            .qpool = 0,
            .fence = 0,
            .session_slot = reg.slot,
            .session_epoch = reg.epoch,
            .allocator = allocator,
        };

        const bindings = [3]VkDescriptorSetLayoutBinding{ .{ .binding = 0 }, .{ .binding = 1 }, .{ .binding = 2 } };
        const dslci = VkDescriptorSetLayoutCreateInfo{ .bindingCount = 3, .pBindings = &bindings };
        if (self.fnCreateDSL.?(self.dev, &dslci, null, &sess.dsl) != 0) { sess.deinitUnsealed(); _ = revokeGpuSessionEpoch(reg.slot, reg.epoch); allocator.destroy(sess); return null; }

        const dps = VkDescriptorPoolSize{ .descriptorCount = 3 };
        const dpci = VkDescriptorPoolCreateInfo{ .pPoolSizes = &dps };
        if (self.fnCreateDP.?(self.dev, &dpci, null, &sess.dp) != 0) { sess.deinitUnsealed(); _ = revokeGpuSessionEpoch(reg.slot, reg.epoch); allocator.destroy(sess); return null; }

        const dsai = VkDescriptorSetAllocateInfo{ .descriptorPool = sess.dp, .pSetLayouts = &sess.dsl };
        if (self.fnAllocDS.?(self.dev, &dsai, &sess.dset) != 0) { sess.deinitUnsealed(); _ = revokeGpuSessionEpoch(reg.slot, reg.epoch); allocator.destroy(sess); return null; }

        const dbi = [3]VkDescriptorBufferInfo{
            .{ .buffer = b_in.buf, .range = capacity_bytes },
            .{ .buffer = b_out.buf, .range = capacity_bytes },
            .{ .buffer = b_par.buf, .range = 16 },
        };
        const writes = [3]VkWriteDescriptorSet{
            .{ .dstSet = sess.dset, .dstBinding = 0, .pBufferInfo = &dbi[0] },
            .{ .dstSet = sess.dset, .dstBinding = 1, .pBufferInfo = &dbi[1] },
            .{ .dstSet = sess.dset, .dstBinding = 2, .pBufferInfo = &dbi[2] },
        };
        self.fnUpdateDS.?(self.dev, 3, &writes, 0, null);

        const plci = VkPipelineLayoutCreateInfo{ .pSetLayouts = &sess.dsl };
        if (self.fnCreatePipeLayout.?(self.dev, &plci, null, &sess.playout) != 0) { sess.deinitUnsealed(); _ = revokeGpuSessionEpoch(reg.slot, reg.epoch); allocator.destroy(sess); return null; }

        const cpci = VkComputePipelineCreateInfo{ .stage = .{ .module = smod }, .layout = sess.playout };
        if (self.fnCreateCompPipes.?(self.dev, 0, 1, &cpci, null, &sess.pipe) != 0) { sess.deinitUnsealed(); _ = revokeGpuSessionEpoch(reg.slot, reg.epoch); allocator.destroy(sess); return null; }

        const cpoolci = VkCommandPoolCreateInfo{ .queueFamilyIndex = self.queue_family };
        if (self.fnCreateCmdPool.?(self.dev, &cpoolci, null, &sess.cpool) != 0) { sess.deinitUnsealed(); _ = revokeGpuSessionEpoch(reg.slot, reg.epoch); allocator.destroy(sess); return null; }

        const cbai = VkCommandBufferAllocateInfo{ .commandPool = sess.cpool };
        if (self.fnAllocCmdBufs.?(self.dev, &cbai, &sess.cb) != 0 or sess.cb == null) { sess.deinitUnsealed(); _ = revokeGpuSessionEpoch(reg.slot, reg.epoch); allocator.destroy(sess); return null; }

        if (self.timestamp_valid_bits > 0) {
            const qpci = VkQueryPoolCreateInfo{};
            if (self.fnCreateQueryPool.?(self.dev, &qpci, null, &sess.qpool) != 0) sess.qpool = 0;
        }

        const fci = VkFenceCreateInfo{};
        if (self.fnCreateFence.?(self.dev, &fci, null, &sess.fence) != 0) { sess.deinitUnsealed(); _ = revokeGpuSessionEpoch(reg.slot, reg.epoch); allocator.destroy(sess); return null; }

        sess.seal = computeSessionMac(sess);
        return sess;
    }
};

const VkEntry = struct {
    prev_tag: u56 = 0,
    tag: u56 = 0,
    state: ?*VulkanComputeState = null,
};
var vk_table: [MAX_GPU_COMPUTES]VkEntry = @splat(.{});
var vk_table_lock: std.atomic.Value(u32) = std.atomic.Value(u32).init(0);

pub const VulkanCompute = enum(u64) {
    _,

    fn pack(slot: usize, tag: u56) VulkanCompute {
        return @enumFromInt((@as(u64, tag) << 8) | @as(u64, @intCast(slot & 0xFF)));
    }

    fn unpack(self: VulkanCompute) ?struct { slot: usize, tag: u56 } {
        const raw = @intFromEnum(self);
        const slot: usize = @intCast(raw & 0xFF);
        const tag: u56 = @intCast(raw >> 8);
        if (slot >= MAX_GPU_COMPUTES or tag == 0) return null;
        return .{ .slot = slot, .tag = tag };
    }

    fn pinState(self: VulkanCompute) ?*VulkanComputeState {
        const parts = self.unpack() orelse return null;
        lockAtomic(&vk_table_lock);
        const entry = &vk_table[parts.slot];
        const st = if (entry.tag != 0 and entry.tag == parts.tag) entry.state else null;
        const ok = if (st) |s| s.acquireComputeRef() else false;
        unlockAtomic(&vk_table_lock);
        return if (ok) st else null;
    }

    pub fn initPinned(allocator: std.mem.Allocator) !VulkanCompute {
        const st = try VulkanComputeState.createState(allocator);
        lockAtomic(&vk_table_lock);
        for (&vk_table, 0..) |*entry, idx| {
            if (entry.state == null) {
                const tag = nextHandleTag56(entry.prev_tag);
                entry.prev_tag = tag;
                entry.tag = tag;
                entry.state = st;
                unlockAtomic(&vk_table_lock);
                return pack(idx, tag);
            }
        }
        unlockAtomic(&vk_table_lock);
        st.deinitChecked() catch {};
        allocator.destroy(st);
        return error.OutOfMemory;
    }

    pub fn initPinnedDefault() !VulkanCompute {
        return initPinned(std.heap.page_allocator);
    }

    pub fn destroy(self: VulkanCompute) !void {
        const parts = self.unpack() orelse return error.CorruptedSeal;
        lockAtomic(&vk_table_lock);
        const entry = &vk_table[parts.slot];
        const st = if (entry.tag != 0 and entry.tag == parts.tag) entry.state else null;
        if (st == null) {
            unlockAtomic(&vk_table_lock);
            return error.CorruptedSeal;
        }
        const vk = st.?;
        if (vk.ref_count.cmpxchgStrong(1, VulkanComputeState.CLOSING_BIT, .acq_rel, .acquire) != null) {
            unlockAtomic(&vk_table_lock);
            return error.ActiveSessionsRemaining;
        }
        if (vk.active_sessions.load(.acquire) != 0) {
            vk.ref_count.store(1, .release);
            unlockAtomic(&vk_table_lock);
            return error.ActiveSessionsRemaining;
        }
        const own_alloc = vk.allocator orelse {
            vk.ref_count.store(1, .release);
            unlockAtomic(&vk_table_lock);
            return error.CorruptedSeal;
        };
        entry.tag = 0;
        entry.state = null;
        unlockAtomic(&vk_table_lock);

        const res = vk.deinitChecked();
        if (res) |_| {
            own_alloc.destroy(vk);
        } else |err| {
            if (err == error.CorruptedSeal) return err;
            vk.ready = false;
            vk.seal = @splat(0);
            own_alloc.destroy(vk);
            return err;
        }
    }

    pub fn destroyPinnedDefault(self: VulkanCompute) !void {
        try self.destroy();
    }

    pub fn activeSlotCount() usize {
        lockAtomic(&vk_table_lock);
        defer unlockAtomic(&vk_table_lock);
        var count: usize = 0;
        for (vk_table) |entry| {
            if (entry.tag != 0 and entry.state != null) count += 1;
        }
        return count;
    }

    pub fn isReady(self: VulkanCompute) bool {
        const vk = self.pinState() orelse return false;
        defer vk.releaseComputeRef();
        return vk.ready;
    }

    pub fn isHardware(self: VulkanCompute) bool {
        const vk = self.pinState() orelse return false;
        defer vk.releaseComputeRef();
        return vk.is_hardware;
    }

    pub fn copyDeviceName(self: VulkanCompute, out: []u8) []const u8 {
        const vk = self.pinState() orelse {
            const none = "None";
            const n = @min(out.len, none.len);
            @memcpy(out[0..n], none[0..n]);
            return out[0..n];
        };
        defer vk.releaseComputeRef();
        const name = vk.deviceName();
        const n = @min(out.len, name.len);
        @memcpy(out[0..n], name[0..n]);
        return out[0..n];
    }

    pub fn typeLabel(self: VulkanCompute) []const u8 {
        const vk = self.pinState() orelse return "OTHER";
        defer vk.releaseComputeRef();
        return vk.typeLabel();
    }

    pub fn apiMajor(self: VulkanCompute) u32 {
        const vk = self.pinState() orelse return 0;
        defer vk.releaseComputeRef();
        return vk.api_major;
    }

    pub fn apiMinor(self: VulkanCompute) u32 {
        const vk = self.pinState() orelse return 0;
        defer vk.releaseComputeRef();
        return vk.api_minor;
    }

    pub fn apiPatch(self: VulkanCompute) u32 {
        const vk = self.pinState() orelse return 0;
        defer vk.releaseComputeRef();
        return vk.api_patch;
    }

    pub fn queueFamily(self: VulkanCompute) u32 {
        const vk = self.pinState() orelse return 0;
        defer vk.releaseComputeRef();
        return vk.queue_family;
    }

    pub fn timestampValidBits(self: VulkanCompute) u32 {
        const vk = self.pinState() orelse return 0;
        defer vk.releaseComputeRef();
        return vk.timestamp_valid_bits;
    }

    pub fn timestampPeriodNs(self: VulkanCompute) f32 {
        const vk = self.pinState() orelse return 1.0;
        defer vk.releaseComputeRef();
        return vk.timestamp_period_ns;
    }

    pub fn createSessionPinned(self: VulkanCompute, allocator: std.mem.Allocator, spv_words: []const u32, capacity_bytes: u64) !?VulkanSession {
        const vk = self.pinState() orelse return null;
        defer vk.releaseComputeRef();
        const st = try vk.createSessionState(allocator, spv_words, capacity_bytes) orelse return null;
        const handle = VulkanSession.registerHandle(st) orelse {
            _ = st.deinitClaimed();
            allocator.destroy(st);
            return null;
        };
        return handle;
    }

    pub fn createSessionDefault(self: VulkanCompute, spv_words: []const u32, capacity_bytes: u64) ?VulkanSession {
        return self.createSessionPinned(std.heap.page_allocator, spv_words, capacity_bytes) catch null;
    }
};

pub const SPV_ARX32 = [_]u32{
    0x07230203, 0x00010000, 0x00000000, 0x00000043, 0x00000000, 0x00020011, 0x00000001, 0x0003000e,
    0x00000000, 0x00000001, 0x0006000f, 0x00000005, 0x0000001b, 0x6e69616d, 0x00000000, 0x0000000d,
    0x00060010, 0x0000001b, 0x00000011, 0x00000040, 0x00000001, 0x00000001, 0x00040047, 0x0000000d,
    0x0000000b, 0x0000001c, 0x00040047, 0x00000008, 0x00000006, 0x00000004, 0x00050048, 0x00000009,
    0x00000000, 0x00000023, 0x00000000, 0x00030047, 0x00000009, 0x00000003, 0x00040047, 0x0000000e,
    0x00000022, 0x00000000, 0x00040047, 0x0000000e, 0x00000021, 0x00000000, 0x00040047, 0x0000000f,
    0x00000022, 0x00000000, 0x00040047, 0x0000000f, 0x00000021, 0x00000001, 0x00040047, 0x00000010,
    0x00000022, 0x00000000, 0x00040047, 0x00000010, 0x00000021, 0x00000002, 0x00020013, 0x00000001,
    0x00030021, 0x00000002, 0x00000001, 0x00020014, 0x00000003, 0x00040015, 0x00000004, 0x00000020,
    0x00000000, 0x00040017, 0x00000005, 0x00000004, 0x00000003, 0x00040020, 0x00000006, 0x00000001,
    0x00000005, 0x00040020, 0x00000007, 0x00000001, 0x00000004, 0x0003001d, 0x00000008, 0x00000004,
    0x0003001e, 0x00000009, 0x00000008, 0x00040020, 0x0000000a, 0x00000002, 0x00000009, 0x00040020,
    0x0000000b, 0x00000002, 0x00000004, 0x00040020, 0x0000000c, 0x00000007, 0x00000004, 0x0004002b,
    0x00000004, 0x00000011, 0x00000000, 0x0004002b, 0x00000004, 0x00000012, 0x00000001, 0x0004002b,
    0x00000004, 0x00000013, 0x00000007, 0x0004002b, 0x00000004, 0x00000014, 0x0000000d, 0x0004002b,
    0x00000004, 0x00000015, 0x00000011, 0x0004002b, 0x00000004, 0x00000016, 0x00000013, 0x0004002b,
    0x00000004, 0x00000017, 0x00000019, 0x0004002b, 0x00000004, 0x00000018, 0x85ebca6b, 0x0004002b,
    0x00000004, 0x00000019, 0x9e3779b9, 0x0004002b, 0x00000004, 0x0000001a, 0x27d4eb2d, 0x0004003b,
    0x00000006, 0x0000000d, 0x00000001, 0x0004003b, 0x0000000a, 0x0000000e, 0x00000002, 0x0004003b,
    0x0000000a, 0x0000000f, 0x00000002, 0x0004003b, 0x0000000a, 0x00000010, 0x00000002, 0x00050036,
    0x00000001, 0x0000001b, 0x00000000, 0x00000002, 0x000200f8, 0x0000001c, 0x0004003b, 0x0000000c,
    0x00000023, 0x00000007, 0x0004003b, 0x0000000c, 0x00000024, 0x00000007, 0x0004003b, 0x0000000c,
    0x00000025, 0x00000007, 0x00050041, 0x00000007, 0x00000026, 0x0000000d, 0x00000011, 0x0004003d,
    0x00000004, 0x00000027, 0x00000026, 0x00060041, 0x0000000b, 0x00000028, 0x00000010, 0x00000011,
    0x00000011, 0x0004003d, 0x00000004, 0x00000029, 0x00000028, 0x00060041, 0x0000000b, 0x0000002a,
    0x00000010, 0x00000011, 0x00000012, 0x0004003d, 0x00000004, 0x0000002b, 0x0000002a, 0x000500ae,
    0x00000003, 0x0000002c, 0x00000027, 0x00000029, 0x000300f7, 0x0000001e, 0x00000000, 0x000400fa,
    0x0000002c, 0x0000001d, 0x0000001e, 0x000200f8, 0x0000001d, 0x000100fd, 0x000200f8, 0x0000001e,
    0x00060041, 0x0000000b, 0x0000002d, 0x0000000e, 0x00000011, 0x00000027, 0x0004003d, 0x00000004,
    0x0000002e, 0x0000002d, 0x000500c6, 0x00000004, 0x0000002f, 0x0000002e, 0x00000019, 0x0003003e,
    0x00000023, 0x0000002f, 0x0003003e, 0x00000024, 0x00000018, 0x0003003e, 0x00000025, 0x00000011,
    0x000200f9, 0x0000001f, 0x000200f8, 0x0000001f, 0x0004003d, 0x00000004, 0x00000030, 0x00000025,
    0x000500b0, 0x00000003, 0x00000031, 0x00000030, 0x0000002b, 0x000400f6, 0x00000022, 0x00000021,
    0x00000000, 0x000400fa, 0x00000031, 0x00000020, 0x00000022, 0x000200f8, 0x00000020, 0x0004003d,
    0x00000004, 0x00000032, 0x00000023, 0x0004003d, 0x00000004, 0x00000033, 0x00000024, 0x000500c4,
    0x00000004, 0x00000034, 0x00000032, 0x00000014, 0x000500c2, 0x00000004, 0x00000035, 0x00000032,
    0x00000016, 0x000500c5, 0x00000004, 0x00000036, 0x00000034, 0x00000035, 0x00050080, 0x00000004,
    0x00000037, 0x00000036, 0x00000033, 0x000500c2, 0x00000004, 0x00000038, 0x00000037, 0x00000015,
    0x000500c6, 0x00000004, 0x00000039, 0x00000037, 0x00000038, 0x000500c4, 0x00000004, 0x0000003a,
    0x00000033, 0x00000013, 0x000500c2, 0x00000004, 0x0000003b, 0x00000033, 0x00000017, 0x000500c5,
    0x00000004, 0x0000003c, 0x0000003a, 0x0000003b, 0x000500c6, 0x00000004, 0x0000003d, 0x0000003c,
    0x00000039, 0x00050084, 0x00000004, 0x0000003e, 0x00000039, 0x0000001a, 0x0003003e, 0x00000023,
    0x0000003e, 0x0003003e, 0x00000024, 0x0000003d, 0x000200f9, 0x00000021, 0x000200f8, 0x00000021,
    0x0004003d, 0x00000004, 0x0000003f, 0x00000025, 0x00050080, 0x00000004, 0x00000040, 0x0000003f,
    0x00000012, 0x0003003e, 0x00000025, 0x00000040, 0x000200f9, 0x0000001f, 0x000200f8, 0x00000022,
    0x0004003d, 0x00000004, 0x00000041, 0x00000023, 0x00060041, 0x0000000b, 0x00000042, 0x0000000f,
    0x00000011, 0x00000027, 0x0003003e, 0x00000042, 0x00000041, 0x000100fd, 0x00010038,
};

pub const SPV_FP32_POLY = [_]u32{
    0x07230203, 0x00010000, 0x00000000, 0x00000044, 0x00000000, 0x00020011, 0x00000001, 0x0003000e,
    0x00000000, 0x00000001, 0x0006000f, 0x00000005, 0x0000001f, 0x6e69616d, 0x00000000, 0x00000013,
    0x00060010, 0x0000001f, 0x00000011, 0x00000040, 0x00000001, 0x00000001, 0x00040047, 0x00000013,
    0x0000000b, 0x0000001c, 0x00040047, 0x00000009, 0x00000006, 0x00000004, 0x00050048, 0x0000000a,
    0x00000000, 0x00000023, 0x00000000, 0x00030047, 0x0000000a, 0x00000003, 0x00040047, 0x0000000d,
    0x00000006, 0x00000004, 0x00050048, 0x0000000e, 0x00000000, 0x00000023, 0x00000000, 0x00030047,
    0x0000000e, 0x00000003, 0x00040047, 0x00000014, 0x00000022, 0x00000000, 0x00040047, 0x00000014,
    0x00000021, 0x00000000, 0x00040047, 0x00000015, 0x00000022, 0x00000000, 0x00040047, 0x00000015,
    0x00000021, 0x00000001, 0x00040047, 0x00000016, 0x00000022, 0x00000000, 0x00040047, 0x00000016,
    0x00000021, 0x00000002, 0x00020013, 0x00000001, 0x00030021, 0x00000002, 0x00000001, 0x00020014,
    0x00000003, 0x00040015, 0x00000004, 0x00000020, 0x00000000, 0x00030016, 0x00000005, 0x00000020,
    0x00040017, 0x00000006, 0x00000004, 0x00000003, 0x00040020, 0x00000007, 0x00000001, 0x00000006,
    0x00040020, 0x00000008, 0x00000001, 0x00000004, 0x0003001d, 0x00000009, 0x00000004, 0x0003001e,
    0x0000000a, 0x00000009, 0x00040020, 0x0000000b, 0x00000002, 0x0000000a, 0x00040020, 0x0000000c,
    0x00000002, 0x00000004, 0x0003001d, 0x0000000d, 0x00000005, 0x0003001e, 0x0000000e, 0x0000000d,
    0x00040020, 0x0000000f, 0x00000002, 0x0000000e, 0x00040020, 0x00000010, 0x00000002, 0x00000005,
    0x00040020, 0x00000011, 0x00000007, 0x00000004, 0x00040020, 0x00000012, 0x00000007, 0x00000005,
    0x0004002b, 0x00000004, 0x00000017, 0x00000000, 0x0004002b, 0x00000004, 0x00000018, 0x00000001,
    0x0004002b, 0x00000005, 0x00000019, 0x3f000000, 0x0004002b, 0x00000005, 0x0000001a, 0x3e800000,
    0x0004002b, 0x00000005, 0x0000001b, 0x40366666, 0x0004002b, 0x00000005, 0x0000001c, 0x3f800000,
    0x0004002b, 0x00000005, 0x0000001d, 0x3c23d70a, 0x0004002b, 0x00000005, 0x0000001e, 0x3d4ccccd,
    0x0004003b, 0x00000007, 0x00000013, 0x00000001, 0x0004003b, 0x0000000f, 0x00000014, 0x00000002,
    0x0004003b, 0x0000000f, 0x00000015, 0x00000002, 0x0004003b, 0x0000000b, 0x00000016, 0x00000002,
    0x00050036, 0x00000001, 0x0000001f, 0x00000000, 0x00000002, 0x000200f8, 0x00000020, 0x0004003b,
    0x00000012, 0x00000027, 0x00000007, 0x0004003b, 0x00000011, 0x00000028, 0x00000007, 0x00050041,
    0x00000008, 0x00000029, 0x00000013, 0x00000017, 0x0004003d, 0x00000004, 0x0000002a, 0x00000029,
    0x00060041, 0x0000000c, 0x0000002b, 0x00000016, 0x00000017, 0x00000017, 0x0004003d, 0x00000004,
    0x0000002c, 0x0000002b, 0x00060041, 0x0000000c, 0x0000002d, 0x00000016, 0x00000017, 0x00000018,
    0x0004003d, 0x00000004, 0x0000002e, 0x0000002d, 0x000500ae, 0x00000003, 0x0000002f, 0x0000002a,
    0x0000002c, 0x000300f7, 0x00000022, 0x00000000, 0x000400fa, 0x0000002f, 0x00000021, 0x00000022,
    0x000200f8, 0x00000021, 0x000100fd, 0x000200f8, 0x00000022, 0x00060041, 0x00000010, 0x00000030,
    0x00000014, 0x00000017, 0x0000002a, 0x0004003d, 0x00000005, 0x00000031, 0x00000030, 0x00050085,
    0x00000005, 0x00000032, 0x00000031, 0x00000019, 0x00050081, 0x00000005, 0x00000033, 0x00000032,
    0x0000001a, 0x00050085, 0x00000005, 0x00000034, 0x00000031, 0x0000001d, 0x0003003e, 0x00000027,
    0x00000033, 0x0003003e, 0x00000028, 0x00000017, 0x000200f9, 0x00000023, 0x000200f8, 0x00000023,
    0x0004003d, 0x00000004, 0x00000035, 0x00000028, 0x000500b0, 0x00000003, 0x00000036, 0x00000035,
    0x0000002e, 0x000400f6, 0x00000026, 0x00000025, 0x00000000, 0x000400fa, 0x00000036, 0x00000024,
    0x00000026, 0x000200f8, 0x00000024, 0x0004003d, 0x00000005, 0x00000037, 0x00000027, 0x00050083,
    0x00000005, 0x00000038, 0x0000001c, 0x00000037, 0x00050085, 0x00000005, 0x00000039, 0x0000001b,
    0x00000037, 0x00050085, 0x00000005, 0x0000003a, 0x00000039, 0x00000038, 0x00050081, 0x00000005,
    0x0000003b, 0x0000003a, 0x00000034, 0x00050085, 0x00000005, 0x0000003c, 0x0000003b, 0x0000003b,
    0x00050085, 0x00000005, 0x0000003d, 0x0000001e, 0x0000003c, 0x00050081, 0x00000005, 0x0000003e,
    0x0000001c, 0x0000003d, 0x00050088, 0x00000005, 0x0000003f, 0x0000003b, 0x0000003e, 0x0003003e,
    0x00000027, 0x0000003f, 0x000200f9, 0x00000025, 0x000200f8, 0x00000025, 0x0004003d, 0x00000004,
    0x00000040, 0x00000028, 0x00050080, 0x00000004, 0x00000041, 0x00000040, 0x00000018, 0x0003003e,
    0x00000028, 0x00000041, 0x000200f9, 0x00000023, 0x000200f8, 0x00000026, 0x0004003d, 0x00000005,
    0x00000042, 0x00000027, 0x00060041, 0x00000010, 0x00000043, 0x00000015, 0x00000017, 0x0000002a,
    0x0003003e, 0x00000043, 0x00000042, 0x000100fd, 0x00010038,
};

test "forged GPU and ThreadPool handles are rejected" {
    const forged_pool: ThreadPool = @enumFromInt((@as(u64, 1) << 32) | 0);
    const dummy = struct {
        fn work(_: usize, _: usize, _: ?*anyopaque) u64 {
            return 1;
        }
    }.work;
    try std.testing.expectEqual(@as(?u64, null), forged_pool.dispatchChecked(dummy, null));
    const forged_vk: VulkanCompute = @enumFromInt((@as(u64, 1) << 32) | 0);
    try std.testing.expect(!forged_vk.isReady());
    try std.testing.expectError(error.CorruptedSeal, forged_vk.destroyPinnedDefault());
    const forged_sess: VulkanSession = @enumFromInt((@as(u64, 1) << 32) | 0);
    var in_b: [4]u8 = @splat(0);
    var out_b: [4]u8 = @splat(0);
    try std.testing.expect(!forged_sess.dispatch(&in_b, &out_b, 1, 1).ok);
}
