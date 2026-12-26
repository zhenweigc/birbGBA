import ../Utils/Bits

SoundSquare :: {}.{
	square_advance_phase : U16, U32, U8, U64 -> { frequency_timer : U32, duty_position : U8 }
	square_advance_phase = |freq_reg, frequency_timer, duty_position, elapsed_cycles| {
		if elapsed_cycles < frequency_timer.to_u64() {
			return { frequency_timer: frequency_timer.minus_wrap(elapsed_cycles.to_u32_wrap()), duty_position }
		}
		step_cycles = square_step_cycles(freq_reg).to_u64()
		remaining = if frequency_timer == 0 {
			step_cycles
		} else {
			frequency_timer.to_u64()
		}
		if (elapsed_cycles < remaining) return { frequency_timer: (remaining.minus_wrap(elapsed_cycles)).to_u32_wrap(), duty_position }

		extra = elapsed_cycles.minus_wrap(remaining)
		steps = 1 + extra // step_cycles
		new_duty_position = (duty_position.to_u64() + steps).mod_by(8).to_u8_wrap()
		new_frequency_timer = (step_cycles - extra.mod_by(step_cycles)).to_u32_wrap()
		{ frequency_timer: new_frequency_timer, duty_position: new_duty_position }
	}

	square_duty_high : U8, U8 -> Bool
	square_duty_high = |duty_cycle, duty_position| {
		# Directly stolen for audio.c of mGBA; _squareChannelDuty
		match duty_cycle {
			0 => duty_position == 7
			1 => duty_position == 0 or duty_position == 7
			2 => duty_position == 0 or duty_position >= 5
			_ => duty_position > 0 and duty_position < 7
		}
	}
}

square_step_cycles : U16 -> U32 # https://problemkaputt.de/gbatek-gba-sound-channel-1-tone-sweep.htm
square_step_cycles = |freq_reg| { # Say we want 256hz sound, then 16777216/(256 * 8) = 8192 cycle per sound step
	freq = Bits.get_seg_of_u16_certain(freq_reg, 0, 11).to_u32()
	16 * (2048 - freq)
}
