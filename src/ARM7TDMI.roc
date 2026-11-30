import Bits

GPR : [R0, R1, R2, R3, R4, R5, R6, R7, R8, R9, R10, R11, R12, R13, R14, R15]

Mode : [FIQ, Sup, Abort, IRQ, Undefined, User, Sys]

Regs : {
	r0 : U32,
	r1 : U32,
	r2 : U32,
	r3 : U32,
	r4 : U32,
	r5 : U32,
	r6 : U32,
	r7 : U32,
	r8 : U32,
	r8_fiq : U32,
	r9 : U32,
	r9_fiq : U32,
	r10 : U32,
	r10_fiq : U32,
	r11 : U32,
	r11_fiq : U32,
	r12 : U32,
	r12_fiq : U32,
	r13 : U32,
	r13_fiq : U32,
	r13_svc : U32,
	r13_abt : U32,
	r13_irq : U32,
	r13_und : U32,
	r14 : U32,
	r14_fiq : U32,
	r14_svc : U32,
	r14_abt : U32,
	r14_irq : U32,
	r14_und : U32,
	r15 : U32,
}

Thumb_ALUOpCode : {
	code : [AND, EOR, SUB, ADD, ADC, SBC, TST, CMP, CMN, ORR, MOV, BIC, MVN, LSR, LSL, ASR, ROR, MUL, NEG, NoSuchOp],
	format : Formats,
}

Thumb_LoadStoreOpCode : {
	code : [LDR, LDRH, LDRB, STR, STRH, STRB, LDRSH, LDRSB, NoSuchOp],
	format : Formats,
}

Conds : [EQ, NE, CS, CC, MI, PL, VS, VC, HI, LS, GE, LT, GT, LE, AL, NV]

ShiftType : [LSL, LSR, ASR, ROR]

ThumbInstructions : [
	DataProcessing,
	Branch,
	SoftwareInterrupt,
	UndefinedInstruction,
	LoadStore,
	PushPop,
	LoadStoreMultiple,
]

ArmInstructions : [
	DataProcessingPSRTransfer,
	Multiply,
	MultiplyLong,
	SingleDataSwap,
	BranchAndExchange,
	HalfwordDataTransferRegOffset,
	HalfwordDataTransferImmediateOffset,
	SingleDataTransfer,
	ArchitecturallyUndefined,
	Branch,
	CoprocessorDataTransfer,
	CoprocessorDataOperation,
	CoprocessorRegisterTransfer,
	SoftwareInterrupt,
	BlockDataTransfer,
	UndefinedInstruction,
]

ArmDataProcessingKind : [DataProcessing, PSRTransfer]

# Alias can be Data Processing
ALUOpCode : [AND, EOR, SUB, RSB, ADD, ADC, SBC, RSC, TST, TEQ, CMP, CMN, ORR, MOV, BIC, MVN]

Formats : [Format1, Format2, Format3, Format4, Format5, Format6, Format7, Format8, UndefinedFormat]

ArmPSRTransferOpCode : [MSR, MRS]

ArmMultiplyOpCode : [MUL, MLA]

ArmMultiplyLongOpCode : [UMULL, UMLAL, SMULL, SMLAL]

ArmSingleDataTransferOpCode : [STR, LDR, STRB, LDRB, LDRT, STRT, LDRBT, STRBT]

ArmSingleDataSwapOpCode : [SWP, SWPB]

ArmHalfwordDataTransferOpCode : [LDRH, STRH, LDRSB, LDRSH, UndefinedInstruction]

ArmBlockDataTransferOpCode : [LDM, STM]

ARM7TDMI := {
	regs : Regs,
	cpsr : U32,
	spsr_fiq : U32,
	spsr_svc : U32,
	spsr_irq : U32,
	spsr_und : U32,
	spsr_abt : U32,
}.{
	Execution_outcome : { core : ARM7TDMI, pc_status : PC_status, remaining_cycles : U64 }
	ReqWidth : [W8, W16, W32]
	ReqKind : [Sequential, NonSequential]
	Rotation : [Identity, RotRight(U8), SignedExtend8, SignedExtend16]
	WriteBackAction : [NoWriteBack, WriteBack({ rn : GPR, val : U32 })]

	init : () -> ARM7TDMI
	init = || {
		rgs = {
			r0: 0,
			r1: 0,
			r2: 0,
			r3: 0,
			r4: 0,
			r5: 0,
			r6: 0,
			r7: 0,
			r8: 0,
			r8_fiq: 0,
			r9: 0,
			r9_fiq: 0,
			r10: 0,
			r10_fiq: 0,
			r11: 0,
			r11_fiq: 0,
			r12: 0,
			r12_fiq: 0,
			r13: 0,
			r13_fiq: 0,
			r13_svc: 0,
			r13_abt: 0,
			r13_irq: 0,
			r13_und: 0,
			r14: 0,
			r14_fiq: 0,
			r14_svc: 0,
			r14_abt: 0,
			r14_irq: 0,
			r14_und: 0,
			r15: 0,
		}
		{
			regs: rgs,
			cpsr: 0b11010011,
			spsr_fiq: 0,
			spsr_svc: 0,
			spsr_irq: 0,
			spsr_und: 0,
			spsr_abt: 0,
		}
	}

	Execution_state : [
		Complete(Execution_outcome),
		R(
			{
				core : ARM7TDMI,
				addr : U32,
				# Surprise, 16/32 bits SRAM R need addr_low in R path as well as lower bits got nuked by alignment
				addr_low : U8,
				width : ReqWidth,
				continuation : ReadContinuation,
				access_kind : ReqKind,
			},
		),
		W(
			{
				core : ARM7TDMI,
				addr : U32,
				# Ok, when designing layout & structure, addr above is aligned w.r.t. width
				# However for SRAM write it needs low address bit(s) which are nuked by bitwise_and
				# Thus we have to put this info back as a U8
				# or else we need to change even more code in param passing & handling
				# Well no I am NOT doing that. <- Yes you are.
				addr_low : U8,
				width : ReqWidth,
				val : U32,
				continuation : WriteContinuation,
				access_kind : ReqKind,
			},
		),
	]

	ReadContinuation : [
		SetRegAndFinish(
			{
				rd : GPR,
				rot : Rotation,
				wba : WriteBackAction,
				isThumb : Bool,
			},
		),
		GetValfromMem(
			{
				rd : GPR,
				addr : U32,
				rm_val : U32,
				width : ReqWidth,
				rot : Rotation,
				isThumb : Bool,
			},
		),
		LoadMultiple(
			{
				mask : U32,
				next_addr : U32,
				wba : WriteBackAction,
				kind : [
					CurrentBank,
					UserBank,
					ModeChanges({ spsr : U32 }),
				],
				isThumb : Bool,
				remaining_cycles : U64,
			},
		),
	]

	WriteContinuation : [
		StoreAndFinish({ wba : WriteBackAction, isThumb : Bool }),
		WriteMultiple(
			{
				mask : U32,
				next_addr : U32,
				wba : WriteBackAction,
				kind : [CurrentBank, UserBank],
				isThumb : Bool,
			},
		),
		SetRegAndFinish(
			{
				rd : GPR,
				val : U32,
				isThumb : Bool,
			},
		),
	]

	post_memory_op_arm_thumb_dispatcher : ARM7TDMI, WriteBackAction, PC_status, Bool, U64 -> Execution_state
	post_memory_op_arm_thumb_dispatcher = |c, wba, pcs, isThumb, remaining_cycles| {
		outcome = match wba {
			NoWriteBack => { core: c, pc_status: pcs, remaining_cycles }
			WriteBack(x) => { core: cpu_setReg(x.rn, c, x.val), pc_status: pcs, remaining_cycles }
		}
		if (isThumb) thumb_instructions_settle(outcome) else arm_instructions_settle(outcome)
	}

	take_arm_block_writeback : ARM7TDMI, WriteBackAction, Bool, Bool -> (ARM7TDMI, WriteBackAction)
	take_arm_block_writeback = |c, wba, isThumb, user_bank| {
		if (isThumb) return (c, wba)

		match wba {
			NoWriteBack => (c, NoWriteBack)
			WriteBack(wb) => { # Intercept WB here
				core = if wb.rn == R15 {
					# If this STM stores PC on a later beat, resume_write will read pc + 12
					# On sequential finish, arm_instructions_finalize adds 4, then take_opcode fetches at (pc + 4) + 8
					# Either way we want wb.val, so subtract 12 here
					# If not, the finalizable & take op will bump PC again, so we move extra 12 here.
					cpu_setReg(R15, c, wb.val.minus_wrap(12))
				} else if user_bank {
					{ ..c, regs: regs_set(wb.rn, User, c.regs, wb.val) }
				} else {
					cpu_setReg(wb.rn, c, wb.val)
				} # No WB from now on. This makes the include_rn(op) can be handled naturally
				(core, NoWriteBack) # => WB val to rn got overwritten by mem val to rn
			}
		}
	}

	resume_read : ARM7TDMI, U32, ReadContinuation -> Try(Execution_state, [UNPREDICTABLE, WTFisThis])
	resume_read = |c, raw_val, rc| {
		nuker = |x| x.bitwise_and(x.minus_wrap(1))
		match rc {
			SetRegAndFinish(x) => {
				Ok(
					post_memory_op_arm_thumb_dispatcher(
						if x.rd == R15 {
							if Bits.get_seg_of_u32_certain(raw_val, 0, 2) == 2 {
								return Err(UNPREDICTABLE)
							} else {
								c_raw = cpu_setReg(x.rd, c, rotate(x.rot, raw_val))
								cpu_setReg(R15, c_raw, U32.bitwise_and(cpu_getReg(R15, c_raw), 0xFFFFFFFC))
							}
						} else {
							cpu_setReg(x.rd, c, rotate(x.rot, raw_val))
						},
						x.wba,
						if (x.rd == R15) PCWritten else PCSequential,
						x.isThumb,
						1,
					),
				)
			}
			LoadMultiple(x) => {
				(core, pending_wba) =
					take_arm_block_writeback(c, x.wba, x.isThumb, x.kind == UserBank)
				pop_reg = U32.count_trailing_zero_bits(x.mask)
				new_mask = nuker(x.mask)
				gpr = gpr_from_idx(pop_reg)?
				if gpr == R15 {
					match x.kind {
						CurrentBank => {
							Ok(
								post_memory_op_arm_thumb_dispatcher(
									if x.isThumb {
										cpu_setReg(gpr, core, raw_val.bitwise_and(0xFFFFFFFE))
									} else {
										cpu_setReg(gpr, core, raw_val.bitwise_and(0xFFFFFFFC))
									},
									pending_wba,
									PCWritten,
									x.isThumb,
									x.remaining_cycles,
								),
							)
						}
						UserBank => Err(WTFisThis) # Impossible, LDM(2) cannot have PC
						ModeChanges(saved) => {
							if !cpsr_getT(saved.spsr) and Bits.get_ith_bit_u32_certain(raw_val, 1) {
								Err(UNPREDICTABLE)
							} else {
								restore_cpsr = { ..core, cpsr: saved.spsr }
								Ok(
									post_memory_op_arm_thumb_dispatcher(
										cpu_setReg(
											R15,
											restore_cpsr,
											if cpsr_getT(saved.spsr) {
												raw_val.bitwise_and(0xFFFFFFFE)
											} else {
												raw_val.bitwise_and(0xFFFFFFFC)
											},
										),
										NoWriteBack,
										PCWritten,
										x.isThumb,
										x.remaining_cycles,
									),
								)
							}
						}
					}
				} else {
					new_cpu = if x.kind == UserBank {
						{ ..core, regs: regs_set(gpr, User, core.regs, raw_val) }
					} else {
						cpu_setReg(gpr, core, raw_val)
					}
					if new_mask == 0 {
						# Note that bank RW conflicts due to the UB is NOT implemented yet
						# NBA really figured out everything huh.
						Ok(
							post_memory_op_arm_thumb_dispatcher(
								new_cpu,
								pending_wba,
								PCSequential,
								x.isThumb,
								x.remaining_cycles,
							),
						)
					} else {
						Ok(
							R({
								core: new_cpu,
								addr: x.next_addr.bitwise_and(0xFFFFFFFC),
								addr_low: x.next_addr.to_u8_wrap().bitwise_and(3),
								width: W32,
								continuation: LoadMultiple({
									..x,
									mask: new_mask,
									next_addr: x.next_addr.plus_wrap(4),
									wba: pending_wba,
								}),
								access_kind: Sequential,
							}),
						)
					}
				}
			}
			GetValfromMem(x) => {
				Ok(
					W({
						core: c,
						addr: x.addr,
						addr_low: match x.rot {
							RotRight(n) => n // 8
							Identity => 0
							_ => return Err(WTFisThis) # Shouldnt be here
						},
						width: x.width,
						val: x.rm_val,
						continuation: SetRegAndFinish({ rd: x.rd, val: rotate(x.rot, raw_val), isThumb: x.isThumb }),
						access_kind: NonSequential,
					}),
				)
			}
		}
	}

	resume_write : ARM7TDMI, WriteContinuation -> Try(Execution_state, [WTFisThis])
	resume_write = |c, wc| {
		nuker = |x| x.bitwise_and(x.minus_wrap(1))
		match wc {
			StoreAndFinish(x) =>
				Ok(post_memory_op_arm_thumb_dispatcher(c, x.wba, PCSequential, x.isThumb, 0))
			WriteMultiple(x) => {
				(core, pending_wba) =
					take_arm_block_writeback(c, x.wba, x.isThumb, x.kind == UserBank)
				new_mask = nuker(x.mask)
				if new_mask == 0 {
					Ok(post_memory_op_arm_thumb_dispatcher(core, pending_wba, PCSequential, x.isThumb, 0))
				} else {
					val = {
						next_gpr = gpr_from_idx(new_mask.count_trailing_zero_bits())?
						if next_gpr == R15 {
							pc_inc(core.regs.r15, 12)
						} else if x.kind == CurrentBank {
							# if rn is selected and not the first reg
							# write the wba.val into that mem block rather than initial value of rn
							match pending_wba {
								WriteBack(wb) if next_gpr == wb.rn => wb.val
								_ => cpu_getReg(next_gpr, core)
							}
						} else {
							regs_get(next_gpr, User, core.regs)
						}
					}
					Ok(
						W({
							core,
							addr: x.next_addr.bitwise_and(0xFFFFFFFC),
							addr_low: x.next_addr.to_u8_wrap().bitwise_and(3),
							width: W32,
							val,
							continuation: WriteMultiple({
								..x,
								mask: new_mask,
								next_addr: x.next_addr.plus_wrap(4),
								wba: pending_wba,
							}),
							access_kind: Sequential,
						}),
					)
				}
			}
			SetRegAndFinish(x) =>
				Ok(post_memory_op_arm_thumb_dispatcher(cpu_setReg(x.rd, c, x.val), NoWriteBack, PCSequential, x.isThumb, 1))
		}
	}

	is_thumb : ARM7TDMI -> Bool
	is_thumb = |c| cpsr_getT(c.cpsr)

	getPC : ARM7TDMI -> U32
	getPC = |c| c.regs.r15

	execute_arm_opcode : ARM7TDMI, U32 -> Try(Execution_state, _)
	execute_arm_opcode = |c, op| arm_instructions_execute(op, c)
	# {
	# 	match arm_instructions_execute(op, c) {
	# 		Ok(state) => Ok(state)
	# 		Err(e) => {
	# 			dbg (c.regs.r15, op, c.cpsr, err)
	# 			Err(e)
	# 		}
	# 	}
	# }

	execute_thumb_opcode : ARM7TDMI, U16 -> Try(Execution_state, _)
	execute_thumb_opcode = |c, op| thumb_instructions_execute(op, c)

	# A2.6.8, P62
	handle_irq : ARM7TDMI -> ARM7TDMI
	handle_irq = |c| {
		if (cpsr_getI(c.cpsr)) return c
		{
			..c,
			regs: { ..c.regs, r14_irq: c.regs.r15.plus_wrap(4), r15: 0x18 },
			spsr_irq: c.cpsr,
			cpsr: cpsr_setMode(IRQ, cpsr_setT(cpsr_setI(c.cpsr, True), False)),
		}
	}
}

PC_status : [PCSequential, PCWritten]

U32_carry : { val : U32, carry : Bool }

U32_carry_overflow : { val : U32, carry : Bool, overflow : Bool }

pc_inc : U32, U32 -> U32
pc_inc = |r15, val| U32.plus_wrap(r15, val)

