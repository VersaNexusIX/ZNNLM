SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := build
.DELETE_ON_ERROR:

ROOT_DIR := $(CURDIR)
VERSION := 1.1.0
PREFIX ?= /usr/local
CC ?= gcc
BIN := znnlm
OBJ_DIR := .znnlm-obj

UNAME_S := $(shell uname -s)
UNAME_O := $(shell uname -o 2>/dev/null || echo unknown)
RAW_ARCH := $(shell uname -m)

ifeq ($(RAW_ARCH),amd64)
TARGET_ARCH := x86_64
else ifeq ($(RAW_ARCH),arm64)
TARGET_ARCH := aarch64
else ifneq (,$(filter armv7% armv6% arm%,$(RAW_ARCH)))
TARGET_ARCH := arm
else ifneq (,$(filter i386 i486 i586 i686,$(RAW_ARCH)))
TARGET_ARCH := x86
else
TARGET_ARCH := $(RAW_ARCH)
endif

CC_IS_ANDROID := $(shell printf '' | $(CC) -dM -E -x c - 2>/dev/null | grep -q '__ANDROID__' && echo 1 || echo 0)
ifeq ($(OS),Windows_NT)
TARGET_OS := windows
else ifneq (,$(filter MINGW% MSYS% CYGWIN%,$(UNAME_S)))
TARGET_OS := windows
else ifeq ($(CC_IS_ANDROID),1)
TARGET_OS := android
else ifeq ($(UNAME_O),Android)
TARGET_OS := android
else ifeq ($(UNAME_S),Linux)
TARGET_OS := linux
else ifeq ($(UNAME_S),Darwin)
TARGET_OS := darwin
else ifneq (,$(filter FreeBSD OpenBSD NetBSD,$(UNAME_S)))
TARGET_OS := bsd
else
TARGET_OS := posix
endif

EXTRA_HARDEN := $(shell printf 'int x;\n' | $(CC) -fstack-clash-protection -x c - -c -o /dev/null 2>/dev/null && echo -fstack-clash-protection)
ifeq ($(TARGET_ARCH),x86_64)
EXTRA_HARDEN += $(shell printf 'int x;\n' | $(CC) -fcf-protection=full -x c - -c -o /dev/null 2>/dev/null && echo -fcf-protection=full)
else ifeq ($(TARGET_ARCH),aarch64)
EXTRA_HARDEN += $(shell printf 'int x;\n' | $(CC) -mbranch-protection=standard -x c - -c -o /dev/null 2>/dev/null && echo -mbranch-protection=standard)
endif

CORE_SRCS := \
	src/driver/znnlm_drv_env.c \
	src/driver/znnlm_drv_fs.c \
	src/driver/znnlm_drv_proc.c \
	src/driver/znnlm_drv_gpu.c \
	src/driver/znnlm_drv_secscan.c \
	src/driver/znnlm_drv_nim.c \
	src/driver/znnlm_drv_z3.c \
	src/driver/znnlm_drv_codegen_c.c \
	src/driver/znnlm_drv_compile.c \
	src/driver/znnlm_drv_cli.c

ifeq ($(TARGET_OS),windows)
BIN := znnlm.exe
CORE_SRCS :=
PLATFORM_SRCS := src/driver/znnlm_drv_win32.c
CFLAGS := -std=c11 -O2 -Wall -Wextra -Werror
LDFLAGS :=
LDLIBS := -lkernel32 -ladvapi32
else ifeq ($(TARGET_OS),android)
PLATFORM_SRCS := src/driver/znnlm_drv_sandbox_android.c
CFLAGS := -std=c11 -O2 -fPIE -fstack-protector-strong -D_FORTIFY_SOURCE=2 $(EXTRA_HARDEN) -Wall -Wextra -Werror
LDFLAGS := -pie -Wl,-z,relro,-z,now -Wl,-z,noexecstack
LDLIBS := -ldl
else ifeq ($(TARGET_OS),linux)
PLATFORM_SRCS := src/driver/znnlm_drv_sandbox_linux.c
CFLAGS := -std=c11 -O2 -fPIE -fstack-protector-strong -D_FORTIFY_SOURCE=2 $(EXTRA_HARDEN) -Wall -Wextra -Werror
LDFLAGS := -pie -Wl,-z,relro,-z,now -Wl,-z,noexecstack
LDLIBS := -ldl
else ifeq ($(TARGET_OS),darwin)
PLATFORM_SRCS := src/driver/znnlm_drv_sandbox_bsd.c
CFLAGS := -std=c11 -O2 -fPIE -fstack-protector-strong -D_FORTIFY_SOURCE=2 $(EXTRA_HARDEN) -Wall -Wextra -Werror
LDFLAGS := -Wl,-bind_at_load
LDLIBS :=
else
PLATFORM_SRCS := src/driver/znnlm_drv_sandbox_bsd.c
CFLAGS := -std=c11 -O2 -fPIE -fstack-protector-strong -D_FORTIFY_SOURCE=2 $(EXTRA_HARDEN) -Wall -Wextra -Werror
LDFLAGS := -pie -Wl,-z,relro,-z,now -Wl,-z,noexecstack
LDLIBS :=
endif

