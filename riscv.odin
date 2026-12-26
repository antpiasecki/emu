// TODO: https://github.com/riscv-software-src/riscv-tests
package main

import "core:encoding/endian"
import "core:fmt"
import "core:os"

main :: proc() {
	if len(os.args) < 3 || os.args[1] != "dis" && os.args[1] != "run" {
		fmt.eprintfln("Usage: riscv <dis|run> <program>")
		os.exit(1)
	}

	if elf_version(EV_CURRENT) == 0 {
		fmt.panicf("failed to initialize libelf")
	}

	cpu := new_cpu()

	exe: ExeInfo
	if !load_executable(os.args[2], &exe, cpu.memory) {
		fmt.panicf("failed to load executable")
	}

	if os.args[1] == "dis" {
		pos := exe.code_start
		for pos < exe.code_start + exe.code_size {
			ins := decode(&cpu, pos)
			disassemble(ins^, pos)
			pos += u64(ins.size)
		}
		return
	}

	cpu_execute(&cpu, &exe)
}

MEMORY_SIZE :: 1 << 20

CPU :: struct {
	memory: []byte,
	// riscv lets us cache all instructions until FENCE.I instruction
	cache:  []Ins,
	pc:     u64,
	reg:    struct #raw_union {
		nth:   [32]u64,
		named: struct {
			zero: u64,
			ra:   u64,
			sp:   u64,
			gp:   u64,
			tp:   u64,
			t0:   u64,
			t1:   u64,
			t2:   u64,
			s0:   u64,
			s1:   u64,
			a0:   u64,
			a1:   u64,
			a2:   u64,
			a3:   u64,
			a4:   u64,
			a5:   u64,
			a6:   u64,
			a7:   u64,
		},
	},
}

new_cpu :: proc() -> CPU {
	return CPU{memory = make([]byte, MEMORY_SIZE), cache = make([]Ins, MEMORY_SIZE)}
}

push_to_stack :: proc(c: ^CPU, value: u64) {
	c.reg.named.sp -= 8
	endian.put_u64(c.memory[c.reg.named.sp:], .Little, value)
}

