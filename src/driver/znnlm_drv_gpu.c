#include "znnlm_drv_core.h"

static bool probe_gpu_dl(const char *const *paths, const char *sym_name) {
    for (int i = 0; paths[i] != NULL; i++) {
        const char *slash = strrchr(paths[i], '/');
        if (!slash || slash == paths[i]) continue;
        void *h = platform_open_gpu_dl(paths[i], slash);
        if (h) {
            void *s = dlsym(h, sym_name);
            dlclose(h);
            if (s != NULL) return true;
        }
    }
    return false;
}

static bool probe_gpu_dl_isolated(const char *const *paths, const char *sym_name) {
    pid_t pid = fork();
    if (pid < 0) return false;
    if (pid == 0) {
        if (setpgid(0, 0) != 0) _exit(1);
        reset_child_cleanup_state();
        enforce_child_sandbox();
        _exit(probe_gpu_dl(paths, sym_name) ? 0 : 1);
    }
    (void)setpgid(pid, pid);
    int status = 0;
    long long deadline = now_ms() + 5000LL;
    while (true) {
        if (g_terminated_sig != 0) {
            terminate_child_bounded(pid, &status);
            return false;
        }
        pid_t r = waitpid(pid, &status, WNOHANG);
        if (r == pid) return WIFEXITED(status) && WEXITSTATUS(status) == 0;
        if (r < 0 && errno != EINTR) return false;
        if (now_ms() >= deadline) {
            terminate_child_bounded(pid, &status);
            return false;
        }
        sleep_ms(10);
    }
}

void run_gpu_probe(void) {
    const char *vk_paths[] = {
#ifdef __ANDROID__
        "/system/lib64/libvulkan.so", "/system/vendor/lib64/libvulkan.so", "/vendor/lib64/libvulkan.so",
#elif defined(__APPLE__)
        "/opt/homebrew/lib/libvulkan.1.dylib", "/usr/local/lib/libvulkan.1.dylib",
#else
        "/usr/lib/x86_64-linux-gnu/libvulkan.so.1", "/usr/lib/aarch64-linux-gnu/libvulkan.so.1",
        "/usr/lib/riscv64-linux-gnu/libvulkan.so.1", "/usr/lib/arm-linux-gnueabihf/libvulkan.so.1",
        "/usr/lib64/libvulkan.so.1", "/usr/lib/libvulkan.so.1", "/usr/local/lib/libvulkan.so.1",
#endif
        NULL
    };
    const char *cl_paths[] = {
#ifdef __ANDROID__
        "/system/lib64/libOpenCL.so", "/system/lib64/libPVROCL.so",
#elif defined(__APPLE__)
        "/System/Library/Frameworks/OpenCL.framework/OpenCL",
#else
        "/usr/lib/x86_64-linux-gnu/libOpenCL.so.1", "/usr/lib/aarch64-linux-gnu/libOpenCL.so.1",
        "/usr/lib/riscv64-linux-gnu/libOpenCL.so.1", "/usr/lib/arm-linux-gnueabihf/libOpenCL.so.1",
        "/usr/lib64/libOpenCL.so.1", "/usr/lib/libOpenCL.so.1", "/usr/local/lib/libOpenCL.so.1",
        "/usr/lib/aarch64-linux-gnu/libPVROCL.so", "/usr/lib/riscv64-linux-gnu/libPVROCL.so",
        "/usr/lib/libPVROCL.so", "/usr/lib/aarch64-linux-gnu/libmali.so", "/usr/lib/libmali.so",
#endif
        NULL
    };
    const char *gl_paths[] = {
#ifdef __ANDROID__
        "/system/lib64/libGLESv2.so",
#elif defined(__APPLE__)
        "/System/Library/Frameworks/OpenGL.framework/OpenGL",
#else
        "/usr/lib/x86_64-linux-gnu/libGL.so.1", "/usr/lib/aarch64-linux-gnu/libGL.so.1",
        "/usr/lib/riscv64-linux-gnu/libGL.so.1", "/usr/lib64/libGL.so.1", "/usr/lib/libGL.so.1",
        "/usr/local/lib/libGL.so.1", "/usr/lib/aarch64-linux-gnu/libGLESv2.so.2",
        "/usr/lib/riscv64-linux-gnu/libGLESv2.so.2", "/usr/lib/libGLESv2.so.2",
#endif
        NULL
    };
    const char *cu_paths[] = {"/usr/lib/x86_64-linux-gnu/libcuda.so.1", "/usr/lib/aarch64-linux-gnu/libcuda.so.1", "/usr/lib64/libcuda.so.1", "/usr/lib/libcuda.so.1", NULL};
    const char *hip_paths[] = {"/opt/rocm/lib/libamdhip64.so", "/usr/lib/x86_64-linux-gnu/libamdhip64.so", "/usr/lib64/libamdhip64.so", NULL};
#ifdef __APPLE__
    const char *metal_paths[] = {"/System/Library/Frameworks/Metal.framework/Metal", NULL};
    bool has_metal = probe_gpu_dl_isolated(metal_paths, "MTLCreateSystemDefaultDevice");
#endif
    long cores = sysconf(_SC_NPROCESSORS_ONLN);
    if (cores <= 0) cores = 1;

    bool has_vk = probe_gpu_dl_isolated(vk_paths, "vkCreateInstance");
    bool has_cl = probe_gpu_dl_isolated(cl_paths, "clGetPlatformIDs");
    bool has_gl = probe_gpu_dl_isolated(gl_paths, "glGetString");
    bool has_cu = probe_gpu_dl_isolated(cu_paths, "cuInit");
    bool has_hip = probe_gpu_dl_isolated(hip_paths, "hipGetDeviceCount");

    printf("\n  " C_BOLD C_WHITE "ZNNLM " ZNNLM_VERSION " GPU & Parallel Compute Probe" C_RESET "\n\n");
    printf("  %s  %-10s %s\n", has_vk ? C_LIME "●" C_RESET : C_GRAY "○" C_RESET, "Vulkan", has_vk ? C_WHITE "driver detected" C_RESET : C_DIM "not present" C_RESET);
    printf("  %s  %-10s %s\n", has_cl ? C_LIME "●" C_RESET : C_GRAY "○" C_RESET, "OpenCL", has_cl ? C_WHITE "driver detected" C_RESET : C_DIM "not present" C_RESET);
    printf("  %s  %-10s %s\n", has_gl ? C_LIME "●" C_RESET : C_GRAY "○" C_RESET, "OpenGL/ES", has_gl ? C_WHITE "driver detected" C_RESET : C_DIM "not present" C_RESET);
    printf("  %s  %-10s %s\n", has_cu ? C_LIME "●" C_RESET : C_GRAY "○" C_RESET, "CUDA", has_cu ? C_WHITE "driver detected" C_RESET : C_DIM "not present" C_RESET);
    printf("  %s  %-10s %s\n", has_hip ? C_LIME "●" C_RESET : C_GRAY "○" C_RESET, "ROCm HIP", has_hip ? C_WHITE "driver detected" C_RESET : C_DIM "not present" C_RESET);
#ifdef __APPLE__
    printf("  %s  %-10s %s\n", has_metal ? C_LIME "●" C_RESET : C_GRAY "○" C_RESET, "Metal", has_metal ? C_WHITE "driver detected" C_RESET : C_DIM "not present" C_RESET);
#endif
    printf("  " C_LIME "●" C_RESET "  %-10s " C_WHITE "%ld parallel hardware thread(s)" C_RESET "\n\n", "CPU Pool", cores);
}

