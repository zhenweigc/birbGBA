import ../Utils/Bits
import SoundTypes

SoundMix :: {}.{
	mix_stereo : SoundTypes.StereoSample, SoundTypes.StereoSample -> SoundTypes.StereoSample
	mix_stereo = |s1, s2| {
		{ left: s1.left.plus_wrap(s2.left), right: s1.right.plus_wrap(s2.right) }
	}

	mix_direct : SoundTypes.DirectMixInput -> SoundTypes.StereoSample
	mix_direct = |dmi| {
		if (!dmi.master_on) return { left: 0, right: 0 }
		sample_a = dmi.fifo_a_sample.to_i8_wrap().to_i16()
		sample_b = dmi.fifo_b_sample.to_i8_wrap().to_i16()

		a_vol = if (Bits.get_ith_bit_u16_certain(dmi.cnt_h, 2)) 4.I16 else 2
		b_vol = if (Bits.get_ith_bit_u16_certain(dmi.cnt_h, 3)) 4.I16 else 2

		scaled_a = a_vol.times_wrap(sample_a)
		scaled_b = b_vol.times_wrap(sample_b)

		left = (if (Bits.get_ith_bit_u16_certain(dmi.cnt_h, 9)) scaled_a else 0.I16)
			+ (if (Bits.get_ith_bit_u16_certain(dmi.cnt_h, 13)) scaled_b else 0.I16)
		right = (if (Bits.get_ith_bit_u16_certain(dmi.cnt_h, 8)) scaled_a else 0.I16)
			+ (if (Bits.get_ith_bit_u16_certain(dmi.cnt_h, 12)) scaled_b else 0.I16)
		{ left, right }
	}

	mix_psg : SoundTypes.PsgMixInput -> SoundTypes.StereoSample
	mix_psg = |psg_in| {
		if (!psg_in.master_on) return { left: 0, right: 0 }
		route1 = route_sound1(psg_in.sound1_level, psg_in.cnt_l)
		route2 = route_sound2(psg_in.sound2_level, psg_in.cnt_l)
		route3 = route_sound3(psg_in.sound3_level, psg_in.cnt_l)
		route4 = route_sound4(psg_in.sound4_level, psg_in.cnt_l)
		mix_stereo(route1, route2)
			|> mix_stereo(route3)
			|> mix_stereo(route4)
			|> apply_psg_volume(psg_in.cnt_l)
			|> apply_psg_ratio(psg_in.cnt_h)
	}

	route_sound1 : U8, U16 -> SoundTypes.StereoSample
	route_sound1 = |level, sound_cnt_l| {
		left = if ((Bits.get_ith_bit_u16_certain(sound_cnt_l, 12))) level.to_i16() else 0
		right = if (Bits.get_ith_bit_u16_certain(sound_cnt_l, 8)) level.to_i16() else 0
		{ left, right }
	}

	route_sound2 : U8, U16 -> SoundTypes.StereoSample
	route_sound2 = |level, sound_cnt_l| {
		left = if ((Bits.get_ith_bit_u16_certain(sound_cnt_l, 13))) level.to_i16() else 0
		right = if (Bits.get_ith_bit_u16_certain(sound_cnt_l, 9)) level.to_i16() else 0
		{ left, right }
	}

	route_sound3 : U8, U16 -> SoundTypes.StereoSample
	route_sound3 = |level, sound_cnt_l| {
		left = if ((Bits.get_ith_bit_u16_certain(sound_cnt_l, 14))) level.to_i16() else 0
		right = if (Bits.get_ith_bit_u16_certain(sound_cnt_l, 10)) level.to_i16() else 0
		{ left, right }
	}

	route_sound4 : U8, U16 -> SoundTypes.StereoSample
	route_sound4 = |level, sound_cnt_l| {
		left = if ((Bits.get_ith_bit_u16_certain(sound_cnt_l, 15))) level.to_i16() else 0
		right = if (Bits.get_ith_bit_u16_certain(sound_cnt_l, 11)) level.to_i16() else 0
		{ left, right }
	}
}

apply_psg_volume : SoundTypes.StereoSample, U16 -> SoundTypes.StereoSample
apply_psg_volume = |routed, sound_cnt_l| {
	left = Bits.get_seg_of_u16_certain(sound_cnt_l, 4, 3).to_u8_wrap().to_i16()
		|> I16.plus_wrap(1)
		|> I16.times_wrap(routed.left)
	right = Bits.get_seg_of_u16_certain(sound_cnt_l, 0, 3).to_u8_wrap().to_i16()
		|> I16.plus_wrap(1)
		|> I16.times_wrap(routed.right)
	{ left, right }
}

apply_psg_ratio : SoundTypes.StereoSample, U16 -> SoundTypes.StereoSample
apply_psg_ratio = |sample, sound_cnt_h| {
	(left, right) = match Bits.get_seg_of_u16_certain(sound_cnt_h, 0, 2) {
		0 => (sample.left // 2, sample.right // 2)
		1 => return sample
		2 => (sample.left.times_wrap(2), sample.right.times_wrap(2))
		_ => (sample.left.times_wrap(4), sample.right.times_wrap(4)) # Banned by the manual, follow mGBA here.
	}
	{ left, right }
}
