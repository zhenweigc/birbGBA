Bits :: {}.{
	get_ith_bit_u8_certain : U8, U8 -> Bool
	get_ith_bit_u8_certain = get_ith_bit_certain

	get_ith_bit_u16_certain : U16, U8 -> Bool
	get_ith_bit_u16_certain = get_ith_bit_certain

	get_ith_bit_u32_certain : U32, U8 -> Bool
	get_ith_bit_u32_certain = get_ith_bit_certain

	get_seg_of_u8_certain : U8, U8, U8 -> U8
	get_seg_of_u8_certain = |i, lsb, len| get_seg_certain(i, lsb, len, 8)

	get_seg_of_u16_certain : U16, U8, U8 -> U16
	get_seg_of_u16_certain = |i, lsb, len| get_seg_certain(i, lsb, len, 16)

	get_seg_of_u32_certain : U32, U8, U8 -> U32
	get_seg_of_u32_certain = |i, lsb, len| get_seg_certain(i, lsb, len, 32)

	set_ith_bit_u16_certain : U16, U8, Bool -> U16
	set_ith_bit_u16_certain = |i, idx, enable| set_ith_bit_certain(i, idx, enable)

	set_ith_bit_u32_certain : U32, U8, Bool -> U32
	set_ith_bit_u32_certain = |i, idx, enable| set_ith_bit_certain(i, idx, enable)

	bits_match_16 : U16, U16, U16 -> Bool
	bits_match_16 = |i, mask, target| bits_match(i, mask, target)

	bits_match_32 : U32, U32, U32 -> Bool
	bits_match_32 = |i, mask, target| bits_match(i, mask, target)

	bits_match_64 : U64, U64, U64 -> Bool
	bits_match_64 = |i, mask, target| bits_match(i, mask, target)

	replace_masked_u16 : U16, U16, U16 -> U16
	replace_masked_u16 = |old, mask, value| replace_masked(old, mask, value)

	replace_masked_u32 : U32, U32, U32 -> U32
	replace_masked_u32 = |old, mask, value| replace_masked(old, mask, value)

	combine_u16 : U16, U16 -> U32
	combine_u16 = |lo, hi| lo.to_u32().bitwise_or(hi.to_u32().shl_wrap(16))

	replace_byte : U16, Bool, U8 -> U16
	replace_byte = |old_val, isHi, incoming_val| {
		if isHi {
			incoming_val.to_u16().shl_wrap(8).bitwise_or(old_val.bitwise_and(0b1111_1111))
		} else {
			incoming_val.to_u16().bitwise_or(old_val.bitwise_and(0b1111_1111_0000_0000))
		}
	}

	rotate_right_u32 : U32, U8 -> U32
	rotate_right_u32 = |i, j| {
		tmp = j % 32
		if (tmp == 0) i else i.shr_wrap(tmp).bitwise_or(i.shl_wrap(U8.minus_wrap(32, tmp)))
	}

	signed_extend_u32 : U32, U8 -> U32
	signed_extend_u32 = |val, e| {
		if (e == 0 or e >= 32) return val
		if (Bits.get_ith_bit_u32_certain(val, e - 1)) return val.bitwise_or(U32.highest.shl_wrap(e))
		val
	}

	arithmetic_shift_right : U32, U8 -> U32
	arithmetic_shift_right = |i, j| i.to_i32_wrap().shr_wrap(j.min(31)).to_u32_wrap()

	add_with_carry : U32, U32, Bool -> { val : U32, carry : Bool, overflow : Bool }
	add_with_carry = |i, j, b| {
		c = if (b) 1 else 0
		partial = U32.to_u64(i) + U32.to_u64(j) + U32.to_u64(c)
		res = U64.to_u32_wrap(partial)
		{
			val: res,
			carry: partial > U32.to_u64(U32.highest),
			overflow: I64.to_i32_try(
				I32.to_i64(U32.to_i32_wrap(i)) +
					I32.to_i64(U32.to_i32_wrap(j)) +
					U32.to_i64(c),
			).is_err(),
		}
	}
}

get_ith_bit_certain : input, U8 -> Bool
	where [
		input.shr_wrap : input, U8 -> input,
		input.bitwise_and : input, input -> input,
		input.is_eq : input, input -> Bool,
		input.from_numeral : Numeral -> Try(input, [InvalidNumeral(Str)]),
	]
get_ith_bit_certain = |i, j| i.shr_wrap(j).bitwise_and(1) != 0

get_seg_certain : input, U8, U8, U8 -> input
	where [
		input.shr_wrap : input, U8 -> input,
		input.shl_wrap : input, U8 -> input,
	]
get_seg_certain = |i, lsb, len, width| {
	tmp = width - len
	i.shr_wrap(lsb).shl_wrap(tmp).shr_wrap(tmp)
}

set_ith_bit_certain : input, U8, Bool -> input
	where [
		input.shl_wrap : input, U8 -> input,
		input.bitwise_and : input, input -> input,
		input.bitwise_or : input, input -> input,
		input.bitwise_not : input -> input,
		input.from_numeral : Numeral -> Try(input, [InvalidNumeral(Str)]),
	]
set_ith_bit_certain = |i, idx, enable| {
	one : input
	one = 1
	mask = one.shl_wrap(idx)
	if (enable) i.bitwise_or(mask) else i.bitwise_and(mask.bitwise_not())
}

bits_match : input, input, input -> Bool
	where [
		input.bitwise_and : input, input -> input,
		input.is_eq : input, input -> Bool,
	]
bits_match = |i, mask, target| i.bitwise_and(mask) == target

replace_masked : input, input, input -> input
	where [
		input.bitwise_and : input, input -> input,
		input.bitwise_or : input, input -> input,
		input.bitwise_not : input -> input,
	]
replace_masked = |old, mask, value| {
	old.bitwise_and(mask.bitwise_not()) |> value.bitwise_and(mask).bitwise_or()
}
