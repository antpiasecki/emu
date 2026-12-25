package main

import "core:encoding/endian"
import "core:fmt"
import "core:os"

main :: proc() {
	if len(os.args) < 2 {
		fmt.eprintfln("Usage: riscv <program>")
		os.exit(1)
	}

	if elf_version(EV_CURRENT) == 0 {
		fmt.panicf("failed to initialize libelf")
	}

	exe: Executable
	if !load_executable(os.args[1], &exe) {
		fmt.panicf("failed to load executable")
	}

	disassemble(&exe)
}

// https://docs.riscv.org/reference/isa/v20260120/unpriv/rv-32-64g.html
disassemble :: proc(exe: ^Executable) {
	off := exe.code_start

	for off < exe.code_start + exe.code_size {
		if exe.data[off] & 0b11 != 0b11 {
			disassemble_c_ins(exe, off)
			off += 2
		} else {
			disassemble_ins(exe, off)
			off += 4
		}
	}
}

disassemble_ins :: proc(exe: ^Executable, off: u64) {
	ins, ok := endian.get_u32(exe.data[off:], .Little)
	if !ok do fmt.panicf("failed to read instruction")

	fmt.printf("%8x:  %08x   ", off + exe.base_address, ins)

	ins_i := transmute(InsI)ins
	ins_u := transmute(InsU)ins
	ins_b := transmute(InsB)ins
	ins_r := transmute(InsR)ins
	ins_j := transmute(InsJ)ins
	ins_s := transmute(InsS)ins

	switch ins_i.opcode {
	case 0b0010011:
		shamt := (ins >> 20) & 0b111111
		switch ins_i.funct3 {
		case 0b000:
			fmt.printfln("addi %v,%v,%v", REGS[ins_i.rd], REGS[ins_i.rs1], get_imm(ins_i))
		case 0b001:
			fmt.printfln("slli %v,%v,%v", REGS[ins_i.rd], REGS[ins_i.rs1], shamt)
		case 0b011:
			fmt.printfln("sltiu %v,%v,%v", REGS[ins_i.rd], REGS[ins_i.rs1], get_imm(ins_i))
		case 0b100:
			fmt.printfln("xori %v,%v,%v", REGS[ins_i.rd], REGS[ins_i.rs1], get_imm(ins_i))
		case 0b101:
			fmt.printfln("srli %v,%v,%v", REGS[ins_i.rd], REGS[ins_i.rs1], shamt)
		case 0b111:
			fmt.printfln("andi %v,%v,%v", REGS[ins_i.rd], REGS[ins_i.rs1], get_imm(ins_i))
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
		case 0b100:
			fmt.printfln("blt %v,%v,0x%x", REGS[ins_b.rs1], REGS[ins_b.rs2], target)
		case 0b101:
			fmt.printfln("bge %v,%v,0x%x", REGS[ins_b.rs1], REGS[ins_b.rs2], target)
		case 0b110:
			fmt.printfln("bltu %v,%v,0x%x", REGS[ins_b.rs1], REGS[ins_b.rs2], target)
		case 0b111:
			fmt.printfln("bgeu %v,%v,0x%x", REGS[ins_b.rs1], REGS[ins_b.rs2], target)
		case:
			bad_ins(ins_b)
		}
	case 0b0110011:
		if ins_r.funct3 == 0b000 && ins_r.funct7 == 0b00000000 {
			fmt.printfln("add %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b000 && ins_r.funct7 == 0b0000001 {
			fmt.printfln("mul %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b000 && ins_r.funct7 == 0b0100000 {
			fmt.printfln("sub %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b001 && ins_r.funct7 == 0b0000000 {
			fmt.printfln("sll %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b100 && ins_r.funct7 == 0b0000001 {
			fmt.printfln("div %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0000000 {
			fmt.printfln("srl %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0100000 {
			fmt.printfln("sra %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0000001 {
			fmt.printfln("divu %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b110 && ins_r.funct7 == 0b0000001 {
			fmt.printfln("rem %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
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
			fmt.printfln("sb %v,%v(%v)", REGS[ins_s.rs2], get_imm(ins_s), REGS[ins_s.rs1])
		case 0b010:
			fmt.printfln("sw %v,%v(%v)", REGS[ins_s.rs2], get_imm(ins_s), REGS[ins_s.rs1])
		case 0b011:
			fmt.printfln("sd %v,%v(%v)", REGS[ins_s.rs2], get_imm(ins_s), REGS[ins_s.rs1])
		case:
			bad_ins(ins_s)
		}
	case 0b0000011:
		switch ins_b.funct3 {
		case 0b011:
			fmt.printfln("ld %v,%v(%v)", REGS[ins_i.rd], get_imm(ins_i), REGS[ins_i.rs1])
		case 0b010:
			fmt.printfln("lw %v,%v(%v)", REGS[ins_i.rd], get_imm(ins_i), REGS[ins_i.rs1])
		case 0b100:
			fmt.printfln("lbu %v,%v(%v)", REGS[ins_i.rd], get_imm(ins_i), REGS[ins_i.rs1])
		case:
			bad_ins(ins_i)
		}
	case 0b0111011:
		if ins_r.funct3 == 0b000 && ins_r.funct7 == 0b0000001 {
			fmt.printfln("mulw %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b001 && ins_r.funct7 == 0b0000000 {
			fmt.printfln("sllw %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b100 && ins_r.funct7 == 0b0000001 {
			fmt.printfln("divw %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0000000 {
			fmt.printfln("srlw %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0100000 {
			fmt.printfln("sraw %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0000001 {
			fmt.printfln("divuw %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b110 && ins_r.funct7 == 0b0000001 {
			fmt.printfln("remw %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else if ins_r.funct3 == 0b111 && ins_r.funct7 == 0b0000001 {
			fmt.printfln("remuw %v,%v,%v", REGS[ins_r.rd], REGS[ins_r.rs1], REGS[ins_r.rs2])
		} else {
			bad_ins(ins_r)
		}
	case 0b0011011:
		switch ins_r.funct3 {
		case 0b000:
			fmt.printfln("addiw %v,%v,%v", REGS[ins_i.rd], REGS[ins_i.rs1], get_imm(ins_i))
		case:
			bad_ins(ins_i)
		}
	case 0b0110111:
		fmt.printfln("lui %v,0x%x", REGS[ins_u.rd], ins_u.imm)
	case:
		fmt.printfln("??? \x1b[31munrecognized: %07b\x1b[0m", ins_i.opcode)
	}
}

// https://docs.riscv.org/reference/isa/v20260120/unpriv/c-st-ext.html#rvc-instr-table0
disassemble_c_ins :: proc(exe: ^Executable, off: u64) {
	ins, ok2 := endian.get_u16(exe.data[off:], .Little)
	if !ok2 do fmt.panicf("failed to read C instruction")

	fmt.printf("%8x:  %04x       ", off + exe.base_address, ins)

	opcode := ins & 0b11
	funct3 := (ins >> 13) & 0b111

	if ins == 0 {
		fmt.printfln("\x1b[31minvalid instruction\x1b[0m")
	} else if opcode == 0b01 && funct3 == 0b011 && (ins >> 7) & 0b11111 == 2 {
		imm := u32((ins >> 12) & 0b1) << 9
		imm |= u32((ins >> 3) & 0b111) << 7
		imm |= u32((ins >> 5) & 0b1) << 6
		imm |= u32((ins >> 2) & 0b1) << 5
		imm |= u32((ins >> 6) & 0b1) << 4
		if imm & 0b1000000000 != 0 {
			imm |= 0b11111111111111111111110000000000
		}
		fmt.printfln("c.addi16sp sp,%v", i32(imm))
	} else if opcode == 0b10 && funct3 == 0b111 {
		rs2 := (ins >> 2) & 0b11111
		imm := (((ins >> 7) & 0b111) << 6) | (((ins >> 10) & 0b111) << 3)
		fmt.printfln("c.sdsp %v,%v(sp)", REGS[rs2], imm)
	} else if opcode == 0b00 && funct3 == 0b000 {
		rd := 8 + ((ins >> 2) & 0b111)
		imm :=
			(((ins >> 11) & 0b11) << 4) |
			(((ins >> 7) & 0b1111) << 6) |
			(((ins >> 6) & 0b1) << 2) |
			(((ins >> 5) & 0b1) << 3)
		fmt.printfln("c.addi4spn %v,sp,%v", REGS[rd], imm)
	} else if opcode == 0b10 && funct3 == 0b100 {
		bit12 := (ins >> 12) & 0b1
		rs1 := (ins >> 7) & 0b11111
		rs2 := (ins >> 2) & 0b11111

		if bit12 == 0 {
			if rs2 == 0 {
				fmt.printfln("c.jr %v", REGS[rs1])
			} else {
				fmt.printfln("c.mv %v,%v", REGS[rs1], REGS[rs2])
			}
		} else {
			if rs1 == 0 && rs2 == 0 {
				fmt.printfln("c.ebreak")
			} else if rs2 == 0 {
				fmt.printfln("c.jalr %v", REGS[rs1])
			} else {
				fmt.printfln("c.add %v,%v", REGS[rs1], REGS[rs2])
			}
		}
	} else if opcode == 0b10 && funct3 == 0b011 {
		rd := (ins >> 7) & 0b11111
		imm := ((ins >> 7) & 0b100000) | ((ins >> 2) & 0b11000) | ((ins << 4) & 0b111000000)
		fmt.printfln("c.ldsp %v,%v(sp)", REGS[rd], imm)
	} else if opcode == 0b01 && funct3 == 0b000 {
		rd := (ins >> 7) & 0b11111
		imm := i32((ins >> 2) & 0b11111) - i32((ins >> 7) & 0b100000)
		if rd == 0 {
			fmt.printfln("c.nop")
		} else {
			fmt.printfln("c.addi %v,%v", REGS[rd], i64(imm))
		}
	} else if opcode == 0b01 && funct3 == 0b010 {
		rd := (ins >> 7) & 0b11111
		imm := i32((ins >> 2) & 0b11111) - i32((ins >> 7) & 0b100000)
		fmt.printfln("c.li %v,%v", REGS[rd], i64(imm))
	} else if opcode == 0b01 && funct3 == 0b001 {
		rd := (ins >> 7) & 0b11111
		imm := i32((ins >> 2) & 0b11111) - i32((ins >> 7) & 0b100000)
		fmt.printfln("c.addiw %v,%v", REGS[rd], i64(imm))
	} else if opcode == 0b01 && funct3 == 0b111 {
		rs1 := 8 + ((ins >> 7) & 0b111)
		imm :=
			i32(
				((ins >> 7) & 0b11000) |
				((ins << 1) & 0b11000000) |
				((ins >> 2) & 0b110) |
				((ins << 3) & 0b100000),
			) -
			i32((ins >> 4) & 0b100000000)
		fmt.printfln("c.bnez %v,%v", REGS[rs1], i64(imm))
	} else if opcode == 0b01 && funct3 == 0b110 {
		rs1 := 8 + ((ins >> 7) & 0b111)
		imm :=
			i32(
				((ins >> 7) & 0b11000) |
				((ins << 1) & 0b11000000) |
				((ins >> 2) & 0b110) |
				((ins << 3) & 0b100000),
			) -
			i32((ins >> 4) & 0b100000000)
		fmt.printfln("c.beqz %v,%v", REGS[rs1], i64(imm))
	} else if opcode == 0b01 && funct3 == 0b101 {
		imm :=
			i32(
				((ins >> 7) & 0b10000) |
				((ins >> 1) & 0b1100000000) |
				((ins << 2) & 0b10000000000) |
				((ins >> 1) & 0b1000000) |
				((ins << 1) & 0b10000000) |
				((ins >> 2) & 0b1110) |
				((ins << 3) & 0b100000),
			) -
			i32((ins >> 1) & 0b100000000000)
		fmt.printfln("c.j %v", i64(imm))
	} else if opcode == 0b10 && funct3 == 0b000 {
		rd := (ins >> 7) & 0b11111
		shamt := ((ins >> 7) & 0b100000) | ((ins >> 2) & 0b11111)
		fmt.printfln("c.slli %v,%v", REGS[rd], shamt)
	} else if opcode == 0b01 && funct3 == 0b100 {
		bits10_11 := (ins >> 10) & 0b11
		if bits10_11 == 0b00 {
			rd := 0b1000 + ((ins >> 7) & 0b111)
			shamt := ((ins >> 7) & 0b100000) | ((ins >> 2) & 0b11111)
			fmt.println("c.srli %v,%v", REGS[rd], shamt)
		} else {
			fmt.printfln(
				"??? \x1b[31munrecognized C: opcode: %02b funct3: %03b bits10_11: %02b\x1b[0m",
				opcode,
				funct3,
				bits10_11,
			)
		}
	} else {
		fmt.printfln(
			"??? \x1b[31munrecognized C: opcode: %02b funct3: %03b\x1b[0m",
			opcode,
			funct3,
		)
	}
}

//odinfmt: disable
REGS := []string {"zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "s0",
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

InsS :: bit_field u32 {
	opcode:  u8 | 7,
	imm4_0:  u8 | 5,
	funct3:  u8 | 3,
	rs1:     u8 | 5,
	rs2:     u8 | 5,
	imm11_5: u8 | 7,
}

get_imm :: proc {
	get_imm_i,
	get_imm_j,
	get_imm_b,
	get_imm_s,
}

get_imm_i :: proc(ins: InsI) -> i64 {
	return i64(u64(ins.imm) << 52) >> 52
}

get_imm_b :: proc(ins: InsB) -> u64 {
	imm :=
		u32(ins.imm12) << 12 | u32(ins.imm11) << 11 | u32(ins.imm10_5) << 5 | u32(ins.imm4_1) << 1
	if imm & 0b1000000000000 != 0 {
		imm |= 0b11111111111111111110000000000000
	}
	return u64(i32(imm))
}

get_imm_j :: proc(ins: InsJ) -> u64 {
	imm :=
		u32(ins.imm20) << 20 |
		u32(ins.imm19_12) << 12 |
		u32(ins.imm11) << 11 |
		u32(ins.imm10_1) << 1
	if imm & 0b100000000000000000000 != 0 {
		imm |= 0b11111111111000000000000000000000
	}
	return u64(i32(imm))
}

get_imm_s :: proc(ins: InsS) -> i64 {
	imm := u32(ins.imm11_5) << 5 | u32(ins.imm4_0)
	if imm & 0b100000000000 != 0 {
		imm |= 0b11111111111111111111000000000000
	}
	return i64(i32(imm))
}

bad_ins :: proc {
	bad_ins_i,
	bad_ins_u,
	bad_ins_b,
	bad_ins_r,
	bad_ins_s,
}

bad_ins_i :: proc(ins: InsI) {
	fmt.printfln(
		"??? \x1b[31munrecognized I-type: opcode: %07b funct3: %03b imm: %012b\x1b[0m",
		ins.opcode,
		ins.funct3,
		ins.imm,
	)
}

bad_ins_u :: proc(ins: InsU) {
	fmt.printfln("??? \x1b[31munrecognized U-type: opcode: %07b\x1b[0m", ins.opcode)
}

bad_ins_b :: proc(ins: InsB) {
	fmt.printfln(
		"??? \x1b[31munrecognized B-type: opcode: %07b funct3: %03b\x1b[0m",
		ins.opcode,
		ins.funct3,
	)
}

bad_ins_r :: proc(ins: InsR) {
	fmt.printfln(
		"??? \x1b[31munrecognized R-type: opcode: %07b funct3: %03b funct7: %07b\x1b[0m",
		ins.opcode,
		ins.funct3,
		ins.funct7,
	)
}

bad_ins_s :: proc(ins: InsS) {
	fmt.printfln(
		"??? \x1b[31munrecognized S-type: opcode: %07b funct3: %03b\x1b[0m",
		ins.opcode,
		ins.funct3,
	)
}

Executable :: struct {
	entrypoint:   u64,
	base_address: u64,
	code_start:   u64,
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
			break
		}
	}

	shstrndx: u64
	elf_getshdrstrndx(elf, &shstrndx)
	sh: GElf_Shdr
	for scn := elf_nextscn(elf, nil); scn != nil; scn = elf_nextscn(elf, scn) {
		if gelf_getshdr(scn, &sh) != nil &&
		   cstring(elf_strptr(elf, shstrndx, u64(sh.sh_name))) == ".text" {
			exe.code_start = sh.sh_addr
			exe.code_size = sh.sh_size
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
	elf_getshdrstrndx :: proc(elf: rawptr, dst: ^u64) -> i32 ---
	elf_nextscn :: proc(elf: rawptr, scn: rawptr) -> rawptr ---
	gelf_getshdr :: proc(scn: rawptr, dst: rawptr) -> rawptr ---
	elf_strptr :: proc(elf: rawptr, index: u64, offset: u64) -> [^]u8 ---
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

GElf_Shdr :: struct {
	sh_name:      u32,
	sh_type:      u32,
	sh_flags:     u64,
	sh_addr:      u64,
	sh_offset:    u64,
	sh_size:      u64,
	sh_link:      u32,
	sh_info:      u32,
	sh_addralign: u64,
	sh_entsize:   u64,
}
