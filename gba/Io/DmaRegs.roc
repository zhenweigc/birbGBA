import ../Utils/Bits
import ../Cycles exposing [Duration, EventTime, Instant]
import ../Memory/BusTypes exposing [HalfOrWord]
import ../Sound/SoundTypes exposing [FifoRequests]

DMAReg : {
	sad_l : U16,
	sad_h : U16,
	dad_l : U16,
	dad_h : U16,
	cnt_l : U16,
	cnt_h : U16,
	# Internal DMA progress info
	# separate from CPU-written stuff above
	source_addr : U32,
	dest_addr : U32,
	remaining : U32,
	phase : [Disabled, Waiting, Pending],
	ready_at : EventTime,
	data_latch : U32,
	first_unit : Bool,
}

DmaRegs :: {
	dma0 : DMAReg,
	dma1 : DMAReg,
	dma2 : DMAReg,
	dma3 : DMAReg,
	open_bus_latch : U32,
}.{
	Reg : DMAReg

	start_delay : Duration # activation takes 2 cycles according to NBA
	start_delay = Duration.from_u64(2) # Just make it a macro then

	init : () -> DmaRegs
	init = || { dma0: dma_init(), dma1: dma_init(), dma2: dma_init(), dma3: dma_init(), open_bus_latch: 0 }

	get_open_bus_latch : DmaRegs -> U32
	get_open_bus_latch = |rgs| rgs.open_bus_latch

	read_bus8 : DmaRegs, U32 -> Try({ val : U8, device_mask : U8 }, [UnsupportedIORegOffset(U32)])
	read_bus8 = |rgs, addr| {
		shift = addr.to_u8_wrap().bitwise_and(0b11).times_wrap(8)
		{ val, device_mask } = read_bus_word(rgs, addr)?
		Ok({ val: val.shr_wrap(shift).to_u8_wrap(), device_mask: device_mask.shr_wrap(shift).to_u8_wrap() })
	}

	read_bus16 : DmaRegs, U32 -> Try({ val : U16, device_mask : U16 }, [UnsupportedIORegOffset(U32)])
	read_bus16 = |rgs, addr| {
		if addr.mod_by(2) != 0 {
			Err(UnsupportedIORegOffset(addr))
		} else {
			shift = addr.to_u8_wrap().bitwise_and(0b10).times_wrap(8)
			{ val, device_mask } = read_bus_word(rgs, addr)?
			Ok({ val: val.shr_wrap(shift).to_u16_wrap(), device_mask: device_mask.shr_wrap(shift).to_u16_wrap() })
		}
	}

	read_bus32 : DmaRegs, U32 -> Try({ val : U32, device_mask : U32 }, [UnsupportedIORegOffset(U32)])
	read_bus32 = |rgs, addr| {
		if addr.mod_by(4) != 0 {
			Err(UnsupportedIORegOffset(addr))
		} else {
			read_bus_word(rgs, addr)
		}
	}

	write8 : DmaRegs, U32, U8 -> Try(DmaRegs, [UnsupportedIORegOffset(U32)])
	write8 = |rgs, addr, val| {
		isHi = addr.mod_by(2) == 1
		aligned_addr = addr.bitwise_and(0xFFFF_FFFE)
		old_val = match aligned_addr {
			0x0B0 => rgs.dma0.sad_l
			0x0B2 => rgs.dma0.sad_h
			0x0B4 => rgs.dma0.dad_l
			0x0B6 => rgs.dma0.dad_h
			0x0B8 => rgs.dma0.cnt_l
			0x0BA => rgs.dma0.cnt_h
			0x0BC => rgs.dma1.sad_l
			0x0BE => rgs.dma1.sad_h
			0x0C0 => rgs.dma1.dad_l
			0x0C2 => rgs.dma1.dad_h
			0x0C4 => rgs.dma1.cnt_l
			0x0C6 => rgs.dma1.cnt_h
			0x0C8 => rgs.dma2.sad_l
			0x0CA => rgs.dma2.sad_h
			0x0CC => rgs.dma2.dad_l
			0x0CE => rgs.dma2.dad_h
			0x0D0 => rgs.dma2.cnt_l
			0x0D2 => rgs.dma2.cnt_h
			0x0D4 => rgs.dma3.sad_l
			0x0D6 => rgs.dma3.sad_h
			0x0D8 => rgs.dma3.dad_l
			0x0DA => rgs.dma3.dad_h
			0x0DC => rgs.dma3.cnt_l
			0x0DE => rgs.dma3.cnt_h
			offset if offset >= 0x0E0 and offset <= 0x0FF => return Ok(rgs)
			_ => return Err(UnsupportedIORegOffset(addr))
		}
		adjusted_val = Bits.replace_byte(old_val, isHi, val)
		write16(rgs, aligned_addr, adjusted_val)
	}

	write16 : DmaRegs, U32, U16 -> Try(DmaRegs, [UnsupportedIORegOffset(U32)])
	write16 = |rgs, addr, val| {
		match addr {
			0x0B0 => Ok({ ..rgs, dma0: { ..rgs.dma0, sad_l: val.bitwise_and(0xFFFE) } })
			0x0B2 => Ok({ ..rgs, dma0: { ..rgs.dma0, sad_h: val.bitwise_and(0x07FF) } })
			0x0B4 => Ok({ ..rgs, dma0: { ..rgs.dma0, dad_l: val.bitwise_and(0xFFFE) } })
			0x0B6 => Ok({ ..rgs, dma0: { ..rgs.dma0, dad_h: val.bitwise_and(0x07FF) } })
			0x0B8 => Ok({ ..rgs, dma0: { ..rgs.dma0, cnt_l: val.bitwise_and(0x3FFF) } })
			0x0BA => Ok({ ..rgs, dma0: write_cnt_h(rgs.dma0, val.bitwise_and(0xF7E0), 0x4000) })
			0x0BC => Ok({ ..rgs, dma1: { ..rgs.dma1, sad_l: val.bitwise_and(0xFFFE) } })
			0x0BE => Ok({ ..rgs, dma1: { ..rgs.dma1, sad_h: val.bitwise_and(0x0FFF) } })
			0x0C0 => Ok({ ..rgs, dma1: { ..rgs.dma1, dad_l: val.bitwise_and(0xFFFE) } })
			0x0C2 => Ok({ ..rgs, dma1: { ..rgs.dma1, dad_h: val.bitwise_and(0x07FF) } })
			0x0C4 => Ok({ ..rgs, dma1: { ..rgs.dma1, cnt_l: val.bitwise_and(0x3FFF) } })
			0x0C6 => Ok({ ..rgs, dma1: write_cnt_h(rgs.dma1, val.bitwise_and(0xF7E0), 0x4000) })
			0x0C8 => Ok({ ..rgs, dma2: { ..rgs.dma2, sad_l: val.bitwise_and(0xFFFE) } })
			0x0CA => Ok({ ..rgs, dma2: { ..rgs.dma2, sad_h: val.bitwise_and(0x0FFF) } })
			0x0CC => Ok({ ..rgs, dma2: { ..rgs.dma2, dad_l: val.bitwise_and(0xFFFE) } })
			0x0CE => Ok({ ..rgs, dma2: { ..rgs.dma2, dad_h: val.bitwise_and(0x07FF) } })
			0x0D0 => Ok({ ..rgs, dma2: { ..rgs.dma2, cnt_l: val.bitwise_and(0x3FFF) } })
			0x0D2 => Ok({ ..rgs, dma2: write_cnt_h(rgs.dma2, val.bitwise_and(0xF7E0), 0x4000) })
			0x0D4 => Ok({ ..rgs, dma3: { ..rgs.dma3, sad_l: val.bitwise_and(0xFFFE) } })
			0x0D6 => Ok({ ..rgs, dma3: { ..rgs.dma3, sad_h: val.bitwise_and(0x0FFF) } })
			0x0D8 => Ok({ ..rgs, dma3: { ..rgs.dma3, dad_l: val.bitwise_and(0xFFFE) } })
			0x0DA => Ok({ ..rgs, dma3: { ..rgs.dma3, dad_h: val.bitwise_and(0x0FFF) } })
			0x0DC => Ok({ ..rgs, dma3: { ..rgs.dma3, cnt_l: val } })
			0x0DE => Ok({ ..rgs, dma3: write_cnt_h(rgs.dma3, val.bitwise_and(0xFFE0), 0x10000) })
			offset if offset >= 0x0E0 and offset <= 0x0FE and offset.mod_by(2) == 0 => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write32 : DmaRegs, U32, U32 -> Try(DmaRegs, [UnsupportedIORegOffset(U32)])
	write32 = |rgs, addr, val| {
		lo = val.to_u16_wrap()
		hi = val.shr_wrap(16).to_u16_wrap()
		write_pair : U32 -> Try(DmaRegs, [UnsupportedIORegOffset(U32)])
		write_pair = |base_addr| {
			write16(write16(rgs, base_addr, lo)?, base_addr.plus_wrap(2), hi)
		}
		match addr {
			0xB0 => write_pair(0xB0)
			0xB4 => write_pair(0xB4)
			0xB8 => write_pair(0xB8)
			0xBC => write_pair(0xBC)
			0xC0 => write_pair(0xC0)
			0xC4 => write_pair(0xC4)
			0xC8 => write_pair(0xC8)
			0xCC => write_pair(0xCC)
			0xD0 => write_pair(0xD0)
			0xD4 => write_pair(0xD4)
			0xD8 => write_pair(0xD8)
			0xDC => write_pair(0xDC)
			offset if offset >= 0x0E0 and offset <= 0x0FC and offset.mod_by(4) == 0 =>
				Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	# Follow NBA: FIFO A requests DMA1; FIFO B requests DMA2,
	# Since they modified to this behavior more recently
	# and called it a fix
	trigger_fifo : DmaRegs, FifoRequests -> DmaRegs
	trigger_fifo = |rgs, requests| {
		process : DMAReg -> DMAReg
		process = |reg| {
			if Bits.get_ith_bit_u16_certain(reg.cnt_h, 15)
				and Bits.get_seg_of_u16_certain(reg.cnt_h, 12, 2) == 3
				and reg.phase == Waiting {
				{ ..reg, phase: Pending, ready_at: None, remaining: 4, first_unit: True }
			} else {
				reg
			}
		}
		{
			..rgs,
			dma1: if (requests.fifo_a) process(rgs.dma1) else rgs.dma1,
			dma2: if (requests.fifo_b) process(rgs.dma2) else rgs.dma2,
		}
	}

	has_video_dma : DmaRegs -> Bool
	has_video_dma = |rgs| Bits.get_ith_bit_u16_certain(rgs.dma3.cnt_h, 15) and Bits.get_seg_of_u16_certain(rgs.dma3.cnt_h, 12, 2) == 3

	has_unscheduled : DmaRegs -> Bool
	has_unscheduled = |rgs| {
		(rgs.dma0.phase == Pending and rgs.dma0.ready_at == None)
			or (rgs.dma1.phase == Pending and rgs.dma1.ready_at == None)
			or (rgs.dma2.phase == Pending and rgs.dma2.ready_at == None)
			or (rgs.dma3.phase == Pending and rgs.dma3.ready_at == None)
	}

	trigger_video : DmaRegs -> DmaRegs
	trigger_video = |rgs| {
		{
			..rgs,
			dma3: if has_video_dma(rgs) and rgs.dma3.phase == Waiting {
				{ ..rgs.dma3, phase: Pending, ready_at: None }
			} else {
				rgs.dma3
			},
		}
	}

	stop_video_dma : DmaRegs -> DmaRegs
	stop_video_dma = |rgs| { ..rgs, dma3: { ..rgs.dma3, phase: Disabled, ready_at: None, cnt_h: rgs.dma3.cnt_h.bitwise_and(0b111_1111_1111_1111) } }

	# HBlank & VBlank all triggered by here
	trigger_blank : DmaRegs, [VBlank, HBlank] -> DmaRegs
	trigger_blank = |rgs, selection| {
		val_to_match = if (selection == VBlank) 1 else 2
		process = |reg| {
			if Bits.get_ith_bit_u16_certain(reg.cnt_h, 15)
				and reg.phase == Waiting
				and Bits.get_seg_of_u16_certain(reg.cnt_h, 12, 2) == val_to_match {
				{ ..reg, phase: Pending, ready_at: None }
			} else {
				reg
			}
		}
		{ ..rgs, dma0: process(rgs.dma0), dma1: process(rgs.dma1), dma2: process(rgs.dma2), dma3: process(rgs.dma3) }
	}

	schedule_pending : DmaRegs, Instant -> DmaRegs
	schedule_pending = |rgs, given_now| {
		# turns out there are CYCLE diff between pending initiated
		# and acutal IOing for DMA
		process = |reg| {
			if reg.phase == Pending and reg.ready_at == None {
				{ ..reg, ready_at: At(given_now.advance(start_delay)) }
			} else {
				reg
			}
		}
		{
			..rgs,
			dma0: process(rgs.dma0),
			dma1: process(rgs.dma1),
			dma2: process(rgs.dma2),
			dma3: process(rgs.dma3),
		}
	}

	next_ready_at : DmaRegs -> EventTime
	next_ready_at = |rgs| {
		var $res = None
		var $idx = 0
		while $idx < 4 {
			reg = match $idx {
				0 => rgs.dma0
				1 => rgs.dma1
				2 => rgs.dma2
				_ => rgs.dma3
			}
			match reg {
				{ phase: Pending, ready_at: At(t), .. } => {
					$res = match $res {
						None => At(t)
						At(x) => if (t < x) At(t) else At(x)
					}
				}
				_ => {}
			}
			$idx = $idx + 1
		}
		$res
	}

	has_ready : DmaRegs, Instant -> Bool
	has_ready = |rgs, given_now| single_reg_has_ready(rgs.dma0.phase, rgs.dma0.ready_at, given_now)
		or single_reg_has_ready(rgs.dma1.phase, rgs.dma1.ready_at, given_now)
		or single_reg_has_ready(rgs.dma2.phase, rgs.dma2.ready_at, given_now)
		or single_reg_has_ready(rgs.dma3.phase, rgs.dma3.ready_at, given_now)

	get_reg_ready_to_io : DmaRegs, Instant -> [None, Transfer(U8, DMAReg, HalfOrWord)]
	get_reg_ready_to_io = |rgs, given_now| {
		var $num = 0.U8
		while $num < 4 {
			reg = match $num {
				0 => rgs.dma0
				1 => rgs.dma1
				2 => rgs.dma2
				_ => rgs.dma3
			}
			if single_reg_has_ready(reg.phase, reg.ready_at, given_now) {
				return Transfer(
					$num,
					reg,
					if (is_fifo_dma(reg.cnt_h, $num) or (Bits.get_ith_bit_u16_certain(reg.cnt_h, 10))) W32 else W16,
				)
			}
			$num = $num + 1
		}
		None
	}

	complete_unit : DmaRegs,
	U8 -> Try(
		(DmaRegs, U16),
		[
			DMAInvalidSelection,
			DMAImpossibleStepMode,
			DMARemainingAlreadyZero,
			DMANotInPending,
			GamePakDRQUnsupported,
			DMAWrongMode,
		],
	)
	complete_unit = |rgs, selection| {
		put_back : DMAReg -> DmaRegs
		put_back = |reg_to_put| {
			match selection {
				0 => { ..rgs, dma0: reg_to_put }
				1 => { ..rgs, dma1: reg_to_put }
				2 => { ..rgs, dma2: reg_to_put }
				_ => { ..rgs, dma3: reg_to_put }
			}
		}
		reg = match selection {
			0 => rgs.dma0
			1 => rgs.dma1
			2 => rgs.dma2
			3 => rgs.dma3
			_ => return Err(DMAInvalidSelection)
		}
		# Guess what? If a DMA IO starts and then disabled
		# This unit of IO has to be completed, so stage var is needed
		# To avoid throwing errors
		validate_transfer(reg, selection, Completing)?
		# validate_transfer() above ensure we wont actually wrap around
		new_remaining = reg.remaining.minus_wrap(1)
		is_fifo = is_fifo_dma(reg.cnt_h, selection)
		width = if (is_fifo or (Bits.get_ith_bit_u16_certain(reg.cnt_h, 10))) 4 else 2.U32
		new_source = match Bits.get_seg_of_u16_certain(reg.cnt_h, 7, 2) {
			0 => reg.source_addr.plus_wrap(width)
			1 => reg.source_addr.minus_wrap(width)
			2 => reg.source_addr
			_ => return Err(DMAImpossibleStepMode)
		}
		new_dest = match Bits.get_seg_of_u16_certain(reg.cnt_h, 5, 2) {
			_ if is_fifo => reg.dest_addr
			0 => reg.dest_addr.plus_wrap(width)
			1 => reg.dest_addr.minus_wrap(width)
			2 => reg.dest_addr
			_ => reg.dest_addr.plus_wrap(width)
		}
		if new_remaining > 0 {
			new_reg = {
				..reg,
				source_addr: new_source,
				dest_addr: new_dest,
				remaining: new_remaining,
				first_unit: False,
			}
			Ok((put_back(new_reg), 0))
		} else {
			new_reg = if Bits.get_ith_bit_u16_certain(reg.cnt_h, 9)
				and Bits.get_seg_of_u16_certain(reg.cnt_h, 12, 2) > 0
				and reg.phase == Pending { # Keep Disabled instead of returning to Waiting for repeat.
				# Not immediate and here comes repeat for vblank/hblank
				{
					..reg,
					source_addr: new_source,
					dest_addr: if Bits.get_seg_of_u16_certain(reg.cnt_h, 5, 2) != 3
						or is_fifo {
						new_dest
					} else {
						Bits.combine_u16(reg.dad_l, reg.dad_h)
							.bitwise_and(if (width == 4) 0xFFFFFFFC else 0xFFFFFFFE)
					},
					remaining: if is_fifo {
						4
					} else if reg.cnt_l != 0 {
						reg.cnt_l.to_u32()
					} else {
						if (selection == 3) 0x10000 else 0x4000
					},
					phase: Waiting,
					ready_at: None,
					first_unit: True,
				}
			} else {
				{
					..reg,
					source_addr: new_source,
					dest_addr: new_dest,
					remaining: new_remaining,
					cnt_h: reg.cnt_h.bitwise_and(0b111_1111_1111_1111),
					phase: Disabled,
					ready_at: None,
					first_unit: False,
				}
			}
			Ok((
				put_back(new_reg),
				# Return a new mask will be applied to Interrupt Request Flags(IF)
				if (Bits.get_ith_bit_u16_certain(new_reg.cnt_h, 14)) (1.U16).shl_wrap(8 + selection) else 0,
			))
		}
	}

	is_fifo_dma : U16, U8 -> Bool
	is_fifo_dma = |cnt_h, selection| selection < 3 and selection > 0 and Bits.get_seg_of_u16_certain(cnt_h, 12, 2) == 3

	validate_transfer : DMAReg,
	U8,
	[Starting, Completing] -> Try(
		{},
		[
			DMANotInPending,
			GamePakDRQUnsupported,
			DMAImpossibleStepMode,
			DMARemainingAlreadyZero,
			DMAWrongMode,
		],
	)
	validate_transfer = |reg, selection, stage| {
		if reg.phase != Pending and !(reg.phase == Disabled and stage == Completing) {
			Err(DMANotInPending)
		} else if Bits.get_ith_bit_u16_certain(reg.cnt_h, 11) {
			# Game Pak DRQ not here yet
			Err(GamePakDRQUnsupported)
		} else if Bits.get_seg_of_u16_certain(reg.cnt_h, 12, 2) == 3 and (!is_fifo_dma(reg.cnt_h, selection) and selection != 3) {
			# Special start timing is prohibited for DMA0
			Err(DMAWrongMode)
		} else if reg.remaining == 0 {
			Err(DMARemainingAlreadyZero)
		} else if Bits.get_seg_of_u16_certain(reg.cnt_h, 7, 2) > 2 {
			Err(DMAImpossibleStepMode)
		} else {
			Ok({})
		}
	}

	set_data_latch : DmaRegs, U8, U32 -> Try(DmaRegs, [DMAInvalidSelection])
	set_data_latch = |rgs, selection, val| {
		updated = match selection {
			0 => { ..rgs, dma0: { ..rgs.dma0, data_latch: val } }
			1 => { ..rgs, dma1: { ..rgs.dma1, data_latch: val } }
			2 => { ..rgs, dma2: { ..rgs.dma2, data_latch: val } }
			3 => { ..rgs, dma3: { ..rgs.dma3, data_latch: val } }
			_ => return Err(DMAInvalidSelection)
		}
		Ok({ ..updated, open_bus_latch: val })
	}
}

dma_init : () -> DMAReg
dma_init = || {
	{
		sad_l: 0,
		sad_h: 0,
		dad_l: 0,
		dad_h: 0,
		cnt_l: 0,
		cnt_h: 0,
		source_addr: 0,
		dest_addr: 0,
		remaining: 0,
		phase: Disabled,
		ready_at: None,
		data_latch: 0,
		first_unit: False,
	}
}

read_bus_word : DmaRegs, U32 -> Try({ val : U32, device_mask : U32 }, [UnsupportedIORegOffset(U32)])
read_bus_word = |rgs, raw_addr| {
	addr = raw_addr.bitwise_and(0xFFFF_FFFC)
	match addr {
		0xB8 => Ok({ val: Bits.combine_u16(0, rgs.dma0.cnt_h), device_mask: U32.highest })
		0xC4 => Ok({ val: Bits.combine_u16(0, rgs.dma1.cnt_h), device_mask: U32.highest })
		0xD0 => Ok({ val: Bits.combine_u16(0, rgs.dma2.cnt_h), device_mask: U32.highest })
		0xDC => Ok({ val: Bits.combine_u16(0, rgs.dma3.cnt_h), device_mask: U32.highest })
		offset if (offset >= 0xB0 and offset < 0x100) => Ok({ val: 0, device_mask: 0 })
		_ => Err(UnsupportedIORegOffset(raw_addr))
	}
}

write_cnt_h : DMAReg, U16, U32 -> DMAReg
write_cnt_h = |reg, new_cnt_h, zero_count| {
	# a value of zero is treated as max length, 0x4000/0x10000h
	was_enabled = Bits.get_ith_bit_u16_certain(reg.cnt_h, 15)
	is_enabled = Bits.get_ith_bit_u16_certain(new_cnt_h, 15)
	match (was_enabled, is_enabled) {
		(_, False) => { ..reg, cnt_h: new_cnt_h, phase: Disabled, ready_at: None }
		(False, True) => {
			..reg,
			cnt_h: new_cnt_h,
			source_addr: Bits.combine_u16(reg.sad_l, reg.sad_h),
			dest_addr: Bits.combine_u16(reg.dad_l, reg.dad_h),
			remaining: if (reg.cnt_l != 0) reg.cnt_l.to_u32() else zero_count,
			phase: if (new_cnt_h.bitwise_and(0b11_0000_0000_0000) == 0) Pending else Waiting,
			ready_at: None,
			first_unit: True,
		}
		(True, True) => { ..reg, cnt_h: new_cnt_h }
	}
}

single_reg_has_ready : [Disabled, Waiting, Pending], EventTime, Instant -> Bool
single_reg_has_ready = |phase, ready_at, given_now| {
	match (phase, ready_at) {
		(Pending, At(t)) if t <= given_now => True
		_ => False
	}
}
