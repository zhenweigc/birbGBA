import ../Memory/BusTypes exposing [Width]
import ../Cycles exposing [Instant]
import SoundTypes exposing [FifoRequests, PcmSpan, StereoSample]
import SoundState
import SoundMix
import SoundClock

SoundRegs :: {
	state : Box(SoundState),
}.{
	init : () -> SoundRegs
	init = || { state: Box.box(SoundState.init()) }

	read_bus8 : SoundRegs, U32 -> Try({ val : U8, device_mask : U8 }, [UnsupportedIORegOffset(U32), OutOfBounds])
	read_bus8 = |rgs, addr| {
		match addr {
			offset if (offset >= 0x8C and offset < 0x90)
				or (offset >= 0xA0 and offset < 0xB0) => Ok({ val: 0, device_mask: 0 })
			_ => Ok({ val: read8(rgs, addr)?, device_mask: U8.highest })
		}
	}

	read_bus16 : SoundRegs, U32 -> Try({ val : U16, device_mask : U16 }, [UnsupportedIORegOffset(U32), OutOfBounds])
	read_bus16 = |rgs, addr| {
		match addr {
			offset if ((offset >= 0x8C and offset < 0x90) or (offset >= 0xA0 and offset < 0xB0))
				and offset.mod_by(2) == 0 => Ok({ val: 0, device_mask: 0 })
			_ => Ok({ val: read16(rgs, addr)?, device_mask: U16.highest })
		}
	}

	read_bus32 : SoundRegs, U32 -> Try({ val : U32, device_mask : U32 }, [UnsupportedIORegOffset(U32), OutOfBounds])
	read_bus32 = |rgs, addr| {
		match addr {
			0x8C | 0xA0 | 0xA4 | 0xA8 | 0xAC => Ok({ val: 0, device_mask: 0 })
			_ => Ok({ val: read32(rgs, addr)?, device_mask: U32.highest })
		}
	}

	write8 : SoundRegs, U32, U8 -> Try(SoundRegs, [UnsupportedIORegOffset(U32), OutOfBounds])
	write8 = |rgs, addr, val| {
		state = Box.unbox(rgs.state)
		if (unchanged_write(addr, W8, !SoundState.master_enabled(state))) return Ok(rgs)
		new_state = SoundState.write8(state, addr, val)?
		Ok({ state: Box.box(new_state) })
	}

	write16 : SoundRegs, U32, U16 -> Try(SoundRegs, [UnsupportedIORegOffset(U32), OutOfBounds])
	write16 = |rgs, addr, val| {
		state = Box.unbox(rgs.state)
		if (unchanged_write(addr, W16, !SoundState.master_enabled(state))) return Ok(rgs)
		new_state = SoundState.write16(state, addr, val)?
		Ok({ state: Box.box(new_state) })
	}

	write32 : SoundRegs, U32, U32 -> Try(SoundRegs, [UnsupportedIORegOffset(U32), OutOfBounds])
	write32 = |rgs, addr, val| {
		state = Box.unbox(rgs.state)
		if (unchanged_write(addr, W32, !SoundState.master_enabled(state))) return Ok(rgs)
		new_state = SoundState.write32(state, addr, val)?
		Ok({ state: Box.box(new_state) })
	}

	on_timer_overflow : SoundRegs, U8 -> Try((SoundRegs, FifoRequests), [OutOfBounds])
	on_timer_overflow = |rgs, overflow_mask| {
		if (overflow_mask.bitwise_and(3) == 0) return Ok((rgs, { fifo_a: False, fifo_b: False }))

		state = Box.unbox(rgs.state)
		if SoundState.fifo_timer_mask(state).bitwise_and(overflow_mask) == 0 {
			return Ok((rgs, { fifo_a: False, fifo_b: False }))
		}

		(new_state, requests) =
			SoundState.on_timer_overflow(state, overflow_mask)?
		Ok(({ state: Box.box(new_state) }, requests))
	}

	fifo_timer_mask : SoundRegs -> U8
	fifo_timer_mask = |rgs| SoundState.fifo_timer_mask(Box.unbox(rgs.state))

	collect_pcm_between : SoundRegs, Instant, Instant, List(PcmSpan) -> (SoundRegs, List(PcmSpan))
	collect_pcm_between = |rgs, from, now, pending| {
		unboxed_state = Box.unbox(rgs.state)
		bias = SoundState.get_sound_bias(unboxed_state)
		timing = SoundClock.pcm_timing_between(from, now, bias)
		elapsed_cycles = now.since(from)
		if timing.frames == 0 {
			return (
				{ state: SoundState.advance_psg(unboxed_state, elapsed_cycles) |> Box.box },
				pending,
			)
		}
		direct = direct_sample(unboxed_state)

		if !SoundState.psg_needs_clock(unboxed_state) {
			return (
				{ state: SoundState.advance_psg(unboxed_state, elapsed_cycles) |> Box.box },
				pending.append({ frames: timing.frames, period_cycles: timing.period_cycles, sample: direct }),
			)
		}

		var $frame_left = timing.frames - 1
		var $state = SoundState.advance_psg(unboxed_state, timing.cycles_to_first)
		mixed_stereo =
			direct |> SoundMix.mix_stereo(psg_sample($state))
		var $sampled =
			pending.append({ frames: 1, period_cycles: timing.period_cycles, sample: mixed_stereo })

		while $frame_left > 0 {
			$state = SoundState.advance_psg($state, timing.period_cycles)
			sample =
				direct |> SoundMix.mix_stereo(psg_sample($state))
			$sampled =
				$sampled.append({ frames: 1, period_cycles: timing.period_cycles, sample })
			$frame_left = $frame_left - 1
		}
		$state = SoundState.advance_psg($state, now.mod_by(timing.period_cycles))
		({ state: Box.box($state) }, $sampled)
	}

	write_may_change_pcm : U32, Width -> Bool
	write_may_change_pcm = |offset, width| {
		match offset { # 0x61 has no write in effect; 0x66/67/6A/6B/6E/6F are not used
			0x60 | 0x62 | 0x63 | 0x64 | 0x65 | 0x68 | 0x69 | 0x6C | 0x6D | 0x70 | 0x72 | 0x73 | 0x74 | 0x75
			if width == W8 => True
			0x78 | 0x79 | 0x7C | 0x7D | 0x80 | 0x81 | 0x82 | 0x83 | 0x84 | 0x88 | 0x89
			if width == W8 => True
			0x90 | 0x91 | 0x92 | 0x93 | 0x94 | 0x95 | 0x96 | 0x97 | 0x98 | 0x99 | 0x9A | 0x9B | 0x9C | 0x9D | 0x9E | 0x9F
			if width == W8 => True
			0x60 | 0x62 | 0x64 | 0x68 | 0x6C | 0x70 | 0x72 | 0x74 | 0x78 | 0x7C | 0x80 | 0x82 | 0x84 | 0x88
			if width == W16 => True
			0x90 | 0x92 | 0x94 | 0x96 | 0x98 | 0x9A | 0x9C | 0x9E
			if width == W16 => True
			0x60 | 0x64 | 0x68 | 0x6C | 0x70 | 0x74 | 0x78 | 0x7C | 0x80 | 0x84 | 0x88
			if width == W32 => True
			0x90 | 0x94 | 0x98 | 0x9C
			if width == W32 => True
			_ => False
		}
	}
}