rotate : Rotation, U32 -> U32
rotate = |r, val| {
	match r {
		Identity => val
		RotRight(i) => Bits.rotate_right_u32(val, i)
		SignedExtend8 => Bits.signed_extend_u32(val, 8)
		SignedExtend16 => Bits.signed_extend_u32(val, 16)
	}
}

arm_s_flag : U32 -> Bool
arm_s_flag = |i| Bits.get_ith_bit_u32_certain(i, 20)

gpr_from_low4 : U8 -> GPR
gpr_from_low4 = |i| {
	match i.bitwise_and(0xF) {
		0 => R0
		1 => R1
		2 => R2
		3 => R3
		4 => R4
		5 => R5
		6 => R6
		7 => R7
		8 => R8
		9 => R9
		10 => R10
		11 => R11
		12 => R12
		13 => R13
		14 => R14
		_ => R15
	}
}

gpr_from_idx : U8 -> Try(GPR, [WTFisThis])
gpr_from_idx = |i| if (i > 15) Err(WTFisThis) else Ok(gpr_from_low4(i))

get_gpr_0_3 : U32 -> GPR
get_gpr_0_3 = |i| gpr_from_low4(U32.to_u8_wrap(Bits.get_seg_of_u32_certain(i, 0, 4)))

get_gpr_8_11 : U32 -> GPR
get_gpr_8_11 = |i| gpr_from_low4(U32.to_u8_wrap(Bits.get_seg_of_u32_certain(i, 8, 4)))

get_gpr_12_15 : U32 -> GPR
get_gpr_12_15 = |i| gpr_from_low4(U32.to_u8_wrap(Bits.get_seg_of_u32_certain(i, 12, 4)))

get_gpr_16_19 : U32 -> GPR
get_gpr_16_19 = |i| gpr_from_low4(U32.to_u8_wrap(Bits.get_seg_of_u32_certain(i, 16, 4)))

arm_data_processing_get_rn_value : U32, ARM7TDMI -> U32
arm_data_processing_get_rn_value = |i, c| arm_data_processing_operand_reg_value(i, get_gpr_16_19(i), c)

# Man it's always the PC being different
arm_data_processing_operand_reg_value : U32, GPR, ARM7TDMI -> U32
arm_data_processing_operand_reg_value = |i, gpr, c| {
	match gpr {
		R15 => if Bits.get_ith_bit_u32_certain(i, 25) {
			pc_inc(c.regs.r15, 8)
		} else if Bits.get_ith_bit_u32_certain(i, 4) {
			pc_inc(c.regs.r15, 12)
		} else {
			pc_inc(c.regs.r15, 8)
		}
		_ => cpu_getReg(gpr, c)
	}
}

arm_data_processing_operands_register : U32, ARM7TDMI -> U32_carry
arm_data_processing_operands_register = |i, c| {
	rm = get_gpr_0_3(i)
	rm_val = arm_data_processing_operand_reg_value(i, rm, c)
	shift_type = arm_data_processing_get_shift_type(i)
	c_flag = cpsr_getC(c.cpsr)
	if Bits.get_ith_bit_u32_certain(i, 4) {
		x = arm_data_processing_get_rs(i)
		match x {
			R15 => data_processing_shift_by_register(shift_type, rm_val, pc_inc(c.regs.r15, 8), c_flag)
			_ => data_processing_shift_by_register(shift_type, rm_val, cpu_getReg(x, c), c_flag)
		}
	} else {
		shift_imm = arm_data_processing_get_shift_imm(i)
		data_processing_shift_by_immediate(shift_type, rm_val, shift_imm, c_flag)
	}
}

arm_data_processing_operands_immediate : U32, Bool -> U32_carry
arm_data_processing_operands_immediate = |i, c_flag| {
	rotate_imm = arm_data_processing_rotate_imm(i)
	tmp = Bits.rotate_right_u32(U8.to_u32(arm_data_processing_get_immed_8(i)), rotate_imm * 2)
	if rotate_imm == 0 {
		{ val: tmp, carry: c_flag }
	} else {
		{ val: tmp, carry: Bits.get_ith_bit_u32_certain(tmp, 31) }
	}
}

arm_data_processing_operand2 : U32, ARM7TDMI -> U32_carry
arm_data_processing_operand2 = |i, c| {
	c_flag = cpsr_getC(c.cpsr)
	if arm_data_processing_uses_immediate(i) {
		arm_data_processing_operands_immediate(i, c_flag)
	} else {
		arm_data_processing_operands_register(i, c)
	}
}

arm_data_processing_decode : U32 -> ALUOpCode
arm_data_processing_decode = |i| {
	# ctrl cv template: 0b0000000_1111_000000000000000000000
	# 0b0000000_????_000000000000000000000
	if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_0000_000000000000000000000) {
		AND
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_0001_000000000000000000000) {
		EOR
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_0010_000000000000000000000) {
		SUB
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_0011_000000000000000000000) {
		RSB
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_0100_000000000000000000000) {
		ADD
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_0101_000000000000000000000) {
		ADC
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_0110_000000000000000000000) {
		SBC
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_0111_000000000000000000000) {
		RSC
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_1000_000000000000000000000) {
		TST
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_1001_000000000000000000000) {
		TEQ
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_1010_000000000000000000000) {
		CMP
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_1011_000000000000000000000) {
		CMN
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_1100_000000000000000000000) {
		ORR
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_1101_000000000000000000000) {
		MOV
	} else if Bits.bits_match_32(i, 0b0000000_1111_000000000000000000000, 0b0000000_1110_000000000000000000000) {
		BIC
	} else {
		MVN
	}
}

arm_data_processing_shift_amount_uses_reg : U32 -> Bool
arm_data_processing_shift_amount_uses_reg = |i| Bits.get_ith_bit_u32_certain(i, 4)

data_processing_lsl_by_immediate : U32, U8, Bool -> U32_carry
data_processing_lsl_by_immediate = |rm_val, shift_imm, c_flag| {
	if shift_imm == 0 {
		{ val: rm_val, carry: c_flag }
	} else {
		{
			val: U32.shl_wrap(rm_val, shift_imm),
			carry: Bits.get_ith_bit_u32_certain(rm_val, 32 - shift_imm),
		}
	}
}

data_processing_lsl_by_register : U32, U32, Bool -> U32_carry
data_processing_lsl_by_register = |rm_val, rs_val, c_flag| {
	tmp = U32.to_u8_wrap(Bits.get_seg_of_u32_certain(rs_val, 0, 8))
	if tmp == 0 {
		{ val: rm_val, carry: c_flag }
	} else if tmp < 32 {
		{ val: U32.shl_wrap(rm_val, tmp), carry: Bits.get_ith_bit_u32_certain(rm_val, 32 - tmp) }
	} else if tmp == 32 {
		{ val: 0, carry: Bits.get_ith_bit_u32_certain(rm_val, 0) }
	} else {
		{ val: 0, carry: Bool.False }
	}
}

data_processing_shift_by_immediate : ShiftType, U32, U8, Bool -> U32_carry
data_processing_shift_by_immediate = |s, rm_val, shift_imm, c_flag| {
	match s {
		ASR => data_processing_asr_by_immediate(rm_val, shift_imm)
		LSR => data_processing_lsr_by_immediate(rm_val, shift_imm)
		LSL => data_processing_lsl_by_immediate(rm_val, shift_imm, c_flag)
		ROR => data_processing_ror_by_immediate(rm_val, shift_imm, c_flag)
	}
}

data_processing_shift_by_register : ShiftType, U32, U32, Bool -> U32_carry
data_processing_shift_by_register = |s, rm_val, rs_val, c_flag| {
	match s {
		ASR => data_processing_asr_by_register(rm_val, rs_val, c_flag)
		LSR => data_processing_lsr_by_register(rm_val, rs_val, c_flag)
		LSL => data_processing_lsl_by_register(rm_val, rs_val, c_flag)
		ROR => data_processing_ror_by_register(rm_val, rs_val, c_flag)
	}
}

data_processing_lsr_by_immediate : U32, U8 -> U32_carry
data_processing_lsr_by_immediate = |rm_val, shift_imm| {
	if shift_imm == 0 {
		{ val: 0, carry: Bits.get_ith_bit_u32_certain(rm_val, 31) }
	} else {
		{ val: U32.shr_wrap(rm_val, shift_imm), carry: Bits.get_ith_bit_u32_certain(rm_val, shift_imm - 1) }
	}
}

data_processing_lsr_by_register : U32, U32, Bool -> U32_carry
data_processing_lsr_by_register = |rm_val, rs_val, c_flag| {
	tmp = U32.to_u8_wrap(Bits.get_seg_of_u32_certain(rs_val, 0, 8))
	if tmp == 0 {
		{ val: rm_val, carry: c_flag }
	} else if tmp < 32 {
		{ val: U32.shr_wrap(rm_val, tmp), carry: Bits.get_ith_bit_u32_certain(rm_val, tmp - 1) }
	} else if tmp == 32 {
		{ val: 0, carry: Bits.get_ith_bit_u32_certain(rm_val, 31) }
	} else {
		{ val: 0, carry: Bool.False }
	}
}

data_processing_asr_by_immediate : U32, U8 -> U32_carry
data_processing_asr_by_immediate = |rm_val, shift_imm| {
	if shift_imm == 0 {
		tmp = Bits.get_ith_bit_u32_certain(rm_val, 31)
		if !tmp {
			{ val: 0, carry: Bool.False }
		} else {
			{ val: 0xFFFFFFFF, carry: Bool.True }
		}
	} else {
		{ val: Bits.arithmetic_shift_right(rm_val, shift_imm), carry: Bits.get_ith_bit_u32_certain(rm_val, shift_imm - 1) }
	}
}

data_processing_asr_by_register : U32, U32, Bool -> U32_carry
data_processing_asr_by_register = |rm_val, rs_val, c_flag| {
	tmp = U32.to_u8_wrap(Bits.get_seg_of_u32_certain(rs_val, 0, 8))
	if tmp == 0 {
		{ val: rm_val, carry: c_flag }
	} else if tmp < 32 {
		{ val: Bits.arithmetic_shift_right(rm_val, tmp), carry: Bits.get_ith_bit_u32_certain(rm_val, tmp - 1) }
	} else {
		if !Bits.get_ith_bit_u32_certain(rm_val, 31) {
			{ val: 0, carry: Bool.False }
		} else {
			{ val: 4294967295, carry: Bool.True }
		}
	}
}

data_processing_rrx : U32, Bool -> U32_carry
data_processing_rrx = |rm_val, c_flag| {
	{
		val: match c_flag {
			Bool.True => U32.bitwise_or(2147483648, U32.shr_wrap(rm_val, 1))
			_ => U32.shr_wrap(rm_val, 1)
		},
		carry: Bits.get_ith_bit_u32_certain(rm_val, 0),
	}
}

data_processing_ror_by_immediate : U32, U8, Bool -> U32_carry
data_processing_ror_by_immediate = |rm_val, shift_imm, c_flag| {
	if shift_imm == 0 {
		data_processing_rrx(rm_val, c_flag)
	} else {
		{ val: Bits.rotate_right_u32(rm_val, shift_imm), carry: Bits.get_ith_bit_u32_certain(rm_val, shift_imm - 1) }
	}
}

data_processing_ror_by_register : U32, U32, Bool -> U32_carry
data_processing_ror_by_register = |rm_val, rs_val, c_flag| {
	if U32.to_u8_wrap(Bits.get_seg_of_u32_certain(rs_val, 0, 8)) == 0 {
		{ val: rm_val, carry: c_flag }
	} else {
		tmp = U32.to_u8_wrap(Bits.get_seg_of_u32_certain(rs_val, 0, 5))
		if tmp == 0 {
			{ val: rm_val, carry: Bits.get_ith_bit_u32_certain(rm_val, 31) }
		} else {
			{
				val: Bits.rotate_right_u32(rm_val, tmp),
				carry: Bits.get_ith_bit_u32_certain(rm_val, tmp - 1),
			}
		}
	}
}

arm_data_processing_get_shift_imm : U32 -> U8
arm_data_processing_get_shift_imm = |i| Bits.get_seg_of_u32_certain(i, 7, 5).to_u8_wrap()

arm_data_processing_get_rs = get_gpr_8_11

arm_instructions_decode : U32 -> Try(ArmInstructions, [WTFisThis, UNPREDICTABLE])
arm_instructions_decode = |i| {
	if Bits.bits_match_32(i, 0b111_11011_00000000000000000000, 0b001_10000_00000000000000000000) {
		Ok(UndefinedInstruction)
	} else if Bits.bits_match_32(i, 0b111_11111_000000000000_1111_0000, 0b011_11111_000000000000_1111_0000) {
		Ok(ArchitecturallyUndefined)
	} else if Bits.bits_match_32(i, 0b1111_000000000000000000000000, 0b1111_000000000000000000000000) {
		Ok(SoftwareInterrupt)
	} else if Bits.bits_match_32(i, 0b0000_1111_1100_0000_0000_0000_1111_0000, 144) {
		Ok(Multiply)
	} else if Bits.bits_match_32(i, 0b0000_1111_1000_0000_0000_0000_1111_0000, 8388752) {
		Ok(MultiplyLong)
	} else if Bits.bits_match_32(i, 0b0000_1111_1011_0000_0000_1111_1111_0000, 16777360) {
		Ok(SingleDataSwap)
	} else if Bits.bits_match_32(i, 0b0000_1111_1111_1111_1111_1111_1111_0000, 0b1001011111111111100010000) {
		Ok(BranchAndExchange)
	} else if Bits.bits_match_32(i, 0b0000_1110_0100_0000_0000_0000_1001_0000, 0b1001_0000)
		and (Bits.get_ith_bit_u32_certain(i, 6) or Bits.get_ith_bit_u32_certain(i, 5)) {
		if Bits.get_seg_of_u32_certain(i, 8, 4) == 0 {
			Ok(HalfwordDataTransferRegOffset)
		} else {
			match arm_halfword_data_transfer_decode(i) {
				UndefinedInstruction => Ok(UndefinedInstruction)
				_ => Err(UNPREDICTABLE)
			}
		}
	} else if Bits.bits_match_32(i, 0b0000_1110_0100_0000_0000_0000_1001_0000, 0b0100_0000_0000_0000_1001_0000)
		and (Bits.get_ith_bit_u32_certain(i, 6) or Bits.get_ith_bit_u32_certain(i, 5)) {
		Ok(HalfwordDataTransferImmediateOffset)
	} else if Bits.bits_match_32(i, 234881024, 134217728) {
		Ok(BlockDataTransfer)
	} else if Bits.bits_match_32(i, 0b1110_000000000000000000000000, 0b1010_000000000000000000000000) {
		Ok(Branch)
	} else if Bits.bits_match_32(i, 0b1110_000000000000000000000000, 0b1100_000000000000000000000000) {
		Ok(CoprocessorDataTransfer)
	} else if Bits.bits_match_32(i, 0b1111_00000000000000000001_0000, 0b1110_000000000000000000000000) {
		Ok(CoprocessorDataOperation)
	} else if Bits.bits_match_32(i, 0b1111_00000000000000000001_0000, 0b1110_00000000000000000001_0000) {
		Ok(CoprocessorRegisterTransfer)
	} else if Bits.bits_match_32(i, 0b111_00000000000000000000_1_0000, 0b011_00000000000000000000_1_0000) {
		Ok(UndefinedInstruction) # 4.17 Undefined Instruction, arm-instructionset.pdf
	} else if Bits.bits_match_32(i, 0b1100_00000000000000000000_0000, 0b0100_00000000000000000000_0000) {
		Ok(SingleDataTransfer)
	} else if !Bits.get_ith_bit_u32_certain(i, 25)
		and Bits.get_ith_bit_u32_certain(i, 4)
		and Bits.get_ith_bit_u32_certain(i, 7) {
		Err(WTFisThis) # A5-3 DDI01001
	} else if Bits.bits_match_32(i, 0b1100_00000000000000000000_0000, 0) {
		Ok(DataProcessingPSRTransfer)
	} else {
		Err(WTFisThis)
	}
}

arm_instructions_finalize : Execution_outcome -> ARM7TDMI
arm_instructions_finalize = |content| {
	match content.pc_status {
		PCSequential => {
			..content.core,
			regs: {
				..content.core.regs,
				r15: pc_inc(content.core.regs.r15, 4),
			},
		}
		_ => content.core
	}
}

arm_instructions_settle : Execution_outcome -> Execution_state
arm_instructions_settle = |outcome| Complete({ ..outcome, core: arm_instructions_finalize(outcome) })

