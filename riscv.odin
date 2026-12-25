package main

import "core:encoding/endian"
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

	disassemble(&exe)
}

// https://docs.riscv.org/reference/isa/v20260120/unpriv/rv-32-64g.html
disassemble :: proc(exe: ^Executable) {
	off := exe.entrypoint - exe.base_address

	for off < exe.code_size {
		ins, ok := endian.get_u32(exe.data[off:], .Little)
		if !ok do fmt.panicf("failed to read instruction")
		defer off += 4

		fmt.printf("%8x:  %08x   ", off + exe.base_address, ins)

		if ins & 0b11 != 0b11 {
			fmt.eprintfln("??? compressed instructions unimplemented")
			continue
		}

		ins_i := transmute(InsI)ins
		ins_u := transmute(InsU)ins
		ins_b := transmute(InsB)ins
		ins_r := transmute(InsR)ins
		ins_j := transmute(InsJ)ins

		switch ins_i.opcode {
		case 0b0010011:
			switch ins_i.funct3 {
			case 0b000:
				fmt.printfln("addi %v,%v,%v", REGS[ins_i.rd], REGS[ins_i.rs1], get_imm(ins_i))
			case:
				bad_ins(ins_i)
			}
		case 0b0010111:
			fmt.printfln("auipc %v,%v", REGS[ins_u.rd], ins_u.imm)
		case 0b1110011:
			if ins_i.funct3 == 0b000 && ins_i.imm == 0b000000000000 {
				fmt.printfln("ecall")
			} else {
				bad_ins(ins_u)
			}
		case 0b1100011:
			target := off + exe.base_address + get_imm(ins_b)
			switch ins_b.funct3 {
			case 0b000:
				fmt.printfln("beq %v,%v,0x%x", REGS[ins_b.rs1], REGS[ins_b.rs2], target)
			case 0b001:
				fmt.printfln("bne %v,%v,0x%x", REGS[ins_b.rs1], REGS[ins_b.rs2], target)
			case:
				bad_ins(ins_b)
			}
		case 0b0110011:
			if ins_r.funct3 == 0b000 && ins_r.funct7 == 0b00000000 {
				fmt.printfln("add %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
			} else if ins_r.funct3 == 0b000 && ins_r.funct7 == 0b0100000 {
				fmt.printfln("sub %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
			} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0000001 {
				fmt.printfln("divu %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
			} else if ins_r.funct3 == 0b111 && ins_r.funct7 == 0b0000001 {
				fmt.printfln("remu %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
			} else {
				bad_ins(ins_r)
			}
		case 0b1101111:
			target := off + exe.base_address + get_imm(ins_j)
			fmt.printfln("jal %v,0x%x", REGS[ins_j.rd], target)
		case 0b0100011:
			switch ins_b.funct3 {
			case 0b000:
				fmt.printfln("sb %v,%v(%v)", REGS[ins_b.rs2], get_imm(ins_b), REGS[ins_b.rs1])
			case:
				bad_ins(ins_b)
			}
		case:
			fmt.eprintfln("??? unrecognized opcode: %07b", ins_i.opcode)
		}
	}
}

//odinfmt: disable
REGS := []string {"zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "s0/fp",
                  "s1", "a0", "a1", "a2", "a3", "a4", "a5", "a6", "a7", "s2",
                  "s3", "s4", "s5", "s6", "s7", "s8", "s9", "s10", "s11", "t3",
                  "t4", "t5", "t6"}
//odinfmt: enable

// https://docs.riscv.org/reference/isa/v20260120/unpriv/rv64.html
InsI :: bit_field u32 {
	opcode: u8  | 7,
	rd:     u8  | 5,
	funct3: u8  | 3,
	rs1:    u8  | 5,
	imm:    u16 | 12,
}

InsU :: bit_field u32 {
	opcode: u8  | 7,
	rd:     u8  | 5,
	imm:    u32 | 20,
}

InsB :: bit_field u32 {
	opcode:  u8 | 7,
	imm11:   u8 | 1,
	imm4_1:  u8 | 4,
	funct3:  u8 | 3,
	rs1:     u8 | 5,
	rs2:     u8 | 5,
	imm10_5: u8 | 6,
	imm12:   u8 | 1,
}

InsR :: bit_field u32 {
	opcode: u8 | 7,
	rd:     u8 | 5,
	funct3: u8 | 3,
	rs1:    u8 | 5,
	rs2:    u8 | 5,
	funct7: u8 | 7,
}

InsJ :: bit_field u32 {
	opcode:   u8  | 7,
	rd:       u8  | 5,
	imm19_12: u8  | 8,
	imm11:    u8  | 1,
	imm10_1:  u16 | 10,
	imm20:    u8  | 1,
}

get_imm :: proc {
	get_imm_i,
	get_imm_j,
	get_imm_b,
}

get_imm_i :: proc(ins: InsI) -> i64 {
	return i64(u64(ins.imm) << 52) >> 52
}

get_imm_b :: proc(ins: InsB) -> u64 {
	imm :=
		u32(ins.imm12) << 12 | u32(ins.imm11) << 11 | u32(ins.imm10_5) << 5 | u32(ins.imm4_1) << 1
	if imm & 0x1000 != 0 {
		imm |= 0xffffe000
	}
	return u64(i32(imm))
}

get_imm_j :: proc(ins: InsJ) -> u64 {
	imm :=
		u32(ins.imm20) << 20 |
		u32(ins.imm19_12) << 12 |
		u32(ins.imm11) << 11 |
		u32(ins.imm10_1) << 1
	if imm & 0x100000 != 0 {
		imm |= 0xffe00000
	}
	return u64(i32(imm))
}

bad_ins :: proc {
	bad_ins_i,
	bad_ins_u,
	bad_ins_b,
	bad_ins_r,
}

bad_ins_i :: proc(ins: InsI) {
	fmt.eprintfln(
		"??? unrecognized opcode=%07b I-type: funct3=%03b imm=%012b",
		ins.opcode,
		ins.funct3,
		ins.imm,
	)
}

bad_ins_u :: proc(ins: InsU) {
	fmt.eprintfln("??? unrecognized U-type: opcode=%07b", ins.opcode)
}

bad_ins_b :: proc(ins: InsB) {
	fmt.eprintfln("??? unrecognized B-type: opcode=%07b funct3=%03b", ins.opcode, ins.funct3)
}

bad_ins_r :: proc(ins: InsR) {
	fmt.eprintfln(
		"??? unrecognized R-type: opcode=%07b funct3=%03b funct7=%07b",
		ins.opcode,
		ins.funct3,
		ins.funct7,
	)
}

Executable :: struct {
	entrypoint:   u64,
	base_address: u64,
	code_size:    u64,
	data:         []byte,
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

	n: u64
	ph: GElf_Phdr
	elf_getphdrnum(elf, &n)
	for i in 0 ..< i32(n) {
		if gelf_getphdr(elf, i, &ph) != nil && ph.p_type == PT_LOAD && ph.p_flags & PF_X != 0 {
			exe.base_address = ph.p_vaddr - ph.p_offset
			exe.code_size = ph.p_offset + ph.p_filesz
			break
		}
	}

	return true
}

foreign import libelf "system:elf"

@(default_calling_convention = "c")
foreign libelf {
	elf_version :: proc(version: u32) -> u32 ---
	elf_memory :: proc(image: [^]byte, size: u64) -> rawptr ---
	elf_end :: proc(elf: rawptr) -> i32 ---
	elf_kind :: proc(elf: rawptr) -> i32 ---
	gelf_getehdr :: proc(elf: rawptr, dst: ^GElf_Ehdr) -> ^GElf_Ehdr ---
	elf_getphdrnum :: proc(elf: rawptr, dst: ^u64) -> i32 ---
	gelf_getphdr :: proc(elf: rawptr, index: i32, dst: ^GElf_Phdr) -> ^GElf_Phdr ---
}

EV_CURRENT :: 1
ELF_C_READ :: 1
ELF_K_ELF :: 3
PT_LOAD :: 1
PF_X :: 1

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

GElf_Phdr :: struct {
	p_type:   u32,
	p_flags:  u32,
	p_offset: u64,
	p_vaddr:  u64,
	p_paddr:  u64,
	p_filesz: u64,
	p_memsz:  u64,
	p_align:  u64,
}