// https://instructionsets.com/risc-v/
cpu_execute :: proc(c: ^CPU, exe: ^ExeInfo) {
	c.pc = exe.entrypoint

	c.reg.named.sp = MEMORY_SIZE - 64
	c.memory[MEMORY_SIZE - 64] = 'A'

	push_to_stack(c, 0)
	push_to_stack(c, 0) // AT_NULL
	push_to_stack(c, MEMORY_SIZE - 48)
	push_to_stack(c, 25) // AT_RANDOM
	push_to_stack(c, u64(exe.e_phnum))
	push_to_stack(c, 5) // AT_PHNUM
	push_to_stack(c, u64(exe.e_phentsize))
	push_to_stack(c, 4) // AT_PHENT
	push_to_stack(c, exe.base_address + exe.e_phoff)
	push_to_stack(c, 3) // AT_PHDR
	push_to_stack(c, 4096)
	push_to_stack(c, 6) // AT_PAGESZ

	push_to_stack(c, 0) // end envp
	push_to_stack(c, 0) // end argv
	push_to_stack(c, MEMORY_SIZE - 64) // argv
	push_to_stack(c, 1) // argc

	for {
		c.reg.named.zero = 0

		ins := &c.cache[c.pc]
		if ins.op == .Invalid {
			ins = decode(c, c.pc)
		}

		#partial switch ins.op {
		case .add, .c_add:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs1] + c.reg.nth[ins.rs2]
		case .addi, .c_addi:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs1] + sext(ins.imm)
		case .andi:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs1] & sext(ins.imm)
		case .auipc:
			c.reg.nth[ins.rd] = c.pc + sext(ins.imm)
		case .addiw:
			c.reg.nth[ins.rd] = sext(i32(c.reg.nth[ins.rs1] + sext(ins.imm)))
		case .and:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs1] & c.reg.nth[ins.rs2]
		case .beq:
			if c.reg.nth[ins.rs1] == c.reg.nth[ins.rs2] {
				c.pc += sext(ins.imm)
				continue
			}
		case .bgeu:
			if c.reg.nth[ins.rs1] >= c.reg.nth[ins.rs2] {
				c.pc += sext(ins.imm)
				continue
			}
		case .bge:
			if i64(c.reg.nth[ins.rs1]) >= i64(c.reg.nth[ins.rs2]) {
				c.pc += sext(ins.imm)
				continue
			}
		case .bne:
			if c.reg.nth[ins.rs1] != c.reg.nth[ins.rs2] {
				c.pc += sext(ins.imm)
				continue
			}
		case .blt:
			if i64(c.reg.nth[ins.rs1]) < i64(c.reg.nth[ins.rs2]) {
				c.pc += sext(ins.imm)
				continue
			}
		case .bltu:
			if c.reg.nth[ins.rs1] < c.reg.nth[ins.rs2] {
				c.pc += sext(ins.imm)
				continue
			}
		case .c_addiw:
			c.reg.nth[ins.rd] = sext(i32(c.reg.nth[ins.rd] + sext(ins.imm)))
		case .c_addi16sp:
			c.reg.named.sp += sext(ins.imm)
		case .c_addi4spn:
			c.reg.nth[ins.rd] = c.reg.named.sp + sext(ins.imm)
		case .c_addw:
			c.reg.nth[ins.rd] = sext(i32(c.reg.nth[ins.rd] + c.reg.nth[ins.rs2]))
		case .c_and:
			c.reg.nth[ins.rd] &= c.reg.nth[ins.rs2]
		case .c_andi:
			c.reg.nth[ins.rd] &= sext(ins.imm)
		case .c_beqz:
			if c.reg.nth[ins.rs1] == 0 {
				c.pc += sext(ins.imm)
				continue
			}
		case .c_bnez:
			if c.reg.nth[ins.rs1] != 0 {
				c.pc += sext(ins.imm)
				continue
			}
		case .c_j:
			c.pc += sext(ins.imm)
			continue
		case .c_jalr:
			t := c.pc + 2
			c.pc = c.reg.nth[ins.rs1] &~ 1
			c.reg.named.ra = t
			continue
		case .c_jr:
			c.pc = c.reg.nth[ins.rs1] &~ 1
			continue
		case .c_ldsp:
			c.reg.nth[ins.rd], _ = endian.get_u64(
				c.memory[c.reg.named.sp + sext(ins.imm):],
				.Little,
			)
		case .c_li:
			c.reg.nth[ins.rd] = sext(ins.imm)
		case .c_lui:
			c.reg.nth[ins.rd] = sext(ins.imm)
		case .c_mv:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs2]
		case .c_or:
			c.reg.nth[ins.rs1] |= c.reg.nth[ins.rs2]
		case .c_sdsp:
			endian.put_u64(c.memory[c.reg.named.sp + sext(ins.imm):], .Little, c.reg.nth[ins.rs2])
		case .c_srai:
			c.reg.nth[ins.rd] = u64(i64(c.reg.nth[ins.rd]) >> u64(ins.imm))
		case .c_srli:
			c.reg.nth[ins.rd] >>= u64(ins.imm)
		case .c_sub:
			c.reg.nth[ins.rd] -= c.reg.nth[ins.rs2]
		case .c_subw:
			c.reg.nth[ins.rd] = sext(i32(c.reg.nth[ins.rd] - c.reg.nth[ins.rs2]))
		case .c_xor:
			c.reg.nth[ins.rs1] ~= c.reg.nth[ins.rs2]
		case .ecall:
			// https://syscall.sh/riscv64/

			switch c.reg.named.a7 {
			case 29:
				// ioctl(fd, cmd, arg)
				if c.reg.named.a1 == 0x5413 { 	// TIOCGWINSZ
					c.reg.named.a0 = transmute(u64)i64(-25)
				} else {
					fmt.panicf(
						"unimplemented ioctl(%v, 0x%x, 0x%x)",
						c.reg.named.a0,
						c.reg.named.a1,
						c.reg.named.a2,
					)
				}
			case 64:
				// write(fd, buf, count)
				if c.reg.named.a0 != 1 {
					fmt.panicf("unhandled write to fd: %v", c.reg.named.a0)
				}
				fmt.print(string(c.memory[c.reg.named.a1:c.reg.named.a1 + c.reg.named.a2]))
				c.reg.named.a0 = c.reg.named.a2
			case 66:
				// writev(fd, vec, vlen)
				if c.reg.named.a0 != 1 {
					fmt.panicf("unhandled writev to fd: %v", c.reg.named.a0)
				}

				total: u64 = 0
				IOVec :: struct {
					base: u64,
					len:  u64,
				}

				vec := ([^]IOVec)(raw_data(c.memory[uintptr(c.reg.named.a1):]))
				for i in 0 ..< c.reg.named.a2 {
					v := vec[i]
					fmt.print(string(c.memory[v.base:v.base + v.len]))
					total += v.len
				}
				c.reg.named.a0 = total
			case 93, 94:
				// exit(error_code)
				// exit_group(error_code)
				fmt.eprintfln("Program exited with code %v.", c.reg.named.a0)
				return
			case 96:
				// set_tid_address(tidptr)
				c.reg.named.a0 = 1
			case 98:
				// futex(uaddr, op, val, utime, uaddr2, val3)
				c.reg.named.a0 = 0
			case:
				fmt.panicf("unhandled ecall: %v", c.reg.nth[17])
			}
		case .jal:
			c.reg.nth[ins.rd] = c.pc + 4
			c.pc += sext(ins.imm)
			continue
		case .lb:
			c.reg.nth[ins.rd] = sext(i32(i8(c.memory[c.reg.nth[ins.rs1] + sext(ins.imm)])))
		case .lbu:
			c.reg.nth[ins.rd] = u64(c.memory[c.reg.nth[ins.rs1] + sext(ins.imm)])
		case .ld, .c_ld:
			v, _ := endian.get_u64(c.memory[c.reg.nth[ins.rs1] + sext(ins.imm):], .Little)
			c.reg.nth[ins.rd] = v
		case .lr_w:
			v, _ := endian.get_u32(c.memory[c.reg.nth[ins.rs1]:], .Little)
			c.reg.nth[ins.rd] = sext(i32(v))
		case .lui:
			c.reg.nth[ins.rd] = sext(i32(ins.imm))
		case .lw, .c_lw:
			v, _ := endian.get_u32(c.memory[c.reg.nth[ins.rs1] + sext(ins.imm):], .Little)
			c.reg.nth[ins.rd] = sext(i32(v))
		case .mul:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs1] * c.reg.nth[ins.rs2]
		case .or:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs1] | c.reg.nth[ins.rs2]
		case .sb:
			c.memory[c.reg.nth[ins.rs1] + sext(ins.imm)] = u8(c.reg.nth[ins.rs2])
		case .sd, .c_sd:
			endian.put_u64(
				c.memory[c.reg.nth[ins.rs1] + sext(ins.imm):],
				.Little,
				c.reg.nth[ins.rs2],
			)
		case .slli, .c_slli:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs1] << u64(ins.imm)
		case .slliw:
			c.reg.nth[ins.rd] = sext(i32(c.reg.nth[ins.rs1] << u32(ins.imm)))
		case .srai:
			c.reg.nth[ins.rd] = u64(i64(c.reg.nth[ins.rs1]) >> u64(ins.imm))
		case .sraiw:
			c.reg.nth[ins.rd] = sext(i32(c.reg.nth[ins.rs1]) >> u32(ins.imm))
		case .srli:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs1] >> u32(ins.imm)
		case .srliw:
			c.reg.nth[ins.rd] = sext(i32(u32(c.reg.nth[ins.rs1]) >> u32(ins.imm)))
		case .srlw:
			c.reg.nth[ins.rd] = sext(
				i32(u32(c.reg.nth[ins.rs1]) >> u64(c.reg.nth[ins.rs2] & 0x1f)),
			)
		case .sltu:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs1] < c.reg.nth[ins.rs2] ? 1 : 0
		case .sub:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs1] - c.reg.nth[ins.rs2]
		case .sw, .c_sw:
			endian.put_u32(
				c.memory[c.reg.nth[ins.rs1] + sext(ins.imm):],
				.Little,
				u32(c.reg.nth[ins.rs2]),
			)
		case .xori:
			c.reg.nth[ins.rd] = c.reg.nth[ins.rs1] ~ sext(ins.imm)
		case:
			if ins.op == .Invalid {
				if ins.raw & 0b11 != 0b11 {
					fmt.eprintfln(
						"opcode: %02b funct3: %03b",
						ins.raw & 0b11,
						(ins.raw >> 13) & 0b111,
					)
				} else {
					opcode := ins.raw & 0b1111111
					fmt.eprintfln("opcode: %07b", opcode)
				}
			}
			fmt.panicf("unhandled instruction: %v", ins)
		}

		c.pc += u64(ins.size)
	}
}

