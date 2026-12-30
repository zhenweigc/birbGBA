import ../Utils/Bits
import ../Cycles exposing [Duration, EventTime, Instant]

Mode : [GP, JOY_BUS, EightBit, ThirtyTwoBit, SixteenBit, UART]

ReadResult(val_type, rg_type) : {
	val : val_type,
	reg : [Unchanged, Updated(rg_type)],
}

SerialRegs :: {
	siodata32_l : U16,
	siodata32_h : U16,
	siomulti2 : U16,
	siomulti3 : U16,
	siodata8 : U16,
	siocnt : U16,
	rcnt : U16,
	joycnt : U16,
	joyrecv_l : U16,
	joyrecv_h : U16,
	joytrans_l : U16,
	joytrans_h : U16,
	joystat : U16,
	completion : [None, Pending(Duration), At(Instant)],
}.{
	init : () -> SerialRegs
	init = || {
		{
			siodata32_l: 0,
			siodata32_h: 0,
			siomulti2: 0,
			siomulti3: 0,
			siodata8: 0,
			siocnt: 0,
			rcnt: 0,
			joycnt: 0,
			joyrecv_l: 0,
			joyrecv_h: 0,
			joytrans_l: 0,
			joytrans_h: 0,
			joystat: 0,
			completion: None,
		}
	}

	get_completion_at : SerialRegs -> EventTime
	get_completion_at = |rgs| {
		match rgs.completion {
			None | Pending(_) => None
			At(x) => At(x)
		}
	}

	schedule_pending : SerialRegs, Instant -> SerialRegs
	schedule_pending = |rgs, given_now| {
		# Very similar to that of DmaRegs
		# Pending -> Req for schedule, At -> scheduled
		match rgs.completion {
			None | At(_) => rgs
			Pending(x) => { ..rgs, completion: At(given_now.advance(x)) }
		}
	}

	complete_at : SerialRegs, Instant -> (SerialRegs, U16)
	complete_at = |rgs, given_now| {
		if (rgs.completion != At(given_now)) return (rgs, 0)
		new_siocnt = rgs.siocnt.bitwise_and(0b1111_1111_0111_1111)
		(
			match mode_decode(rgs.rcnt, rgs.siocnt) {
				EightBit => { ..rgs, siocnt: new_siocnt, completion: None, siodata8: rgs.siodata8.bitwise_or(0xFF) }
				ThirtyTwoBit => { ..rgs, siocnt: new_siocnt, completion: None, siodata32_l: 0xFFFF, siodata32_h: 0xFFFF }
				_ => return ({ ..rgs, completion: None }, 0)
			},
			if (Bits.get_ith_bit_u16_certain(rgs.siocnt, 14)) 0x80 else 0,
		)
	}

	read8 : SerialRegs, U32 -> Try(ReadResult(U8, SerialRegs), [UnsupportedIORegOffset(U32)])
	read8 = |rgs, addr| {
		aligned_addr = addr.bitwise_and(0xFFFF_FFFE)
		shift = addr.to_u8_wrap().bitwise_and(0b1).times_wrap(8)
		match read16(rgs, aligned_addr) {
			Ok({ val, reg }) =>
				Ok({ reg, val: val.shr_wrap(shift).to_u8_wrap() })
			Err(_) => Err(UnsupportedIORegOffset(addr))
		}
	}

	read16 : SerialRegs, U32 -> Try(ReadResult(U16, SerialRegs), [UnsupportedIORegOffset(U32)])
	read16 = |rgs, addr| {
		match addr {
			0x120 => Ok({ val: rgs.siodata32_l, reg: Unchanged })
			0x122 => Ok({ val: rgs.siodata32_h, reg: Unchanged })
			0x124 => Ok({ val: rgs.siomulti2, reg: Unchanged })
			0x126 => Ok({ val: rgs.siomulti3, reg: Unchanged })
			0x128 => Ok({ val: rgs.siocnt, reg: Unchanged })
			0x12A => Ok({ val: rgs.siodata8, reg: Unchanged })
			0x134 => Ok({ val: rgs.rcnt, reg: Unchanged })
			0x136 => Ok({ val: 0, reg: Unchanged })
			0x140 => Ok({ val: rgs.joycnt, reg: Unchanged })
			0x142 => Ok({ val: 0, reg: Unchanged })
			0x150 => {
				new_rgs = { ..rgs, joystat: rgs.joystat.bitwise_and(0b1111_1111_1111_1101) }
				Ok({ val: rgs.joyrecv_l, reg: Updated(new_rgs) })
			}
			0x152 => {
				new_rgs = { ..rgs, joystat: rgs.joystat.bitwise_and(0b1111_1111_1111_1101) }
				Ok({ val: rgs.joyrecv_h, reg: Updated(new_rgs) })
			}
			0x154 => Ok({ val: rgs.joytrans_l, reg: Unchanged })
			0x156 => Ok({ val: rgs.joytrans_h, reg: Unchanged })
			0x158 => Ok({ val: rgs.joystat, reg: Unchanged })
			0x15A => Ok({ val: 0, reg: Unchanged })
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	read32 : SerialRegs, U32 -> Try(ReadResult(U32, SerialRegs), [UnsupportedIORegOffset(U32)])
	read32 = |rgs, addr| {
		match addr {
			0x120 | 0x124 | 0x128 | 0x134 | 0x140 | 0x150 | 0x154 | 0x158 => {
				firstRead = read16(rgs, addr)?
				secondRead = read16(
					match firstRead.reg {
						Unchanged => rgs
						Updated(x) => x
					},
					addr.plus_wrap(2),
				)?
				Ok({
					val: Bits.combine_u16(firstRead.val, secondRead.val),
					reg: match secondRead.reg {
						Unchanged => firstRead.reg
						x => x
					},
				})
			}
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write8 : SerialRegs, U32, U8 -> Try(SerialRegs, [UnsupportedIORegOffset(U32)])
	write8 = |rgs, addr, val| {
		isHi = addr.mod_by(2) == 1
		aligned_addr = addr.bitwise_and(0xFFFF_FFFE)
		old_val = match aligned_addr {
			0x120 => rgs.siodata32_l
			0x122 => rgs.siodata32_h
			0x124 => rgs.siomulti2
			0x126 => rgs.siomulti3
			0x128 => rgs.siocnt
			0x12A => rgs.siodata8
			offset if offset >= 0x12C and offset < 0x130 => return Ok(rgs)
			0x134 => rgs.rcnt
			offset if offset >= 0x136 and offset < 0x140 => return Ok(rgs)
			0x140 => {
				if (isHi) return Ok(rgs)
				0
			}
			offset if offset >= 0x142 and offset < 0x150 => return Ok(rgs)
			offset if offset >= 0x150 and offset < 0x154 => return Ok(rgs)
			0x154 => rgs.joytrans_l
			0x156 => rgs.joytrans_h
			0x158 => rgs.joystat
			offset if offset >= 0x15A and offset < 0x200 => return Ok(rgs)
			_ => return Err(UnsupportedIORegOffset(addr))
		}
		adjusted_val = Bits.replace_byte(old_val, isHi, val)
		write16(rgs, aligned_addr, adjusted_val)
	}

	write16 : SerialRegs, U32, U16 -> Try(SerialRegs, [UnsupportedIORegOffset(U32)])
	write16 = |rgs, addr, val| {
		match addr {
			0x120 => Ok({ ..rgs, siodata32_l: val })
			0x122 => Ok({ ..rgs, siodata32_h: val })
			0x124 => Ok({ ..rgs, siomulti2: val })
			0x126 => Ok({ ..rgs, siomulti3: val })
			0x128 => {
				mode = mode_decode(rgs.rcnt, val)
				new_siocnt = match mode {
					EightBit | ThirtyTwoBit => val.bitwise_and(0b0101_0000_1000_1011).bitwise_or(0b100) # P130
					SixteenBit => val.bitwise_and(0b110_0000_1000_0011) # 138
					UART => val.bitwise_and(0b111_1111_1000_1111) # 144
					_ => val.bitwise_and(0b111_1111_1111_1111) # according to mGBA gotta kick out bit 15
				}
				started = !Bits.get_ith_bit_u16_certain(rgs.siocnt, 7)
					and Bits.get_ith_bit_u16_certain(new_siocnt, 7)
				cancelled = (Bits.get_ith_bit_u16_certain(rgs.siocnt, 7)
					and !Bits.get_ith_bit_u16_certain(new_siocnt, 7))
					and (mode == EightBit or mode == ThirtyTwoBit)
				self_counting = started and (mode == EightBit or mode == ThirtyTwoBit)
					and Bits.get_ith_bit_u16_certain(new_siocnt, 0)
				if self_counting {
					bit_count = match mode {
						EightBit => 8.U64
						_ => 32.U64
					}
					bit_period =
						(if (Bits.get_ith_bit_u16_certain(new_siocnt, 1)) 8 else 64) |> Duration.from_u64
					transfer_cycles = bit_period.times(bit_count)
					Ok({
						..rgs,
						siocnt: new_siocnt,
						completion: Pending(transfer_cycles),
					})
				} else if cancelled {
					Ok({ ..rgs, siocnt: new_siocnt, completion: None })
				} else {
					Ok({ ..rgs, siocnt: new_siocnt })
				}
			}
			0x12A => Ok({ ..rgs, siodata8: val })
			offset if offset >= 0x12C and offset < 0x130 => Ok(rgs)
			0x134 => {
				mode = mode_decode(val, rgs.siocnt)
				Ok({
					..rgs,
					rcnt: if mode == GP {
						val.bitwise_and(0b1100_0001_1111_1111)
					} else {
						val.bitwise_and(0b1100_0001_1111_0000) |> Bits.get_seg_of_u16_certain(rgs.rcnt, 0, 4).bitwise_or()
					},
				})
			}
			offset if offset >= 0x136 and offset < 0x140 => Ok(rgs)
			0x140 => {
				mode = mode_decode(rgs.rcnt, rgs.siocnt)
				if mode == GP {
					Ok(rgs)
				} else {
					lower_tri_bits = Bits.get_seg_of_u16_certain(rgs.joycnt, 0, 3)
					updated_tri_bits = lower_tri_bits.bitwise_and(Bits.get_seg_of_u16_certain(val, 0, 3).bitwise_not())
					new_val = val.bitwise_and(0b100_0000).bitwise_or(updated_tri_bits)
					Ok({ ..rgs, joycnt: new_val })
				}
			}
			offset if offset >= 0x142 and offset < 0x150 => Ok(rgs)
			0x150 => Ok(rgs)
			0x152 => Ok(rgs)
			0x154 => {
				mode = mode_decode(rgs.rcnt, rgs.siocnt)
				joystate_old = rgs.joystat
				Ok({
					..rgs,
					joystat: joystate_old.bitwise_or(0b1000),
					joytrans_l: if mode != JOY_BUS {
						rgs.joytrans_l
					} else {
						val
					},
				})
			}
			0x156 => {
				mode = mode_decode(rgs.rcnt, rgs.siocnt)
				joystate_old = rgs.joystat
				Ok({
					..rgs,
					joystat: joystate_old.bitwise_or(0b1000),
					joytrans_h: if mode != JOY_BUS {
						rgs.joytrans_h
					} else {
						val
					},
				})
			}
			0x158 => {
				mode = mode_decode(rgs.rcnt, rgs.siocnt)
				if mode != JOY_BUS {
					Ok(rgs)
				} else {
					old_val = rgs.joystat.bitwise_and(0b1111_1111_1100_1111)
					new_val = val.bitwise_and(0b11_0000)
					Ok({ ..rgs, joystat: old_val.bitwise_or(new_val) })
				}
			}
			offset if offset >= 0x15A and offset < 0x200 => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write32 : SerialRegs, U32, U32 -> Try(SerialRegs, [UnsupportedIORegOffset(U32)])
	write32 = |rgs, addr, val| {
		lo = val.to_u16_wrap()
		hi = val.shr_wrap(16).to_u16_wrap()
		match addr {
			0x120 => write16(write16(rgs, 0x120, lo)?, 0x122, hi)
			0x124 => write16(write16(rgs, 0x124, lo)?, 0x126, hi)
			0x128 => write16(write16(rgs, 0x128, lo)?, 0x12A, hi)
			offset if offset >= 0x12C and offset < 0x130 => Ok(rgs)
			0x134 => write16(rgs, 0x134, lo)
			offset if offset >= 0x136 and offset < 0x140 => Ok(rgs)
			0x140 => write16(rgs, 0x140, lo)
			offset if offset >= 0x142 and offset < 0x150 => Ok(rgs)
			0x150 => Ok(rgs)
			0x154 => write16(write16(rgs, 0x154, lo)?, 0x156, hi)
			0x158 => write16(rgs, 0x158, lo)
			offset if offset >= 0x15A and offset < 0x200 => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}
}

mode_decode : U16, U16 -> Mode
mode_decode = |rcnt, siocnt| {
	# P126 of Nintendo GBA manual
	if Bits.get_seg_of_u16_certain(rcnt, 14, 2) == 2 {
		GP
	} else if Bits.get_seg_of_u16_certain(rcnt, 14, 2) == 3 {
		JOY_BUS
	} else if Bits.get_seg_of_u16_certain(siocnt, 12, 2) == 0 {
		EightBit
	} else if Bits.get_seg_of_u16_certain(siocnt, 12, 2) == 1 {
		ThirtyTwoBit
	} else if Bits.get_seg_of_u16_certain(siocnt, 12, 2) == 2 {
		SixteenBit
	} else {
		UART
	}
}
