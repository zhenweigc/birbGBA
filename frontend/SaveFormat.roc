import gba.Save

SaveFormat :: [].{
	encode_save_meta : List(U8), [Pending, Complete], U64 -> Try(List(U8), [InvalidEccLength])
	encode_save_meta = |ecc, state, byte_len| {
		if (ecc.len() != Save.ecc_len_for(byte_len)) return Err(InvalidEccLength)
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
		if (meta.len() != (Save.ecc_len_for(len_of_save).plus_wrap(6))) return Err(InvalidMetaLength)
		if (meta.take_first(4) != "BGSV".to_utf8()) return Err(InvalidMetaMagic)
		if (meta.get(4)? != 1) return Err(UnsupportedMetaVersion)
		if (meta.get(5)? == 0) return Err(IncompleteSave)
		if (meta.get(5)? > 1) return Err(InvalidMetaState)
		Ok(meta.drop_first(6))
	}
}
