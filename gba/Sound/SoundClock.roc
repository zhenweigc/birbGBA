import ../Utils/Bits
import ../Cycles exposing [Duration, Instant]

SoundClock :: {}.{
	# Count GBA sample boundaries in (from, now];
	# Split the interval if soundbias is NOT same value in (from, Now]!
	pcm_timing_between : Instant,
	Instant,
	U16 -> {
		frames : U64,
		period_cycles : Duration,
		cycles_to_first : Duration,
	}
	pcm_timing_between = |from, now, sound_bias| {
		period_cycles = sample_period_cycles(sound_bias)
		frames = now.div_trunc_by(period_cycles) - from.div_trunc_by(period_cycles)
		cycles_to_first = period_cycles - from.mod_by(period_cycles)
		{ frames, period_cycles, cycles_to_first }
	}
}

sample_period_cycles : U16 -> Duration
sample_period_cycles = |sound_bias| {
	match Bits.get_seg_of_u16_certain(sound_bias, 14, 2) {
		0 => 512 # 32768 Hz
		1 => 256 # 65536 Hz
		2 => 128 # 131072 Hz
		_ => 64 # 262144 Hz
	}
		|> Duration.from_u64
}
