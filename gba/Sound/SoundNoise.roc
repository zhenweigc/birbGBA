import ../Utils/Bits
import SoundTypes exposing [NoisePhase]

SoundNoise :: {}.{
	lfsr_step : U16, Bool -> { lfsr : U16, output_high : Bool }
	lfsr_step = |lsfr_old, short_mode| {
		output_high =
			Bits.get_ith_bit_u16_certain(lsfr_old, 0) == Bits.get_ith_bit_u16_certain(lsfr_old, 1)
		with_bit14 = lsfr_old.shr_wrap(1) |> Bits.set_ith_bit_u16_certain(14, output_high)
		lfsr = match short_mode {
			False => with_bit14
			True => Bits.set_ith_bit_u16_certain(with_bit14, 6, output_high)
		}
		{ lfsr, output_high }
	}

	noise_advance_phase : U16, U32, U16, Bool, U64 -> NoisePhase
	noise_advance_phase = |sound4_cnth, frequency_timer, lfsr, output_high, elapsed_cycles| {
		if elapsed_cycles < frequency_timer.to_u64() {
			return { frequency_timer: frequency_timer.minus_wrap(elapsed_cycles.to_u32_wrap()), lfsr, output_high }
		}
		step_cycles = noise_step_cycles(sound4_cnth).to_u64()
		remaining = if frequency_timer == 0 { # Upon call if we see 0
			step_cycles # Then this timer is not being reloaded with correct value
		} else { # As normal count down to 0 immediately puts step_cycles back
			frequency_timer.to_u64()
		}
		if elapsed_cycles < remaining {
			return { frequency_timer: (remaining.minus_wrap(elapsed_cycles)).to_u32_wrap(), lfsr, output_high }
		}

		extra = elapsed_cycles.minus_wrap(remaining)
		steps = 1 + extra // step_cycles
		initial = { lfsr, output_high }
		short_mode = Bits.get_ith_bit_u16_certain(sound4_cnth, 3)
		res =
			U64.until(0, steps).fold(initial, |acc, _| lfsr_step(acc.lfsr, short_mode))
		new_frequency_timer = (step_cycles - extra.mod_by(step_cycles)).to_u32_wrap()
		{ frequency_timer: new_frequency_timer, lfsr: res.lfsr, output_high: res.output_high }
	}

	# https://problemkaputt.de/gbatek-gba-sound-channel-4-noise.htm
	# 'Frequency = 524288 Hz / r / 2^(s+1) ;For r=0 assume r=0.5 instead'
	noise_step_cycles : U16 -> U32
	noise_step_cycles = |sound4_cnth| {
		r = Bits.get_seg_of_u16_certain(sound4_cnth, 0, 3).to_u32()
		s = Bits.get_seg_of_u16_certain(sound4_cnth, 4, 4).to_u8_wrap()
		if r == 0 {
			(32.U32).shl_wrap(s)
		} else {
			(64.U32 * r).shl_wrap(s)
		}
	}

}
