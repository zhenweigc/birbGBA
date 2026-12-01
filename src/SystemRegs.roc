import Bits

SystemRegs :: {
	interrupt_enables : U16,
	pending_interrupts : U16,
	waitcnt : U16,
	ime : U16,
	postflg : U8,
	haltcnt : [None(U8), Pending(U8)], # oh boy, I hate sideeffects
	cpu_pending : U16,
	timer_irq : { next_clock : U64, publish_if : U16, synchronize : U16, deliver : U16 },
}.{
	init : () -> SystemRegs
	init = || {
		interrupt_enables: 0,
		pending_interrupts: 0,
		waitcnt: 0,
		ime: 0,
		postflg: 0,
		haltcnt: None(0),
		cpu_pending: 0,
		timer_irq: { next_clock: U64.highest, publish_if: 0, synchronize: 0, deliver: 0 },
	}

	get_interrupt_enables : SystemRegs -> U16
	get_interrupt_enables = |rgs| rgs.interrupt_enables

	get_waitcnt : SystemRegs -> U16
	get_waitcnt = |rgs| rgs.waitcnt

	next_timer_irq_at : SystemRegs -> U64
	next_timer_irq_at = |rgs| rgs.timer_irq.next_clock

	next_cpu_irq_edge_at : SystemRegs -> U64
	next_cpu_irq_edge_at = |rgs| {
		if (rgs.timer_irq.next_clock == U64.highest or rgs.ime == 0 or irq_line_asserted(rgs)) return U64.highest
		if (rgs.timer_irq.deliver.bitwise_and(rgs.interrupt_enables) != 0) return rgs.timer_irq.next_clock
		if (rgs.timer_irq.synchronize.bitwise_and(rgs.interrupt_enables) != 0) return rgs.timer_irq.next_clock + 1
		if (rgs.timer_irq.publish_if.bitwise_and(rgs.interrupt_enables) != 0) return rgs.timer_irq.next_clock + 2
		U64.highest # no in-flight timer IRQ matches an enabled IE bit
	}

	read8 : SystemRegs, U32 -> Try(U8, [UnsupportedIORegOffset(U32)])
	read8 = |rgs, addr| {
		match addr {
			0x200 => Ok(rgs.interrupt_enables.to_u8_wrap())
			0x201 => Ok(rgs.interrupt_enables.shr_wrap(8).to_u8_wrap())
			0x202 => Ok(rgs.pending_interrupts.to_u8_wrap())
			0x203 => Ok(rgs.pending_interrupts.shr_wrap(8).to_u8_wrap())
			0x204 => Ok(rgs.waitcnt.to_u8_wrap())
			0x205 => Ok(rgs.waitcnt.shr_wrap(8).to_u8_wrap())
			0x206 | 0x207 => Ok(0)
			0x208 => Ok(rgs.ime.to_u8_wrap())
			0x209 => Ok(rgs.ime.shr_wrap(8).to_u8_wrap())
			0x20A | 0x20B => Ok(0)
			0x300 => Ok(rgs.postflg)
			0x301 => Ok(0)
			0x302 | 0x303 => Ok(0)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	read16 : SystemRegs, U32 -> Try(U16, [UnsupportedIORegOffset(U32)])
	read16 = |rgs, addr| {
		match addr {
			0x200 => Ok(rgs.interrupt_enables)
			0x202 => Ok(rgs.pending_interrupts)
			0x204 => Ok(rgs.waitcnt)
			0x206 => Ok(0)
			0x208 => Ok(rgs.ime)
			0x20A => Ok(0)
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
			0x200 | 0x204 | 0x208 | 0x300 => {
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
			0x200 | 0x201 => {
				old_val = rgs.interrupt_enables
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				write16(rgs, 0x200, adjusted_val)
			}
			0x202 | 0x203 => {
				adjusted_val = Bits.replace_byte(0, isHi, val)
				write16(rgs, 0x202, adjusted_val)
			}
			0x204 | 0x205 => {
				old_val = rgs.waitcnt
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				write16(rgs, 0x204, adjusted_val)
			}
			0x206 | 0x207 => Ok(rgs)
			0x208 | 0x209 => {
				old_val = rgs.ime
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				write16(rgs, 0x208, adjusted_val)
			}
			offset if offset >= 0x20A and offset < 0x300 => Ok(rgs)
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
			0x200 => Ok({ ..rgs, interrupt_enables: val }) # mGBA somehow did not filter top 2 MSB, so I guess we will keep them as well.
			0x202 => {
				keep = val.bitwise_not()
				Ok({
					..rgs,
					pending_interrupts: rgs.pending_interrupts.bitwise_and(keep),
					cpu_pending: rgs.cpu_pending.bitwise_and(keep),
					timer_irq: {
						..rgs.timer_irq,
						synchronize: rgs.timer_irq.synchronize.bitwise_and(keep),
						deliver: rgs.timer_irq.deliver.bitwise_and(keep),
					},
				})
			}
			0x204 => Ok({ ..rgs, waitcnt: val.bitwise_and(0x5FFF) })
			0x206 => Ok(rgs)
			0x208 => Ok({ ..rgs, ime: val.bitwise_and(0x1) })
			offset if offset >= 0x20A and offset < 0x300 => Ok(rgs)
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
		hi = val.shr_wrap(16).to_u16_wrap()
		match addr {
			0x200 => write16(write16(rgs, 0x200, lo)?, 0x202, hi)
			0x204 => write16(write16(rgs, 0x204, lo)?, 0x206, 0)
			0x208 => write16(write16(rgs, 0x208, lo)?, 0x20A, 0)
			offset if offset >= 0x20A and offset < 0x300 => Ok(rgs)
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

	hardware_request_interrupts : SystemRegs, U16 -> SystemRegs
	hardware_request_interrupts = |rgs, val| {
		# IF modification initiated via hardware
		new_val = Bits.get_seg_of_u16_certain(val, 0, 14)
		{
			..rgs,
			pending_interrupts: rgs.pending_interrupts.bitwise_or(new_val),
			cpu_pending: rgs.cpu_pending.bitwise_or(new_val),
		}
	}

	enable_pending : SystemRegs -> U16
	enable_pending = |rgs| Bits.get_seg_of_u16_certain(rgs.interrupt_enables, 0, 14).bitwise_and(rgs.cpu_pending)

	irq_line_asserted : SystemRegs -> Bool # cpu_pending first 2 MSB bits = 0
	irq_line_asserted = |rgs| rgs.interrupt_enables.bitwise_and(rgs.cpu_pending) != 0
		and Bits.get_ith_bit_u16_certain(rgs.ime, 0)

	request_timer_irq : SystemRegs, U16, U64 -> SystemRegs
	request_timer_irq = |rgs, mask, now| {
		fresh = mask.bitwise_and(rgs.pending_interrupts.bitwise_not())
		if (fresh == 0) return rgs
		{
			..rgs, # Make sure CPU will not see the newest IF bits change til next cycle
			timer_irq: { ..rgs.timer_irq, next_clock: now + 1, publish_if: rgs.timer_irq.publish_if.bitwise_or(fresh) },
		}
	}

	advance_irq_delivery : SystemRegs, U64 -> SystemRegs
	advance_irq_delivery = |rgs, now| {
		old = rgs.timer_irq
		{
			..rgs,
			pending_interrupts: rgs.pending_interrupts.bitwise_or(old.publish_if),
			cpu_pending: rgs.cpu_pending.bitwise_or(old.deliver), # Now cpu actually sees it
			timer_irq: {
				publish_if: 0,
				synchronize: old.publish_if,
				deliver: old.synchronize,
				next_clock: if (old.publish_if == 0 and old.synchronize == 0) U64.highest else now + 1,
			},
		}
	}

	delivered_timer_irq_mask : SystemRegs -> U8
	delivered_timer_irq_mask = |rgs| { # shr by 3 is to move IF 3-6 to be a U8 representation of T0..3 in IRQ
		rgs.pending_interrupts.bitwise_and(rgs.cpu_pending).shr_wrap(3).to_u8_wrap().bitwise_and(0b1111)
	}
}
