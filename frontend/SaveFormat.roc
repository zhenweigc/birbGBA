import Golay

import gba.Save

SaveFormat :: [].{
	encode_save_meta : List(U8), [Pending, Complete], U64 -> Try(List(U8), [InvalidEccLength])
	encode_save_meta = |ecc, state, byte_len| {
		if (ecc.len() != ecc_len_for(byte_len)) return Err(InvalidEccLength)
		header = "BGSV".to_utf8().append(1).append(if (state == Pending) 0 else 1)
		Ok(header.concat(ecc))
	}

	decode_save_meta : List(U8),
	U64 -> Try(
		List(U8),
		[
			InvalidMetaLength,
			InvalidMetaMagic,
			UnsupportedMetaVersion,
			InvalidMetaState,
			IncompleteSave,
			OutOfBounds,
		],
	)
	decode_save_meta = |meta, len_of_save| {
		if (meta.len() != (ecc_len_for(len_of_save).plus_wrap(6))) return Err(InvalidMetaLength)
		if (meta.take_first(4) != "BGSV".to_utf8()) return Err(InvalidMetaMagic)
		if (meta.get(4)? != 1) return Err(UnsupportedMetaVersion)
		if (meta.get(5)? == 0) return Err(IncompleteSave)
		if (meta.get(5)? > 1) return Err(InvalidMetaState)
		Ok(meta.drop_first(6))
	}

	ecc_len_for : U64 -> U64
	ecc_len_for = |byte_len| ((byte_len.plus_wrap(2)) // 3).times_wrap(3)

	gen_ecc_of_save : List(U8) -> List(U8)
	gen_ecc_of_save = |save| {
		(0..<save.len()).step_by(3).iter().fold(
			List.with_capacity(ecc_len_for(save.len())),
			|state, offset| {
				(e0, e1, e2) = Golay.encode_tri_u8((
					save.get(offset).ok_or(0),
					save.get(offset.plus_wrap(1)).ok_or(0),
					save.get(offset.plus_wrap(2)).ok_or(0),
				))
				state.append(e0).append(e1).append(e2)
			},
		)
	}

	repair_save : Save.Kind,
	List(U8),
	List(U8) -> Try(
		List(U8),
		[InvalidSaveLength, InvalidEccLength, Uncorrectable, OutOfBounds],
	)
	repair_save = |kind, save, ecc| {
		if (!Save.is_valid_save_len(kind, save.len())) return Err(InvalidSaveLength)
		if (ecc_len_for(save.len()) != ecc.len()) return Err(InvalidEccLength)
		corrections = Golay.correction_table?
		var $bytes = List.with_capacity(ecc.len())
		for offset in (0..<save.len()).step_by(3) {
			(c0, c1, c2) = Golay.decode_tri_u8(
				(
					save.get(offset).ok_or(0),
					save.get(offset.plus_wrap(1)).ok_or(0),
					save.get(offset.plus_wrap(2)).ok_or(0),
				),
				(
					ecc.get(offset)?,
					ecc.get(offset.plus_wrap(1))?,
					ecc.get(offset.plus_wrap(2))?,
				),
				corrections,
			)?
			$bytes = $bytes.append(c0).append(c1).append(c2)
		}
		Ok($bytes.take_first(save.len()))
	}
}
