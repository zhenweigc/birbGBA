Golay :: [].{
	bytes3_to_u12_pair : (U8, U8, U8) -> (U16, U16)
	bytes3_to_u12_pair = |(b0, b1, b2)| {
		raw1 = b0.to_u16().bitwise_or(b1.bitwise_and(0b1111).to_u16().shl_wrap(8))
		raw2 = b1.to_u16().shr_wrap(4).bitwise_or(b2.to_u16().shl_wrap(4))
		(raw1, raw2)
	}

	u12_pair_to_bytes3 : (U16, U16) -> (U8, U8, U8)
	u12_pair_to_bytes3 = |(b0, b1)| {
		raw1 = b0.to_u8_wrap()
		raw2 = b0.shr_wrap(8).to_u8_wrap().bitwise_and(0b1111).bitwise_or(b1.to_u8_wrap().bitwise_and(0b1111).shl_wrap(4))
		raw3 = b1.shr_wrap(4).to_u8_wrap()
		(raw1, raw2, raw3)
	}

	# https://www.irig106.org/docs/106-15/appendixQ.pdf
	encode12 : U16 -> U32
	encode12 = |data| {
		filtered = data.bitwise_and(0b1111_1111_1111).to_u32()
		generator_matrix : List(U32)
		generator_matrix = [0xc75, 0x63b, 0xf68, 0x7b4, 0x3da, 0xd99, 0x6cd, 0x367, 0xdc6, 0xa97, 0x93e, 0x8eb]
		apply_matrix(generator_matrix, filtered, filtered.shl_wrap(12))
	}

	# why pick syndrome as func name? no idea what is IRIG thinking
	syndrome : U32 -> U16
	syndrome = |candidate| {
		parity_matrix : List(U32)
		parity_matrix = [0xA4F, 0xF68, 0x7B4, 0x3DA, 0x1ED, 0xAB9, 0xF13, 0xDC6, 0x6E3, 0x93E, 0x49F, 0xC75]
		lo = candidate.bitwise_and(0b1111_1111_1111)
		data = candidate.shr_wrap(12).bitwise_and(0b1111_1111_1111)
		apply_matrix(parity_matrix, lo, data).to_u16_wrap()
	}

	init_corrections : () -> Try(List([None, Some(U32)]), [OutOfBounds])
	init_corrections = || {
		add_correction = |lst, i| lst.set(syndrome(i).to_u64(), Some(i))
		init = List.repeat(None, 4096).set(0, Some(0))?
		one_err_encoding = List.repeat(1.U32, 24).map_with_index(|i, idx| i.shl_wrap(idx.to_u8_wrap()))
		two_err_encoding = one_err_encoding
			.map_with_index(
				|i, idx| one_err_encoding.drop_first(idx + 1)
					.map(|j| j.bitwise_or(i)),
			).join()
		three_err_encoding = two_err_encoding
			.map(
				|x| one_err_encoding.drop_first(32 - U32.count_leading_zero_bits(x).to_u64())
					.map(|y| y.bitwise_or(x)),
			).join()
		three_err_encoding.fold_try(
			two_err_encoding.fold_try(
				one_err_encoding.fold_try(init, add_correction)?,
				add_correction,
			)?,
			add_correction,
		)
	}

	correction_table : Try(List([None, Some(U32)]), [OutOfBounds])
	correction_table = init_corrections()

	decode12 : U32, List([None, Some(U32)]) -> Try(U16, [OutOfBounds, Uncorrectable])
	decode12 = |candidate, corrections| {
		match corrections.get(syndrome(candidate).to_u64())? {
			None => Err(Uncorrectable)
			Some(mask) => Ok(candidate.bitwise_xor(mask).shr_wrap(12).bitwise_and(0b1111_1111_1111).to_u16_wrap())
		}
	}

	encode_tri_u8 : (U8, U8, U8) -> (U8, U8, U8)
	encode_tri_u8 = |tri| {
		(lo, hi) = bytes3_to_u12_pair(tri)
		u12_pair_to_bytes3((encode12(lo).to_u16_wrap(), encode12(hi).to_u16_wrap()))
	}

	decode_tri_u8 : (U8, U8, U8),
	(U8, U8, U8),
	List([None, Some(U32)]) -> Try(
		(U8, U8, U8),
		[OutOfBounds, Uncorrectable],
	)
	decode_tri_u8 = |data, ecc, corrections| {
		(d0, d1) = bytes3_to_u12_pair(data)
		(e0, e1) = bytes3_to_u12_pair(ecc)
		lo = decode12(d0.to_u32().shl_wrap(12).bitwise_or(e0.to_u32()), corrections)?
		hi = decode12(d1.to_u32().shl_wrap(12).bitwise_or(e1.to_u32()), corrections)?
		Ok(u12_pair_to_bytes3((lo, hi)))
	}
}

apply_matrix : List(U32), U32, U32 -> U32
apply_matrix = |matrix, word, seed| matrix.fold_with_index(
	seed,
	|acc, row, i| {
		if ((11.U8).minus_wrap(i.to_u8_wrap()) |> word.shr_wrap() |> U32.bitwise_and(1)) == 1 {
			acc.bitwise_xor(row)
		} else acc
	},
)
