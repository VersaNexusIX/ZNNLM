const std = @import("std");
const builtin = @import("builtin");

extern fn dlopen(filename: [*:0]const u8, flags: c_int) callconv(.c) ?*anyopaque;
extern fn dlsym(handle: *anyopaque, symbol: [*:0]const u8) callconv(.c) ?*anyopaque;
extern fn dlclose(handle: *anyopaque) callconv(.c) c_int;
extern fn sysconf(name: c_int) callconv(.c) c_long;
extern fn syscall(num: c_long, ...) callconv(.c) c_long;
const FUTEX_WAIT_PRIVATE: c_int = 128;
const FUTEX_WAKE_PRIVATE: c_int = 129;

fn futexWait(ptr: *const std.atomic.Value(u32), expect: u32) void {
    const sys_nr: c_long = @intCast(@intFromEnum(std.os.linux.SYS.futex));
    _ = syscall(sys_nr, &ptr.raw, FUTEX_WAIT_PRIVATE, expect, @as(?*const anyopaque, null), @as(?*const anyopaque, null), @as(u32, 0));
}

fn futexWake(ptr: *const std.atomic.Value(u32), max_waiters: u32) void {
    const sys_nr: c_long = @intCast(@intFromEnum(std.os.linux.SYS.futex));
    _ = syscall(sys_nr, &ptr.raw, FUTEX_WAKE_PRIVATE, max_waiters, @as(?*const anyopaque, null), @as(?*const anyopaque, null), @as(u32, 0));
}
extern fn pthread_create(thread: *usize, attr: ?*const anyopaque, start_routine: *const fn (?*anyopaque) callconv(.c) ?*anyopaque, arg: ?*anyopaque) callconv(.c) c_int;
extern fn pthread_join(thread: usize, retval: ?*?*anyopaque) callconv(.c) c_int;

const RTLD_LAZY: c_int = 1;
const SC_NPROCESSORS_ONLN: c_int = if (builtin.abi == .android) 97 else 84;
pub const MAX_SAFE_BUFFER_BYTES: u64 = 256 * 1024 * 1024;
pub const MAX_SAFE_SPIRV_WORDS: usize = 262_144;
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

