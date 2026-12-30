import ../Cycles exposing [Duration]

SoundTypes :: {}.{
	DirectMixInput : { fifo_a_sample : U8, fifo_b_sample : U8, cnt_h : U16, master_on : Bool }
	PsgMixInput : {
		sound1_level : U8,
		sound2_level : U8,
		sound3_level : U8,
		sound4_level : U8,
		cnt_l : U16,
		cnt_h : U16,
		master_on : Bool,
	}
	StereoSample : { left : I16, right : I16 }
	FifoRequests : { fifo_a : Bool, fifo_b : Bool }
	PcmSpan : { frames : U64, period_cycles : Duration, sample : StereoSample }
	EnvelopeState : { current_volume : U8, envelope_timer : U8, envelope_running : Bool }
	NoisePhase : { frequency_timer : Duration, lfsr : U16, output_high : Bool }
	WavePhase : { frequency_timer : Duration, wave_position : U8, current_sample : U8 }
}
