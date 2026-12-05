import Bits
import SoundTypes

SoundMix :: {}.{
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
}