fn hasSymbol(paths: []const [*:0]const u8, sym_name: [*:0]const u8) bool {
    for (paths) |p| {
        if (dlopen(p, RTLD_LAZY)) |h| {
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
    cuda: bool,
    rocm: bool,
    cpu_cores: usize,
};

pub fn probeAllDrivers() MultiGpuInventory {
    const vk = [_][*:0]const u8{ "/system/lib64/libvulkan.so", "/vendor/lib64/libvulkan.so", "libvulkan.so.1", "libvulkan.so" };
    const cl = [_][*:0]const u8{ "/system/vendor/lib64/libOpenCL.so", "/vendor/lib64/libOpenCL.so", "/system/lib64/libOpenCL.so", "libOpenCL.so.1", "libOpenCL.so" };
    const cu = [_][*:0]const u8{ "libcuda.so.1", "libcuda.so" };
    const hip = [_][*:0]const u8{ "libamdhip64.so" };
    return .{
        .vulkan = hasSymbol(&vk, "vkCreateInstance"),
        .opencl = hasSymbol(&cl, "clGetPlatformIDs"),
        .cuda = hasSymbol(&cu, "cuInit"),
        .rocm = hasSymbol(&hip, "hipGetDeviceCount"),
        .cpu_cores = cpuCount(),
    };
}

pub fn validateSpirv(words: []const u32) bool {
    if (words.len < 5 or words.len > MAX_SAFE_SPIRV_WORDS) return false;
    if (words[0] != SPIRV_MAGIC) return false;
    if (words[3] == 0) return false;
    return true;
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
};

pub const PlanDecision = struct {
    target: ExecutionTarget,
    est_single_us: f64,
    est_parallel_us: f64,
    est_gpu_us: f64,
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
    cpu_scale: f64,
    gpu_scale: f64,

    pub fn init(cpu_cores: usize, gpu_ready: bool, gpu_is_hardware: bool) ExecutionPlanner {
        return .{
            .cpu_cores = @max(1, cpu_cores),
            .gpu_ready = gpu_ready,
            .gpu_is_hardware = gpu_is_hardware,
            .cpu_scale = 1.0,
            .gpu_scale = 1.0,
        };
    }

    pub fn observe(self: *ExecutionPlanner, target: ExecutionTarget, predicted_us: f64, actual_us: f64) void {
        if (predicted_us <= 1.0 or actual_us <= 0.1) return;
        const ratio = @max(0.25, @min(4.0, actual_us / predicted_us));
        switch (target) {
            .gpu_vulkan => self.gpu_scale = self.gpu_scale * 0.7 + ratio * 0.3,
            .cpu_single, .cpu_simd_parallel => self.cpu_scale = self.cpu_scale * 0.7 + ratio * 0.3,
        }
    }

    pub fn select(self: ExecutionPlanner, spec: WorkloadSpec) PlanDecision {
        const total_ops: f64 = @as(f64, @floatFromInt(spec.item_count)) * @as(f64, @floatFromInt(spec.ops_per_item));
        const xfer_bytes: f64 = @floatFromInt(spec.transfer_bytes);
        const eff_cores: f64 = @floatFromInt(@min(self.cpu_cores, 8));

        const cpu_rate_mops: f64 = switch (spec.class) {
            .integer_alu => 1200.0,
            .fp32_compute => 700.0,
            .memory_bound => 500.0,
        };
        const simd_gain: f64 = switch (spec.class) {
            .integer_alu => 2.6,
            .fp32_compute => 2.8,
            .memory_bound => 1.3,
        };
        const gpu_rate_mops: f64 = switch (spec.class) {
            .integer_alu => 8000.0,
            .fp32_compute => 16000.0,
            .memory_bound => 4000.0,
        };

        const est_single_us = (total_ops / cpu_rate_mops) * self.cpu_scale;
        const est_parallel_us = (25.0 + (total_ops / (cpu_rate_mops * simd_gain * eff_cores))) * self.cpu_scale;
        const gpu_fixed_us: f64 = if (spec.pipeline_warm) 1500.0 else 45000.0;
        const est_gpu_us: f64 = if (self.gpu_ready and self.gpu_is_hardware)
            (gpu_fixed_us + (xfer_bytes / 1200.0) + (total_ops / gpu_rate_mops)) * self.gpu_scale
        else
            1.0e12;

        if (est_single_us <= est_parallel_us and est_single_us <= est_gpu_us) {
            return .{
                .target = .cpu_single,
                .est_single_us = est_single_us,
                .est_parallel_us = est_parallel_us,
                .est_gpu_us = est_gpu_us,
                .reason = "small workload below thread-pool and GPU dispatch threshold",
            };
        }
        if (est_gpu_us < est_parallel_us) {
            return .{
                .target = .gpu_vulkan,
                .est_single_us = est_single_us,
                .est_parallel_us = est_parallel_us,
                .est_gpu_us = est_gpu_us,
                .reason = "warm hardware GPU beats SIMD CPU pool on this compute density",
            };
        }
        return .{
            .target = .cpu_simd_parallel,
            .est_single_us = est_single_us,
            .est_parallel_us = est_parallel_us,
            .est_gpu_us = est_gpu_us,
            .reason = if (self.gpu_is_hardware) "SIMD multi-core pool beats GPU transfer and submit cost" else "no hardware GPU; using SIMD multi-core pool",
        };
    }
};

pub fn arx32Simd4(in_v: V4u, rounds: u32) V4u {
    var s: V4u = in_v ^ @as(V4u, @splat(0x9E3779B9));
    var k: V4u = @splat(0x85EBCA6B);
    const sh13: V4s = @splat(13);
    const sh19: V4s = @splat(19);
    const sh17: V4s = @splat(17);
    const sh7: V4s = @splat(7);
    const sh25: V4s = @splat(25);
    const mul_c: V4u = @splat(0x27D4EB2D);
    for (0..rounds) |_| {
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
    var y: V4f = x * c05 + c025;
    const x001: V4f = x * c001;
    for (0..rounds) |_| {
        const yn = (c285 * y * (c1 - y)) + x001;
        y = yn / (c1 + c005 * yn * yn);
    }
    return y;
}

pub const WorkerFn = *const fn (worker_id: usize, num_workers: usize, ctx: ?*anyopaque) u64;

const PoolSlot = struct {
    pool: *ThreadPool,
    worker_id: usize,
};

pub const ThreadPool = struct {
    num_threads: usize,
    tids: [32]usize,
    slots: [32]PoolSlot,
    results: [32]u64,
    epoch: std.atomic.Value(u32),
    done: std.atomic.Value(u32),
    stop: std.atomic.Value(u32),
    active_fn: ?WorkerFn,
    active_ctx: ?*anyopaque,

    pub fn init(self: *ThreadPool, requested_threads: usize) void {
        const hw = cpuCount();
        const threads = @max(1, @min(if (requested_threads == 0) hw else requested_threads, 32));
        self.num_threads = threads;
        self.tids = std.mem.zeroes([32]usize);
        self.results = std.mem.zeroes([32]u64);
        self.epoch = std.atomic.Value(u32).init(0);
        self.done = std.atomic.Value(u32).init(0);
        self.stop = std.atomic.Value(u32).init(0);
        self.active_fn = null;
        self.active_ctx = null;

        for (1..threads) |i| {
            self.slots[i] = .{ .pool = self, .worker_id = i };
            if (pthread_create(&self.tids[i], null, poolLoop, &self.slots[i]) != 0) @panic("pthread_create failed");
        }
    }

    fn poolLoop(raw: ?*anyopaque) callconv(.c) ?*anyopaque {
        const slot: *PoolSlot = @ptrCast(@alignCast(raw orelse @panic("null slot")));
        const pool = slot.pool;
        const expected: u32 = @intCast(pool.num_threads - 1);
        var seen: u32 = 0;
        while (true) {
            var spins: u32 = 0;
            while (pool.epoch.load(.acquire) == seen) {
                if (pool.stop.load(.acquire) != 0) return null;
                if (spins < 128) {
                    spins += 1;
                } else {
                    futexWait(&pool.epoch, seen);
                }
            }
            if (pool.stop.load(.acquire) != 0) return null;
            seen = pool.epoch.load(.acquire);
            if (pool.active_fn) |f| {
                pool.results[slot.worker_id] = f(slot.worker_id, pool.num_threads, pool.active_ctx);
            }
            if (pool.done.fetchAdd(1, .release) + 1 >= expected) {
                futexWake(&pool.done, 1);
            }
        }
    }

    pub fn dispatch(self: *ThreadPool, func: WorkerFn, ctx: ?*anyopaque) u64 {
        if (self.num_threads <= 1) return func(0, 1, ctx);
        self.active_fn = func;
        self.active_ctx = ctx;
        self.done.store(0, .release);
        _ = self.epoch.fetchAdd(1, .release);
        futexWake(&self.epoch, @intCast(self.num_threads));

        var acc = func(0, self.num_threads, ctx);
        const expected: u32 = @intCast(self.num_threads - 1);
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
        for (1..self.num_threads) |i| {
            acc ^= self.results[i];
        }
        return acc;
    }

    pub fn deinit(self: *ThreadPool) void {
        self.stop.store(1, .release);
        _ = self.epoch.fetchAdd(1, .release);
        futexWake(&self.epoch, @intCast(self.num_threads));
        for (1..self.num_threads) |i| {
            _ = pthread_join(self.tids[i], null);
        }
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
};

pub const DispatchMetrics = struct {
    ok: bool,
    gpu_timestamp_ms: f64,
    timestamp_valid: bool,
};

pub const VulkanSession = struct {
    vk: *const VulkanCompute,
    ready: bool,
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

    pub fn dispatch(
        self: *const VulkanSession,
        in_bytes: []const u8,
        out_bytes: []u8,
        count: u32,
        rounds: u32,
    ) DispatchMetrics {
        if (!self.ready or in_bytes.len == 0 or out_bytes.len != in_bytes.len or in_bytes.len > self.capacity_bytes) {
            return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        }
        const vk = self.vk;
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
        const groups: u32 = (count + 63) / 64;
        vk.fnCmdDispatch.?(self.cb, groups, 1, 1);
        if (self.qpool != 0) {
            vk.fnCmdWriteTs.?(self.cb, 0x2000, self.qpool, 1);
        }
        if (vk.fnEndCmdBuf.?(self.cb) != 0) return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };

        const si = VkSubmitInfo{ .pCommandBuffers = &self.cb };
        if (vk.fnQueueSubmit.?(vk.queue, 1, &si, self.fence) != 0) return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };
        if (vk.fnWaitForFences.?(vk.dev, 1, &self.fence, 1, GPU_FENCE_TIMEOUT_NS) != 0) return .{ .ok = false, .gpu_timestamp_ms = 0.0, .timestamp_valid = false };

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

    pub fn deinit(self: *VulkanSession) void {
        if (!self.ready) return;
        const vk = self.vk;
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
    }
};

pub const VulkanCompute = struct {
    ready: bool,
    is_hardware: bool,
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

    pub fn empty() VulkanCompute {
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

    pub fn deviceName(self: *const VulkanCompute) []const u8 {
        if (self.name_len == 0) return "None";
        return self.name_buf[0..self.name_len];
    }

    pub fn typeLabel(self: *const VulkanCompute) []const u8 {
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

    fn tryLoadPath(path: [*:0]const u8) VulkanCompute {
        var out = VulkanCompute.empty();
        const lib = dlopen(path, RTLD_LAZY) orelse return out;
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
        var best_raw: [1024]u8 = std.mem.zeroes([1024]u8);

        for (0..cap) |i| {
            const d = devs[i] orelse continue;
            var raw: [1024]u8 = std.mem.zeroes([1024]u8);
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

        const phys = best_dev orelse return out;
        const api_ver = readU32LE(&best_raw, 0);
        const dtype = readU32LE(&best_raw, 16);
        const tp_bits = readU32LE(&best_raw, 720);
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
        return out;
    }

    pub fn init() VulkanCompute {
        const paths = [_][*:0]const u8{
            "/system/lib64/libvulkan.so",
            "/vendor/lib64/libvulkan.so",
            "libvulkan.so.1",
            "libvulkan.so",
        };
        var fallback = VulkanCompute.empty();
        for (paths) |p| {
            var cand = tryLoadPath(p);
            if (cand.ready) {
                if (cand.is_hardware) {
                    if (fallback.ready) fallback.deinit();
                    return cand;
                }
                if (!fallback.ready) {
                    fallback = cand;
                } else {
                    cand.deinit();
                }
            } else {
                cand.deinit();
            }
        }
        return fallback;
    }

    pub fn deinit(self: *VulkanCompute) void {
        if (self.dev != null) self.fnDestroyDevice.?(self.dev, null);
        if (self.inst != null) self.fnDestroyInstance.?(self.inst, null);
        if (self.lib != null) _ = dlclose(self.lib.?);
        self.dev = null;
        self.inst = null;
        self.lib = null;
        self.ready = false;
    }

    fn findMemType(self: *const VulkanCompute, bits: u32, flags: u32) ?u32 {
        for (0..self.mem_props.memoryTypeCount) |i| {
            const idx: u5 = @intCast(i);
            if ((bits & (@as(u32, 1) << idx)) != 0 and (self.mem_props.memoryTypes[i].propertyFlags & flags) == flags) {
                return @intCast(i);
            }
        }
        return null;
    }

    fn createMappedBuffer(self: *const VulkanCompute, size_bytes: u64) ?BufferAlloc {
        if (size_bytes == 0 or size_bytes > MAX_SAFE_BUFFER_BYTES) return null;
        const bci = VkBufferCreateInfo{ .size = size_bytes };
        var buf: u64 = 0;
        if (self.fnCreateBuffer.?(self.dev, &bci, null, &buf) != 0) return null;
        var mr = std.mem.zeroes(VkMemoryRequirements);
        self.fnGetBufMemReq.?(self.dev, buf, &mr);
        const mt = self.findMemType(mr.memoryTypeBits, 6) orelse self.findMemType(mr.memoryTypeBits, 2) orelse {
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
        return .{ .buf = buf, .mem = mem, .mapped = mapped };
    }

    fn destroyMappedBuffer(self: *const VulkanCompute, ba: BufferAlloc) void {
        if (ba.mem != 0) {
            if (ba.mapped != null) self.fnUnmapMem.?(self.dev, ba.mem);
            self.fnFreeMem.?(self.dev, ba.mem, null);
        }
        if (ba.buf != 0) self.fnDestroyBuffer.?(self.dev, ba.buf, null);
    }

    pub fn createSession(self: *const VulkanCompute, spv_words: []const u32, capacity_bytes: u64) ?VulkanSession {
        if (!self.ready or !validateSpirv(spv_words) or capacity_bytes == 0 or capacity_bytes > MAX_SAFE_BUFFER_BYTES) {
            return null;
        }

        const smci = VkShaderModuleCreateInfo{ .codeSize = spv_words.len * @sizeOf(u32), .pCode = spv_words.ptr };
        var smod: u64 = 0;
        if (self.fnCreateShaderModule.?(self.dev, &smci, null, &smod) != 0) return null;

        const b_in = self.createMappedBuffer(capacity_bytes) orelse {
            self.fnDestroyShaderModule.?(self.dev, smod, null);
            return null;
        };
        const b_out = self.createMappedBuffer(capacity_bytes) orelse {
            self.destroyMappedBuffer(b_in);
            self.fnDestroyShaderModule.?(self.dev, smod, null);
            return null;
        };
        const b_par = self.createMappedBuffer(16) orelse {
            self.destroyMappedBuffer(b_out);
            self.destroyMappedBuffer(b_in);
            self.fnDestroyShaderModule.?(self.dev, smod, null);
            return null;
        };

        var sess = VulkanSession{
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
        };

        const bindings = [3]VkDescriptorSetLayoutBinding{ .{ .binding = 0 }, .{ .binding = 1 }, .{ .binding = 2 } };
        const dslci = VkDescriptorSetLayoutCreateInfo{ .bindingCount = 3, .pBindings = &bindings };
        if (self.fnCreateDSL.?(self.dev, &dslci, null, &sess.dsl) != 0) { sess.deinit(); return null; }

        const dps = VkDescriptorPoolSize{ .descriptorCount = 3 };
        const dpci = VkDescriptorPoolCreateInfo{ .pPoolSizes = &dps };
        if (self.fnCreateDP.?(self.dev, &dpci, null, &sess.dp) != 0) { sess.deinit(); return null; }

        const dsai = VkDescriptorSetAllocateInfo{ .descriptorPool = sess.dp, .pSetLayouts = &sess.dsl };
        if (self.fnAllocDS.?(self.dev, &dsai, &sess.dset) != 0) { sess.deinit(); return null; }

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
        if (self.fnCreatePipeLayout.?(self.dev, &plci, null, &sess.playout) != 0) { sess.deinit(); return null; }

        const cpci = VkComputePipelineCreateInfo{ .stage = .{ .module = smod }, .layout = sess.playout };
        if (self.fnCreateCompPipes.?(self.dev, 0, 1, &cpci, null, &sess.pipe) != 0) { sess.deinit(); return null; }

        const cpoolci = VkCommandPoolCreateInfo{ .queueFamilyIndex = self.queue_family };
        if (self.fnCreateCmdPool.?(self.dev, &cpoolci, null, &sess.cpool) != 0) { sess.deinit(); return null; }

        const cbai = VkCommandBufferAllocateInfo{ .commandPool = sess.cpool };
        if (self.fnAllocCmdBufs.?(self.dev, &cbai, &sess.cb) != 0 or sess.cb == null) { sess.deinit(); return null; }

        if (self.timestamp_valid_bits > 0) {
            const qpci = VkQueryPoolCreateInfo{};
            if (self.fnCreateQueryPool.?(self.dev, &qpci, null, &sess.qpool) != 0) sess.qpool = 0;
        }

        const fci = VkFenceCreateInfo{};
        if (self.fnCreateFence.?(self.dev, &fci, null, &sess.fence) != 0) { sess.deinit(); return null; }

        return sess;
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
