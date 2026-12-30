import Cycles exposing [Instant]
import Video/DisplayRegs
import Sound/SoundRegs
import Io/DmaRegs
import Io/TimerRegs
import Io/IrqRegs
import Io/SystemRegs
import Io/SerialRegs
import Io/KeyRegs

ReadResult(val_type, rg_type) : {
	val : val_type,
	device_mask : val_type, # 1 for device val and 0 for open bus val
	reg : [Unchanged, Updated(rg_type)],
}

IoRegs := {
	display : DisplayRegs,
	sound : SoundRegs,
	dmas : DmaRegs,
	timers : TimerRegs,
	serials : SerialRegs,
	keys : KeyRegs,
	irq : IrqRegs,
	system : SystemRegs,
}.{
	init : () -> IoRegs
	init = || {
		{
			display: DisplayRegs.init(),
			sound: SoundRegs.init(),
			dmas: DmaRegs.init(),
			timers: TimerRegs.init(),
			serials: SerialRegs.init(),
			keys: KeyRegs.init(),
			irq: IrqRegs.init(),
			system: SystemRegs.init(),
		}
	}

	get_keyinputs : IoRegs -> U16
	get_keyinputs = |rgs| KeyRegs.get_keyinputs(rgs.keys)

	read8 : IoRegs, U32 -> Try(ReadResult(U8, IoRegs), [UnsupportedIORegOffset(U32), OutOfBounds])
	read8 = |rgs, addr| {
		match addr {
			offset if offset < 0x60 => {
				{ val, device_mask } = DisplayRegs.read_bus8(rgs.display, offset)?
				Ok({ val, device_mask, reg: Unchanged })
			}
			offset if offset >= 0x60 and offset < 0xB0 => {
				{ val, device_mask } = SoundRegs.read_bus8(rgs.sound, offset)?
				Ok({ val, device_mask, reg: Unchanged })
			}
			offset if offset >= 0x0B0 and offset < 0x100 => {
				{ val, device_mask } = DmaRegs.read_bus8(rgs.dmas, offset)?
				Ok({ val, device_mask, reg: Unchanged })
			}
			offset if offset >= 0x100 and offset < 0x110 =>
				Ok({ val: TimerRegs.read8(rgs.timers, addr)?, device_mask: 0xFF, reg: Unchanged })
			# space between timer regs and serial
			offset if offset >= 0x110 and offset < 0x120 => Ok({ val: 0, device_mask: 0, reg: Unchanged })
			offset if offset >= 0x130 and offset < 0x134 =>
				Ok({ val: KeyRegs.read8(rgs.keys, addr)?, device_mask: 0xFF, reg: Unchanged })
			offset if (offset >= 0x120 and offset < 0x130) or (offset >= 0x134 and offset < 0x200) => {
				intermediate = SerialRegs.read8(rgs.serials, addr)?
				Ok({
					val: intermediate.val,
					device_mask: 0xFF,
					reg: catch_read_side_effect(rgs, intermediate.reg),
				})
			}
			offset if (offset >= 0x200 and offset < 0x204) or (offset >= 0x208 and offset < 0x20C) =>
				Ok({ val: IrqRegs.read8(rgs.irq, addr)?, device_mask: 0xFF, reg: Unchanged })
			offset if (offset >= 0x204 and offset < 0x208) or (offset >= 0x20C and offset < 0x804) =>
				Ok({ val: SystemRegs.read8(rgs.system, addr)?, device_mask: 0xFF, reg: Unchanged })
			_ => Ok({ val: 0, device_mask: 0, reg: Unchanged })
		}
	}

	read16 : IoRegs, U32 -> Try(ReadResult(U16, IoRegs), [UnsupportedIORegOffset(U32), OutOfBounds])
	read16 = |rgs, addr| {
		match addr {
			offset if offset < 0x60 => {
				{ val, device_mask } = DisplayRegs.read_bus16(rgs.display, offset)?
				Ok({ val, device_mask, reg: Unchanged })
			}
			offset if offset >= 0x60 and offset < 0xB0 => {
				{ val, device_mask } = SoundRegs.read_bus16(rgs.sound, offset)?
				Ok({ val, device_mask, reg: Unchanged })
			}
			offset if offset >= 0xB0 and offset < 0x100 => {
				{ val, device_mask } = DmaRegs.read_bus16(rgs.dmas, offset)?
				Ok({ val, device_mask, reg: Unchanged })
			}
			offset if offset >= 0x100 and offset < 0x110 =>
				Ok({ val: TimerRegs.read16(rgs.timers, addr)?, device_mask: 0xFFFF, reg: Unchanged })
			offset if offset >= 0x110 and offset < 0x120 => Ok({ val: 0, device_mask: 0, reg: Unchanged })
			offset if (offset >= 0x120 and offset < 0x130) or (offset >= 0x134 and offset < 0x200) => {
				intermediate = SerialRegs.read16(rgs.serials, addr)?
				Ok({
					val: intermediate.val,
					device_mask: 0xFFFF,
					reg: catch_read_side_effect(rgs, intermediate.reg),
				})
			}
			offset if offset >= 0x130 and offset < 0x134 =>
				Ok({ val: KeyRegs.read16(rgs.keys, addr)?, device_mask: 0xFFFF, reg: Unchanged })
			offset if (offset >= 0x200 and offset < 0x204) or (offset >= 0x208 and offset < 0x20C) =>
				Ok({ val: IrqRegs.read16(rgs.irq, addr)?, device_mask: 0xFFFF, reg: Unchanged })
			offset if (offset >= 0x204 and offset < 0x208) or (offset >= 0x20C and offset < 0x804) =>
				Ok({ val: SystemRegs.read16(rgs.system, addr)?, device_mask: 0xFFFF, reg: Unchanged })
			_ => Ok({ val: 0, device_mask: 0, reg: Unchanged })
		}
	}

	read32 : IoRegs, U32 -> Try(ReadResult(U32, IoRegs), [UnsupportedIORegOffset(U32), OutOfBounds])
	read32 = |rgs, addr| {
		match addr {
			offset if offset < 0x60 => {
				{ val, device_mask } = DisplayRegs.read_bus32(rgs.display, offset)?
				Ok({ val, device_mask, reg: Unchanged })
			}
			offset if offset >= 0x60 and offset < 0xB0 => {
				{ val, device_mask } = SoundRegs.read_bus32(rgs.sound, offset)?
				Ok({ val, device_mask, reg: Unchanged })
			}
			offset if offset >= 0xB0 and offset < 0x100 => {
				{ val, device_mask } = DmaRegs.read_bus32(rgs.dmas, offset)?
				Ok({ val, device_mask, reg: Unchanged })
			}
			offset if offset >= 0x100 and offset < 0x110 =>
				Ok({ val: TimerRegs.read32(rgs.timers, addr)?, device_mask: 0xFFFFFFFF, reg: Unchanged })
			offset if offset >= 0x110 and offset < 0x120 =>
				Ok({ val: 0, device_mask: 0, reg: Unchanged })
			offset if offset >= 0x130 and offset < 0x134 =>
				Ok({ val: KeyRegs.read32(rgs.keys, addr)?, device_mask: 0xFFFFFFFF, reg: Unchanged })
			offset if (offset >= 0x120 and offset < 0x130) or (offset >= 0x134 and offset < 0x200) => {
				intermediate = SerialRegs.read32(rgs.serials, addr)?
				Ok({
					val: intermediate.val,
					device_mask: 0xFFFFFFFF,
					reg: catch_read_side_effect(rgs, intermediate.reg),
				})
			}
			offset if (offset >= 0x200 and offset < 0x204) or (offset >= 0x208 and offset < 0x20C) =>
				Ok({ val: IrqRegs.read32(rgs.irq, addr)?, device_mask: 0xFFFFFFFF, reg: Unchanged })
			offset if (offset >= 0x204 and offset < 0x208) or (offset >= 0x20C and offset < 0x804) =>
				Ok({ val: SystemRegs.read32(rgs.system, addr)?, device_mask: 0xFFFFFFFF, reg: Unchanged })
			_ => Ok({ val: 0, device_mask: 0, reg: Unchanged })
		}
	}

	write8 : IoRegs, U32, U8 -> Try(IoRegs, [UnsupportedIORegOffset(U32), OutOfBounds])
	write8 = |rgs, addr, val| {
		match addr {
			offset if offset >= 0 and offset < 0x60 => {
				Ok({ ..rgs, display: DisplayRegs.write8(rgs.display, addr, val)? })
			}
			offset if offset >= 0x60 and offset < 0xB0 => {
				Ok({ ..rgs, sound: SoundRegs.write8(rgs.sound, addr, val)? })
			}
			offset if offset >= 0xB0 and offset < 0x100 => {
				Ok({ ..rgs, dmas: DmaRegs.write8(rgs.dmas, addr, val)? })
			}
			offset if offset >= 0x100 and offset < 0x120 => {
				Ok({ ..rgs, timers: TimerRegs.write8(rgs.timers, addr, val)? })
			}
			offset if offset >= 0x120 and offset < 0x130 => {
				Ok({ ..rgs, serials: SerialRegs.write8(rgs.serials, addr, val)? })
			}
			offset if offset >= 0x130 and offset < 0x134 => {
				updated = { ..rgs, keys: KeyRegs.write8(rgs.keys, addr, val)? }
				if (offset == 0x132 or offset == 0x133) Ok(check_key_irq(updated)) else Ok(updated)
			}
			offset if offset >= 0x134 and offset < 0x200 => {
				Ok({ ..rgs, serials: SerialRegs.write8(rgs.serials, addr, val)? })
			}
			offset if (offset >= 0x200 and offset < 0x204) or (offset >= 0x208 and offset < 0x20C) => {
				Ok({ ..rgs, irq: IrqRegs.write8(rgs.irq, addr, val)? })
			}
			offset if (offset >= 0x204 and offset < 0x208) or (offset >= 0x20C and offset < 0x804) => {
				Ok({ ..rgs, system: SystemRegs.write8(rgs.system, addr, val)? })
			}
			_ => Ok(rgs)
		}
	}

	write16 : IoRegs, U32, U16 -> Try(IoRegs, [UnsupportedIORegOffset(U32), OutOfBounds])
	write16 = |rgs, addr, val| {
		match addr {
			offset if offset >= 0 and offset < 0x60 => {
				Ok({ ..rgs, display: DisplayRegs.write16(rgs.display, addr, val)? })
			}
			offset if offset >= 0x60 and offset < 0xB0 => {
				Ok({ ..rgs, sound: SoundRegs.write16(rgs.sound, addr, val)? })
			}
			offset if offset >= 0xB0 and offset < 0x100 => {
				Ok({ ..rgs, dmas: DmaRegs.write16(rgs.dmas, addr, val)? })
			}
			offset if offset >= 0x100 and offset < 0x120 => {
				Ok({ ..rgs, timers: TimerRegs.write16(rgs.timers, addr, val)? })
			}
			offset if offset >= 0x120 and offset < 0x130 => {
				Ok({ ..rgs, serials: SerialRegs.write16(rgs.serials, addr, val)? })
			}
			offset if offset >= 0x130 and offset < 0x134 => {
				updated = { ..rgs, keys: KeyRegs.write16(rgs.keys, addr, val)? }
				if (offset == 0x132) Ok(check_key_irq(updated)) else Ok(updated)
			}
			offset if offset >= 0x134 and offset < 0x200 => {
				Ok({ ..rgs, serials: SerialRegs.write16(rgs.serials, addr, val)? })
			}
			offset if (offset >= 0x200 and offset < 0x204) or (offset >= 0x208 and offset < 0x20C) => {
				Ok({ ..rgs, irq: IrqRegs.write16(rgs.irq, addr, val)? })
			}
			offset if (offset >= 0x204 and offset < 0x208) or (offset >= 0x20C and offset < 0x804) => {
				Ok({ ..rgs, system: SystemRegs.write16(rgs.system, addr, val)? })
			}
			_ => Ok(rgs)
		}
	}

	write32 : IoRegs, U32, U32 -> Try(IoRegs, [UnsupportedIORegOffset(U32), OutOfBounds])
	write32 = |rgs, addr, val| {
		match addr {
			offset if offset >= 0 and offset < 0x60 => {
				Ok({ ..rgs, display: DisplayRegs.write32(rgs.display, addr, val)? })
			}
			offset if offset >= 0x60 and offset < 0xB0 => {
				Ok({ ..rgs, sound: SoundRegs.write32(rgs.sound, addr, val)? })
			}
			offset if offset >= 0xB0 and offset < 0x100 => {
				Ok({ ..rgs, dmas: DmaRegs.write32(rgs.dmas, addr, val)? })
			}
			offset if offset >= 0x100 and offset < 0x120 => {
				Ok({ ..rgs, timers: TimerRegs.write32(rgs.timers, addr, val)? })
			}
			offset if offset >= 0x120 and offset < 0x130 => {
				Ok({ ..rgs, serials: SerialRegs.write32(rgs.serials, addr, val)? })
			}
			offset if offset >= 0x130 and offset < 0x134 => {
				updated = { ..rgs, keys: KeyRegs.write32(rgs.keys, addr, val)? }
				if (offset == 0x130) Ok(check_key_irq(updated)) else Ok(updated)
			}
			offset if offset >= 0x134 and offset < 0x200 => {
				Ok({ ..rgs, serials: SerialRegs.write32(rgs.serials, addr, val)? })
			}
			offset if (offset >= 0x200 and offset < 0x204) or (offset >= 0x208 and offset < 0x20C) => {
				Ok({ ..rgs, irq: IrqRegs.write32(rgs.irq, addr, val)? })
			}
			offset if (offset >= 0x204 and offset < 0x208) or (offset >= 0x20C and offset < 0x804) => {
				Ok({ ..rgs, system: SystemRegs.write32(rgs.system, addr, val)? })
			}
			_ => Ok(rgs)
		}
	}

	set_pressed : IoRegs, U16 -> IoRegs
	set_pressed = |rgs, pressed| {
		new_keys = KeyRegs.set_pressed(rgs.keys, pressed)
		updated = { ..rgs, keys: new_keys }
		check_key_irq(updated)
	}

	complete_serial_at : IoRegs, Instant -> IoRegs
	complete_serial_at = |rgs, at| {
		(serials, irq_mask) = SerialRegs.complete_at(rgs.serials, at)
		{ ..rgs, serials, irq: IrqRegs.hardware_request_interrupts(rgs.irq, irq_mask) }
	}

	complete_dma_write : IoRegs, U32, Instant, U8 -> Try(IoRegs, _)
	complete_dma_write = |rgs, aligned_addr, now, selection| {
		serials = if aligned_addr == 0x04000128 {
			SerialRegs.schedule_pending(rgs.serials, now)
		} else {
			rgs.serials
		}
		scheduled = DmaRegs.schedule_pending(rgs.dmas, now)
		(dmas, irq_mask) = DmaRegs.complete_unit(scheduled, selection)?
		irq = IrqRegs.hardware_request_interrupts(rgs.irq, irq_mask)
			|> IrqRegs.schedule_ime(now)
		Ok({ ..rgs, serials, dmas, irq })
	}

	apply_timer_result : IoRegs, Instant, TimerRegs, { overflow_mask : U8, irq_mask : U16 } -> Try((IoRegs, U8), _)
	apply_timer_result = |rgs, at, new_timers_rgs, masks| {
		(new_sound_rgs, fifo_requests) =
			SoundRegs.on_timer_overflow(rgs.sound, masks.overflow_mask)?
		# timer overflow + IRQ enabled -> its IF bit is set one cycle later
		# after 3 cycles, if IE and IME both allow it, signals an IRQ to the CPU
		# aligning with NBA ^
		new_irq_rgs = IrqRegs.request_timer_irq(rgs.irq, masks.irq_mask, at)
		new_dmas = DmaRegs.schedule_pending(DmaRegs.trigger_fifo(rgs.dmas, fifo_requests), at)
		Ok((
			{ ..rgs, timers: new_timers_rgs, sound: new_sound_rgs, irq: new_irq_rgs, dmas: new_dmas },
			masks.overflow_mask,
		))
	}

}

catch_read_side_effect : IoRegs, [Unchanged, Updated(SerialRegs)] -> [Unchanged, Updated(IoRegs)]
catch_read_side_effect = |rgs, reg| {
	match reg {
		Updated(new_reg) => Updated({ ..rgs, serials: new_reg })
		_ => Unchanged
	}
}

check_key_irq : IoRegs -> IoRegs
check_key_irq = |rgs| {
	(new_keys, should_request) = KeyRegs.poll_irq(rgs.keys)
	updated = { ..rgs, keys: new_keys }
	if (should_request) { ..updated, irq: IrqRegs.hardware_request_interrupts(rgs.irq, 0x1000) } else updated
}