arm_instructions_execute : U32, ARM7TDMI -> Try(Execution_state, _)
arm_instructions_execute = |op, c| {
	cond = arm_opcode_parse_cond(op)
	if condition_pass(cond, c.cpsr) {
		action = arm_instructions_decode(op)?
		match action {
			DataProcessingPSRTransfer => match arm_data_processing_kind(op) {
				DataProcessing => Ok(arm_instructions_settle(arm_data_processing_execute(op, c)?))
				PSRTransfer => Ok(
					arm_instructions_settle({
						core: arm_psr_transfer_execute(op, c)?,
						pc_status: PCSequential,
						remaining_cycles: 0,
					}),
				)
			}
			BranchAndExchange => Ok(
				arm_instructions_settle({
					core: arm_branch_exchange_execute(op, c)?,
					pc_status: PCWritten,
					remaining_cycles: 0,
				}),
			)
			Branch => Ok(
				arm_instructions_settle({
					core: arm_branch_execute(op, c),
					pc_status: PCWritten,
					remaining_cycles: 0,
				}),
			)
			Multiply => Ok(
				arm_instructions_settle({
					core: arm_multiply_execute(op, c),
					pc_status: if (get_gpr_16_19(op) == R15) PCWritten else PCSequential,
					remaining_cycles: multiply_cycles(op, c, False),
				}),
			)
			MultiplyLong => Ok(
				arm_instructions_settle({
					core: arm_multiply_long_execute(op, c),
					pc_status: if (get_gpr_16_19(op) == R15 or get_gpr_12_15(op) == R15) PCWritten else PCSequential,
					remaining_cycles: multiply_cycles(op, c, True),
				}),
			)
			SoftwareInterrupt => Ok(
				arm_instructions_settle({
					core: arm_software_interrupt_execute(c),
					pc_status: PCWritten,
					remaining_cycles: 0,
				}),
			)
			SingleDataTransfer => arm_single_data_transfer_execute(op, c)
			HalfwordDataTransferImmediateOffset | HalfwordDataTransferRegOffset => arm_halfword_data_transfer_execute(op, c)
			UndefinedInstruction | ArchitecturallyUndefined | CoprocessorDataOperation | CoprocessorDataTransfer | CoprocessorRegisterTransfer => Ok(
				arm_instructions_settle({
					core: arm_undefined_instruction_execute(c),
					pc_status: PCWritten,
					remaining_cycles: 0,
				}),
			)
			BlockDataTransfer => arm_block_data_transfer_execute(op, c)
			SingleDataSwap => arm_single_data_swap_execute(op, c)
		}
	} else {
		Ok(arm_instructions_settle({ core: c, pc_status: PCSequential, remaining_cycles: 0 }))
	}
}

data_processing_writes_rd : ALUOpCode -> Bool
data_processing_writes_rd = |op| {
	match op {
		TST | TEQ | CMP | CMN => False
		_ => True
	}
}

data_processing_alu : ALUOpCode, U32, U32_carry, Bool, Bool -> U32_carry_overflow
data_processing_alu = |alu_op, op1, op2, c_flag, v_flag| {
	match alu_op {
		AND | TST => { val: U32.bitwise_and(op1, op2.val), carry: op2.carry, overflow: v_flag }
		EOR | TEQ => { val: U32.bitwise_xor(op1, op2.val), carry: op2.carry, overflow: v_flag }
		ORR => { val: U32.bitwise_or(op1, op2.val), carry: op2.carry, overflow: v_flag }
		MOV => { val: op2.val, carry: op2.carry, overflow: v_flag }
		BIC => { val: U32.bitwise_and(op1, U32.bitwise_not(op2.val)), carry: op2.carry, overflow: v_flag }
		MVN => { val: U32.bitwise_not(op2.val), carry: op2.carry, overflow: v_flag }
		SUB | CMP => Bits.add_with_carry(op1, U32.bitwise_not(op2.val), Bool.True)
		RSB => Bits.add_with_carry(op2.val, U32.bitwise_not(op1), Bool.True)
		ADD | CMN => Bits.add_with_carry(op1, op2.val, Bool.False)
		ADC => Bits.add_with_carry(op1, op2.val, c_flag)
		SBC => Bits.add_with_carry(op1, U32.bitwise_not(op2.val), c_flag)
		RSC => Bits.add_with_carry(op2.val, U32.bitwise_not(op1), c_flag)
	}
}

arm_data_processing_kind : U32 -> ArmDataProcessingKind
arm_data_processing_kind = |i| {
	if Bits.bits_match_32(i, 0b11001_00000_00000_00000_00000, 0b10000_00000_00000_00000_00000) {
		PSRTransfer
	} else {
		DataProcessing
	}
}

arm_data_processing_calculate : U32, ARM7TDMI, ALUOpCode -> U32_carry_overflow
arm_data_processing_calculate = |instruction, c, alu_opc| {
	rn_val = arm_data_processing_get_rn_value(instruction, c)
	c_flag = cpsr_getC(c.cpsr)
	v_flag = cpsr_getV(c.cpsr)
	op2 = arm_data_processing_operand2(instruction, c)
	data_processing_alu(alu_opc, rn_val, op2, c_flag, v_flag)
}

arm_data_processing_execute : U32, ARM7TDMI -> Try(Execution_outcome, [InvalidMode, NoSPSR])
arm_data_processing_execute = |op, c| {
	alu_op = arm_data_processing_decode(op)
	res = arm_data_processing_calculate(op, c, alu_op)
	shift_cycles = if (!Bits.get_ith_bit_u32_certain(op, 25)
		and Bits.get_ith_bit_u32_certain(op, 4)) 1 else 0
	rd = get_gpr_12_15(op)
	s_flag = arm_s_flag(op)
	if data_processing_writes_rd(alu_op) {
		match rd {
			R15 => if s_flag {
				# Rd=PC + S=1 => CPSR loads from SPSR
				# PC must be aligned then, ARM clears 2 LSBs; Thumb clears 1 LSB.
				Ok({
					core: {
						..{
							if cpsr_getT(cpu_getSPSR(c)?) {
								cpu_setReg(rd, c, res.val.bitwise_and(0xFFFFFFFE))
							} else {
								cpu_setReg(rd, c, res.val.bitwise_and(0xFFFFFFFC))
							}
						},
						cpsr: cpu_getSPSR(c)?,
					},
					pc_status: PCWritten,
					remaining_cycles: shift_cycles,
				})
			} else {
				Ok({
					core: cpu_setReg(rd, c, res.val.bitwise_and(0xFFFFFFFC)),
					pc_status: PCWritten,
					remaining_cycles: shift_cycles,
				})
			}
			_ => if s_flag {
				Ok({
					core: { ..cpu_setReg(rd, c, res.val), cpsr: cpsr_setNZCV(c.cpsr, res) },
					pc_status: PCSequential,
					remaining_cycles: shift_cycles,
				})
			} else {
				Ok({
					core: cpu_setReg(rd, c, res.val),
					pc_status: PCSequential,
					remaining_cycles: shift_cycles,
				})
			}
		}
	} else {
		normal_cpsr = cpsr_setNZCV(c.cpsr, res)
		# Well, in ARM test ROM we can have opcode violating SBZ by letting them be 1111
		# So in that case s_flag = 1, and 'rd' will be R15.
		# In that case we copy SPSR(if there is one) to CPSR
		# Looks like a hardware quirk to me
		next_cpsr = if s_flag and rd == R15 {
			match cpu_getSPSR(c) {
				Ok(spsr) => spsr
				Err(NoSPSR) => normal_cpsr
				Err(err) => return Err(err)
			}
		} else {
			normal_cpsr
		}
		Ok({
			core: { ..c, cpsr: next_cpsr },
			pc_status: PCSequential,
			remaining_cycles: shift_cycles,
		})
	}
}

arm_data_processing_uses_immediate : U32 -> Bool
arm_data_processing_uses_immediate = |i| Bits.get_ith_bit_u32_certain(i, 25)

arm_data_processing_rotate_imm : U32 -> U8
arm_data_processing_rotate_imm = |i| U32.to_u8_wrap(Bits.get_seg_of_u32_certain(i, 8, 4))

arm_data_processing_get_immed_8 : U32 -> U8
arm_data_processing_get_immed_8 = |i| U32.to_u8_wrap(Bits.get_seg_of_u32_certain(i, 0, 8))

arm_data_processing_get_shift_type : U32 -> ShiftType
arm_data_processing_get_shift_type = |i| {
	if Bits.bits_match_32(i, 0b1100000, 0) {
		LSL
	} else if Bits.bits_match_32(i, 0b1100000, 0b0100000) {
		LSR
	} else if Bits.bits_match_32(i, 0b1100000, 0b1000000) {
		ASR
	} else {
		ROR
	}
}

arm_psr_transfer_decode : U32 -> Try(
	ArmPSRTransferOpCode,
	[
		UnknownPSRType,
		PSR_malformed_MSR_immediate,
		PSR_malformed_MSR_register,
		PSR_malformed_MRS,
	],
)
arm_psr_transfer_decode = |op| {
	if Bits.bits_match_32(op, 0b0000_1111_1011_000000000000_1111_0000, 0b0000_0001_0000_000000000000_0000_0000) {
		if Bits.get_seg_of_u32_certain(op, 16, 4) != 0xF or Bits.get_seg_of_u32_certain(op, 0, 12) != 0 {
			Err(PSR_malformed_MRS)
		} else {
			Ok(MRS)
		}
	} else if Bits.bits_match_32(op, 0b11111_0_11_00000000000000000000, 0b00110_0_10_00000000000000000000) {
		if Bits.get_seg_of_u32_certain(op, 12, 4) != 0xF {
			Err(PSR_malformed_MSR_immediate)
		} else {
			Ok(MSR) # transfer immediate
		}
	} else if Bits.bits_match_32(op, 0b11111_0_11_0000_0000_0000_1111_0000, 0b00010_0_10_0000_0000_0000_0000_0000) {
		if Bits.get_seg_of_u32_certain(op, 12, 4) != 0xF or Bits.get_seg_of_u32_certain(op, 8, 4) != 0 {
			Err(PSR_malformed_MSR_register)
		} else {
			Ok(MSR) # transfer register contents to PSR
		}
	} else {
		Err(UnknownPSRType)
	}
}

arm_psr_transfer_uses_spsr : U32 -> Bool
arm_psr_transfer_uses_spsr = |op| Bits.get_ith_bit_u32_certain(op, 22)

arm_psr_transfer_uses_immediate : U32 -> Bool
arm_psr_transfer_uses_immediate = |op| Bits.get_ith_bit_u32_certain(op, 25)

arm_psr_transfer_mrs_get_rd : U32 -> Try(GPR, [UB_PSR_PC_as_dest])
arm_psr_transfer_mrs_get_rd = |op| {
	match get_gpr_12_15(op) {
		R15 => Err(UB_PSR_PC_as_dest)
		x => Ok(x)
	}
}

arm_psr_transfer_mrs_value : U32, ARM7TDMI -> Try(U32, [InvalidMode, NoSPSR])
arm_psr_transfer_mrs_value = |op, c| if (arm_psr_transfer_uses_spsr(op)) cpu_getSPSR(c) else Ok(c.cpsr)

arm_psr_transfer_mrs_execute : U32,
ARM7TDMI -> Try(
	ARM7TDMI,
	[InvalidMode, NoSPSR, UB_PSR_PC_as_dest],
)
arm_psr_transfer_mrs_execute = |op, c| {
	rd = arm_psr_transfer_mrs_get_rd(op)?
	val = arm_psr_transfer_mrs_value(op, c)?
	Ok(cpu_setReg(rd, c, val))
}

arm_psr_transfer_msr_operand : U32, ARM7TDMI -> Try(U32, [UB_PSR_PC_as_source])
arm_psr_transfer_msr_operand = |op, c| {
	if arm_psr_transfer_uses_immediate(op) {
		# Does not care about c_flag
		Ok(arm_data_processing_operands_immediate(op, Bool.False).val)
	} else {
		match get_gpr_0_3(op) {
			R15 => Err(UB_PSR_PC_as_source)
			x => Ok(cpu_getReg(x, c))
		}
	}
}

arm_psr_transfer_field_mask : U32 -> U8
arm_psr_transfer_field_mask = |op| {
	U32.to_u8_wrap(Bits.get_seg_of_u32_certain(op, 16, 4))
}

