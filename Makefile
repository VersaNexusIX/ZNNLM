SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := build
.DELETE_ON_ERROR:

ROOT_DIR := $(CURDIR)
VERSION := 1.0.1
PREFIX ?= /usr/local
CC ?= gcc
BIN := znnlm

.PHONY: build install doctor clean version help

build:
	@cd "$(ROOT_DIR)" && $(CC) -std=c11 -O2 -Wall -Wextra -Werror src/znnlm_driver.c -o $(BIN) && ln -sf $(BIN) ZNNLM
	@printf "[OK] ZNNLM $(VERSION) ready: ./$(BIN) (or ./ZNNLM)\n"

install: build
	@cd "$(ROOT_DIR)" && install -d "$(PREFIX)/bin" && install -m 0755 $(BIN) "$(PREFIX)/bin/$(BIN)" && ln -sf "$(PREFIX)/bin/$(BIN)" "$(PREFIX)/bin/ZNNLM"
	@printf "[OK] Installed $(PREFIX)/bin/$(BIN) ($(VERSION))\n"

doctor: build
	@cd "$(ROOT_DIR)" && ./$(BIN) doctor

version:
	@printf "ZNNLM $(VERSION)\n"

clean:
	@cd "$(ROOT_DIR)" && rm -rf $(BIN) ZNNLM .znnlm-cache znnlm_app
	@printf "[OK] Cleaned\n"

help:
	@printf "ZNNLM $(VERSION)\n"
	@printf "  make          Build ./znnlm and ./ZNNLM binary\n"
	@printf "  make install  Install znnlm to $(PREFIX)/bin\n"
	@printf "  make doctor   Inspect toolchain status\n"
	@printf "  make version  Print ZNNLM version\n"
	@printf "  make clean    Remove binary and cache\n"