EMBED_ZIG ?= 0
ifeq ($(TARGET_OS),windows)
EMBED_ZIG := 0
endif

ifeq ($(EMBED_ZIG),1)
CFLAGS += -DZNNLM_EMBEDDED_ZIG=1
LDLIBS += -lm
ifeq ($(TARGET_OS),android)
ZIG1_OPT := -O0
else ifeq ($(TARGET_ARCH),arm)
ZIG1_OPT := -O0
else
ZIG1_OPT := -O1
endif
EMBED_OBJS := $(OBJ_DIR)/zig1.o $(OBJ_DIR)/wasi.o
else
EMBED_OBJS :=
endif

ALL_SRCS := $(CORE_SRCS) $(PLATFORM_SRCS)
ALL_OBJS := $(patsubst src/driver/%.c,$(OBJ_DIR)/%.o,$(ALL_SRCS))

.PHONY: build unified lite install install-deps ensure-toolchain install-z3 install-z3-source install-zig-source install-nim-source arch doctor gpu clean version help

$(OBJ_DIR):
	@cd "$(ROOT_DIR)" && mkdir -p "$(OBJ_DIR)"

$(OBJ_DIR)/zig-wasm2c: stage1/wasm2c.c | $(OBJ_DIR)
	@cd "$(ROOT_DIR)" && $(CC) -O2 -std=c99 stage1/wasm2c.c -o "$@"

$(OBJ_DIR)/zig1.c: $(OBJ_DIR)/zig-wasm2c stage1/zig1.wasm
	@cd "$(ROOT_DIR)" && ./$(OBJ_DIR)/zig-wasm2c stage1/zig1.wasm "$@"

$(OBJ_DIR)/zig1.o: $(OBJ_DIR)/zig1.c
	@printf "[INFO] Compiling embedded Zig1 core into single binary (one-time)...\n"
	@cd "$(ROOT_DIR)" && $(CC) -std=c99 $(ZIG1_OPT) -fPIE -c "$<" -o "$@"

$(OBJ_DIR)/wasi.o: stage1/wasi.c | $(OBJ_DIR)
	@cd "$(ROOT_DIR)" && $(CC) -std=c99 -O2 -fPIE -Dmain=znnlm_embedded_zig_main -c "$<" -o "$@"

$(OBJ_DIR)/%.o: src/driver/%.c src/driver/znnlm_drv_core.h | $(OBJ_DIR)
	@cd "$(ROOT_DIR)" && $(CC) $(CFLAGS) -c "$<" -o "$@"

build: ensure-toolchain $(ALL_OBJS) $(EMBED_OBJS)
	@cd "$(ROOT_DIR)" && $(CC) $(CFLAGS) $(LDFLAGS) $(ALL_OBJS) $(EMBED_OBJS) $(LDLIBS) -o $(BIN) && ln -sf $(BIN) ZNNLM
	@printf "  \033[38;2;198;255;0m✓\033[0m ZNNLM $(VERSION) ready ($(TARGET_OS)/$(TARGET_ARCH)) -> ./$(BIN)\n"

unified:
	@$(MAKE) --no-print-directory EMBED_ZIG=1 build

