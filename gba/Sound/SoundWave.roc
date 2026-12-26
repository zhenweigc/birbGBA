import ../Utils/Bits
import SoundTypes

SoundWave :: {}.{
	wave_advance_phase : U16, U16, SoundTypes.WavePhase, U64, List(U8) -> SoundTypes.WavePhase
	wave_advance_phase = |sound3_cntl, sound3_cntx, phase, elapsed_cycles, wave_ram| {
		frequency_timer = phase.frequency_timer
		if elapsed_cycles < frequency_timer.to_u64() {
			return { ..phase, frequency_timer: frequency_timer.minus_wrap(elapsed_cycles.to_u32_wrap()) }
		}

		freq = Bits.get_seg_of_u16_certain(sound3_cntx, 0, 11)

		step_cycles = 8 * (2048 - freq).to_u64()
		remaining = if frequency_timer == 0 {
			step_cycles
		} else {
			frequency_timer.to_u64()
		}
		if (elapsed_cycles < remaining) return { ..phase, frequency_timer: (remaining.minus_wrap(elapsed_cycles)).to_u32_wrap() }

		extra = elapsed_cycles.minus_wrap(remaining)
		steps = 1 + extra // step_cycles
		# As of now we assume bit 6 of sound3_cntl does not reflect live status of the wave RAM
		# during duo banks mode; at least according to Jakly on 3DS it does not.
		# Wave RAM also appears static to the CPU
		# Again, I do not really know the actual behavior on real hardware; as fleroviux does not know this as well.
		mask = sound3_cntl.bitwise_and(0b10_0000).bitwise_or(0b1_1111).to_u64() # if bit 5 is set, then we should mod by 64. Elsewise 32
		pos = (phase.wave_position.to_u64() + steps - 1).bitwise_and(mask) # 0-31 or 0-63 depending on bit 5
		bank_offset = Bits.get_seg_of_u16_certain(sound3_cntl, 6, 1).to_u64() * 16
		byte_index = bank_offset.bitwise_xor(pos // 2) # pos // 2 -> if on nxt bank, 4th bit = 1
		sampled_byte = wave_ram.get(byte_index) ?? crash "Invalid wave RAM idx for PSG3"
		sampled_quad_bits =
			if (pos.is_odd()) sampled_byte.bitwise_and(0b1111) else sampled_byte.shr_wrap(4)

		{
			current_sample: sampled_quad_bits,
			wave_position: (pos + 1).bitwise_and(mask).to_u8_wrap(),
			frequency_timer: (step_cycles - extra.mod_by(step_cycles)).to_u32_wrap(),
		}
	}
}
