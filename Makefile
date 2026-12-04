SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := build
.DELETE_ON_ERROR:

ROOT_DIR := $(CURDIR)
VERSION := 1.1.0
PREFIX ?= /usr/local
CC ?= gcc
BIN := znnlm
HARDEN_FLAGS := -O2 -fPIE -pie -fstack-protector-strong -D_FORTIFY_SOURCE=2 -Wl,-z,relro,-z,now -Wl,-z,noexecstack

.PHONY: build install doctor gpu clean version help

build:
	@cd "$(ROOT_DIR)" && $(CC) -std=c11 $(HARDEN_FLAGS) -Wall -Wextra -Werror src/znnlm_driver.c -ldl -o $(BIN) && ln -sf $(BIN) ZNNLM
	@printf "[OK] ZNNLM $(VERSION) ready: ./$(BIN) (or ./ZNNLM)\n"

install: build
	@cd "$(ROOT_DIR)" && install -d "$(PREFIX)/bin" "$(PREFIX)/lib/znnlm" && install -m 0755 $(BIN) "$(PREFIX)/bin/$(BIN)" && ln -sf "$(PREFIX)/bin/$(BIN)" "$(PREFIX)/bin/ZNNLM" && install -m 0644 lib/std/znnlm_gpu.zig lib/std/znnlm_math.zig lib/std/znnlm_sys.zig "$(PREFIX)/lib/znnlm/"
	@printf "[OK] Installed $(PREFIX)/bin/$(BIN) and system libs in $(PREFIX)/lib/znnlm ($(VERSION))\n"

doctor: build
	@cd "$(ROOT_DIR)" && ./$(BIN) doctor

gpu: build
	@cd "$(ROOT_DIR)" && ./$(BIN) gpu

version:
	@printf "ZNNLM $(VERSION)\n"

clean:
	@cd "$(ROOT_DIR)" && rm -rf $(BIN) ZNNLM .znnlm-cache znnlm_app
	@printf "[OK] Cleaned\n"

help:
	@printf "ZNNLM $(VERSION)\n"
	@printf "  make          Build hardened ./znnlm and ./ZNNLM binary\n"
	@printf "  make install  Install znnlm binary and system libraries (math, gpu, sys)\n"
	@printf "  make gpu      Probe Vulkan/OpenCL/CUDA/ROCm GPUs and CPU threads\n"
	@printf "  make doctor   Inspect toolchain status\n"
	@printf "  make version  Print ZNNLM version\n"
	@printf "  make clean    Remove binary and cache\n"