arm_psr_transfer_msr_byte_mask : U8 -> U32
arm_psr_transfer_msr_byte_mask = |mask| {
	one_to_FF = |res, m, k| if m == 0 {
		res
	} else {
		one_to_FF(res + U32.shl_wrap(255, k) * U8.to_u32(U8.mod_by(m, 2)), m // 2, k + 8)
	}
	one_to_FF(0, mask, 0)
}

arm_psr_transfer_msr_execute : U32,
ARM7TDMI -> Try(
	ARM7TDMI,
	[
		InvalidMode,
		NoSPSR,
		UB_PSR_PC_as_source,
		UB_PSR_reserved_bits,
		UB_PSR_non_ARM_state,
	],
)
arm_psr_transfer_msr_execute = |op, c| {
	operand = arm_psr_transfer_msr_operand(op, c)?
	if U32.bitwise_and(operand, 0x0FFFFF00) != 0 {
		Err(UB_PSR_reserved_bits)
	} else {
		# Turns out DDI01001 is wrong
		# Privileged MSR must not set CPSR.T; SPSR.T is writable.
		byte_mask = arm_psr_transfer_msr_byte_mask(arm_psr_transfer_field_mask(op))
		if arm_psr_transfer_uses_spsr(op) {
			old_spsr = cpu_getSPSR(c)?
			final_mask = U32.bitwise_and(byte_mask, 0xF00000FF)
			cpu_setSPSR(
				c,
				U32.bitwise_or(
					U32.bitwise_and(old_spsr, U32.bitwise_not(final_mask)),
					U32.bitwise_and(operand, final_mask),
				),
			)
		} else {
			mode = cpsr_getMode(c.cpsr)?
			if mode != User {
				if cpsr_getT(operand) {
					Err(UB_PSR_non_ARM_state)
				} else {
					# Note: DDI 0100I A2-14: reserved CPSR M[4:0] values are UNPREDICTABLE.
					# Valid ROMs avoid them; malformed writes can make later cpsr_getMode calls fail.
					mask = U32.bitwise_and(byte_mask, 0xF00000DF)
					old_cpsr = c.cpsr
					Ok({
						..c,
						cpsr: U32.bitwise_or(U32.bitwise_and(old_cpsr, U32.bitwise_not(mask)), U32.bitwise_and(operand, mask)),
					})
				}
			} else {
				mask = U32.bitwise_and(byte_mask, 0xF0000000)
				old_cpsr = c.cpsr
				Ok({
					..c,
					cpsr: U32.bitwise_or(U32.bitwise_and(old_cpsr, U32.bitwise_not(mask)), U32.bitwise_and(operand, mask)),
				})
			}
		}
	}
}

arm_psr_transfer_execute : U32,
ARM7TDMI -> Try(
	ARM7TDMI,
	[
		InvalidMode,
		NoSPSR,
		UB_PSR_PC_as_dest,
		UB_PSR_PC_as_source,
		UB_PSR_reserved_bits,
		UB_PSR_non_ARM_state,
		UnknownPSRType,
		PSR_malformed_MSR_immediate,
		PSR_malformed_MSR_register,
		PSR_malformed_MRS,
	],
)
arm_psr_transfer_execute = |op, c| {
	match arm_psr_transfer_decode(op)? {
		MSR => arm_psr_transfer_msr_execute(op, c)
		MRS => arm_psr_transfer_mrs_execute(op, c)
	}
}

arm_multiply_decode : U32 -> ArmMultiplyOpCode
arm_multiply_decode = |op| if (Bits.get_ith_bit_u32_certain(op, 21)) MLA else MUL

# Do not confuse with multiply Long
arm_multiply_execute : U32, ARM7TDMI -> ARM7TDMI
arm_multiply_execute = |op, c| {
	rm = get_gpr_0_3(op)
	rs = get_gpr_8_11(op)
	rd = get_gpr_16_19(op)
	pc_plus_12 = pc_inc(c.regs.r15, 12)
	rm_val = if (rm != R15) cpu_getReg(rm, c) else pc_plus_12
	rs_val = if (rs != R15) cpu_getReg(rs, c) else pc_plus_12
	# Note, rd == rm was banned in ISA but again on real hardware it is ok.
	# Also, NBA seems to recompute c flag despite technically ROM should not
	# use c flag result after mul according to the manual? Gonna slack off for now.
	# Update to the comment above, well no it is not worth it.
	res = if arm_multiply_decode(op) == MLA {
		rn = get_gpr_12_15(op)
		rn_val = if (rn != R15) cpu_getReg(rn, c) else pc_plus_12
		U32.plus_wrap(U32.times_wrap(rm_val, rs_val), rn_val)
	} else {
		U32.times_wrap(rm_val, rs_val)
	}
	regs_val_set_core = cpu_setReg(rd, c, if (rd == R15) res.bitwise_and(0xFFFFFFFC) else res)

	if (!arm_s_flag(op)) return regs_val_set_core
	{
		..regs_val_set_core,
		cpsr: cpsr_setZ(cpsr_setN(c.cpsr, Bits.get_ith_bit_u32_certain(res, 31)), res == 0),
	}
}

arm_multiplyLong_decode : U32 -> ArmMultiplyLongOpCode
arm_multiplyLong_decode = |op| {
	match Bits.get_seg_of_u32_certain(op, 21, 2) {
		0b00 => UMULL
		0b01 => UMLAL
		0b10 => SMULL
		_ => SMLAL
	}
}

arm_multiply_long_execute : U32, ARM7TDMI -> ARM7TDMI
arm_multiply_long_execute = |op, c| {
	# ISA clearly said c flag should not be relied in mul long
	# Checked how NBA handle C flag, not worth it to put the multiplier tracker in
	rm = get_gpr_0_3(op)
	rs = get_gpr_8_11(op)
	rdhi = get_gpr_16_19(op)
	rdlo = get_gpr_12_15(op)

	pc_plus_12 = pc_inc(c.regs.r15, 12)
	rm_val = if (rm != R15) cpu_getReg(rm, c) else pc_plus_12
	rs_val = if (rs != R15) cpu_getReg(rs, c) else pc_plus_12
	rdhi_val = if (rdhi != R15) cpu_getReg(rdhi, c) else pc_plus_12
	rdlo_val = if (rdlo != R15) cpu_getReg(rdlo, c) else pc_plus_12
	m = arm_multiplyLong_decode(op)
	res = if m == UMLAL {
		U64.plus_wrap(
			U64.times(U32.to_u64(rm_val), U32.to_u64(rs_val)),
			U64.bitwise_or(
				U64.shl_wrap(U32.to_u64(rdhi_val), 32),
				U32.to_u64(rdlo_val),
			),
		)
	} else if m == SMLAL {
		I64.to_u64_wrap(
			I64.plus_wrap(
				I64.times(I32.to_i64(U32.to_i32_wrap(rm_val)), I32.to_i64(U32.to_i32_wrap(rs_val))),
				I64.bitwise_or(
					I64.shl_wrap(U32.to_i64(rdhi_val), 32),
					U32.to_i64(rdlo_val),
				),
			),
		)
	} else if m == UMULL {
		U64.times(U32.to_u64(rm_val), U32.to_u64(rs_val))
	} else {
		I64.to_u64_wrap(I64.times(I32.to_i64(U32.to_i32_wrap(rm_val)), I32.to_i64(U32.to_i32_wrap(rs_val))))
	}
	hi = U64.to_u32_wrap(U64.shr_wrap(res, 32))
	lo = U64.to_u32_wrap(res)
	regs_val_set_core =
		cpu_setReg(
			rdhi, # lo first then hi s.t. when rdhi == rdlo -> Hi val is kept
			cpu_setReg(rdlo, c, if (rdlo == R15) lo.bitwise_and(0xFFFFFFFC) else lo),
			if (rdhi == R15) hi.bitwise_and(0xFFFFFFFC) else hi,
		)

	if (!arm_s_flag(op)) return regs_val_set_core
	{
		..regs_val_set_core,
		cpsr: cpsr_setZ(cpsr_setN(c.cpsr, Bits.get_ith_bit_u32_certain(hi, 31)), (hi == 0) and (lo == 0)),
	}
}

arm_branch_execute : U32, ARM7TDMI -> ARM7TDMI
arm_branch_execute = |op, c| {
	old_PC = cpu_getReg(R15, c)
	signed_immed_24 = Bits.get_seg_of_u32_certain(op, 0, 24)
	pc = U32.plus_wrap(
		old_PC,
		U32.plus_wrap(
			8,
			if Bits.get_ith_bit_u32_certain(signed_immed_24, 23) {
				U32.times_wrap(U32.bitwise_or(signed_immed_24, 0b111111_000000000000000000000000), 4)
			} else {
				U32.times_wrap(signed_immed_24, 4)
			},
		),
	)
	if Bits.get_ith_bit_u32_certain(op, 24) {
		cpu_setReg(R15, cpu_setReg(R14, c, pc_inc(old_PC, 4)), pc)
	} else {
		cpu_setReg(R15, c, pc)
	}
}

arm_branch_exchange_execute : U32, ARM7TDMI -> Try(ARM7TDMI, [Branch_Exchange_malformed])
arm_branch_exchange_execute = |op, c| {
	rm = get_gpr_0_3(op)
	rm_val = if rm != R15 {
		cpu_getReg(rm, c)
	} else {
		# Here we go again
		pc_inc(cpu_getReg(rm, c), 8)
	}
	if (Bits.get_seg_of_u32_certain(rm_val, 0, 2) == 2) return Err(Branch_Exchange_malformed)
	Ok({
		..cpu_setReg(R15, c, U32.bitwise_and(rm_val, 0xFFFFFFFE)),
		cpsr: cpsr_setT(c.cpsr, Bits.get_ith_bit_u32_certain(rm_val, 0)),
	})
}

arm_single_data_transfer_execute : U32, ARM7TDMI -> Try(Execution_state, [UNPREDICTABLE])
arm_single_data_transfer_execute = |op, c| {
	sdt_offset : [Imm12(U32), Reg(GPR)] -> U32
	sdt_offset = |given| {
		match given {
			Imm12(x) => x
			Reg(rm) => {
				pre_shift = if (rm == R15) pc_inc(c.regs.r15, 8) else cpu_getReg(rm, c)
				shift_imm = Bits.get_seg_of_u32_certain(op, 7, 5).to_u8_wrap()
				data_processing_shift_by_immediate(
					arm_data_processing_get_shift_type(op),
					pre_shift,
					shift_imm,
					cpsr_getC(c.cpsr),
				).val
			}
		}
	}
	i_bit = Bits.get_ith_bit_u32_certain(op, 25)
	p_bit = Bits.get_ith_bit_u32_certain(op, 24)
	u_bit = Bits.get_ith_bit_u32_certain(op, 23)
	w_bit = Bits.get_ith_bit_u32_certain(op, 21)
	rd = get_gpr_12_15(op)
	rn = get_gpr_16_19(op)
	offset_src = if i_bit {
		Reg(get_gpr_0_3(op))
	} else {
		Imm12(Bits.get_seg_of_u32_certain(op, 0, 12))
	}
	match arm_single_data_transfer_decode(op) {
		LDR => {
			base = if rn == R15 {
				pc_inc(c.regs.r15, 8)
			} else {
				cpu_getReg(rn, c)
			}
			offset = sdt_offset(offset_src)
			adjusted = if u_bit {
				U32.plus_wrap(base, offset)
			} else {
				U32.minus_wrap(base, offset)
			}
			raw_addr = if (p_bit) adjusted else base
			addr_low = raw_addr.to_u8_wrap().bitwise_and(0b11)
			if (rd == R15 and addr_low != 0) return Err(UNPREDICTABLE)
			addr = raw_addr.bitwise_and(0xFFFFFFFC)
			Ok(
				R({
					core: c,
					addr: addr,
					addr_low,
					width: W32,
					continuation: SetRegAndFinish({
						rd: rd,
						rot: RotRight(addr_low.times_wrap(8)),
						wba: if !(w_bit or !(p_bit)) {
							NoWriteBack
						} else if rn == R15 {
							return Err(UNPREDICTABLE)
						} else if rd == rn {
							NoWriteBack
						} else {
							WriteBack({ rn: rn, val: adjusted })
						},
						isThumb: False,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		STR => {
			rd_val = if (rd == R15) pc_inc(c.regs.r15, 12) else cpu_getReg(rd, c)
			base = if (rn == R15) pc_inc(c.regs.r15, 8) else cpu_getReg(rn, c)
			offset = sdt_offset(offset_src)
			adjusted = if (u_bit) U32.plus_wrap(base, offset) else U32.minus_wrap(base, offset)
			raw_addr = if (p_bit) adjusted else base
			addr = raw_addr.bitwise_and(0xFFFFFFFC)
			Ok(
				W({
					core: c,
					addr: addr,
					addr_low: raw_addr.to_u8_wrap().bitwise_and(3),
					width: W32,
					val: rd_val,
					continuation: StoreAndFinish({
						wba: if w_bit or !(p_bit) {
							if (rn == R15) return Err(UNPREDICTABLE)
							WriteBack({ rn: rn, val: adjusted })
						} else {
							NoWriteBack
						},
						isThumb: False,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		STRB => {
			rd_val = if (rd == R15) return Err(UNPREDICTABLE) else cpu_getReg(rd, c)
			base = if (rn == R15) pc_inc(c.regs.r15, 8) else cpu_getReg(rn, c)
			offset = sdt_offset(offset_src)
			adjusted = if u_bit {
				U32.plus_wrap(base, offset)
			} else {
				U32.minus_wrap(base, offset)
			}
			addr = if (p_bit) adjusted else base
			Ok(
				W({
					core: c,
					addr: addr,
					addr_low: 0,
					width: W8,
					val: rd_val,
					continuation: StoreAndFinish({
						wba: if w_bit or !(p_bit) {
							if rn == R15 {
								return Err(UNPREDICTABLE)
							} else {
								WriteBack({ rn: rn, val: adjusted })
							}
						} else {
							NoWriteBack
						},
						isThumb: False,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		LDRB => {
			if rd == R15 {
				Err(UNPREDICTABLE)
			} else {
				base = if rn == R15 {
					pc_inc(c.regs.r15, 8)
				} else {
					cpu_getReg(rn, c)
				}
				offset = sdt_offset(offset_src)
				adjusted = if u_bit {
					U32.plus_wrap(base, offset)
				} else {
					U32.minus_wrap(base, offset)
				}
				addr = if (p_bit) adjusted else base
				Ok(
					R({
						core: c,
						addr: addr,
						addr_low: 0,
						width: W8,
						continuation: SetRegAndFinish({
							rd: rd,
							rot: Identity,
							wba: if !(w_bit or !(p_bit)) {
								NoWriteBack
							} else if rn == R15 {
								return Err(UNPREDICTABLE)
							} else if rd == rn {
								NoWriteBack
							} else {
								WriteBack({ rn: rn, val: adjusted })
							},
							isThumb: False,
						}),
						access_kind: NonSequential,
					}),
				)
			}
		}
		LDRT => {
			if rd == R15 or rn == R15 {
				Err(UNPREDICTABLE)
			} else {
				base = cpu_getReg(rn, c)
				offset = sdt_offset(offset_src)
				adjusted = if u_bit {
					U32.plus_wrap(base, offset)
				} else {
					U32.minus_wrap(base, offset)
				}
				addr = base.bitwise_and(0xFFFFFFFC)
				Ok(
					R({
						core: c,
						addr: addr,
						addr_low: base.to_u8_wrap().bitwise_and(3),
						width: W32,
						continuation: SetRegAndFinish({
							rd: rd,
							rot: RotRight(
								U8.times_wrap(
									8,
									Bits.get_seg_of_u32_certain(base, 0, 2).to_u8_wrap(),
								),
							),
							wba: if (rn == rd) NoWriteBack else WriteBack({ rn: rn, val: adjusted }),
							isThumb: False,
						}),
						access_kind: NonSequential,
					}),
				)
			}
		}
		LDRBT => {
			if rd == R15 or rn == R15 {
				Err(UNPREDICTABLE)
			} else {
				base = cpu_getReg(rn, c)
				offset = sdt_offset(offset_src)
				adjusted = if u_bit {
					U32.plus_wrap(base, offset)
				} else {
					U32.minus_wrap(base, offset)
				}
				addr = base
				Ok(
					R({
						core: c,
						addr: addr,
						addr_low: 0,
						width: W8,
						continuation: SetRegAndFinish({
							rd: rd,
							rot: Identity,
							wba: if (rd == rn) NoWriteBack else WriteBack({ rn: rn, val: adjusted }),
							isThumb: False,
						}),
						access_kind: NonSequential,
					}),
				)
			}
		}
		STRT => {
			rd_val = if rd == R15 {
				pc_inc(c.regs.r15, 12)
			} else {
				cpu_getReg(rd, c)
			}
			base = if rn == R15 {
				return Err(UNPREDICTABLE)
			} else {
				cpu_getReg(rn, c)
			}
			offset = sdt_offset(offset_src)
			adjusted = if u_bit {
				U32.plus_wrap(base, offset)
			} else {
				U32.minus_wrap(base, offset)
			}
			Ok(
				W({
					core: c,
					addr: base.bitwise_and(0xFFFFFFFC),
					addr_low: base.to_u8_wrap().bitwise_and(3),
					width: W32,
					val: rd_val,
					continuation: StoreAndFinish({ wba: WriteBack({ rn: rn, val: adjusted }), isThumb: False }),
					access_kind: NonSequential,
				}),
			)
		}
		STRBT => {
			rd_val = if rd == R15 {
				return Err(UNPREDICTABLE)
			} else {
				cpu_getReg(rd, c)
			}
			base = if rn == R15 {
				return Err(UNPREDICTABLE)
			} else {
				cpu_getReg(rn, c)
			}
			offset = sdt_offset(offset_src)
			adjusted = if u_bit {
				U32.plus_wrap(base, offset)
			} else {
				U32.minus_wrap(base, offset)
			}
			addr = base
			Ok(
				W({
					core: c,
					addr: addr,
					addr_low: 0,
					width: W8,
					val: rd_val,
					continuation: StoreAndFinish({
						wba: WriteBack({ rn: rn, val: adjusted }),
						isThumb: False,
					}),
					access_kind: NonSequential,
				}),
			)
		}
	}
}

arm_single_data_transfer_decode : U32 -> ArmSingleDataTransferOpCode
arm_single_data_transfer_decode = |op| {
	if Bits.bits_match_32(op, 0b101_00000_00000_00000_00000, 0b0) {
		if Bits.bits_match_32(op, 0b10010_00000_00000_00000_00000, 0b10_00000_00000_00000_00000) {
			STRT
		} else {
			STR
		}
	} else if Bits.bits_match_32(op, 0b101_00000_00000_00000_00000, 0b001_00000_00000_00000_00000) {
		if Bits.bits_match_32(op, 0b10010_00000_00000_00000_00000, 0b10_00000_00000_00000_00000) {
			LDRT
		} else {
			LDR
		}
	} else if Bits.bits_match_32(op, 0b101_00000_00000_00000_00000, 0b101_00000_00000_00000_00000) {
		if Bits.bits_match_32(op, 0b10010_00000_00000_00000_00000, 0b10_00000_00000_00000_00000) {
			LDRBT
		} else {
			LDRB
		}
	} else {
		if Bits.bits_match_32(op, 0b10010_00000_00000_00000_00000, 0b10_00000_00000_00000_00000) {
			STRBT
		} else {
			STRB
		}
	}
}

arm_single_data_swap_execute : U32, ARM7TDMI -> Try(Execution_state, [UNPREDICTABLE])
arm_single_data_swap_execute = |op, c| {
	rd = get_gpr_12_15(op)
	rn = get_gpr_16_19(op)
	rm = get_gpr_0_3(op)
	if rd == R15 or rn == R15 or rm == R15 {
		# Somehow rn == rm / rn == rd is fine in GBA's arm7
		Err(UNPREDICTABLE)
	} else {
		match arm_single_data_swap_decode(op) {
			SWP => {
				raw_addr = cpu_getReg(rn, c)
				bus_addr = raw_addr.bitwise_and(0xFFFFFFFC) # murder the last 2 bits to align addr val.
				rot_val = Bits.get_seg_of_u32_certain(raw_addr, 0, 2)
				Ok(
					R({
						core: c,
						addr: bus_addr,
						addr_low: raw_addr.to_u8_wrap().bitwise_and(3),
						width: W32,
						continuation: GetValfromMem({
							rd: rd,
							addr: bus_addr,
							rm_val: cpu_getReg(rm, c),
							width: W32,
							rot: RotRight(U32.to_u8_wrap(8 * rot_val)),
							isThumb: False,
						}),
						access_kind: NonSequential,
					}),
				)
			}
			SWPB => {
				bus_addr = cpu_getReg(rn, c)
				Ok(
					R({
						core: c,
						addr: bus_addr,
						addr_low: 0,
						width: W8,
						continuation: GetValfromMem({
							rd: rd,
							addr: bus_addr,
							rm_val: Bits.get_seg_of_u32_certain(cpu_getReg(rm, c), 0, 8),
							width: W8,
							rot: Identity,
							isThumb: False,
						}),
						access_kind: NonSequential,
					}),
				)
			}
		}
	}
}

arm_single_data_swap_decode : U32 -> ArmSingleDataSwapOpCode
arm_single_data_swap_decode = |op| if (Bits.get_ith_bit_u32_certain(op, 22)) SWPB else SWP

arm_halfword_data_transfer_decode : U32 -> ArmHalfwordDataTransferOpCode
arm_halfword_data_transfer_decode = |op| {
	if Bits.bits_match_32(op, 0b1110_0001_000000000000_1111_0000, 0b0000_0001_000000000000_1011_0000) {
		LDRH
	} else if Bits.bits_match_32(op, 0b1110_0001_000000000000_1111_0000, 0b0000_0000_000000000000_1011_0000) {
		STRH
	} else if Bits.bits_match_32(op, 0b1110_0001_000000000000_1111_0000, 0b0000_0001_000000000000_1101_0000) {
		LDRSB
	} else if Bits.bits_match_32(op, 0b1110_0001_000000000000_1111_0000, 0b0000_0001_000000000000_1111_0000) {
		LDRSH
	} else {
		UndefinedInstruction
	}
}

arm_halfword_data_transfer_execute : U32, ARM7TDMI -> Try(Execution_state, [UNPREDICTABLE])
arm_halfword_data_transfer_execute = |op, c| {
	i_bit = Bits.get_ith_bit_u32_certain(op, 22)
	p_bit = Bits.get_ith_bit_u32_certain(op, 24)
	u_bit = Bits.get_ith_bit_u32_certain(op, 23)
	w_bit = Bits.get_ith_bit_u32_certain(op, 21)
	rd = get_gpr_12_15(op)
	rn = get_gpr_16_19(op)

	offset = {
		if i_bit {
			immedL = Bits.get_seg_of_u32_certain(op, 0, 4)
			immedH = Bits.get_seg_of_u32_certain(op, 8, 4)
			U32.bitwise_or(U32.shl_wrap(immedH, 4), immedL)
		} else {
			if get_gpr_0_3(op) == R15 {
				pc_inc(c.regs.r15, 8)
			} else {
				cpu_getReg(get_gpr_0_3(op), c)
			}
		}
	}

	match arm_halfword_data_transfer_decode(op) {
		UndefinedInstruction => Ok(
			arm_instructions_settle({
				core: arm_undefined_instruction_execute(c),
				pc_status: PCWritten,
				remaining_cycles: 0,
			}),
		)
		LDRH => {
			if rd == R15 {
				Err(UNPREDICTABLE)
			} else {
				base = if (rn == R15) pc_inc(c.regs.r15, 8) else cpu_getReg(rn, c)
				adjusted = if u_bit {
					U32.plus_wrap(base, offset)
				} else {
					U32.minus_wrap(base, offset)
				}
				addr = if p_bit {
					adjusted
				} else {
					if (w_bit) return Err(UNPREDICTABLE) else base
				}
				odd_addr = Bits.get_ith_bit_u32_certain(addr, 0)
				Ok(
					R({
						core: c,
						addr: addr.bitwise_and(0xFFFF_FFFE),
						addr_low: if (odd_addr) 1 else 0,
						width: W16,
						continuation: SetRegAndFinish({
							rd: rd,
							rot: if (odd_addr) RotRight(8) else Identity,
							wba: if !(w_bit or !(p_bit)) {
								NoWriteBack
							} else if rn == R15 {
								return Err(UNPREDICTABLE)
							} else if rd == rn {
								NoWriteBack
							} else {
								WriteBack({ rn: rn, val: adjusted })
							},
							isThumb: False,
						}),
						access_kind: NonSequential,
					}),
				)
			}
		}
		LDRSB => {
			if rd == R15 {
				Err(UNPREDICTABLE)
			} else {
				base = if (rn == R15) pc_inc(c.regs.r15, 8) else cpu_getReg(rn, c)
				adjusted = if u_bit {
					U32.plus_wrap(base, offset)
				} else {
					U32.minus_wrap(base, offset)
				}
				addr = if p_bit {
					adjusted
				} else {
					if (w_bit) return Err(UNPREDICTABLE) else base
				}
				Ok(
					R({
						core: c,
						addr: addr,
						addr_low: 0,
						width: W8,
						continuation: SetRegAndFinish({
							rd: rd,
							rot: SignedExtend8,
							wba: if !(w_bit or !(p_bit)) {
								NoWriteBack
							} else if rn == R15 {
								return Err(UNPREDICTABLE)
							} else if rd == rn {
								NoWriteBack
							} else {
								WriteBack({ rn: rn, val: adjusted })
							},
							isThumb: False,
						}),
						access_kind: NonSequential,
					}),
				)
			}
		}
		LDRSH => {
			if rd == R15 {
				Err(UNPREDICTABLE)
			} else {
				base = if (rn == R15) pc_inc(c.regs.r15, 8) else cpu_getReg(rn, c)
				adjusted = if u_bit {
					U32.plus_wrap(base, offset)
				} else {
					U32.minus_wrap(base, offset)
				}
				addr = if p_bit {
					adjusted
				} else {
					if (w_bit) return Err(UNPREDICTABLE) else base
				}
				odd_addr = Bits.get_ith_bit_u32_certain(addr, 0)
				Ok(
					R({
						core: c,
						addr: addr,
						addr_low: 0,
						width: if (odd_addr) W8 else W16,
						continuation: SetRegAndFinish({
							rd: rd,
							rot: if (odd_addr) SignedExtend8 else SignedExtend16,
							wba: if !(w_bit or !(p_bit)) {
								NoWriteBack
							} else if rn == R15 {
								return Err(UNPREDICTABLE)
							} else if rd == rn {
								NoWriteBack
							} else {
								WriteBack({ rn: rn, val: adjusted })
							},
							isThumb: False,
						}),
						access_kind: NonSequential,
					}),
				)
			}
		}
		STRH => {
			rd_val = if rd == R15 {
				pc_inc(c.regs.r15, 12) # DDI 0084D 4.10.5
			} else {
				cpu_getReg(rd, c)
			}.bitwise_and(0xFFFF)
			base = if (rn == R15) pc_inc(c.regs.r15, 8) else cpu_getReg(rn, c)
			adjusted = if u_bit {
				U32.plus_wrap(base, offset)
			} else {
				U32.minus_wrap(base, offset)
			}
			addr = if p_bit {
				adjusted
			} else {
				if (w_bit) return Err(UNPREDICTABLE) else base
			}
			Ok(
				W({
					core: c,
					# https://mgba-emu.github.io/gbatek/gba.html#armcpumemoryalignments
					# On unaligned(odd) addr, it should not panic
					# Instead it's bit 0 will be ignored
					# However WBA val will not be forcefully aligned
					addr: addr.bitwise_and(0xFFFFFFFE),
					addr_low: addr.to_u8_wrap().bitwise_and(1),
					width: W16,
					val: rd_val,
					continuation: StoreAndFinish({
						wba: if w_bit or !(p_bit) {
							if rn == R15 {
								return Err(UNPREDICTABLE)
							} else {
								WriteBack({ rn: rn, val: adjusted })
							}
						} else {
							NoWriteBack
						},
						isThumb: False,
					}),
					access_kind: NonSequential,
				}),
			)
		}
	}
}

arm_block_data_transfer_decode : U32 -> ArmBlockDataTransferOpCode
arm_block_data_transfer_decode = |op| if (Bits.get_ith_bit_u32_certain(op, 20)) LDM else STM

arm_block_data_transfer_execute : U32, ARM7TDMI -> Try(Execution_state, [NoSPSR, InvalidMode])
arm_block_data_transfer_execute = |op, c| {
	sharp_reg = |x| U32.count_one_bits(Bits.get_seg_of_u32_certain(x, 0, 16))
	no_reg_selected = Bits.bits_match_32(op, 0b1_11111_11111_11111, 0)
	mask = if no_reg_selected {
		0b1000_0000_0000_0000 # Empty reg selection => R15 selected. Hardware said so.
	} else {
		Bits.get_seg_of_u32_certain(op, 0, 16)
	}
	rn = get_gpr_16_19(op)
	s_bit = Bits.get_ith_bit_u32_certain(op, 22)
	p_bit = Bits.get_ith_bit_u32_certain(op, 24)
	u_bit = Bits.get_ith_bit_u32_certain(op, 23)
	w_bit = Bits.get_ith_bit_u32_certain(op, 21)
	mode = cpsr_getMode(c.cpsr)?
	# PC rn should be fetching next instr, thus +8
	base = if (rn == R15) pc_inc(c.regs.r15, 8) else cpu_getReg(rn, c)
	aligned_base = (base // 4) * 4
	span = if no_reg_selected {
		0x40.U32 # Yes, rather than 4, its 64. No idea why but hardware just behaves like this.
	} else {
		U8.to_u32(sharp_reg(op)) * 4
	}
	duo = if !p_bit and u_bit {
		# IA
		{
			start_addr: aligned_base,
			wb_addr: base.plus_wrap(span),
		}
	} else if p_bit and u_bit {
		# IB
		{
			start_addr: aligned_base.plus_wrap(4),
			wb_addr: base.plus_wrap(span),
		}
	} else if !p_bit and !u_bit {
		# DA
		{
			start_addr: aligned_base.minus_wrap(span).plus_wrap(4),
			wb_addr: base.minus_wrap(span),
		}
	} else {
		# DB
		{
			start_addr: aligned_base.minus_wrap(span),
			wb_addr: base.minus_wrap(span),
		}
	}
	wba = if (w_bit) WriteBack({ rn: rn, val: duo.wb_addr }) else NoWriteBack
	# duo.start_addr is word-aligned; SRAM needs the original low bits on every transfer
	raw_start = duo.start_addr.bitwise_or(base.bitwise_and(3))
	match arm_block_data_transfer_decode(op) {
		LDM => {
			Ok(
				R({
					core: c,
					addr: duo.start_addr,
					addr_low: base.to_u8_wrap().bitwise_and(3),
					width: W32,
					continuation: LoadMultiple({
						mask: mask,
						next_addr: raw_start.plus_wrap(4),
						wba, # if rn_include(op) -> it will be overwritten by loaded val from mem anyway
						kind: if !s_bit {
							CurrentBank
						} else if Bits.get_ith_bit_u32_certain(mask, 15) {
							saved = if mode == User or mode == Sys {
								c.cpsr # No SPSR in this mode, gives CPSR instead
							} else {
								cpu_getSPSR(c)?
							}
							ModeChanges({ spsr: saved })
						} else {
							UserBank
						},
						isThumb: False,
						remaining_cycles: 1,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		STM => {
			first_reg = gpr_from_low4(U32.count_trailing_zero_bits(mask))
			Ok(
				W({
					core: c,
					addr: duo.start_addr,
					addr_low: base.to_u8_wrap().bitwise_and(3),
					width: W32,
					val: if first_reg == R15 {
						pc_inc(c.regs.r15, 12)
					} else if !s_bit {
						cpu_getReg(first_reg, c)
					} else {
						regs_get(first_reg, User, c.regs)
					},
					continuation: WriteMultiple({
						mask: mask,
						next_addr: raw_start.plus_wrap(4),
						wba: wba,
						kind: if (!s_bit) CurrentBank else UserBank,
						isThumb: False,
					}),
					access_kind: NonSequential,
				}),
			)
		}
	}
}

arm_software_interrupt_execute : ARM7TDMI -> ARM7TDMI
arm_software_interrupt_execute = |c| {
	pc_val = cpu_getReg(R15, c)
	r14_svc_new_val = pc_inc(pc_val, 4)
	old_cpsr = c.cpsr
	new_cpsr = cpsr_setI(cpsr_setT(cpsr_setMode(Sup, old_cpsr), Bool.False), Bool.True)
	c_sup = { ..c, cpsr: new_cpsr, spsr_svc: old_cpsr } # Since we know it's SUP mode just set it directly
	cpu_setReg(R15, cpu_setReg(R14, c_sup, r14_svc_new_val), 0x8) # Avoided a Monad rtn
}

arm_undefined_instruction_execute : ARM7TDMI -> ARM7TDMI
arm_undefined_instruction_execute = |c| {
	pc_val = cpu_getReg(R15, c)
	r14_und_new_val = pc_inc(pc_val, 4)
	old_cpsr = c.cpsr
	new_cpsr = cpsr_setI(cpsr_setT(cpsr_setMode(Undefined, old_cpsr), Bool.False), Bool.True)
	c_und = { ..c, cpsr: new_cpsr, spsr_und: old_cpsr }
	cpu_setReg(R15, cpu_setReg(R14, c_und, r14_und_new_val), 0x4)
}

condition_pass : Conds, U32 -> Bool
condition_pass = |c, i| {
	match c {
		EQ => cpsr_getZ(i)
		NE => !cpsr_getZ(i)
		CS => cpsr_getC(i)
		CC => !cpsr_getC(i)
		MI => cpsr_getN(i)
		PL => !cpsr_getN(i)
		VS => cpsr_getV(i)
		VC => !cpsr_getV(i)
		HI => cpsr_getC(i) and !cpsr_getZ(i)
		LS => !cpsr_getC(i) or cpsr_getZ(i)
		GE => (cpsr_getN(i) == cpsr_getV(i))
		LT => (cpsr_getN(i) != cpsr_getV(i))
		GT => (cpsr_getN(i) == cpsr_getV(i)) and !cpsr_getZ(i)
		LE => (cpsr_getN(i) != cpsr_getV(i)) or cpsr_getZ(i)
		AL => Bool.True
		NV => Bool.False
	}
}

thumb_instructions_decode : U16 -> Try(ThumbInstructions, [WTFisThis, UNPREDICTABLE])
thumb_instructions_decode = |i| {
	is_dp = |op| {
		tmp = thumb_data_processing_decode(op)
		tmp.format != UndefinedFormat and tmp.code != NoSuchOp
	}
	is_ls = |op| {
		tmp = thumb_load_store_decode(op)
		tmp.format != UndefinedFormat and tmp.code != NoSuchOp
	}
	if Bits.bits_match_16(i, 0b1111_1111_00000000, 0b1101_1110_00000000) or Bits.bits_match_16(i, 0b11111_00000000000, 0b11101_00000000000) {
		Ok(UndefinedInstruction)
	} else if Bits.bits_match_16(i, 0b1111_1111_00000000, 0b1101_1111_00000000) {
		Ok(SoftwareInterrupt)
	} else if Bits.bits_match_16(i, 0b11111111_00000000, 0b01000111_00000000)
		and !Bits.bits_match_16(i, 0b111, 0) {
		Err(UNPREDICTABLE)
	} else if Bits.bits_match_16(i, 0b11111111_1_0000_111, 0b01000111_1_0000_000) {
		Err(UNPREDICTABLE)
	} else if Bits.bits_match_16(i, 0b11111111_1_0000_111, 0b01000111_0_0000_000) # Reg BLX is not supported by old ARM
		or Bits.bits_match_16(i, 0b1111_000000000000, 0b1101_000000000000)
		or Bits.bits_match_16(i, 0b11111_00000000000, 0b11100_00000000000)
		or Bits.bits_match_16(i, 0b11111_00000000000, 0b11110_00000000000)
		or Bits.bits_match_16(i, 0b11111_00000000000, 0b11111_00000000000) {
		Ok(Branch)
	} else if is_dp(i) {
		Ok(DataProcessing)
	} else if is_ls(i) {
		Ok(LoadStore)
	} else if Bits.bits_match_16(i, 0b1111_000000000000, 0b1100_000000000000) {
		Ok(LoadStoreMultiple) # Format 1, LDMIA and STMIA
	} else if Bits.bits_match_16(i, 0b1111_0_11_000000000, 0b1011_0_10_000000000) {
		Ok(PushPop)
	} else {
		Err(WTFisThis)
	}
}

thumb_instructions_finalize : Execution_outcome -> ARM7TDMI
thumb_instructions_finalize = |content| {
	match content.pc_status {
		PCSequential => {
			..content.core,
			regs: { ..content.core.regs, r15: pc_inc(content.core.regs.r15, 2) },
		}
		_ => content.core
	}
}

thumb_instructions_settle : Execution_outcome -> Execution_state
thumb_instructions_settle = |outcome| {
	Complete({ ..outcome, core: thumb_instructions_finalize(outcome) })
}

thumb_instructions_execute : U16, ARM7TDMI -> Try(Execution_state, _)
thumb_instructions_execute = |op, c| {
	cond = thumb_instructions_decode(op)?
	match cond {
		DataProcessing => Ok(thumb_instructions_settle(thumb_data_processing_execute(op, c)?))
		Branch => Ok(thumb_instructions_settle(thumb_branch_execute(op, c)?))
		SoftwareInterrupt => Ok(thumb_instructions_settle(thumb_software_interrupt_execute(c)))
		UndefinedInstruction => Ok(thumb_instructions_settle(thumb_undefined_instruction_execute(c)))
		LoadStore => thumb_load_store_execute(op, c)
		LoadStoreMultiple => Ok(thumb_block_data_transfer_execute(op, c))
		PushPop => Ok(thumb_push_pop_execute(op, c))
	}
}

thumb_push_pop_execute : U16, ARM7TDMI -> Execution_state
thumb_push_pop_execute = |op, c| {
	sharp_reg = |x| U16.count_one_bits(Bits.get_seg_of_u16_certain(x, 0, 9))
	no_reg_selected = Bits.bits_match_16(op, 0b1_1111_1111, 0)
	sp = cpu_getReg(R13, c)
	base = sp
	aligned_base = (base // 4) * 4
	span = if (no_reg_selected) 0x40 else U8.to_u32(sharp_reg(op)) * 4
	match Bits.get_ith_bit_u16_certain(op, 11) {
		True => {
			mask = if no_reg_selected {
				0x8000
			} else {
				Bits.get_seg_of_u16_certain(op, 0, 8).to_u32()
					+ (if (Bits.get_ith_bit_u16_certain(op, 8)) U32.shl_wrap(1, 15) else 0)
			}
			R({
				core: c,
				addr: aligned_base,
				addr_low: base.to_u8_wrap().bitwise_and(3),
				width: W32,
				continuation: LoadMultiple({
					mask: mask,
					next_addr: base.plus_wrap(4),
					wba: WriteBack({
						rn: R13,
						val: base.plus_wrap(span),
					}),
					kind: CurrentBank,
					isThumb: True,
					remaining_cycles: if (no_reg_selected) 0 else 1,
				}),
				access_kind: NonSequential,
			})
		}
		False => {
			# PUSH
			mask = if no_reg_selected {
				0x8000
			} else {
				Bits.get_seg_of_u16_certain(op, 0, 8).to_u32()
					+ (if (Bits.get_ith_bit_u16_certain(op, 8)) U32.shl_wrap(1, 14) else 0)
			}
			first_reg = gpr_from_low4(U32.count_trailing_zero_bits(mask))
			raw_start = sp.minus_wrap(span) # might be unaligned
			W({
				core: c,
				addr: raw_start.bitwise_and(0xFFFF_FFFC),
				addr_low: raw_start.to_u8_wrap().bitwise_and(3),
				width: W32,
				val: if first_reg == R15 {
					pc_inc(c.regs.r15, 6)
				} else {
					cpu_getReg(first_reg, c)
				},
				continuation: WriteMultiple({
					mask: mask,
					next_addr: raw_start.plus_wrap(4),
					wba: WriteBack({
						rn: R13,
						val: raw_start,
					}),
					kind: CurrentBank,
					isThumb: True,
				}),
				access_kind: NonSequential,
			})
		}
	}
}

thumb_block_data_transfer_execute : U16, ARM7TDMI -> Execution_state
thumb_block_data_transfer_execute = |op, c| {
	rn = gpr_from_low4(Bits.get_seg_of_u16_certain(op, 8, 3).to_u8_wrap())
	rn_included = |x| {
		Bits.get_ith_bit_u16_certain(x, Bits.get_seg_of_u16_certain(x, 8, 3).to_u8_wrap())
	}
	sharp_reg = |x| {
		U16.count_one_bits(Bits.get_seg_of_u16_certain(x, 0, 8))
	}
	no_reg_selected = Bits.bits_match_16(op, 0b1111_1111, 0)
	mask = if no_reg_selected { # Again, no way # of trailing zeros of mask > 15
		0b1000_0000_0000_0000 # Lowest set bit is 0..7 or 15
		# That's right, when not selected, you will by default selecting R15
		# While the OG range of thumb mode is R0 - R7, Magic!
	} else {
		Bits.get_seg_of_u16_certain(op, 0, 8)
	}
	base = cpu_getReg(rn, c)
	aligned_base = (base // 4) * 4
	span = if (no_reg_selected) 0x40.U32 else U8.to_u32(sharp_reg(op)) * 4

	potential_wba = WriteBack({
		rn: rn,
		val: base.plus_wrap(span),
	})
	match Bits.get_ith_bit_u16_certain(op, 11) {
		True => {
			R({
				core: c,
				addr: aligned_base,
				addr_low: base.to_u8_wrap().bitwise_and(3),
				width: W32,
				continuation: LoadMultiple({
					mask: mask.to_u32(),
					next_addr: base.plus_wrap(4),
					wba: if (rn_included(op)) NoWriteBack else potential_wba,
					kind: CurrentBank,
					isThumb: True,
					remaining_cycles: if (no_reg_selected) 0 else 1,
				}),
				access_kind: NonSequential,
			})
		}
		False => {
			# STMIA
			first_reg = gpr_from_low4(U16.count_trailing_zero_bits(mask))
			W({
				core: c,
				addr: aligned_base,
				addr_low: base.to_u8_wrap().bitwise_and(3),
				width: W32,
				val: if first_reg == R15 {
					pc_inc(c.regs.r15, 6) # mGBA and nanoBoy all do this
				} else {
					cpu_getReg(first_reg, c)
				},
				continuation: WriteMultiple({
					mask: mask.to_u32(),
					next_addr: base.plus_wrap(4),
					wba: potential_wba,
					kind: CurrentBank,
					isThumb: True,
				}),
				access_kind: NonSequential,
			})
		}
	}
}

thumb_undefined_instruction_execute : ARM7TDMI -> ARM7TDMI.Execution_outcome
thumb_undefined_instruction_execute = |c| {
	pc_val = cpu_getReg(R15, c)
	r14_und_new_val = pc_inc(pc_val, 2)
	old_cpsr = c.cpsr
	new_cpsr = cpsr_setI(cpsr_setT(cpsr_setMode(Undefined, old_cpsr), Bool.False), Bool.True)
	c_und = { ..c, cpsr: new_cpsr, spsr_und: old_cpsr }
	{
		core: cpu_setReg(R15, cpu_setReg(R14, c_und, r14_und_new_val), 0x4),
		pc_status: PCWritten,
		remaining_cycles: 0,
	}
}

thumb_software_interrupt_execute : ARM7TDMI -> Execution_outcome
thumb_software_interrupt_execute = |c| {
	pc_val = cpu_getReg(R15, c)
	r14_svc_new_val = pc_inc(pc_val, 2)
	old_cpsr = c.cpsr
	new_cpsr = cpsr_setI(cpsr_setT(cpsr_setMode(Sup, old_cpsr), Bool.False), Bool.True)
	c_sup = { ..c, cpsr: new_cpsr, spsr_svc: old_cpsr }
	{
		core: cpu_setReg(R15, cpu_setReg(R14, c_sup, r14_svc_new_val), 0x8),
		pc_status: PCWritten,
		remaining_cycles: 0,
	}
}

thumb_branch_execute : U16,
ARM7TDMI -> Try(
	Execution_outcome,
	[Branch_Type_Unknown, UNPREDICTABLE],
)
thumb_branch_execute = |op, c| {
	if Bits.bits_match_16(op, 0b11111_00000000000, 0b11100_00000000000) {
		old_PC = cpu_getReg(R15, c)
		signed_immed_11 = Bits.get_seg_of_u16_certain(op, 0, 11)
		extended_immed = Bits.signed_extend_u32(signed_immed_11.to_u32(), 11)
		pc = U32.plus_wrap(old_PC.plus_wrap(4), extended_immed.shl_wrap(1))
		Ok({ core: cpu_setReg(R15, c, pc), pc_status: PCWritten, remaining_cycles: 0 })
	} else if Bits.bits_match_16(op, 0b1111_000000000000, 0b1101_000000000000) {
		old_PC = cpu_getReg(R15, c)
		signed_immed_8 = Bits.get_seg_of_u16_certain(op, 0, 8)
		extended_immed = Bits.signed_extend_u32(signed_immed_8.to_u32(), 8)
		cond_val = Bits.get_seg_of_u16_certain(op, 8, 4)
		# SWI and undefined, should be intercepted earlier.
		if (cond_val >= 14) return Err(Branch_Type_Unknown)
		cond = arm_opcode_parse_cond(cond_val.to_u32().shl_wrap(28))
		if condition_pass(cond, c.cpsr) {
			Ok({
				core: cpu_setReg(R15, c, U32.plus_wrap(old_PC.plus_wrap(4), extended_immed.shl_wrap(1))),
				pc_status: PCWritten,
				remaining_cycles: 0,
			})
		} else {
			Ok({ core: c, pc_status: PCSequential, remaining_cycles: 0 })
		}
	} else if Bits.bits_match_16(op, 0b111111111_0_000_111, 0b010001110_0_000_000) {
		rm = gpr_from_low4(Bits.get_seg_of_u16_certain(op, 3, 4).to_u8_wrap())
		rm_val = cpu_getReg(rm, c).plus_wrap(if (rm == R15) 4 else 0)
		if Bits.get_seg_of_u32_certain(rm_val, 0, 2) == 0b10 {
			Err(UNPREDICTABLE)
		} else {
			new_cpsr = cpsr_setT(c.cpsr, Bits.get_ith_bit_u32_certain(rm_val, 0))
			pc_update = cpu_setReg(R15, c, Bits.get_seg_of_u32_certain(rm_val, 1, 31).shl_wrap(1))
			Ok({
				core: { ..pc_update, cpsr: new_cpsr },
				pc_status: PCWritten,
				remaining_cycles: 0,
			})
		}
	} else if Bits.bits_match_16(op, 0b111_0000000000000, 0b111_0000000000000) {
		# Thumb BL
		h = Bits.get_seg_of_u16_certain(op, 11, 2)
		offset_11 = Bits.get_seg_of_u16_certain(op, 0, 11).to_u32()
		old_PC = cpu_getReg(R15, c)
		if h == 0b10 {
			extended_immed = Bits.signed_extend_u32(offset_11, 11)
			Ok({
				core: cpu_setReg(R14, c, old_PC.plus_wrap(extended_immed.shl_wrap(12)).plus_wrap(4)),
				pc_status: PCSequential,
				remaining_cycles: 0,
			})
		} else if h == 0b11 {
			pc = cpu_getReg(R14, c).plus_wrap(offset_11.shl_wrap(1))
			r14_val = old_PC.plus_wrap(2).bitwise_or(0b1)
			Ok({
				core: cpu_setReg(R15, cpu_setReg(R14, c, r14_val), pc),
				pc_status: PCWritten,
				remaining_cycles: 0,
			})
		} else {
			Err(Branch_Type_Unknown)
		}
	} else {
		Err(Branch_Type_Unknown)
	}
}

thumb_data_processing_decode : U16 -> Thumb_ALUOpCode
thumb_data_processing_decode = |i| {
	if Bits.bits_match_16(i, 0b111111_00000_00000, 0b000110_00000_00000) {
		if Bits.get_ith_bit_u16_certain(i, 9) {
			{ code: SUB, format: Format1 }
		} else {
			{ code: ADD, format: Format1 }
		}
	} else if Bits.bits_match_16(i, 0b111111_00000_00000, 0b000111_00000_00000) {
		if Bits.get_ith_bit_u16_certain(i, 9) {
			{ code: SUB, format: Format2 }
		} else {
			{ code: ADD, format: Format2 }
		}
	} else if Bits.bits_match_16(i, 0b111000_00000_00000, 0b001000_00000_00000) {
		if Bits.bits_match_16(i, 0b110_00000_00000, 0b000_00000_00000) {
			{ code: MOV, format: Format3 }
		} else if Bits.bits_match_16(i, 0b110_00000_00000, 0b010_00000_00000) {
			{ code: CMP, format: Format3 }
		} else if Bits.bits_match_16(i, 0b110_00000_00000, 0b100_00000_00000) {
			{ code: ADD, format: Format3 }
		} else {
			{ code: SUB, format: Format3 }
		}
	} else if Bits.bits_match_16(i, 0b111000_00000_00000, 0) {
		if Bits.bits_match_16(i, 0b000110_00000_00000, 0) {
			{ code: LSL, format: Format4 }
		} else if Bits.bits_match_16(i, 0b000110_00000_00000, 0b010_00000_00000) {
			{ code: LSR, format: Format4 }
		} else if Bits.bits_match_16(i, 0b000110_00000_00000, 0b100_00000_00000) {
			{ code: ASR, format: Format4 }
		} else {
			{ code: NoSuchOp, format: Format4 }
		}
	} else if Bits.bits_match_16(i, 0b111111_00000_00000, 0b010000_00000_00000) {
		if Bits.bits_match_16(i, 0b1111_000000, 0b0000_000000) {
			{ code: AND, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b0001_000000) {
			{ code: EOR, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b0010_000000) {
			{ code: LSL, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b0011_000000) {
			{ code: LSR, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b0100_000000) {
			{ code: ASR, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b0101_000000) {
			{ code: ADC, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b0110_000000) {
			{ code: SBC, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b0111_000000) {
			{ code: ROR, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b1000_000000) {
			{ code: TST, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b1001_000000) {
			{ code: NEG, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b1010_000000) {
			{ code: CMP, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b1011_000000) {
			{ code: CMN, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b1100_000000) {
			{ code: ORR, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b1101_000000) {
			{ code: MUL, format: Format5 }
		} else if Bits.bits_match_16(i, 0b1111_000000, 0b1110_000000) {
			{ code: BIC, format: Format5 }
		} else {
			{ code: MVN, format: Format5 }
		}
	} else if Bits.bits_match_16(i, 0b111100_00000_00000, 0b101000_00000_00000) {
		{ code: ADD, format: Format6 }
	} else if Bits.bits_match_16(i, 0b11111111_000_00000, 0b10110000_000_00000) {
		if Bits.bits_match_16(i, 0b1_0000000, 0b1_0000000) {
			{ code: SUB, format: Format7 }
		} else {
			{ code: ADD, format: Format7 }
		}
	} else if Bits.bits_match_16(i, 0b111111_00000_00000, 0b010001_00000_00000) {
		if Bits.bits_match_16(i, 0b11_00000000, 0b10_00000000) {
			{ code: MOV, format: Format8 }
		} else if Bits.bits_match_16(i, 0b11_00000000, 0b00_00000000) {
			{ code: ADD, format: Format8 }
		} else if Bits.bits_match_16(i, 0b11_00000000, 0b01_00000000) {
			{ code: CMP, format: Format8 }
		} else {
			{ code: NoSuchOp, format: Format8 }
		}
	} else {
		{ code: ADD, format: UndefinedFormat }
	}
}

thumb_data_processing_execute : U16,
ARM7TDMI -> Try(
	Execution_outcome,
	[
		WTFisThis,
		InvalidMode,
		ImpossibleFormatOpCombination(Thumb_ALUOpCode),
		UNPREDICTABLE,
	],
)
thumb_data_processing_execute = |i, c| {
	op = thumb_data_processing_decode(i)
	arm_opcode = match op.format {
		Format1 => {
			rd = Bits.get_seg_of_u16_certain(i, 0, 3).to_u32()
			rn = Bits.get_seg_of_u16_certain(i, 3, 3).to_u32()
			rm = Bits.get_seg_of_u16_certain(i, 6, 3).to_u32()
			match op.code {
				ADD => {
					base = 0b1110_00001001_0000_0000_00000000_0000
					base + rm + rn.shl_wrap(16) + rd.shl_wrap(12)
				}
				SUB => {
					base = 0b1110_00000101_0000_0000_00000000_0000
					base + rm + rn.shl_wrap(16) + rd.shl_wrap(12)
				}
				_ => return Err(ImpossibleFormatOpCombination({ code: op.code, format: op.format }))
			}
		}
		Format2 => {
			rd = Bits.get_seg_of_u16_certain(i, 0, 3).to_u32()
			rn = Bits.get_seg_of_u16_certain(i, 3, 3).to_u32()
			tri_bit_immediate = Bits.get_seg_of_u16_certain(i, 6, 3).to_u32()
			match op.code {
				ADD => {
					base = 0b1110_00101001_0000_0000_00000000_0000
					base + tri_bit_immediate + rn.shl_wrap(16) + rd.shl_wrap(12)
				}
				SUB => {
					base = 0b1110_00100101_0000_0000_00000000_0000
					base + tri_bit_immediate + rn.shl_wrap(16) + rd.shl_wrap(12)
				}
				_ => return Err(ImpossibleFormatOpCombination({ code: op.code, format: op.format }))
			}
		}
		Format3 => {
			octa_bit_immediate = Bits.get_seg_of_u16_certain(i, 0, 8).to_u32()
			rdrn = Bits.get_seg_of_u16_certain(i, 8, 3).to_u32()
			match op.code {
				ADD => {
					base = 0b1110_00101001_0000_0000_00000000_0000
					base + octa_bit_immediate + rdrn.shl_wrap(16) + rdrn.shl_wrap(12)
				}
				SUB => {
					base = 0b1110_00100101_0000_0000_0000_00000000
					base + octa_bit_immediate + rdrn.shl_wrap(16) + rdrn.shl_wrap(12)
				}
				MOV => {
					base = 0b1110_00111011_0000_0000_0000_00000000
					base + octa_bit_immediate + rdrn.shl_wrap(12)
				}
				CMP => {
					base = 0b1110_00110101_0000_0000_0000_00000000
					base + octa_bit_immediate + rdrn.shl_wrap(16)
				}
				_ => return Err(ImpossibleFormatOpCombination({ code: op.code, format: op.format }))
			}
		}
		Format4 => {
			shift_immediate = Bits.get_seg_of_u16_certain(i, 6, 5).to_u32()
			rm = Bits.get_seg_of_u16_certain(i, 3, 3).to_u32()
			rd = Bits.get_seg_of_u16_certain(i, 0, 3).to_u32()
			match op.code {
				LSL => {
					base = 0b1110_00011011_0000_0000_00000_000_0000
					base + shift_immediate.shl_wrap(7) + rd.shl_wrap(12) + rm
				}
				LSR => {
					base = 0b1110_00011011_0000_0000_00000_010_0000
					base + shift_immediate.shl_wrap(7) + rd.shl_wrap(12) + rm
				}
				ASR => {
					base = 0b1110_00011011_0000_0000_00000_100_0000
					base + shift_immediate.shl_wrap(7) + rd.shl_wrap(12) + rm
				}
				_ => return Err(ImpossibleFormatOpCombination({ code: op.code, format: op.format }))
			}
		}
		Format5 => {
			rdrn = Bits.get_seg_of_u16_certain(i, 0, 3).to_u32()
			rmrs = Bits.get_seg_of_u16_certain(i, 3, 3).to_u32()
			match op.code {
				AND => {
					base = 0b1110_00000001_0000_0000_00000000_0000
					base + rdrn.shl_wrap(16) + rdrn.shl_wrap(12) + rmrs
				}
				EOR => {
					base = 0b1110_00000011_0000_0000_00000000_0000
					base + rdrn.shl_wrap(16) + rdrn.shl_wrap(12) + rmrs
				}
				LSL => {
					base = 0b1110_00011011_0000_0000_0000_0001_0000
					base + rdrn + rdrn.shl_wrap(12) + rmrs.shl_wrap(8)
				}
				LSR => {
					base = 0b1110_00011011_0000_0000_0000_0011_0000
					base + rdrn + rdrn.shl_wrap(12) + rmrs.shl_wrap(8)
				}
				ASR => {
					base = 0b1110_00011011_0000_0000_0000_0101_0000
					base + rdrn + rdrn.shl_wrap(12) + rmrs.shl_wrap(8)
				}
				ADC => {
					base = 0b1110_00001011_0000_0000_00000000_0000
					base + rdrn.shl_wrap(16) + rdrn.shl_wrap(12) + rmrs
				}
				SBC => {
					base = 0b1110_00001101_0000_0000_00000000_0000
					base + rdrn.shl_wrap(16) + rdrn.shl_wrap(12) + rmrs
				}
				ROR => {
					base = 0b1110_00011011_0000_0000_0000_0111_0000
					base + rdrn + rdrn.shl_wrap(12) + rmrs.shl_wrap(8)
				}
				TST => {
					base = 0b1110_00010001_0000_0000_00000000_0000
					base + rdrn.shl_wrap(16) + rmrs
				}
				NEG => {
					base = 0b1110_00100111_0000_0000_000000000000
					base + rdrn.shl_wrap(12) + rmrs.shl_wrap(16)
				}
				CMP => {
					base = 0b1110_00010101_0000_0000_00000000_0000
					base + rdrn.shl_wrap(16) + rmrs
				}
				CMN => {
					base = 0b1110_00010111_0000_0000_00000000_0000
					base + rdrn.shl_wrap(16) + rmrs
				}
				ORR => {
					base = 0b1110_00011001_0000_0000_00000000_0000
					base + rdrn.shl_wrap(16) + rdrn.shl_wrap(12) + rmrs
				}
				MUL => {
					base = 0b1110_00000001_0000_0000_0000_1001_0000
					equiv_op = base + rdrn.shl_wrap(16) + rdrn.shl_wrap(8) + rmrs
					return Ok({
						core: arm_multiply_execute(equiv_op, c),
						pc_status: PCSequential,
						remaining_cycles: multiply_cycles(equiv_op, c, False),
					})
				}
				BIC => {
					base = 0b1110_00011101_0000_0000_00000000_0000
					base + rdrn.shl_wrap(16) + rdrn.shl_wrap(12) + rmrs
				}
				MVN => {
					base = 0b1110_00011111_0000_0000_00000000_0000
					base + rdrn.shl_wrap(12) + rmrs
				}
				_ => return Err(ImpossibleFormatOpCombination({ code: op.code, format: op.format }))
			}
		}
		Format6 => {
			shift_immediate = Bits.get_seg_of_u16_certain(i, 0, 8).to_u32()
			rd = Bits.get_seg_of_u16_certain(i, 8, 3).to_u32()
			sp_pc = Bits.get_ith_bit_u16_certain(i, 11)
			if sp_pc {
				base = 0b1110_00101000_1101_0000_1111_00000000
				base + shift_immediate + rd.shl_wrap(12)
			} else {
				thumb_pc = (c.regs.r15).plus_wrap(4)
				pc_aligned = thumb_pc.bitwise_and(0xFFFFFFFC)
				tmp = shift_immediate.times_wrap(4)
				rd_new_val = pc_aligned.plus_wrap(tmp)
				return Ok({
					core: cpu_setReg(gpr_from_low4(rd.to_u8_wrap()), c, rd_new_val),
					pc_status: PCSequential,
					remaining_cycles: 0,
				})
			}
		}
		Format7 => {
			sept_bit_immediate = Bits.get_seg_of_u16_certain(i, 0, 7).to_u32()
			match op.code {
				ADD => {
					base = 0b1110_00101000_1101_1101_11110_0000000
					base + sept_bit_immediate
				}
				SUB => {
					base = 0b1110_00100100_1101_1101_11110_0000000
					base + sept_bit_immediate
				}
				_ => return Err(ImpossibleFormatOpCombination({ code: op.code, format: op.format }))
			}
		}
		Format8 => {
			h1 = Bits.get_seg_of_u16_certain(i, 7, 1).to_u32()
			h2 = Bits.get_seg_of_u16_certain(i, 6, 1).to_u32()
			rm = Bits.get_seg_of_u16_certain(i, 3, 3).to_u32()
			rdrn = Bits.get_seg_of_u16_certain(i, 0, 3).to_u32()
			rm_exact = gpr_from_low4((h2.shl_wrap(3) + rm).to_u8_wrap())
			rm_val = cpu_getReg(rm_exact, c).plus_wrap(if (rm_exact == R15) 4 else 0)
			match op.code {
				ADD => {
					if (h1 == 0 and h1 == h2) return Err(UNPREDICTABLE)
					rd = gpr_from_low4((h1.shl_wrap(3) + rdrn).to_u8_wrap())
					rd_val = cpu_getReg(rd, c).plus_wrap(if (rd == R15) 4 else 0)
					res = rd_val.plus_wrap(rm_val)
					if rd == R15 {
						return Ok({
							core: cpu_setReg(rd, c, res.bitwise_and(0xFFFFFFFE)), # 'When R15 is written, bit0 is IGNORED...'
							pc_status: PCWritten,
							remaining_cycles: 0,
						})
					} else {
						return Ok({
							core: cpu_setReg(rd, c, res),
							pc_status: PCSequential,
							remaining_cycles: 0,
						})
					}
				}
				MOV => {
					if (h1 == 0 and h1 == h2) return Err(UNPREDICTABLE)
					rd = gpr_from_low4((h1.shl_wrap(3) + rdrn).to_u8_wrap())
					if rd == R15 {
						return Ok({
							core: cpu_setReg(rd, c, rm_val.bitwise_and(0xFFFFFFFE)),
							pc_status: PCWritten,
							remaining_cycles: 0,
						})
					} else {
						return Ok({
							core: cpu_setReg(rd, c, rm_val),
							pc_status: PCSequential,
							remaining_cycles: 0,
						})
					}
				}
				CMP => {
					if ((h1 == 0 and h1 == h2) or (h1 == 1 and rdrn == 0b111)) return Err(UNPREDICTABLE)
					rn = gpr_from_low4((h1.shl_wrap(3) + rdrn).to_u8_wrap())
					rn_val = cpu_getReg(rn, c) # rn cannot be R15 here or err will be tossed
					# plus is minus, unsigned is signed, ....and I cannot make another joke.
					intermediate_res =
						Bits.add_with_carry(rn_val, rm_val.bitwise_not(), True)
					return Ok({
						core: { ..c, cpsr: cpsr_setNZCV(c.cpsr, intermediate_res) },
						pc_status: PCSequential,
						remaining_cycles: 0,
					})
				}
				_ => return Err(ImpossibleFormatOpCombination({ code: op.code, format: op.format }))
			}
		}
		UndefinedFormat => return Err(UNPREDICTABLE)
	}
	arm_data_processing_execute(arm_opcode, c).map_err(
		|e| match e {
			NoSPSR => WTFisThis # Shouldnt happen in thumb cases
			InvalidMode => InvalidMode
		},
	)
}

thumb_load_store_decode : U16 -> Thumb_LoadStoreOpCode
thumb_load_store_decode = |i| {
	if Bits.bits_match_16(i, 0b11111_00000000000, 0b01001_00000000000) {
		{ code: LDR, format: Format3 }
	} else if Bits.bits_match_16(i, 0b1111_000000000000, 0b1001_000000000000) {
		if Bits.get_ith_bit_u16_certain(i, 11) {
			{ code: LDR, format: Format4 }
		} else {
			{ code: STR, format: Format4 }
		}
	} else if Bits.bits_match_16(i, 0b111_0000000000000, 0b011_0000000000000) {
		if Bits.get_ith_bit_u16_certain(i, 12) {
			if Bits.get_ith_bit_u16_certain(i, 11) {
				{ code: LDRB, format: Format1 }
			} else {
				{ code: STRB, format: Format1 }
			}
		} else {
			if Bits.get_ith_bit_u16_certain(i, 11) {
				{ code: LDR, format: Format1 }
			} else {
				{ code: STR, format: Format1 }
			}
		}
	} else if Bits.bits_match_16(i, 0b1111_000000000000, 0b1000_000000000000) {
		if Bits.get_ith_bit_u16_certain(i, 11) {
			{ code: LDRH, format: Format1 }
		} else {
			{ code: STRH, format: Format1 }
		}
	} else if Bits.bits_match_16(i, 0b1111_000000000000, 0b0101_000000000000) {
		if Bits.bits_match_16(i, 0b111_000000000, 0b000_000000000) {
			{ code: STR, format: Format2 }
		} else if Bits.bits_match_16(i, 0b111_000000000, 0b001_000000000) {
			{ code: STRH, format: Format2 }
		} else if Bits.bits_match_16(i, 0b111_000000000, 0b010_000000000) {
			{ code: STRB, format: Format2 }
		} else if Bits.bits_match_16(i, 0b111_000000000, 0b011_000000000) {
			{ code: LDRSB, format: Format2 }
		} else if Bits.bits_match_16(i, 0b111_000000000, 0b100_000000000) {
			{ code: LDR, format: Format2 }
		} else if Bits.bits_match_16(i, 0b111_000000000, 0b101_000000000) {
			{ code: LDRH, format: Format2 }
		} else if Bits.bits_match_16(i, 0b111_000000000, 0b110_000000000) {
			{ code: LDRB, format: Format2 }
		} else {
			{ code: LDRSH, format: Format2 }
		}
	} else {
		{ code: NoSuchOp, format: UndefinedFormat }
	}
}

thumb_load_store_execute : U16,
ARM7TDMI -> Try(
	Execution_state,
	[WTFisThis, UNPREDICTABLE],
)
thumb_load_store_execute = |i, c| {
	op = thumb_load_store_decode(i)
	match op.format {
		Format3 => {
			Ok(thumb_load_literal_execute(i, c))
		}
		Format4 => {
			Ok(thumb_load_store_sp_relative_execute(i, c))
		}
		Format1 => {
			thumb_load_store_immediate_execute(i, c, op)
		}
		Format2 => {
			thumb_load_store_register_offset_execute(i, c, op)
		}
		_ => Err(UNPREDICTABLE)
	}
}

thumb_load_store_immediate_execute : U16, ARM7TDMI, Thumb_LoadStoreOpCode -> Try(Execution_state, [WTFisThis])
thumb_load_store_immediate_execute = |op, c, t| {
	rd = gpr_from_low4(Bits.get_seg_of_u16_certain(op, 0, 3).to_u8_wrap())
	rn = gpr_from_low4(Bits.get_seg_of_u16_certain(op, 3, 3).to_u8_wrap())
	rn_val = cpu_getReg(rn, c)
	immed_5 = Bits.get_seg_of_u16_certain(op, 6, 5).to_u32()
	state = match t.code {
		LDR => {
			addr = rn_val.plus_wrap(immed_5.times_wrap(4))
			R({
				core: c,
				addr: addr.bitwise_and(0xFFFF_FFFC),
				addr_low: addr.to_u8_wrap().bitwise_and(3),
				width: W32,
				continuation: SetRegAndFinish({
					rd: rd,
					rot: RotRight((addr.bitwise_and(0b11).times_wrap(8)).to_u8_wrap()),
					wba: NoWriteBack,
					isThumb: True,
				}),
				access_kind: NonSequential,
			})
		}
		STR => {
			rd_val = cpu_getReg(rd, c)
			addr = rn_val.plus_wrap(immed_5.times_wrap(4))
			W({
				core: c,
				addr: addr.bitwise_and(0xFFFF_FFFF - 3),
				addr_low: addr.to_u8_wrap().bitwise_and(3),
				width: W32,
				val: rd_val,
				continuation: StoreAndFinish({
					wba: NoWriteBack,
					isThumb: True,
				}),
				access_kind: NonSequential,
			})
		}
		LDRB => {
			addr = rn_val.plus_wrap(immed_5)
			R({
				core: c,
				addr: addr,
				addr_low: 0,
				width: W8,
				continuation: SetRegAndFinish({
					rd: rd,
					rot: Identity,
					wba: NoWriteBack,
					isThumb: True,
				}),
				access_kind: NonSequential,
			})
		}
		STRB => {
			rd_val = cpu_getReg(rd, c)
			addr = rn_val.plus_wrap(immed_5)
			W({
				core: c,
				addr: addr,
				addr_low: 0,
				width: W8,
				val: rd_val,
				continuation: StoreAndFinish({
					wba: NoWriteBack,
					isThumb: True,
				}),
				access_kind: NonSequential,
			})
		}
		LDRH => {
			addr = rn_val.plus_wrap(immed_5.times_wrap(2))
			odd_addr = Bits.get_ith_bit_u32_certain(addr, 0)
			R({
				core: c,
				addr: addr.bitwise_and(0xFFFF_FFFE),
				addr_low: if (odd_addr) 1 else 0,
				width: W16,
				continuation: SetRegAndFinish({
					rd: rd,
					rot: if (odd_addr) RotRight(8) else Identity,
					wba: NoWriteBack,
					isThumb: True,
				}),
				access_kind: NonSequential,
			})
		}
		STRH => {
			rd_val = cpu_getReg(rd, c)
			# Similar to ARM mode STRH, align to even num
			addr = rn_val.plus_wrap(immed_5.times_wrap(2))
			W({
				core: c,
				addr: addr.bitwise_and(0xFFFFFFFE),
				addr_low: addr.to_u8_wrap().bitwise_and(1),
				width: W16,
				val: rd_val,
				continuation: StoreAndFinish({
					wba: NoWriteBack,
					isThumb: True,
				}),
				access_kind: NonSequential,
			})
		}
		_ => return Err(WTFisThis)
	}
	Ok(state)
}

thumb_load_store_register_offset_execute : U16, ARM7TDMI, Thumb_LoadStoreOpCode -> Try(Execution_state, [WTFisThis])
thumb_load_store_register_offset_execute = |op, c, t| {
	rd = gpr_from_low4(Bits.get_seg_of_u16_certain(op, 0, 3).to_u8_wrap())
	rn = gpr_from_low4(Bits.get_seg_of_u16_certain(op, 3, 3).to_u8_wrap())
	rm = gpr_from_low4(Bits.get_seg_of_u16_certain(op, 6, 3).to_u8_wrap())
	rn_val = cpu_getReg(rn, c)
	rm_val = cpu_getReg(rm, c)
	addr = rn_val.plus_wrap(rm_val)
	match t.code {
		LDR => {
			Ok(
				R({
					core: c,
					addr: addr.bitwise_and(0xFFFF_FFFC),
					addr_low: addr.to_u8_wrap().bitwise_and(3),
					width: W32,
					continuation: SetRegAndFinish({
						rd: rd,
						rot: RotRight((addr.bitwise_and(0b11).times_wrap(8)).to_u8_wrap()),
						wba: NoWriteBack,
						isThumb: True,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		LDRH => {
			odd_addr = Bits.get_ith_bit_u32_certain(addr, 0)
			Ok(
				R({
					core: c,
					addr: addr.bitwise_and(0xFFFF_FFFE),
					addr_low: if (odd_addr) 1 else 0,
					width: W16,
					continuation: SetRegAndFinish({
						rd: rd,
						rot: if (odd_addr) RotRight(8) else Identity,
						wba: NoWriteBack,
						isThumb: True,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		LDRB => {
			Ok(
				R({
					core: c,
					addr: addr,
					addr_low: 0,
					width: W8,
					continuation: SetRegAndFinish({
						rd: rd,
						rot: Identity,
						wba: NoWriteBack,
						isThumb: True,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		LDRSB => {
			Ok(
				R({
					core: c,
					addr: addr,
					addr_low: 0,
					width: W8,
					continuation: SetRegAndFinish({
						rd: rd,
						rot: SignedExtend8,
						wba: NoWriteBack,
						isThumb: True,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		LDRSH => {
			odd_addr = Bits.get_ith_bit_u32_certain(addr, 0)
			Ok(
				R({
					core: c,
					addr: addr,
					addr_low: 0,
					width: if odd_addr {
						W8
					} else {
						W16
					},
					continuation: SetRegAndFinish({
						rd: rd,
						rot: if (odd_addr) SignedExtend8 else SignedExtend16,
						wba: NoWriteBack,
						isThumb: True,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		STR => {
			rd_val = cpu_getReg(rd, c)
			Ok(
				W({
					core: c,
					addr: addr.bitwise_and(0xFFFF_FFFC),
					addr_low: addr.to_u8_wrap().bitwise_and(3),
					width: W32,
					val: rd_val,
					continuation: StoreAndFinish({
						wba: NoWriteBack,
						isThumb: True,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		STRB => {
			rd_val = cpu_getReg(rd, c)
			Ok(
				W({
					core: c,
					addr: addr,
					addr_low: 0,
					width: W8,
					val: rd_val,
					continuation: StoreAndFinish({
						wba: NoWriteBack,
						isThumb: True,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		STRH => {
			rd_val = cpu_getReg(rd, c)
			Ok(
				W({
					core: c,
					addr: addr.bitwise_and(0xFFFF_FFFE),
					addr_low: addr.to_u8_wrap().bitwise_and(1),
					width: W16,
					val: rd_val,
					continuation: StoreAndFinish({
						wba: NoWriteBack,
						isThumb: True,
					}),
					access_kind: NonSequential,
				}),
			)
		}
		_ => Err(WTFisThis)
	}
}

thumb_load_literal_execute : U16, ARM7TDMI -> Execution_state
thumb_load_literal_execute = |op, c| {
	pc_val = pc_inc(cpu_getReg(R15, c), 4).bitwise_and(0xFFFFFFFC)
	immed_8 = Bits.get_seg_of_u16_certain(op, 0, 8).to_u32()
	rd = gpr_from_low4(Bits.get_seg_of_u16_certain(op, 8, 3).to_u8_wrap())
	addr = pc_val.plus_wrap(immed_8.times_wrap(4))
	R({
		core: c,
		addr: addr,
		addr_low: 0,
		width: W32,
		continuation: SetRegAndFinish({
			rd: rd,
			rot: Identity,
			wba: NoWriteBack,
			isThumb: True,
		}),
		access_kind: NonSequential,
	})
}

thumb_load_store_sp_relative_execute : U16, ARM7TDMI -> Execution_state
thumb_load_store_sp_relative_execute = |op, c| {
	immed_8 = Bits.get_seg_of_u16_certain(op, 0, 8).to_u32()
	rd = gpr_from_low4(Bits.get_seg_of_u16_certain(op, 8, 3).to_u8_wrap())
	sp_val = cpu_getReg(R13, c)
	addr = sp_val.plus_wrap(immed_8.times_wrap(4))
	if Bits.get_ith_bit_u16_certain(op, 11) {
		# Loading a word here
		R({
			core: c,
			addr: addr.bitwise_and(0xFFFF_FFFC),
			addr_low: addr.to_u8_wrap().bitwise_and(3),
			width: W32,
			continuation: SetRegAndFinish({
				rd: rd,
				rot: RotRight((addr.bitwise_and(0b11).times_wrap(8)).to_u8_wrap()),
				wba: NoWriteBack,
				isThumb: True,
			}),
			access_kind: NonSequential,
		})
	} else {
		rd_val = cpu_getReg(rd, c)
		W({
			core: c,
			addr: addr.bitwise_and(0xFFFF_FFFF - 3),
			addr_low: addr.to_u8_wrap().bitwise_and(3),
			width: W32,
			val: rd_val,
			continuation: StoreAndFinish({
				wba: NoWriteBack,
				isThumb: True,
			}),
			access_kind: NonSequential,
		})
	}
}

cpsr_getN : U32 -> Bool
cpsr_getN = |i| Bits.get_ith_bit_u32_certain(i, 31)

cpsr_setN : U32, Bool -> U32
cpsr_setN = |i, b| Bits.set_ith_bit_u32_certain(i, 31, b)

cpsr_getZ : U32 -> Bool
cpsr_getZ = |i| Bits.get_ith_bit_u32_certain(i, 30)

cpsr_setZ : U32, Bool -> U32
cpsr_setZ = |i, b| Bits.set_ith_bit_u32_certain(i, 30, b)

cpsr_getC : U32 -> Bool
cpsr_getC = |i| Bits.get_ith_bit_u32_certain(i, 29)

cpsr_setC : U32, Bool -> U32
cpsr_setC = |i, b| Bits.set_ith_bit_u32_certain(i, 29, b)

cpsr_getV : U32 -> Bool
cpsr_getV = |i| Bits.get_ith_bit_u32_certain(i, 28)

cpsr_setV : U32, Bool -> U32
cpsr_setV = |i, b| Bits.set_ith_bit_u32_certain(i, 28, b)

cpsr_getI : U32 -> Bool
cpsr_getI = |i| Bits.get_ith_bit_u32_certain(i, 7)

cpsr_setI : U32, Bool -> U32
cpsr_setI = |i, b| Bits.set_ith_bit_u32_certain(i, 7, b)

cpsr_getF : U32 -> Bool
cpsr_getF = |i| Bits.get_ith_bit_u32_certain(i, 6)

cpsr_setF : U32, Bool -> U32
cpsr_setF = |i, b| Bits.set_ith_bit_u32_certain(i, 6, b)

cpsr_getT : U32 -> Bool
cpsr_getT = |i| Bits.get_ith_bit_u32_certain(i, 5)

cpsr_setT : U32, Bool -> U32
cpsr_setT = |i, b| Bits.set_ith_bit_u32_certain(i, 5, b)

cpsr_getMode : U32 -> Try(Mode, [InvalidMode])
cpsr_getMode = |j| {
	i = U32.shr_wrap(U32.shl_wrap(j, 27), 27)
	if U32.bitwise_xor(i, 16) == 0 {
		Ok(User)
	} else if U32.bitwise_xor(i, 17) == 0 {
		Ok(FIQ)
	} else if U32.bitwise_xor(i, 18) == 0 {
		Ok(IRQ)
	} else if U32.bitwise_xor(i, 19) == 0 {
		Ok(Sup)
	} else if U32.bitwise_xor(i, 23) == 0 {
		Ok(Abort)
	} else if U32.bitwise_xor(i, 27) == 0 {
		Ok(Undefined)
	} else if U32.bitwise_xor(i, 31) == 0 {
		Ok(Sys)
	} else {
		Err(InvalidMode)
	}
}

cpsr_setMode : Mode, U32 -> U32
cpsr_setMode = |m, i| {
	j = U32.shl_wrap(U32.shr_wrap(i, 5), 5)
	match m {
		User => U32.bitwise_or(j, 16)
		FIQ => U32.bitwise_or(j, 17)
		IRQ => U32.bitwise_or(j, 18)
		Sup => U32.bitwise_or(j, 19)
		Abort => U32.bitwise_or(j, 23)
		Undefined => U32.bitwise_or(j, 27)
		Sys => U32.bitwise_or(j, 31)
	}
}

regs_get : GPR, Mode, Regs -> U32
regs_get = |r, m, regs| {
	match r {
		R8 => match m {
			FIQ => regs.r8_fiq
			_ => regs.r8
		}
		R9 => match m {
			FIQ => regs.r9_fiq
			_ => regs.r9
		}
		R10 => match m {
			FIQ => regs.r10_fiq
			_ => regs.r10
		}
		R11 => match m {
			FIQ => regs.r11_fiq
			_ => regs.r11
		}
		R12 => match m {
			FIQ => regs.r12_fiq
			_ => regs.r12
		}
		R13 => match m {
			Sys | User => regs.r13
			FIQ => regs.r13_fiq
			Sup => regs.r13_svc
			Abort => regs.r13_abt
			IRQ => regs.r13_irq
			Undefined => regs.r13_und
		}
		R14 => match m {
			Sys | User => regs.r14
			FIQ => regs.r14_fiq
			Sup => regs.r14_svc
			Abort => regs.r14_abt
			IRQ => regs.r14_irq
			Undefined => regs.r14_und
		}
		R0 => regs.r0
		R1 => regs.r1
		R2 => regs.r2
		R3 => regs.r3
		R4 => regs.r4
		R5 => regs.r5
		R6 => regs.r6
		R7 => regs.r7
		R15 => regs.r15
	}
}

regs_set : GPR, Mode, Regs, U32 -> Regs
regs_set = |r, m, regs, i| {
	match r {
		R8 => match m {
			FIQ => { ..regs, r8_fiq: i }
			_ => { ..regs, r8: i }
		}
		R9 => match m {
			FIQ => { ..regs, r9_fiq: i }
			_ => { ..regs, r9: i }
		}
		R10 => match m {
			FIQ => { ..regs, r10_fiq: i }
			_ => { ..regs, r10: i }
		}
		R11 => match m {
			FIQ => { ..regs, r11_fiq: i }
			_ => { ..regs, r11: i }
		}
		R12 => match m {
			FIQ => { ..regs, r12_fiq: i }
			_ => { ..regs, r12: i }
		}
		R13 => match m {
			Sys | User => { ..regs, r13: i }
			FIQ => { ..regs, r13_fiq: i }
			Sup => { ..regs, r13_svc: i }
			Abort => { ..regs, r13_abt: i }
			IRQ => { ..regs, r13_irq: i }
			Undefined => { ..regs, r13_und: i }
		}
		R14 => match m {
			Sys | User => { ..regs, r14: i }
			FIQ => { ..regs, r14_fiq: i }
			Sup => { ..regs, r14_svc: i }
			Abort => { ..regs, r14_abt: i }
			IRQ => { ..regs, r14_irq: i }
			Undefined => { ..regs, r14_und: i }
		}
		R0 => { ..regs, r0: i }
		R1 => { ..regs, r1: i }
		R2 => { ..regs, r2: i }
		R3 => { ..regs, r3: i }
		R4 => { ..regs, r4: i }
		R5 => { ..regs, r5: i }
		R6 => { ..regs, r6: i }
		R7 => { ..regs, r7: i }
		R15 => { ..regs, r15: i }
	}
}

cpu_getReg : GPR, ARM7TDMI -> U32
cpu_getReg = |r, cpu| {
	mode = match r {
		R8 | R9 | R10 | R11 | R12 | R13 | R14 => match cpsr_getMode(cpu.cpsr) {
			Ok(m) => m
			Err(_) => return 0
		}
		_ => Sys # Ignore mode for R0-R7 & R15
	}
	regs_get(r, mode, cpu.regs)
}

cpu_setReg : GPR, ARM7TDMI, U32 -> ARM7TDMI
cpu_setReg = |r, core, i| {
	mode = match r {
		R8 | R9 | R10 | R11 | R12 | R13 | R14 => match cpsr_getMode(core.cpsr) {
			Ok(m) => m
			Err(_) => return core
		}
		_ => Sys
	}
	{ ..core, regs: regs_set(r, mode, core.regs, i) }
}

arm_opcode_parse_cond : U32 -> Conds
arm_opcode_parse_cond = |i| {
	tmp = U32.shr_wrap(i, 28)
	match tmp {
		0 => EQ
		1 => NE
		2 => CS
		3 => CC
		4 => MI
		5 => PL
		6 => VS
		7 => VC
		8 => HI
		9 => LS
		10 => GE
		11 => LT
		12 => GT
		13 => LE
		14 => AL
		_ => NV # Previously throw an Err, now it will just be an always fail like mGBA & NBA
	}
}

cpu_getSPSR : ARM7TDMI -> Try(U32, [InvalidMode, NoSPSR])
cpu_getSPSR = |c| {
	m = cpsr_getMode(c.cpsr)?
	match m {
		FIQ => Ok(c.spsr_fiq)
		Sup => Ok(c.spsr_svc)
		Abort => Ok(c.spsr_abt)
		IRQ => Ok(c.spsr_irq)
		Undefined => Ok(c.spsr_und)
		User | Sys => Err(NoSPSR)
	}
}

cpu_setSPSR : ARM7TDMI, U32 -> Try(ARM7TDMI, [InvalidMode, NoSPSR])
cpu_setSPSR = |c, i| {
	m = cpsr_getMode(c.cpsr)?
	match m {
		FIQ => Ok({ ..c, spsr_fiq: i })
		Sup => Ok({ ..c, spsr_svc: i })
		Abort => Ok({ ..c, spsr_abt: i })
		IRQ => Ok({ ..c, spsr_irq: i })
		Undefined => Ok({ ..c, spsr_und: i })
		User | Sys => Err(NoSPSR)
	}
}

cpsr_setNZCV : U32, U32_carry_overflow -> U32
cpsr_setNZCV = |old_cpsr, alu_op_res| {
	cpsr_setC(
		cpsr_setV(
			cpsr_setZ(cpsr_setN(old_cpsr, Bits.get_ith_bit_u32_certain(alu_op_res.val, 31)), alu_op_res.val == 0),
			alu_op_res.overflow,
		),
		alu_op_res.carry,
	)
}

multiply_cycles : U32, ARM7TDMI, Bool -> U64
multiply_cycles = |op, c, isLong| {
	rs = arm_data_processing_get_rs(op)
	rs_val = if (rs == R15) pc_inc(c.regs.r15, 12) else cpu_getReg(rs, c)
	accumulate = Bits.get_ith_bit_u32_certain(op, 21)
	# Signed negative in 2-comp?
	allow_ones = if (isLong) Bits.get_ith_bit_u32_certain(op, 22) else True
	# ARM7 of GBA uses 8 bits a group when doing multiplcation
	k = match rs_val {
		_ if Bits.bits_match_32(rs_val, 0xFFFFFF00, 0)
			or (Bits.bits_match_32(rs_val, 0xFFFFFF00, 0xFFFFFF00) and allow_ones) => 1

		_ if Bits.bits_match_32(rs_val, 0xFFFF0000, 0)
			or (Bits.bits_match_32(rs_val, 0xFFFF0000, 0xFFFF0000) and allow_ones) => 2

		_ if Bits.bits_match_32(rs_val, 0xFF000000, 0)
			or (Bits.bits_match_32(rs_val, 0xFF000000, 0xFF000000) and allow_ones) => 3

		_ => 4
	}
	k + (if (isLong) 1 else 0) + (if (accumulate) 1 else 0)
}
