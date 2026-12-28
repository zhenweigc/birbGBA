import ../Utils/Golay
import SRAM
import EEPROM
import FLASH

Save := [SRAM(SRAM), EEPROM(EEPROM), FLASH(FLASH)].{
	Kind : [EEPROM, SRAM, FLASH(FLASH.Size), Unrecognized]
	SavedInfo : { time : U64, ecc : List(U8) }

	init : Kind -> Save
	init = |kind| {
		# Test ROMs? Well let us just shove SRAM into it to make sure it does not panic upon basic testings
		match kind {
			SRAM | Unrecognized => SRAM(SRAM.init())
			EEPROM => EEPROM(EEPROM.init())
			FLASH(size) => FLASH(FLASH.init(size))
		}
	}

	from_save : Kind, List(U8) -> Try(Save, [InvalidSaveLength])
	from_save = |kind, bytes| {
		match kind {
			SRAM | Unrecognized => Ok(SRAM(SRAM.from_save(bytes)?))
			EEPROM => Ok(EEPROM(EEPROM.from_save(bytes)?))
			FLASH(size) => Ok(FLASH(FLASH.from_save(size, bytes)?))
		}
	}

	detect_save_type : List(U8) -> Kind
	detect_save_type = |rom| {
		# No goto header magic :) Scan my little dude
		# https://problemkaputt.de/gbatek.htm#gbacartbackupids
		ids = [
			("EEPROM_V".to_utf8(), EEPROM),
			("SRAM_V".to_utf8(), SRAM),
			("SRAM_F_V".to_utf8(), SRAM),
			("FLASH_V".to_utf8(), FLASH(KiB64)),
			("FLASH512_V".to_utf8(), FLASH(KiB64)),
			("FLASH1M_V".to_utf8(), FLASH(KiB128)),
		]
		rom.fold_with_index_until(
			Unrecognized,
			|state, _, i| {
				if i.mod_by(4) == 0 {
					# Stolen from NBA GetBackupType()
					chunk = rom.sublist({ start: i, len: 10 })
					match ids.find_first(|(prefix, _)| chunk.starts_with(prefix)) {
						Ok((_, kind)) => Break(kind)
						Err(NotFound) => Continue(state)
					}
				} else {
					Continue(state)
				}
			},
		)
	}

	get_saved : Save -> [None, Some(SavedInfo)]
	get_saved = |sav| {
		match sav {
			SRAM(x) => SRAM.get_saved(x)
			EEPROM(y) => EEPROM.get_saved(y)
			FLASH(z) => FLASH.get_saved(z)
		}
	}

	mark_saved : Save, [None, Some(SavedInfo)] -> Save
	mark_saved = |sav, given| {
		match sav {
			SRAM(x) => SRAM(SRAM.set_saved(x, given))
			EEPROM(y) => EEPROM(EEPROM.set_saved(y, given))
			FLASH(z) => FLASH(FLASH.set_saved(z, given))
		}
	}

	bytes_for_save : Save -> [None, Some(List(U8))]
	bytes_for_save = |sav| match sav {
		SRAM(s) => Some(SRAM.get_bytes(s))
		EEPROM(e) => EEPROM.bytes_for_save(e)
		FLASH(f) => Some(FLASH.get_bytes(f))
	}

	read_gamepak_ram8 : Save, U32 -> Try(U8, [OutOfBounds])
	read_gamepak_ram8 = |sav, offset| {
		match sav {
			SRAM(sram) => SRAM.read8(sram, offset)
			EEPROM(_) => Ok(0xFF) # Magic value, but NBA and mGBA does rtn this, so....
			FLASH(f) => FLASH.read8(f, offset)
		}
	}

	write_gamepak_ram8 : Save, U32, U8 -> Try(Save, [OutOfBounds])
	write_gamepak_ram8 = |sav, offset, byte| {
		match sav {
			SRAM(sram) => Ok(SRAM(SRAM.write8(sram, offset, byte)?))
			EEPROM(_) => Ok(sav) # No SRAM, no write.
			FLASH(f) => Ok(FLASH(FLASH.write8(f, offset, byte)?))
		}
	}

	ecc_len_for : U64 -> U64
	ecc_len_for = |byte_len| ((byte_len.plus_wrap(2)) // 3).times_wrap(3)

	gen_ecc_of_save : List(U8) -> List(U8)
	gen_ecc_of_save = |save| {
		save.chunks_of(3).fold(
			[],
			|state, x| {
				(e0, e1, e2) = Golay.encode_tri_u8((
					x.get(0).ok_or(0),
					x.get(1).ok_or(0),
					x.get(2).ok_or(0),
				))
				state.append(e0).append(e1).append(e2)
			},
		)
	}

	repair_save : Kind,
	List(U8),
	List(U8) -> Try(
		List(U8),
		[InvalidSaveLength, InvalidEccLength, Uncorrectable, OutOfBounds],
	)
	repair_save = |kind, save, ecc| {
		match kind {
			SRAM | Unrecognized => {
				if (!SRAM.is_valid_save_len(save.len())) return Err(InvalidSaveLength)
			}
			EEPROM => {
				if (!EEPROM.is_valid_save_len(save.len())) return Err(InvalidSaveLength)
			}
			FLASH(_) => {
				if (!FLASH.is_valid_save_len(save.len())) return Err(InvalidSaveLength)
			}
		}
		if (ecc_len_for(save.len()) != ecc.len()) return Err(InvalidEccLength)
		corrections = Golay.init_corrections()?
		Ok(
			save.chunks_of(3).fold_try(
				{ offset: 0, bytes: [] },
				|state, x| {
					(c0, c1, c2) = Golay.decode_tri_u8(
						(
							x.get(0).ok_or(0),
							x.get(1).ok_or(0),
							x.get(2).ok_or(0),
						),
						(
							ecc.get(state.offset)?,
							ecc.get(state.offset.plus_wrap(1))?,
							ecc.get(state.offset.plus_wrap(2))?,
						),
						corrections,
					)?
					Ok({ bytes: state.bytes.append(c0).append(c1).append(c2), offset: state.offset.plus_wrap(3) })
				},
			)?.bytes.take_first(save.len()),
		)
	}

}
