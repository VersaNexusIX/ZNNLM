#include "znnlm_drv_core.h"

static const char *LOGO_ASCII[] = {
    "\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m   \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    ",
    "\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m   \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m  ",
    " \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m           \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "   \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m          \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m         \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "               \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m          \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "             \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[38;2;198;255;0m█\033[0m           \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "            \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[38;2;198;255;0m█\033[0m\033[38;2;198;255;0m█\033[0m\033[97m█\033[0m\033[97m█\033[0m         \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "          \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[38;2;198;255;0m█\033[0m\033[38;2;198;255;0m█\033[0m\033[38;2;198;255;0m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m       \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "         \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "        \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m       \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m   \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "      \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    \033[97m█\033[0m\033[97m█\033[0m     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m     \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "   \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m      \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "  \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m",
    "\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m    \033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m\033[97m█\033[0m"
};

static void print_home_menu(void) {
    size_t rows = sizeof(LOGO_ASCII) / sizeof(LOGO_ASCII[0]);
    printf("\n");
    for (size_t i = 0; i < rows; i++) {
        printf("  %s\n", LOGO_ASCII[i]);
    }
    printf("\n");
    printf("  " C_BOLD C_WHITE "ZNNLM " ZNNLM_VERSION C_RESET "  " C_LIME "■" C_RESET "  " C_DIM "Systems Language" C_RESET "\n\n");
    printf("    " C_LIME "run" C_RESET "     <file.zn>         Compile and run\n");
    printf("    " C_LIME "build" C_RESET "   <file.zn> [out]   Build native binary\n");
    printf("    " C_LIME "verify" C_RESET "  <file.zn>         Run Z3 SMT Solver\n");
    printf("    " C_LIME "check" C_RESET "   <file.zn>         Check syntax and contracts\n");
    printf("    " C_LIME "gpu" C_RESET "                       Probe GPU and CPU\n");
    printf("    " C_LIME "doctor" C_RESET "                    Check toolchain\n");
    printf("    " C_LIME "init" C_RESET "    <file.zn>         Create starter file\n");
    printf("    " C_LIME "version" C_RESET "                   Print version (" ZNNLM_VERSION ")\n\n");
}

static void run_doctor(void) {
    const char *core_tools[] = {"gcc", "z3", NULL};
    const char *opt_tools[] = {"zig", "nim", NULL};
    printf("\n  " C_BOLD C_WHITE "ZNNLM " ZNNLM_VERSION " Toolchain" C_RESET "\n\n");
    for (int i = 0; core_tools[i] != NULL; i++) {
        if (tool_exists(core_tools[i])) {
            printf("  " C_LIME "●" C_RESET "  %-8s " C_WHITE "ready" C_RESET " " C_DIM "(core)" C_RESET "\n", core_tools[i]);
        } else {
            const char *hint = (strcmp(core_tools[i], "z3") == 0)
                ? "missing (run 'make install-z3')"
                : "missing (install gcc/clang)";
            printf("  " C_RED "○" C_RESET "  %-8s " C_DIM "%s" C_RESET "\n", core_tools[i], hint);
        }
    }
    for (int i = 0; opt_tools[i] != NULL; i++) {
#ifdef ZNNLM_EMBEDDED_ZIG
        if (strcmp(opt_tools[i], "zig") == 0) {
            printf("  " C_LIME "●" C_RESET "  %-8s " C_WHITE "embedded" C_RESET " " C_DIM "(embedded)" C_RESET "\n", opt_tools[i]);
            continue;
        }
#endif
        if (tool_exists(opt_tools[i])) {
            printf("  " C_LIME "●" C_RESET "  %-8s " C_WHITE "ready" C_RESET " " C_DIM "(optional)" C_RESET "\n", opt_tools[i]);
        } else {
            printf("  " C_GRAY "○" C_RESET "  %-8s " C_DIM "not installed (optional)" C_RESET "\n", opt_tools[i]);
        }
    }
    printf("\n");
}

static void run_verify_only(const char *input_path) {
    validate_safe_path(input_path, true);
    size_t src_len = 0;
    char *src_buf = read_and_scan_once(input_path, false, &src_len);
    char stage_dir[MAX_PATH_LEN];
    create_run_staging_dir(stage_dir, sizeof(stage_dir));
    long long t0 = now_ms();
    int proved = 0;
    int skipped = 0;
    z3_verify_contracts_in_source(stage_dir, src_buf, true, &proved, &skipped);
    free(src_buf);
    g_active_stage_dir[0] = '\0';
    remove_path_recursive(stage_dir);
    printf("\n  " C_LIME "✓" C_RESET " " C_BOLD "Z3 SMT Solver" C_RESET ": %d contract(s) proved, %d deferred to runtime (%lld ms)\n\n",
           proved, skipped, now_ms() - t0);
}

static void run_init(const char *target_path) {
    validate_safe_path(target_path, false);
    FILE *f = open_secure_create_exclusive(target_path);
    fprintf(f, "fn main() void {\n");
    fprintf(f, "    const x: i64 = 21;\n");
    fprintf(f, "    requires(x > 0);\n");
    fprintf(f, "    const out: i64 = x * 2;\n");
    fprintf(f, "    invariant(out > 0);\n");
    fprintf(f, "    ensures(out == 42);\n");
    fprintf(f, "    print(\"ZNNLM 1.1.0 ready: {d}\\n\", .{out});\n");
    fprintf(f, "}\n");
    fclose(f);
    printf("  " C_LIME "●" C_RESET " Created starter module: " C_BOLD "%s" C_RESET "\n", target_path);
}

static void run_clean(void) {
    remove_path_recursive(".znnlm-cache");
    remove_path_recursive("znnlm_app");
    printf("  " C_LIME "●" C_RESET " Cleaned .znnlm-cache and temporary outputs\n");
}

int main(int argc, char **argv) {
    reject_unsafe_loader_env();
#ifdef ZNNLM_EMBEDDED_ZIG
    if (argc >= 2 && strcmp(argv[1], "--internal-zig") == 0) {
        return znnlm_embedded_zig_main(argc - 1, argv + 1);
    }
#endif
    sanitize_parent_env();
    if (argc < 2 || strcmp(argv[1], "help") == 0 || strcmp(argv[1], "--help") == 0 || strcmp(argv[1], "-h") == 0) {
        print_home_menu();
        return 0;
    }
    const char *cmd = argv[1];
    if (strcmp(cmd, "version") == 0 || strcmp(cmd, "--version") == 0 || strcmp(cmd, "-v") == 0) {
        printf("ZNNLM %s\n", ZNNLM_VERSION);
        return 0;
    }
    if (strcmp(cmd, "gpu") == 0) {
        run_gpu_probe();
        return 0;
    }
    if (strcmp(cmd, "doctor") == 0) {
        run_doctor();
        return 0;
    }
    if (strcmp(cmd, "clean") == 0) {
        run_clean();
        return 0;
    }
    if (strcmp(cmd, "init") == 0) {
        const char *target = (argc >= 3) ? argv[2] : "main.zn";
        run_init(target);
        return 0;
    }
    if (argc < 3) {
        die("Missing input file. Run 'znnlm help' for usage.");
    }
    const char *input = argv[2];
    const char *out = (argc >= 4) ? argv[3] : "znnlm_app";

    if (strcmp(cmd, "build") == 0) {
        compile_znnlm(input, out, false, false, false);
        return 0;
    }
    if (strcmp(cmd, "run") == 0) {
        if (argc >= 4 && strcmp(argv[3], "--allow-no-landlock") == 0) g_allow_no_landlock = true;
        compile_znnlm(input, ".znnlm-cache/run_bin", true, false, false);
        return 0;
    }
    if (strcmp(cmd, "verify") == 0) {
        run_verify_only(input);
        return 0;
    }
    if (strcmp(cmd, "check") == 0) {
        compile_znnlm(input, ".znnlm-cache/check_bin", false, false, true);
        return 0;
    }
    if (strcmp(cmd, "emit") == 0) {
        compile_znnlm(input, out, false, true, false);
        return 0;
    }
    die("Unknown command. Run 'znnlm help' for available commands.");
    return 2;
}
