import Bits

SystemRegs :: {
	waitcnt : U16,
	postflg : U8,
	haltcnt : [None(U8), Pending(U8)], # oh boy, I hate sideeffects
}.{
	init : () -> SystemRegs
	init = || { waitcnt: 0, postflg: 0, haltcnt: None(0) }

	get_waitcnt : SystemRegs -> U16
	get_waitcnt = |rgs| rgs.waitcnt

	read8 : SystemRegs, U32 -> Try(U8, [UnsupportedIORegOffset(U32)])
	read8 = |rgs, addr| {
		match addr {
			0x204 => Ok(rgs.waitcnt.to_u8_wrap())
			0x205 => Ok(rgs.waitcnt.shr_wrap(8).to_u8_wrap())
			0x206 | 0x207 => Ok(0)
			0x300 => Ok(rgs.postflg)
			0x301 => Ok(0)
			0x302 | 0x303 => Ok(0)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	read16 : SystemRegs, U32 -> Try(U16, [UnsupportedIORegOffset(U32)])
	read16 = |rgs, addr| {
		match addr {
			0x204 => Ok(rgs.waitcnt)
			0x206 => Ok(0)
			0x300 => {
				lo = read8(rgs, 0x300)?.to_u16()
				hi = read8(rgs, 0x301)?.to_u16().shl_wrap(8)
				Ok(lo + hi)
			}
			0x302 => Ok(0)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	read32 : SystemRegs, U32 -> Try(U32, [UnsupportedIORegOffset(U32)])
	read32 = |rgs, addr| {
		match addr {
			0x204 | 0x300 => {
				low = read16(rgs, addr)?.to_u32()
				hi = read16(rgs, addr.plus_wrap(2))?.to_u32().shl_wrap(16)
				Ok(low + hi)
			}
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write8 : SystemRegs, U32, U8 -> Try(SystemRegs, [UnsupportedIORegOffset(U32)])
	write8 = |rgs, addr, val| {
		isHi = addr.mod_by(2) == 1
		match addr {
			0x204 | 0x205 => {
				old_val = rgs.waitcnt
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				write16(rgs, 0x204, adjusted_val)
			}
			0x206 | 0x207 => Ok(rgs)
			offset if offset >= 0x20C and offset < 0x300 => Ok(rgs)
			0x300 => {
				# https://github.com/mgba-emu/mgba/issues/2309
				# Whenever come down to undocumented hardware behavior, shit will go lose.
				old_val = rgs.postflg
				Ok({
					..rgs,
					postflg: old_val.bitwise_or(val.bitwise_and(0b1)),
				})
			}
			0x301 => Ok({ ..rgs, haltcnt: Pending(val) })
			offset if offset >= 0x302 and offset < 0x800 => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write16 : SystemRegs, U32, U16 -> Try(SystemRegs, [UnsupportedIORegOffset(U32)])
	write16 = |rgs, addr, val| {
		match addr {
			0x204 => Ok({ ..rgs, waitcnt: val.bitwise_and(0x5FFF) })
			0x206 => Ok(rgs)
			offset if offset >= 0x20C and offset < 0x300 => Ok(rgs)
			0x300 => {
				lo = val.to_u8_wrap()
				hi = val.shr_wrap(8).to_u8_wrap()
				Ok({
					..rgs,
					postflg: rgs.postflg.bitwise_or(lo.bitwise_and(0b1)),
					haltcnt: Pending(hi),
				})
			}
			offset if offset >= 0x302 and offset < 0x800 => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write32 : SystemRegs, U32, U32 -> Try(SystemRegs, [UnsupportedIORegOffset(U32)])
	write32 = |rgs, addr, val| {
		lo = val.to_u16_wrap()
		match addr {
			0x204 => write16(write16(rgs, 0x204, lo)?, 0x206, 0)
			offset if offset >= 0x20C and offset < 0x300 => Ok(rgs)
			0x300 => write16(write16(rgs, 0x300, lo)?, 0x302, 0)
			offset if offset >= 0x302 and offset < 0x800 => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	process_haltcnt : SystemRegs -> (SystemRegs, [NoReq, Request(U8)])
	process_haltcnt = |rgs| {
		match rgs.haltcnt {
			None(_) => (rgs, NoReq)
			Pending(x) => ({ ..rgs, haltcnt: None(x) }, Request(x))
		}
	}
}