cpu_dump :: proc(c: ^CPU) {
	fmt.printf("pc=%v ", c.pc)
	for i in 0 ..< 32 {
		fmt.printf("x%v=%v ", i, c.reg.nth[i])
	}
	fmt.println()
}

// https://docs.riscv.org/reference/isa/v20260120/unpriv/rv-32-64g.html
decode :: proc(c: ^CPU, pc: u64) -> ^Ins {
	s := &c.cache[pc]
	if s.op != .Invalid {
		return s
	}

	if c.memory[pc] & 0b11 != 0b11 {
		ins, ok := endian.get_u16(c.memory[pc:], .Little)
		if !ok do fmt.panicf("failed to read instruction")
		s^ = decode_c_ins(ins)
	} else {
		ins, ok := endian.get_u32(c.memory[pc:], .Little)
		if !ok do fmt.panicf("failed to read instruction")
		s^ = decode_ins(ins)
	}

	return s
}

decode_ins :: proc(ins: u32) -> Ins {
	out := Ins {
		op   = .Invalid,
		size = 4,
		raw  = ins,
	}
	ins_i := transmute(InsI)ins
	ins_u := transmute(InsU)ins
	ins_b := transmute(InsB)ins
	ins_r := transmute(InsR)ins
	ins_j := transmute(InsJ)ins
	ins_s := transmute(InsS)ins

	switch ins_i.opcode {
	case 0b0010011:
		shamt := (ins >> 20) & 0b111111
		out.rd = ins_i.rd
		out.rs1 = ins_i.rs1
		out.imm = get_imm(ins_i)
		switch ins_i.funct3 {
		case 0b000:
			out.op = .addi
		case 0b001:
			out.op = .slli
			out.imm = i32(shamt)
		case 0b011:
			out.op = .sltiu
		case 0b100:
			out.op = .xori
		case 0b101:
			out.op = ins & (1 << 30) != 0 ? .srai : .srli
			out.imm = i32(shamt)
		case 0b111:
			out.op = .andi
		}
	case 0b0010111:
		out.rd = ins_u.rd
		out.imm = i32(u32(ins_u.imm) << 12)
		out.op = .auipc
	case 0b1110011:
		if ins_i.funct3 == 0b000 && ins_i.imm == 0b000000000000 {
			out.op = .ecall
		}
	case 0b1100011:
		out.rs1 = ins_b.rs1
		out.rs2 = ins_b.rs2
		out.imm = get_imm(ins_b)
		switch ins_b.funct3 {
		case 0b000:
			out.op = .beq
		case 0b001:
			out.op = .bne
		case 0b100:
			out.op = .blt
		case 0b101:
			out.op = .bge
		case 0b110:
			out.op = .bltu
		case 0b111:
			out.op = .bgeu
		}
	case 0b0110011:
		out.rd = ins_r.rd
		out.rs1 = ins_r.rs1
		out.rs2 = ins_r.rs2
		if ins_r.funct3 == 0b000 && ins_r.funct7 == 0b00000000 {
			out.op = .add
		} else if ins_r.funct3 == 0b000 && ins_r.funct7 == 0b0000001 {
			out.op = .mul
		} else if ins_r.funct3 == 0b000 && ins_r.funct7 == 0b0100000 {
			out.op = .sub
		} else if ins_r.funct3 == 0b001 && ins_r.funct7 == 0b0000000 {
			out.op = .sll
		} else if ins_r.funct3 == 0b011 && ins_r.funct7 == 0b0000000 {
			out.op = .sltu
		} else if ins_r.funct3 == 0b100 && ins_r.funct7 == 0b0000001 {
			out.op = .div
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0000000 {
			out.op = .srl
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0100000 {
			out.op = .sra
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0000001 {
			out.op = .divu
		} else if ins_r.funct3 == 0b110 && ins_r.funct7 == 0b0000001 {
			out.op = .rem
		} else if ins_r.funct3 == 0b111 && ins_r.funct7 == 0b0000001 {
			out.op = .remu
		} else if ins_r.funct3 == 0b111 && ins_r.funct7 == 0b0000000 {
			out.op = .and
		} else if ins_r.funct3 == 0b110 && ins_r.funct7 == 0b0000000 {
			out.op = .or
		} else {
			fmt.panicf("%03b %07b", ins_r.funct3, ins_r.funct7)
		}
	case 0b1101111:
		out.rd = ins_j.rd
		out.imm = get_imm(ins_j)
		out.op = .jal
	case 0b0100011:
		out.rs1 = ins_s.rs1
		out.rs2 = ins_s.rs2
		out.imm = get_imm(ins_s)
		switch ins_b.funct3 {
		case 0b000:
			out.op = .sb
		case 0b010:
			out.op = .sw
		case 0b011:
			out.op = .sd
		}
	case 0b0000011:
		out.rd = ins_i.rd
		out.rs1 = ins_i.rs1
		out.imm = get_imm(ins_i)
		switch ins_b.funct3 {
		case 0b000:
			out.op = .lb
		case 0b011:
			out.op = .ld
		case 0b010:
			out.op = .lw
		case 0b100:
			out.op = .lbu
		case:
			fmt.panicf("funct3: %03b", ins_b.funct3)
		}
	case 0b0111011:
		out.rd = ins_r.rd
		out.rs1 = ins_r.rs1
		out.rs2 = ins_r.rs2
		if ins_r.funct3 == 0b000 && ins_r.funct7 == 0b0000001 {
			out.op = .mulw
		} else if ins_r.funct3 == 0b001 && ins_r.funct7 == 0b0000000 {
			out.op = .sllw
		} else if ins_r.funct3 == 0b100 && ins_r.funct7 == 0b0000001 {
			out.op = .divw
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0000000 {
			out.op = .srlw
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0100000 {
			out.op = .sraw
		} else if ins_r.funct3 == 0b101 && ins_r.funct7 == 0b0000001 {
			out.op = .divuw
		} else if ins_r.funct3 == 0b110 && ins_r.funct7 == 0b0000001 {
			out.op = .remw
		} else if ins_r.funct3 == 0b111 && ins_r.funct7 == 0b0000001 {
			out.op = .remuw
		}
	case 0b0011011:
		out.rd = ins_i.rd
		out.rs1 = ins_i.rs1
		out.imm = get_imm(ins_i)
		shamt := i32((ins >> 20) & 0b11111)
		switch ins_r.funct3 {
		case 0b000:
			out.op = .addiw
		case 0b001:
			out.op = .slliw
			out.imm = shamt
		case 0b101:
			out.op = ins & (1 << 30) != 0 ? .sraiw : .srliw
			out.imm = shamt
		case:
			fmt.panicf("funct3: %03b", ins_r.funct3)
		}
	case 0b0110111:
		out.rd = ins_u.rd
		out.imm = i32(ins_u.imm << 12)
		out.op = .lui
	case 0b0101111:
		funct5 := (ins >> 27) & 0b11111
		if ins_r.funct3 == 0b010 && funct5 == 0b00010 {
			out.rd = u8((ins >> 7) & 0b11111)
			out.rs1 = u8((ins >> 15) & 0b11111)
			out.op = .lr_w
		} else {
			fmt.panicf("funct3: %03b funct5: %05b", ins_r.funct3, funct5)
		}
	}

	return out
}

// https://docs.riscv.org/reference/isa/v20260120/unpriv/c-st-ext.html#rvc-instr-table0
decode_c_ins :: proc(ins: u16) -> Ins {
	out := Ins {
		op   = .Invalid,
		raw  = u32(ins),
		size = 2,
	}
	opcode := ins & 0b11
	funct3 := (ins >> 13) & 0b111

	if ins == 0 {
		// invalid
	} else if opcode == 0b01 && funct3 == 0b011 {
		rd := u8((ins >> 7) & 0b11111)
		if rd == 2 {
			imm := u32((ins >> 12) & 0b1) << 9
			imm |= u32((ins >> 3) & 0b11) << 7
			imm |= u32((ins >> 5) & 0b1) << 6
			imm |= u32((ins >> 2) & 0b1) << 5
			imm |= u32((ins >> 6) & 0b1) << 4
			if imm & 0b1000000000 != 0 {
				imm |= 0b11111111111111111111110000000000
			}
			out.imm = i32(imm)
			out.op = .c_addi16sp
		} else {
			imm := u32((ins >> 12) & 0b1) << 17
			imm |= u32((ins >> 2) & 0b11111) << 12
			if imm & 0b100000000000000000 != 0 {
				imm |= 0b11111111111111100000000000000000
			}
			out.rd = rd
			out.imm = i32(imm)
			out.op = .c_lui
		}
	} else if opcode == 0b10 && funct3 == 0b111 {
		out.rs2 = u8((ins >> 2) & 0b11111)
		out.imm = i32((((ins >> 7) & 0b111) << 6) | (((ins >> 10) & 0b111) << 3))
		out.op = .c_sdsp
	} else if opcode == 0b00 && funct3 == 0b000 {
		out.rd = u8(8 + ((ins >> 2) & 0b111))
		out.imm = i32(
			(((ins >> 11) & 0b11) << 4) |
			(((ins >> 7) & 0b1111) << 6) |
			(((ins >> 6) & 0b1) << 2) |
			(((ins >> 5) & 0b1) << 3),
		)
		out.op = .c_addi4spn
	} else if opcode == 0b10 && funct3 == 0b100 {
		bit12 := (ins >> 12) & 0b1
		out.rs1 = u8((ins >> 7) & 0b11111)
		out.rd = out.rs1
		out.rs2 = u8((ins >> 2) & 0b11111)

		if bit12 == 0 {
			if out.rs2 == 0 {
				out.op = .c_jr
			} else {
				out.op = .c_mv
			}
		} else {
			if out.rs1 == 0 && out.rs2 == 0 {
				out.op = .c_ebreak
			} else if out.rs2 == 0 {
				out.op = .c_jalr
			} else {
				out.op = .c_add
			}
		}
	} else if opcode == 0b10 && funct3 == 0b011 {
		out.rd = u8((ins >> 7) & 0b11111)
		out.imm = i32(
			((ins >> 7) & 0b100000) | ((ins >> 2) & 0b11000) | ((ins << 4) & 0b111000000),
		)
		out.op = .c_ldsp
	} else if opcode == 0b01 && funct3 == 0b000 {
		out.rd = u8((ins >> 7) & 0b11111)
		out.rs1 = out.rd
		out.imm = i32((ins >> 2) & 0b11111) - i32((ins >> 7) & 0b100000)
		if out.rd == 0 {
			out.op = .c_nop
		} else {
			out.op = .c_addi
		}
	} else if opcode == 0b01 && funct3 == 0b010 {
		out.rd = u8((ins >> 7) & 0b11111)
		out.imm = i32((ins >> 2) & 0b11111) - i32((ins >> 7) & 0b100000)
		out.op = .c_li
	} else if opcode == 0b01 && funct3 == 0b001 {
		out.rd = u8((ins >> 7) & 0b11111)
		out.imm = i32((ins >> 2) & 0b11111) - i32((ins >> 7) & 0b100000)
		out.op = .c_addiw
	} else if opcode == 0b01 && funct3 == 0b111 {
		out.rs1 = u8(8 + ((ins >> 7) & 0b111))
		out.imm =
			i32(
				((ins >> 7) & 0b11000) |
				((ins << 1) & 0b11000000) |
				((ins >> 2) & 0b110) |
				((ins << 3) & 0b100000),
			) -
			i32((ins >> 4) & 0b100000000)
		out.op = .c_bnez
	} else if opcode == 0b01 && funct3 == 0b110 {
		out.rs1 = u8(8 + ((ins >> 7) & 0b111))
		out.imm =
			i32(
				((ins >> 7) & 0b11000) |
				((ins << 1) & 0b11000000) |
				((ins >> 2) & 0b110) |
				((ins << 3) & 0b100000),
			) -
			i32((ins >> 4) & 0b100000000)
		out.op = .c_beqz
	} else if opcode == 0b01 && funct3 == 0b101 {
		out.imm =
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
		out.op = .c_j
	} else if opcode == 0b10 && funct3 == 0b000 {
		out.rd = u8((ins >> 7) & 0b11111)
		out.rs1 = out.rd
		out.imm = i32(((ins >> 7) & 0b100000) | ((ins >> 2) & 0b11111))
		out.op = .c_slli
	} else if opcode == 0b01 && funct3 == 0b100 {
		bits10_11 := (ins >> 10) & 0b11
		if bits10_11 == 0b00 {
			out.rd = u8(0b1000 + ((ins >> 7) & 0b111))
			out.imm = i32(((ins >> 7) & 0b100000) | ((ins >> 2) & 0b11111))
			out.op = .c_srli
		} else if bits10_11 == 0b11 {
			bits6_5 := (ins >> 5) & 0b11
			bit12 := (ins >> 12) & 0b1
			out.rs1 = u8(0b1000 + ((ins >> 7) & 0b111))
			out.rd = out.rs1
			out.rs2 = u8(0b1000 + ((ins >> 2) & 0b111))
			if bits6_5 == 0b01 && bit12 == 0b0 {
				out.op = .c_xor
			} else if bits6_5 == 0b11 && bit12 == 0b0 {
				out.op = .c_and
			} else if bits6_5 == 0b01 && bit12 == 0b1 {
				out.op = .c_addw
			} else if bits6_5 == 0b00 && bit12 == 0b1 {
				out.op = .c_subw
			} else if bits6_5 == 0b00 && bit12 == 0b0 {
				out.op = .c_sub
			} else if bits6_5 == 0b10 && bit12 == 0b0 {
				out.op = .c_or
			} else {
				fmt.panicf("%02b %b", bits6_5, bit12)
			}
		} else if bits10_11 == 0b10 {
			imm := (u32(ins >> 12) & 0b1) << 5
			imm |= u32((ins >> 2) & 0b11111)
			if imm & 0b100000 != 0 {
				imm |= 0b11111111111111111111111111000000
			}
			out.rd = u8(8 + (ins >> 7) & 0b111)
			out.rs1 = out.rd
			out.imm = i32(imm)
			out.op = .c_andi
		} else if bits10_11 == 0b01 {
			out.rd = u8(0b1000 + ((ins >> 7) & 0b111))
			out.imm = i32(((ins >> 7) & 0b100000) | ((ins >> 2) & 0b11111))
			out.op = .c_srai
		} else {
			fmt.panicf("%02b", bits10_11)
		}
	} else if opcode == 0b00 && funct3 == 0b010 {
		out.imm = i32(
			(u32((ins >> 5) & 0b1) << 6) |
			(u32((ins >> 10) & 0b111) << 3) |
			(u32((ins >> 6) & 0b1) << 2),
		)
		out.rs1 = u8(8 + (ins >> 7) & 0b111)
		out.rd = u8(8 + (ins >> 2) & 0b111)
		out.op = .c_lw
	} else if opcode == 0b00 && funct3 == 0b110 {
		out.imm = i32(
			(u32((ins >> 5) & 0b1) << 6) |
			(u32((ins >> 10) & 0b111) << 3) |
			(u32((ins >> 6) & 0b1) << 2),
		)
		out.rs1 = u8(8 + (ins >> 7) & 0b111)
		out.rd = u8(8 + (ins >> 2) & 0b111)
		out.rs2 = out.rd
		out.op = .c_sw
	} else if opcode == 0b00 && funct3 == 0b011 {
		out.imm = i32((u32((ins >> 5) & 0b11) << 6) | (u32((ins >> 10) & 0b111) << 3))
		out.rs1 = u8(8 + (ins >> 7) & 0b111)
		out.rd = u8(8 + (ins >> 2) & 0b111)
		out.op = .c_ld
	} else if opcode == 0b00 && funct3 == 0b111 {
		out.imm = i32((u32((ins >> 5) & 0b11) << 6) | (u32((ins >> 10) & 0b111) << 3))
		out.rs1 = u8(8 + (ins >> 7) & 0b111)
		out.rs2 = u8(8 + (ins >> 2) & 0b111)
		out.rd = out.rs2
		out.op = .c_sd
	}

	return out
}

disassemble :: proc(ins: Ins, addr: u64) {
	fmt.printf("%8x:  ", addr)
	if ins.size == 2 {
		fmt.printf("%04x       ", ins.raw)
	} else {
		fmt.printf("%08x   ", ins.raw)
	}

	target := addr + sext(ins.imm)

	switch ins.op {
	case .Invalid:
		fmt.printfln("??? \x1b[31munrecognized: %v\x1b[0m", ins)
	case .c_sdsp:
		fmt.printfln("c.sdsp %v,%v(sp)", REGS[ins.rs2], ins.imm)
	case .c_addi16sp:
		fmt.printfln("c.addi16sp sp,%v", ins.imm)
	case .c_addi4spn:
		fmt.printfln("c.addi4spn %v,sp,%v", REGS[ins.rd], ins.imm)
	case .c_jr:
		fmt.printfln("c.jr %v", REGS[ins.rs1])
	case .c_mv:
		fmt.printfln("c.mv %v,%v", REGS[ins.rs1], REGS[ins.rs2])
	case .c_ebreak:
		fmt.printfln("c.ebreak")
	case .c_jalr:
		fmt.printfln("c.jalr %v", REGS[ins.rs1])
	case .c_add:
		fmt.printfln("c.add %v,%v", REGS[ins.rs1], REGS[ins.rs2])
	case .c_ldsp:
		fmt.printfln("c.ldsp %v,%v(sp)", REGS[ins.rd], ins.imm)
	case .c_nop:
		fmt.printfln("c.nop")
	case .c_addi:
		fmt.printfln("c.addi %v,%v", REGS[ins.rd], ins.imm)
	case .c_li:
		fmt.printfln("c.li %v,%v", REGS[ins.rd], ins.imm)
	case .c_addiw:
		fmt.printfln("c.addiw %v,%v", REGS[ins.rd], ins.imm)
	case .c_bnez:
		fmt.printfln("c.bnez %v,%v", REGS[ins.rs1], ins.imm)
	case .c_beqz:
		fmt.printfln("c.beqz %v,%v", REGS[ins.rs1], ins.imm)
	case .c_j:
		fmt.printfln("c.j %v", ins.imm)
	case .c_slli:
		fmt.printfln("c.slli %v,%v", REGS[ins.rd], ins.imm)
	case .c_srli:
		fmt.printfln("c.srli %v,%v", REGS[ins.rd], ins.imm)
	case .addi:
		fmt.printfln("addi %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], ins.imm)
	case .slli:
		fmt.printfln("slli %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], ins.imm)
	case .sltiu:
		fmt.printfln("sltiu %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], ins.imm)
	case .xori:
		fmt.printfln("xori %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], ins.imm)
	case .srli:
		fmt.printfln("srli %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], ins.imm)
	case .andi:
		fmt.printfln("andi %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], ins.imm)
	case .auipc:
		fmt.printfln("auipc %v,%v", REGS[ins.rd], ins.imm)
	case .ecall:
		fmt.printfln("ecall")
	case .beq:
		fmt.printfln("beq %v,%v,0x%x", REGS[ins.rs1], REGS[ins.rs2], target)
	case .bne:
		fmt.printfln("bne %v,%v,0x%x", REGS[ins.rs1], REGS[ins.rs2], target)
	case .blt:
		fmt.printfln("blt %v,%v,0x%x", REGS[ins.rs1], REGS[ins.rs2], target)
	case .bge:
		fmt.printfln("bge %v,%v,0x%x", REGS[ins.rs1], REGS[ins.rs2], target)
	case .bltu:
		fmt.printfln("bltu %v,%v,0x%x", REGS[ins.rs1], REGS[ins.rs2], target)
	case .bgeu:
		fmt.printfln("bgeu %v,%v,0x%x", REGS[ins.rs1], REGS[ins.rs2], target)
	case .add:
		fmt.printfln("add %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .mul:
		fmt.printfln("mul %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .sub:
		fmt.printfln("sub %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .sll:
		fmt.printfln("sll %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .div:
		fmt.printfln("div %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .srl:
		fmt.printfln("srl %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .sra:
		fmt.printfln("sra %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .divu:
		fmt.printfln("divu %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .rem:
		fmt.printfln("rem %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .remu:
		fmt.printfln("remu %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .jal:
		fmt.printfln("jal %v,0x%x", REGS[ins.rd], target)
	case .sb:
		fmt.printfln("sb %v,%v(%v)", REGS[ins.rs2], ins.imm, REGS[ins.rs1])
	case .sw:
		fmt.printfln("sw %v,%v(%v)", REGS[ins.rs2], ins.imm, REGS[ins.rs1])
	case .sd:
		fmt.printfln("sd %v,%v(%v)", REGS[ins.rs2], ins.imm, REGS[ins.rs1])
	case .ld:
		fmt.printfln("ld %v,%v(%v)", REGS[ins.rd], ins.imm, REGS[ins.rs1])
	case .lw:
		fmt.printfln("lw %v,%v(%v)", REGS[ins.rd], ins.imm, REGS[ins.rs1])
	case .lbu:
		fmt.printfln("lbu %v,%v(%v)", REGS[ins.rd], ins.imm, REGS[ins.rs1])
	case .mulw:
		fmt.printfln("mulw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .sllw:
		fmt.printfln("sllw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .divw:
		fmt.printfln("divw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .srlw:
		fmt.printfln("srlw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .sraw:
		fmt.printfln("sraw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .divuw:
		fmt.printfln("divuw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .remw:
		fmt.printfln("remw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .remuw:
		fmt.printfln("remuw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .addiw:
		fmt.printfln("addiw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], ins.imm)
	case .lui:
		fmt.printfln("lui %v,0x%x", REGS[ins.rd], ins.imm)
	case .slliw:
		fmt.printfln("slliw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], ins.imm)
	case .c_xor:
		fmt.printfln("c.xor %v,%v", REGS[ins.rs1], REGS[ins.rs2])
	case .srliw:
		fmt.printfln("srliw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], ins.imm)
	case .c_lui:
		fmt.printfln("c.lui %v,0x%x", REGS[ins.rd], ins.imm)
	case .c_and:
		fmt.printfln("c.xor %v,%v", REGS[ins.rs1], REGS[ins.rs2])
	case .c_lw:
		fmt.printfln("c.lw %v,%v(%v)", REGS[ins.rd], ins.imm, REGS[ins.rs1])
	case .c_addw:
		fmt.printfln("c.addw %v,%v", REGS[ins.rs1], REGS[ins.rs2])
	case .c_sw:
		fmt.printfln("c.sw %v,%v(%v)", REGS[ins.rs2], ins.imm, REGS[ins.rs1])
	case .c_andi:
		fmt.printfln("c.andi %v,%v", REGS[ins.rd], ins.imm)
	case .c_subw:
		fmt.printfln("c.subw %v,%v", REGS[ins.rs1], REGS[ins.rs2])
	case .c_ld:
		fmt.printfln("c.ld %v,%v(%v)", REGS[ins.rd], ins.imm, REGS[ins.rs1])
	case .and:
		fmt.printfln("and %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .c_sub:
		fmt.printfln("c.sub %v,%v", REGS[ins.rs1], REGS[ins.rs2])
	case .or:
		fmt.printfln("or %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .c_sd:
		fmt.printfln("sd %v,%v(%v)", REGS[ins.rs2], ins.imm, REGS[ins.rs1])
	case .c_srai:
		fmt.printfln("c.srai %v,%v", REGS[ins.rd], ins.imm)
	case .lr_w:
		fmt.printfln("lr.w %v,(%v)", REGS[ins.rd], REGS[ins.rs1])
	case .c_or:
		fmt.printfln("c.or %v,%v", REGS[ins.rs1], REGS[ins.rs2])
	case .sltu:
		fmt.printfln("sltu %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], REGS[ins.rs2])
	case .lb:
		fmt.printfln("lb %v,%v(%v)", REGS[ins.rd], ins.imm, REGS[ins.rs1])
	case .srai:
		fmt.printfln("srai %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], ins.imm)
	case .sraiw:
		fmt.printfln("sraiw %v,%v,%v", REGS[ins.rd], REGS[ins.rs1], ins.imm)
	}
}

//odinfmt: disable
REGS := []string {"zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "s0",
                  "s1", "a0", "a1", "a2", "a3", "a4", "a5", "a6", "a7", "s2",
                  "s3", "s4", "s5", "s6", "s7", "s8", "s9", "s10", "s11", "t3",
                  "t4", "t5", "t6"}

Op :: enum { Invalid, c_sdsp, c_addi16sp, c_addi4spn, c_jr, c_mv, c_ebreak, c_jalr, c_add, c_ldsp, c_nop, c_addi, c_li, c_addiw, c_bnez, c_beqz, c_j, c_slli, c_srli, addi, slli, sltiu, xori, srli, andi, auipc, ecall, beq, bne, blt, bge, bltu, bgeu, add, mul, sub, sll, div, srl, sra, divu, rem, remu, jal, sb, sw, sd, ld, lw, lbu, mulw, sllw, divw, srlw, sraw, divuw, remw, remuw, addiw, lui, slliw, c_xor, srliw, c_lui, c_and, c_lw, c_addw, c_sw, c_andi, c_subw, c_ld, and, c_sub, or, c_sd, c_srai, lr_w, c_or, sltu, lb, srai, sraiw }
//odinfmt: enable

Ins :: struct {
	op:   Op,
	size: u8,
	raw:  u32,
	rd:   u8,
	rs1:  u8,
	rs2:  u8,
	imm:  i32,
}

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

get_imm_i :: proc(ins: InsI) -> i32 {
	return i32(u32(ins.imm) << 20) >> 20
}

get_imm_b :: proc(ins: InsB) -> i32 {
	imm :=
		u32(ins.imm12) << 12 | u32(ins.imm11) << 11 | u32(ins.imm10_5) << 5 | u32(ins.imm4_1) << 1
	if imm & 0b1000000000000 != 0 {
		imm |= 0b11111111111111111110000000000000
	}
	return i32(imm)
}

get_imm_j :: proc(ins: InsJ) -> i32 {
	imm :=
		u32(ins.imm20) << 20 |
		u32(ins.imm19_12) << 12 |
		u32(ins.imm11) << 11 |
		u32(ins.imm10_1) << 1
	if imm & 0b100000000000000000000 != 0 {
		imm |= 0b11111111111000000000000000000000
	}
	return i32(imm)
}

get_imm_s :: proc(ins: InsS) -> i32 {
	imm := u32(ins.imm11_5) << 5 | u32(ins.imm4_0)
	if imm & 0b100000000000 != 0 {
		imm |= 0b11111111111111111111000000000000
	}
	return i32(imm)
}

sext :: proc(x: i32) -> u64 {
	return u64(i64(x))
}

ExeInfo :: struct {
	entrypoint:   u64,
	base_address: u64,
	code_start:   u64,
	code_size:    u64,
	e_phnum:      u16,
	e_phentsize:  u16,
	e_phoff:      u64,
}

load_executable :: proc(path: string, exe: ^ExeInfo, memory: []byte) -> (ok: bool) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("failed to read %v: %v", path, err)
		return false
	}

	defer delete(data)

	elf := elf_memory(raw_data(data), u64(len(data)))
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
	exe.e_phnum = eh.e_phnum
	exe.e_phentsize = eh.e_phentsize
	exe.e_phoff = eh.e_phoff

	n: u64
	ph: GElf_Phdr
	elf_getphdrnum(elf, &n)
	for i in 0 ..< i32(n) {
		if gelf_getphdr(elf, i, &ph) != nil && ph.p_type == PT_LOAD && ph.p_flags & PF_X != 0 {
			exe.base_address = ph.p_vaddr - ph.p_offset
			break
		}
	}

	for i in 0 ..< i32(n) {
		if gelf_getphdr(elf, i, &ph) != nil && ph.p_type == PT_LOAD {
			copy(
				memory[ph.p_vaddr:ph.p_vaddr + ph.p_filesz],
				data[ph.p_offset:ph.p_offset + ph.p_filesz],
			)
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