direct_sample : SoundState -> StereoSample
direct_sample = |state| SoundState.direct_mix_input(state) |> SoundMix.mix_direct

psg_sample : SoundState -> StereoSample
psg_sample = |state| SoundState.psg_mix_input(state) |> SoundMix.mix_psg

read8 : SoundRegs, U32 -> Try(U8, [UnsupportedIORegOffset(U32), OutOfBounds])
read8 = |rgs, addr| {
	match addr {
		0x61 | 0x64 | 0x66 | 0x67 | 0x6A | 0x6B | 0x6C | 0x6E | 0x6F => Ok(0)
		0x71 | 0x72 | 0x74 | 0x76 | 0x77 | 0x78 | 0x7A | 0x7B | 0x7E | 0x7F => Ok(0)
		0x85 | 0x86 | 0x87 => Ok(0)
		offset if offset >= 0x8A and offset < 0x90 => Ok(0)
		_ => SoundState.read8(Box.unbox(rgs.state), addr)
	}
}

read16 : SoundRegs, U32 -> Try(U16, [UnsupportedIORegOffset(U32), OutOfBounds])
read16 = |rgs, addr| {
	match addr {
		0x66 | 0x6A | 0x6E => Ok(0)
		0x76 | 0x7A | 0x7E => Ok(0)
		0x86 | 0x8A | 0x8C | 0x8E => Ok(0)
		_ => SoundState.read16(Box.unbox(rgs.state), addr)
	}
}

read32 : SoundRegs, U32 -> Try(U32, [UnsupportedIORegOffset(U32), OutOfBounds])
read32 = |rgs, addr| if (addr == 0x8C) Ok(0) else SoundState.read32(Box.unbox(rgs.state), addr)

# No point of unbox if the write in section explicitly returns same rgs
unchanged_write : U32, Width, Bool -> Bool
unchanged_write = |addr, width, master_off| {
	match width {
		W8 => match addr {
			0x66 | 0x67 | 0x6A | 0x6B | 0x6E | 0x6F | 0x76 | 0x77 | 0x7A | 0x7B | 0x7E | 0x7F | 0x85 | 0x86 | 0x87
				=> True
			x if x >= 0x8A and x < 0x90 => True
			x if x >= 0xA8 and x < 0xB0 => True
			x if (x >= 0x60 and x <= 0x81) or (x >= 0xA0 and x < 0xA8) => master_off
			_ => False
		}
		W16 => match addr {
			0x66 | 0x6A | 0x6E | 0x76 | 0x7A | 0x7E | 0x86 | 0x8A | 0x8C | 0x8E | 0xA8 | 0xAA | 0xAC | 0xAE => True
			x if ((x >= 0x60 and x <= 0x80) or (x >= 0xA0 and x < 0xA8)) and x.mod_by(2) == 0 => master_off
			_ => False
		}
		W32 => match addr {
			0xA8 | 0xAC | 0x8C => True
			x if ((x >= 0x60 and x < 0x80) or (x >= 0xA0 and x < 0xA8)) and x.mod_by(4) == 0 => master_off
			_ => False
		}
	}
}
