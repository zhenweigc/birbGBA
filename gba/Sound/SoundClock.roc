import ../Utils/Bits

SoundClock :: {}.{
	# Count GBA sample boundaries in (from, now]; both U64 are cpu cycles
	# Split the interval if soundbias is NOT same value in (from, Now]!
	pcm_timing_between : U64, U64, U16 -> { frames : U64, period_cycles : U64, cycles_to_first : U64 }
	pcm_timing_between = |from, now, sound_bias| {
		period_cycles = sample_period_cycles(sound_bias)
		frames = (now // period_cycles) - (from // period_cycles)
		cycles_to_first = period_cycles - from.mod_by(period_cycles)
		{ frames, period_cycles, cycles_to_first }
	}
}

sample_period_cycles : U16 -> U64
sample_period_cycles = |sound_bias| {
	match Bits.get_seg_of_u16_certain(sound_bias, 14, 2) {
		0 => 512 # 32768 Hz
		1 => 256 # 65536 Hz
		2 => 128 # 131072 Hz
		_ => 64 # 262144 Hz
	}
}
