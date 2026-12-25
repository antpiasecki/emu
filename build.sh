#!/bin/bash
set -euo pipefail

CFLAGS="-Wall -Wextra -Wpedantic"
ODINFLAGS="-vet"

if [[ -n "${RELEASE:-}" ]]; then
    CFLAGS="$CFLAGS -O3 -flto"
    ODINFLAGS="$ODINFLAGS -o:speed"
else
    CFLAGS="$CFLAGS -g"
    ODINFLAGS="$ODINFLAGS -debug"
fi

echo "building mos6502..."
cc $CFLAGS -std=c99 -o mos6502 mos6502.c

if command -v pkg-config >/dev/null; then
    if RAYLIB_FLAGS=$(pkg-config --cflags --libs raylib 2>/dev/null); then
        echo "building chip8..."
        cc $CFLAGS -std=c99 -o chip8 chip8.c $RAYLIB_FLAGS
    else
        echo "raylib not found - skipping chip8..."
    fi
else
    echo "pkg-config not found - skipping chip8..."
fi

if command -v odin >/dev/null; then
    echo "building riscv..."
    odin build riscv.odin -file -out:riscv $ODINFLAGS
else
    echo "odin not found - skipping riscv..."
fi
