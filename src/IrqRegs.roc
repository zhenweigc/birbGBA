import Bits

IrqRegs :: {
	interrupt_enables : U16,
	pending_interrupts : U16,
	ime : U16,
	cpu_ime : Bool,
	ime_delay : { next_clock : U64, flip : U8 },
	cpu_pending : U16,
	timer_irq : { next_clock : U64, publish_if : U16, synchronize : U16, deliver : U16 },
}.{
	init : () -> IrqRegs
	init = || {
		interrupt_enables: 0,
		pending_interrupts: 0,
		ime: 0,
		cpu_ime: False,
		ime_delay: { next_clock: U64.highest, flip: 0 }, # Only lower 3 LSBs of flip matter
		cpu_pending: 0,
		timer_irq: { next_clock: U64.highest, publish_if: 0, synchronize: 0, deliver: 0 },
	}

	get_interrupt_enables : IrqRegs -> U16
	get_interrupt_enables = |rgs| rgs.interrupt_enables

	next_irq_delivery_at : IrqRegs -> U64
	next_irq_delivery_at = |rgs| rgs.timer_irq.next_clock.min(rgs.ime_delay.next_clock)

	next_cpu_irq_edge_at : IrqRegs -> U64
	next_cpu_irq_edge_at = |rgs| next_timer_cpu_irq_edge_at(rgs).min(rgs.ime_delay.next_clock)

	read8 : IrqRegs, U32 -> Try(U8, [UnsupportedIORegOffset(U32)])
	read8 = |rgs, addr| {
		match addr {
			0x200 => Ok(rgs.interrupt_enables.to_u8_wrap())
			0x201 => Ok(rgs.interrupt_enables.shr_wrap(8).to_u8_wrap())
			0x202 => Ok(rgs.pending_interrupts.to_u8_wrap())
			0x203 => Ok(rgs.pending_interrupts.shr_wrap(8).to_u8_wrap())
			0x208 => Ok(rgs.ime.to_u8_wrap())
			0x209 => Ok(rgs.ime.shr_wrap(8).to_u8_wrap())
			0x20A | 0x20B => Ok(0)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	read16 : IrqRegs, U32 -> Try(U16, [UnsupportedIORegOffset(U32)])
	read16 = |rgs, addr| {
		match addr {
			0x200 => Ok(rgs.interrupt_enables)
			0x202 => Ok(rgs.pending_interrupts)
			0x208 => Ok(rgs.ime)
			0x20A => Ok(0)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	read32 : IrqRegs, U32 -> Try(U32, [UnsupportedIORegOffset(U32)])
	read32 = |rgs, addr| {
		match addr {
			0x200 | 0x208 => {
				low = read16(rgs, addr)?.to_u32()
				hi = read16(rgs, addr.plus_wrap(2))?.to_u32().shl_wrap(16)
				Ok(low + hi)
			}
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write8 : IrqRegs, U32, U8 -> Try(IrqRegs, [UnsupportedIORegOffset(U32)])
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
			0x208 | 0x209 => {
				old_val = rgs.ime
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				write16(rgs, 0x208, adjusted_val)
			}
			offset if offset >= 0x20A and offset < 0x20C => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write16 : IrqRegs, U32, U16 -> Try(IrqRegs, [UnsupportedIORegOffset(U32)])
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
			0x208 => {
				ime = val.bitwise_and(1)
				if (ime == rgs.ime) return Ok(rgs)
				Ok({
					..rgs,
					ime,
					ime_delay: { ..rgs.ime_delay, flip: rgs.ime_delay.flip.bitwise_xor(0b100) },
				})
			}
			offset if offset >= 0x20A and offset < 0x20C => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write32 : IrqRegs, U32, U32 -> Try(IrqRegs, [UnsupportedIORegOffset(U32)])
	write32 = |rgs, addr, val| {
		lo = val.to_u16_wrap()
		hi = val.shr_wrap(16).to_u16_wrap()
		match addr {
			0x200 => write16(write16(rgs, 0x200, lo)?, 0x202, hi)
			0x208 => write16(write16(rgs, 0x208, lo)?, 0x20A, 0)
			offset if offset >= 0x20A and offset < 0x20C => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	hardware_request_interrupts : IrqRegs, U16 -> IrqRegs
	hardware_request_interrupts = |rgs, val| {
		# IF modification initiated via hardware
		new_val = Bits.get_seg_of_u16_certain(val, 0, 14)
		{
			..rgs,
			pending_interrupts: rgs.pending_interrupts.bitwise_or(new_val),
			cpu_pending: rgs.cpu_pending.bitwise_or(new_val),
		}
	}

	enable_pending : IrqRegs -> U16
	enable_pending = |rgs| Bits.get_seg_of_u16_certain(rgs.interrupt_enables, 0, 14).bitwise_and(rgs.cpu_pending)

	irq_line_asserted : IrqRegs -> Bool # cpu_pending first 2 MSB bits = 0
	irq_line_asserted = |rgs| rgs.interrupt_enables.bitwise_and(rgs.cpu_pending) != 0
		and rgs.cpu_ime

	schedule_ime : IrqRegs, U64 -> IrqRegs
	schedule_ime = |rgs, now| {
		ime_delay = rgs.ime_delay
		next_clock = if ime_delay.flip == 0 {
			U64.highest # No IME flip pending
		} else if ime_delay.next_clock == U64.highest {
			now + 1
		} else {
			ime_delay.next_clock
		}
		if (next_clock == ime_delay.next_clock) return rgs
		{ ..rgs, ime_delay: { ..ime_delay, next_clock } }
	}

	request_timer_irq : IrqRegs, U16, U64 -> IrqRegs
	request_timer_irq = |rgs, mask, now| {
		fresh = mask.bitwise_and(rgs.pending_interrupts.bitwise_not())
		if (fresh == 0) return rgs
		{
			..rgs, # Make sure CPU will not see the newest IF bits change til next cycle
			timer_irq: { ..rgs.timer_irq, next_clock: now + 1, publish_if: rgs.timer_irq.publish_if.bitwise_or(fresh) },
		}
	}

	delivered_timer_irq_mask : IrqRegs -> U8
	delivered_timer_irq_mask = |rgs| { # shr by 3 is to move IF 3-6 to be a U8 representation of T0..3 in IRQ
		rgs.pending_interrupts.bitwise_and(rgs.cpu_pending).shr_wrap(3).to_u8_wrap().bitwise_and(0b1111)
	}

	advance_irq_delivery : IrqRegs, U64 -> IrqRegs
	advance_irq_delivery = |rgs, now| {
		after_timer = if (rgs.timer_irq.next_clock == now) advance_timer_irq(rgs, now) else rgs
		if (after_timer.ime_delay.next_clock == now) advance_ime(after_timer, now) else after_timer
	}

}

next_timer_cpu_irq_edge_at : IrqRegs -> U64
next_timer_cpu_irq_edge_at = |rgs| {
	if (rgs.timer_irq.next_clock == U64.highest or !rgs.cpu_ime or IrqRegs.irq_line_asserted(rgs)) return U64.highest
	if (rgs.timer_irq.deliver.bitwise_and(rgs.interrupt_enables) != 0) return rgs.timer_irq.next_clock
	if (rgs.timer_irq.synchronize.bitwise_and(rgs.interrupt_enables) != 0) return rgs.timer_irq.next_clock + 1
	if (rgs.timer_irq.publish_if.bitwise_and(rgs.interrupt_enables) != 0) return rgs.timer_irq.next_clock + 2
	U64.highest # no in-flight timer IRQ matches an enabled IE bit
}

advance_ime : IrqRegs, U64 -> IrqRegs
advance_ime = |rgs, now| {
	old = rgs.ime_delay.flip # Flip shr out LSB 1 -> Flip the bool
	cpu_ime = if (old.bitwise_and(1) != 0) !rgs.cpu_ime else rgs.cpu_ime
	remaining_beat = old.shr_wrap(1)
	next_clock = if (remaining_beat == 0) U64.highest else now + 1
	{ ..rgs, cpu_ime, ime_delay: { next_clock, flip: remaining_beat } }
}

advance_timer_irq : IrqRegs, U64 -> IrqRegs
advance_timer_irq = |rgs, now| {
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
