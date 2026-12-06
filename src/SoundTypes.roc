SoundTypes :: {}.{
	DirectMixInput : { fifo_a_sample : U8, fifo_b_sample : U8, cnt_h : U16, master_on : Bool }
	Sound2MixInput : { level : U8, cnt_l : U16, cnt_h : U16, master_on : Bool }
	StereoSample : { left : I16, right : I16 }
	FifoRequests : { fifo_a : Bool, fifo_b : Bool }
	PcmSpan : { frames : U64, period_cycles : U64, sample : StereoSample }
}