lite:
	@$(MAKE) --no-print-directory EMBED_ZIG=0 build

arch:
	@printf "ZNNLM $(VERSION) Target Detection\n"
	@printf "  TARGET_OS     : $(TARGET_OS) (uname -s=$(UNAME_S), -o=$(UNAME_O))\n"
	@printf "  TARGET_ARCH   : $(TARGET_ARCH) (raw=$(RAW_ARCH))\n"
	@printf "  COMPILER      : $(CC)\n"
	@printf "  PLATFORM_SRCS : $(PLATFORM_SRCS)\n"
	@printf "  CORE_MODULES  : $(words $(CORE_SRCS)) modular containers\n"

AUTO_DEPS ?= 0
NPROC := $(shell nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2)

install-z3-source:
	@printf "  \033[38;2;198;255;0m●\033[0m Building Z3 SMT Solver from source...\n"
	@cd "$(ROOT_DIR)" && mkdir -p .znnlm-cache/src && \
		if [ ! -d .znnlm-cache/src/z3 ]; then git clone --depth 1 https://github.com/Z3Prover/z3.git .znnlm-cache/src/z3; fi && \
		cd .znnlm-cache/src/z3 && python3 scripts/mk_make.py --prefix="$(PREFIX)" && \
		$(MAKE) -C build -j$(NPROC) && $(MAKE) -C build install

install-zig-source:
	@printf "  \033[38;2;198;255;0m●\033[0m Building Zig from in-tree stage1 source...\n"
	@cd "$(ROOT_DIR)" && mkdir -p "$(OBJ_DIR)" && $(CC) -O2 bootstrap.c -o $(OBJ_DIR)/zig-bootstrap && \
		./$(OBJ_DIR)/zig-bootstrap && install -d "$(PREFIX)/bin" && install -m 0755 zig2 "$(PREFIX)/bin/zig" && rm -f zig2 zig2.c compiler_rt.c zig1 zig1.c zig-wasm2c config.zig

install-nim-source:
	@printf "  \033[38;2;198;255;0m●\033[0m Building Nim from in-tree nim_core source...\n"
	@cd "$(ROOT_DIR)/nim_core" && \
		if [ ! -d csources_v2 ]; then git clone --depth 1 https://github.com/nim-lang/csources_v2.git csources_v2; fi && \
		$(MAKE) -C csources_v2 -j$(NPROC) && mkdir -p bin && cp csources_v2/bin/nim bin/nim && \
		./bin/nim c --noNimblePath --skipUserCfg --skipParentCfg --hints:off koch && \
		./koch boot -d:release --skipUserCfg --skipParentCfg --hints:off && \
		install -d "$(PREFIX)/bin" && install -m 0755 bin/nim "$(PREFIX)/bin/nim"

ensure-toolchain:
	@if [ "$(AUTO_DEPS)" = "1" ]; then \
		for tool in z3 zig nim; do \
			if command -v $$tool >/dev/null 2>&1; then \
				printf "  \033[38;2;198;255;0m●\033[0m %-6s ready ($$(command -v $$tool))\n" "$$tool"; \
			else \
				printf "  \033[90m○\033[0m %-6s missing -> auto-installing...\n" "$$tool"; \
				if command -v pkg >/dev/null 2>&1; then pkg install -y $$tool || true; \
				elif command -v apt-get >/dev/null 2>&1; then (sudo apt-get update && sudo apt-get install -y $$tool) || apt-get install -y $$tool || true; \
				elif command -v dnf >/dev/null 2>&1; then (sudo dnf install -y $$tool) || dnf install -y $$tool || true; \
				elif command -v pacman >/dev/null 2>&1; then (sudo pacman -S --noconfirm $$tool) || pacman -S --noconfirm $$tool || true; \
				elif command -v brew >/dev/null 2>&1; then brew install $$tool || true; \
				elif command -v apk >/dev/null 2>&1; then (sudo apk add $$tool) || apk add $$tool || true; fi; \
				if ! command -v $$tool >/dev/null 2>&1; then \
					$(MAKE) --no-print-directory install-$$tool-source || printf "  \033[90m○\033[0m %-6s source build skipped (offline or missing network)\n" "$$tool"; \
				fi; \
			fi; \
		done; \
	fi

