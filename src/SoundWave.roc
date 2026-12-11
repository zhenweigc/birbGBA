import Bits
import SoundTypes

SoundWave :: {}.{
	wave_advance_phase : U16, U16, SoundTypes.WavePhase, U64, List(U8) -> SoundTypes.WavePhase
	wave_advance_phase = |sound3_cntl, sound3_cntx, phase, elapsed_cycles, wave_ram| {
		frequency_timer = phase.frequency_timer
		if elapsed_cycles < frequency_timer.to_u64() {
			return { ..phase, frequency_timer: frequency_timer - elapsed_cycles.to_u32_wrap() }
		}

		freq = Bits.get_seg_of_u16_certain(sound3_cntx, 0, 11)

		step_cycles = 8 * (2048 - freq).to_u64()
		remaining = if frequency_timer == 0 {
			step_cycles
		} else {
			frequency_timer.to_u64()
		}
		if (elapsed_cycles < remaining) return { ..phase, frequency_timer: (remaining - elapsed_cycles).to_u32_wrap() }

		extra = elapsed_cycles - remaining
		steps = 1 + extra // step_cycles
		pos = (phase.wave_position.to_u64() + steps - 1).mod_by(32)
		bank_for_psg3 = Bits.get_seg_of_u16_certain(sound3_cntl, 6, 1).to_u64()
		byte_index = 16 * bank_for_psg3 + pos // 2
		sampled_byte = wave_ram.get(byte_index) ?? crash "Invalid wave RAM idx for PSG3"
		sampled_quad_bits =
			if (pos.is_odd()) sampled_byte.bitwise_and(0b1111) else sampled_byte.shr_wrap(4)

		{
			current_sample: sampled_quad_bits,
			wave_position: (pos + 1).mod_by(32).to_u8_wrap(),
			frequency_timer: (step_cycles - extra.mod_by(step_cycles)).to_u32_wrap(),
		}
	}
}
