#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define ZNNLM_VERSION "1.1.0"
#ifndef LOAD_LIBRARY_SEARCH_SYSTEM32
#define LOAD_LIBRARY_SEARCH_SYSTEM32 0x00000800
#endif

static bool probe_win32_dll(const wchar_t *dll_name, const char *sym_name) {
    HMODULE h = LoadLibraryExW(dll_name, NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!h) return false;
    FARPROC p = GetProcAddress(h, sym_name);
    FreeLibrary(h);
    return p != NULL;
}

static DWORD win32_cpu_threads(void) {
    SYSTEM_INFO si;
    GetSystemInfo(&si);
    return si.dwNumberOfProcessors > 0 ? si.dwNumberOfProcessors : 1;
}

static bool win32_tool_exists(const wchar_t *exe_name) {
    wchar_t out[MAX_PATH];
    return SearchPathW(NULL, exe_name, NULL, MAX_PATH, out, NULL) > 0;
}

static int win32_run_sandboxed_cmd(wchar_t *cmd_line) {
    HANDLE job = CreateJobObjectW(NULL, NULL);
    if (!job) return 1;
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION jeli;
    ZeroMemory(&jeli, sizeof(jeli));
    jeli.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
    jeli.BasicLimitInformation.ActiveProcessLimit = 16;
    if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &jeli, sizeof(jeli))) {
        CloseHandle(job);
        return 1;
    }
    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof(si));
    ZeroMemory(&pi, sizeof(pi));
    si.cb = sizeof(si);
    if (!CreateProcessW(NULL, cmd_line, NULL, NULL, FALSE, CREATE_SUSPENDED | CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
        CloseHandle(job);
        return 1;
    }
    if (!AssignProcessToJobObject(job, pi.hProcess)) {
        TerminateProcess(pi.hProcess, 1);
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        CloseHandle(job);
        return 1;
    }
    ResumeThread(pi.hThread);
    DWORD wait_rc = WaitForSingleObject(pi.hProcess, 120000);
    DWORD exit_code = 1;
    if (wait_rc == WAIT_OBJECT_0) {
        GetExitCodeProcess(pi.hProcess, &exit_code);
    } else {
        TerminateJobObject(job, 1);
    }
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    CloseHandle(job);
    return (int)exit_code;
}

static void run_gpu_probe_win32(void) {
    bool has_vk = probe_win32_dll(L"vulkan-1.dll", "vkCreateInstance");
    bool has_cl = probe_win32_dll(L"OpenCL.dll", "clGetPlatformIDs");
    bool has_gl = probe_win32_dll(L"opengl32.dll", "glGetString");
    bool has_cu = probe_win32_dll(L"nvcuda.dll", "cuInit");
    bool has_hip = probe_win32_dll(L"amdhip64.dll", "hipGetDeviceCount");
    bool has_dx12 = probe_win32_dll(L"d3d12.dll", "D3D12CreateDevice");
    DWORD cores = win32_cpu_threads();
    printf("\n  ZNNLM " ZNNLM_VERSION " GPU & Parallel Compute Probe (Windows)\n\n");
    printf("  %s  %-10s %s\n", has_vk ? "*" : "o", "Vulkan", has_vk ? "driver detected" : "not present");
    printf("  %s  %-10s %s\n", has_cl ? "*" : "o", "OpenCL", has_cl ? "driver detected" : "not present");
    printf("  %s  %-10s %s\n", has_gl ? "*" : "o", "OpenGL", has_gl ? "driver detected" : "not present");
    printf("  %s  %-10s %s\n", has_cu ? "*" : "o", "CUDA", has_cu ? "driver detected" : "not present");
    printf("  %s  %-10s %s\n", has_hip ? "*" : "o", "ROCm HIP", has_hip ? "driver detected" : "not present");
    printf("  %s  %-10s %s\n", has_dx12 ? "*" : "o", "DirectX12", has_dx12 ? "driver detected" : "not present");
    printf("  *  %-10s %lu parallel hardware thread(s)\n\n", "CPU Pool", (unsigned long)cores);
}

static void run_doctor_win32(void) {
    const wchar_t *tools[] = {L"zig.exe", L"nim.exe", L"z3.exe", L"gcc.exe", L"cmake.exe", NULL};
    const char *names[] = {"zig", "nim", "z3", "gcc", "cmake", NULL};
    printf("\n  ZNNLM " ZNNLM_VERSION " Toolchain Doctor (Windows)\n\n");
    for (int i = 0; tools[i] != NULL; i++) {
        bool ok = win32_tool_exists(tools[i]);
        printf("  %s  %-8s %s\n", ok ? "*" : "o", names[i], ok ? "ready" : "not in PATH");
    }
    printf("\n");
}

static void run_help_win32(void) {
    printf("\n  ZNNLM " ZNNLM_VERSION " (Windows Native Driver)\n");
    printf("  Commands: gpu | doctor | version | help\n\n");
}

int main(int argc, char **argv) {
    if (argc < 2 || strcmp(argv[1], "help") == 0 || strcmp(argv[1], "--help") == 0 || strcmp(argv[1], "-h") == 0) {
        run_help_win32();
        return 0;
    }
    if (strcmp(argv[1], "--version") == 0 || strcmp(argv[1], "version") == 0 || strcmp(argv[1], "-v") == 0) {
        printf("ZNNLM " ZNNLM_VERSION "\n");
        return 0;
    }
    if (strcmp(argv[1], "gpu") == 0) {
        run_gpu_probe_win32();
        return 0;
    }
    if (strcmp(argv[1], "doctor") == 0) {
        run_doctor_win32();
        return 0;
    }
    if (strcmp(argv[1], "self-test-job") == 0) {
        wchar_t cmd[] = L"cmd.exe /c exit 0";
        return win32_run_sandboxed_cmd(cmd);
    }
    fprintf(stderr, "ZNNLM " ZNNLM_VERSION " Windows driver: unsupported command '%s'\n", argv[1]);
    return 1;
}
#endif