install-deps: ensure-toolchain

install-z3:
	@if command -v z3 >/dev/null 2>&1; then \
		printf "[OK] Z3 SMT Solver already installed: %s\n" "$$(command -v z3)"; \
	elif command -v pkg >/dev/null 2>&1; then \
		printf "[INFO] Installing Z3 SMT Solver via Termux pkg...\n"; \
		pkg install -y z3; \
	elif command -v apt-get >/dev/null 2>&1; then \
		printf "[INFO] Installing Z3 SMT Solver via apt-get...\n"; \
		(sudo apt-get update && sudo apt-get install -y z3) || apt-get install -y z3; \
	elif command -v dnf >/dev/null 2>&1; then \
		printf "[INFO] Installing Z3 SMT Solver via dnf...\n"; \
		(sudo dnf install -y z3) || dnf install -y z3; \
	elif command -v pacman >/dev/null 2>&1; then \
		printf "[INFO] Installing Z3 SMT Solver via pacman...\n"; \
		(sudo pacman -S --noconfirm z3) || pacman -S --noconfirm z3; \
	elif command -v brew >/dev/null 2>&1; then \
		printf "[INFO] Installing Z3 SMT Solver via Homebrew...\n"; \
		brew install z3; \
	elif command -v apk >/dev/null 2>&1; then \
		printf "[INFO] Installing Z3 SMT Solver via apk...\n"; \
		(sudo apk add z3) || apk add z3; \
	else \
		printf "[WARN] No supported package manager found for automatic Z3 install.\n"; \
	fi

install: build
	@cd "$(ROOT_DIR)" && install -d "$(PREFIX)/bin" "$(PREFIX)/lib/znnlm" "$(PREFIX)/lib/znnlm/include" && install -m 0755 $(BIN) "$(PREFIX)/bin/$(BIN)" && ln -sf "$(PREFIX)/bin/$(BIN)" "$(PREFIX)/bin/ZNNLM" && install -m 0644 lib/std/znnlm.zig lib/std/znnlm_gpu.zig lib/std/znnlm_math.zig lib/std/znnlm_sys.zig lib/std/znnlm_gfx.zig lib/std/znnlm_z3.zig "$(PREFIX)/lib/znnlm/" && install -m 0644 stage1/zig.h "$(PREFIX)/lib/znnlm/include/zig.h" && ln -sfn "$(ROOT_DIR)/lib" "$(PREFIX)/lib/znnlm/zig_lib"
	@if ! command -v z3 >/dev/null 2>&1; then \
		$(MAKE) --no-print-directory install-z3 || printf "[WARN] Z3 auto-install skipped (offline or insufficient privileges).\n"; \
	fi
	@printf "[OK] Installed $(PREFIX)/bin/$(BIN) and system libs in $(PREFIX)/lib/znnlm ($(VERSION))\n"

doctor: build
	@cd "$(ROOT_DIR)" && ./$(BIN) doctor

gpu: build
	@cd "$(ROOT_DIR)" && ./$(BIN) gpu

version:
	@printf "ZNNLM $(VERSION)\n"

clean:
	@cd "$(ROOT_DIR)" && rm -rf $(BIN) ZNNLM $(OBJ_DIR) .znnlm-cache znnlm_app
	@printf "[OK] Cleaned\n"

help:
	@printf "ZNNLM $(VERSION)\n"
	@printf "  make          Detect OS/Arch and build hardened modular ./znnlm\n"
	@printf "  make arch     Show detected OS, CPU architecture, and selected modules\n"
	@printf "  make install     Install znnlm binary, system libs, and auto-install Z3\n"
	@printf "  make install-z3  Auto-install Z3 SMT Solver (no Zig or Nim needed)\n"
	@printf "  make gpu      Probe Vulkan/OpenCL/OpenGL/CUDA/ROCm/Metal GPUs and CPU threads\n"
	@printf "  make doctor   Inspect toolchain status\n"
	@printf "  make version  Print ZNNLM version\n"
	@printf "  make clean    Remove binary, objects, and cache\n"
