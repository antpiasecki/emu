package main

import "core:fmt"
import "core:os"

main :: proc() {
	if elf_version(EV_CURRENT) == 0 {
		fmt.panicf("failed to initialize libelf")
	}

	exe: Executable
	if !load_executable("./test", &exe) {
		fmt.panicf("failed to load executable")
	}

	fmt.println(exe)
}

Executable :: struct {
	entrypoint: u64,
	data:       []byte,
}

load_executable :: proc(path: string, exe: ^Executable) -> (ok: bool) {
	err: os.Error
	exe.data, err = os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("failed to read %v: %v", path, err)
		return false
	}

	defer if !ok do delete(exe.data)

	elf := elf_memory(raw_data(exe.data), u64(len(exe.data)))
	if elf == nil {
		fmt.eprintfln("elf_begin failed")
		return false
	}
	defer elf_end(elf)

	if elf_kind(elf) != ELF_K_ELF {
		fmt.eprintfln("elf_kind != ELF_K_ELF")
		return false
	}

	eh: GElf_Ehdr
	if gelf_getehdr(elf, &eh) == nil {
		fmt.eprintfln("gelf_getehdr failed")
		return false
	}

	exe.entrypoint = eh.e_entry

	return true
}

foreign import libelf "system:elf"

@(default_calling_convention = "c")
foreign libelf {
	elf_version :: proc(version: u32) -> u32 ---
	elf_memory :: proc(image: [^]byte, size: u64) -> rawptr ---
	elf_end :: proc(elf: rawptr) -> i32 ---
	elf_kind :: proc(elf: rawptr) -> i32 ---
	gelf_getehdr :: proc(elf: rawptr, dest: ^GElf_Ehdr) -> ^GElf_Ehdr ---
}

EV_CURRENT :: 1
ELF_C_READ :: 1
ELF_K_ELF :: 3

GElf_Ehdr :: struct {
	e_ident:     [16]byte,
	e_type:      u16,
	e_machine:   u16,
	e_version:   u32,
	e_entry:     u64,
	e_phoff:     u64,
	e_shoff:     u64,
	e_flags:     u32,
	e_ehsize:    u16,
	e_phentsize: u16,
	e_phnum:     u16,
	e_shentsize: u16,
	e_shnum:     u16,
	e_shstrndx:  u16,
}
