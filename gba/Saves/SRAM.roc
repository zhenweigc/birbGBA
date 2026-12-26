SRAM :: {
	bytes : List(U8),
	saved : [None, Some({ time : U64, ecc : List(U8) })],
}.{
	init : () -> SRAM
	init = || { bytes: List.repeat(0xFF, 0x8000), saved: None }

	get_bytes : SRAM -> List(U8)
	get_bytes = |s| s.bytes

	get_saved : SRAM -> [None, Some({ time : U64, ecc : List(U8) })]
	get_saved = |s| s.saved

	is_valid_save_len : U64 -> Bool
	is_valid_save_len = |len| len == 32768

	read8 : SRAM, U32 -> Try(U8, [OutOfBounds])
	read8 = |sram, offset| (sram.bytes).get(offset.bitwise_and(0x7FFF).to_u64())

	write8 : SRAM, U32, U8 -> Try(SRAM, [OutOfBounds])
	write8 = |sram, offset, val| Ok({ ..sram, bytes: sram.bytes.set(offset.bitwise_and(0x7FFF).to_u64(), val)? })

	set_saved : SRAM, [None, Some({ time : U64, ecc : List(U8) })] -> SRAM
	set_saved = |sram, given| { ..sram, saved: given }

	from_save : List(U8) -> Try(SRAM, [InvalidSaveLength])
	from_save = |bytes| {
		if (!is_valid_save_len(bytes.len())) return Err(InvalidSaveLength)
		Ok({ bytes: bytes, saved: None })
	}
}
