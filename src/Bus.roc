import MemoryRegion
import IoRegs
import SystemRegs
import Bits
import BusTypes
import BusSignals
import DisplayRegs
import Save
import SRAM
import EEPROM

ReadResult(val_type, type) : {
	val : val_type,
	state : [Unchanged, Updated(Box(type))], # Put the bus struct on heap rather than stack
	signal : BusSignals,
}

ViewReadResult(val_type) : [
	NeedsSlow,
	Value({ val : val_type, latch_update : BusSignals.LatchUpdate }),
]

Bus := {
	ewram : List(U8),
	iwram : List(U8),
	paletteram : List(U8),
	vram : List(U8),
	oam : List(U8),
	gamepak_rom : List(U8),
	bios : List(U8),
	io_regs : IoRegs,
	signal : BusSignals,
	save : Save,
	eeprom_window_base : [None, Some(U32)],
}.{
	MemoryView : {
		ewram : List(U8),
		iwram : List(U8),
		paletteram : List(U8),
		vram : List(U8),
		oam : List(U8),
		gamepak_rom : List(U8),
		bios : List(U8),
		display : DisplayRegs,
		wait_cnt : U16,
		eeprom_window_base : [None, Some(U32)],
		keyinputs : U16,
	}

	init : List(U8), List(U8), Save -> Try(Bus, [ROMSizeTooLarge, InvalidBIOSSize])
	init = |bios, rom, save| {
		if rom.len() > 0x02000000 {
			Err(ROMSizeTooLarge)
		} else if bios.len() != 0x4000 {
			Err(InvalidBIOSSize)
		} else {
			Ok({
				ewram: List.repeat(0, 0x40000),
				iwram: List.repeat(0, 0x8000),
				paletteram: List.repeat(0, 1024),
				vram: List.repeat(0, 0x18000),
				oam: List.repeat(0, 0x400),
				gamepak_rom: rom,
				bios: bios,
				io_regs: IoRegs.init(),
				signal: BusSignals.init(),
				save: save,
				eeprom_window_base: match save {
					SRAM(_) | FLASH(_) => None
					# https://problemkaputt.de/gbatek.htm#gbacartbackupeeprom
					EEPROM(_) if rom.len() <= 0x01000000 => Some(0x0D000000)
					EEPROM(_) => Some(0x0DFFFF00)
				},
			})
		}
	}

	# nukes RAM references in bus for better perf
	take_memory_view : Bus -> (Bus, MemoryView)
	take_memory_view = |bus| {
		(
			{ ..bus, ewram: [], iwram: [] },
			{
				ewram: bus.ewram,
				iwram: bus.iwram,
				paletteram: bus.paletteram,
				vram: bus.vram,
				oam: bus.oam,
				gamepak_rom: bus.gamepak_rom,
				bios: bus.bios,
				display: bus.io_regs.display,
				wait_cnt: SystemRegs.get_waitcnt(bus.io_regs.system),
				eeprom_window_base: bus.eeprom_window_base,
				keyinputs: IoRegs.get_keyinputs(bus.io_regs),
			},
		)
	}

	restore_memory_view : (Bus, MemoryView) -> Bus
	restore_memory_view = |(bus, mv)| { ..bus, ewram: mv.ewram, iwram: mv.iwram }

	set_sram_info : Bus, { time : U64, ecc : List(U8) } -> Bus
	set_sram_info = |bus, saved| { ..bus, save: Save.mark_saved(bus.save, Some(saved)) }

	read_bios_word : List(U8), U32, BusTypes.ReadContext -> Try(U32, [OutOfBounds, MissingBIOSLatch])
	read_bios_word = |bios, addr, cxt| {
		if (cxt.bios_readable) return read_le32(bios, addr.bitwise_and(0xFFFFFFFC))
		match cxt.bios_latch { # Basically it will be a No, and it is time to return the previous val
			None => Err(MissingBIOSLatch)
			BIOS(x) => Ok(x)
		}
	}

	read8 : Bus,
	U32,
	BusTypes.ReqKind,
	BusTypes.ReadContext -> Try(
		ReadResult(U8, Bus),
		[
			OutOfBounds,
			UnsupportedIORegOffset(U32),
			MissingBIOSLatch,
			MissingOpenBus,
		],
	)
	read8 = |bus, addr, req_kind, cxt| {
		{ region, relative_addr } = MemoryRegion.memory_map_decode(addr)
		(device_val, device_mask, state, latch_update) = match region {
			CPUExternalRAM => ((bus.ewram).get(U32.to_u64(relative_addr))?, U8.highest, Unchanged, Unchanged)
			CPUInternalRAM => ((bus.iwram).get(U32.to_u64(relative_addr))?, U8.highest, Unchanged, Unchanged)
			PaletteRAM => ((bus.paletteram).get(U32.to_u64(relative_addr))?, U8.highest, Unchanged, Unchanged)
			VRAM => {
				mode = DisplayRegs.get_bg_mode(bus.io_regs.display)
				if is_vram_hole(mode, addr) {
					(0, U8.highest, Unchanged, Unchanged)
				} else {
					((bus.vram).get(U32.to_u64(relative_addr))?, U8.highest, Unchanged, Unchanged)
				}
			}
			OAM => ((bus.oam).get(U32.to_u64(relative_addr))?, U8.highest, Unchanged, Unchanged)
			GamePakROMWS0 | GamePakROMWS1 | GamePakROMWS2 => {
				match bus.save {
					EEPROM(chip) if hits_eeprom(bus.eeprom_window_base, addr) => {
						(next_chip, bit) = EEPROM.read16(chip)?
						byte = if (addr.is_odd()) 0 else bit.to_u8_wrap()
						(byte, U8.highest, Updated(Box.box({ ..bus, save: EEPROM(next_chip) })), Unchanged)
					}
					_ => {
						source =
							BusSignals.rom_source(bus.signal, True, req_kind)
						rom_read =
							read_gamepak_rom(bus.gamepak_rom, addr, W8, source)?
						(rom_read.val.to_u8_wrap(), U8.highest, Unchanged, RomNext(rom_read.next_offset))
					}
				}
			}
			SystemROM => {
				word = read_bios_word(bus.bios, relative_addr, cxt)?
				offset = addr.to_u8_wrap().bitwise_and(0b11) * 8
				value = word.shr_wrap(offset).to_u8_wrap()
				(value, U8.highest, Unchanged, if (cxt.bios_readable) BiosLatch(word) else Unchanged)
			}
			IORegs => {
				intermediate = IoRegs.read8(bus.io_regs, relative_addr)?
				(
					intermediate.val,
					intermediate.device_mask,
					match intermediate.reg {
						Unchanged => Unchanged
						Updated(x) => Updated(Box.box({ ..bus, io_regs: x }))
					},
					Unchanged,
				)
			}
			GamePakRAM => (Save.read_gamepak_ram8(bus.save, relative_addr)?, U8.highest, Unchanged, Unchanged)
			Unused => (0, 0, Unchanged, Unchanged)
		}
		shift = addr.to_u8_wrap().bitwise_and(0b11) * 8
		val = resolve_read8(device_val, device_mask, cxt.open_bus, shift)?
		after_latch = BusSignals.apply_latch_update(bus.signal, latch_update)
		Ok({ val, state, signal: BusSignals.record_read8(after_latch, addr, val) })
	}

	read_view8 : MemoryView,
	U32,
	BusSignals.RomSource,
	BusTypes.ReadContext -> Try(
		ViewReadResult(U8),
		_,
	)
	read_view8 = |mv, addr, source, cxt| {
		{ region, relative_addr } = MemoryRegion.memory_map_decode(addr)
		(device_val, device_mask, latch_update) = match region {
			CPUExternalRAM => ((mv.ewram).get(relative_addr.to_u64())?, U8.highest, Unchanged)
			CPUInternalRAM => ((mv.iwram).get(relative_addr.to_u64())?, U8.highest, Unchanged)
			PaletteRAM => ((mv.paletteram).get(relative_addr.to_u64())?, U8.highest, Unchanged)
			VRAM => {
				mode = DisplayRegs.get_bg_mode(mv.display)
				if is_vram_hole(mode, addr) {
					(0, U8.highest, Unchanged)
				} else {
					((mv.vram).get(relative_addr.to_u64())?, U8.highest, Unchanged)
				}
			}
			OAM => ((mv.oam).get(relative_addr.to_u64())?, U8.highest, Unchanged)
			GamePakROMWS0 | GamePakROMWS1 | GamePakROMWS2 => {
				if (hits_eeprom(mv.eeprom_window_base, addr)) return Ok(NeedsSlow)
				rom_read =
					read_gamepak_rom(mv.gamepak_rom, addr, W8, source)?
				(rom_read.val.to_u8_wrap(), U8.highest, RomNext(rom_read.next_offset))
			}
			SystemROM => {
				word = read_bios_word(mv.bios, relative_addr, cxt)?
				offset = addr.to_u8_wrap().bitwise_and(0b11) * 8
				value = word.shr_wrap(offset).to_u8_wrap()
				(value, U8.highest, if (cxt.bios_readable) BiosLatch(word) else Unchanged)
			}
			IORegs if relative_addr == 0x130 or relative_addr == 0x131 =>
				(mv.keyinputs.shr_wrap(relative_addr.bitwise_and(0b1).to_u8_wrap().times(8)).to_u8_wrap(), U8.highest, Unchanged)
			IORegs => {
				if (relative_addr >= 0x60) return Ok(NeedsSlow)
				rtn = DisplayRegs.read_bus8(mv.display, relative_addr)?
				(rtn.val, rtn.device_mask, Unchanged)
			}
			GamePakRAM => return Ok(NeedsSlow)
			Unused => (0, 0, Unchanged)
		}
		shift = addr.to_u8_wrap().bitwise_and(0b11) * 8
		val = resolve_read8(device_val, device_mask, cxt.open_bus, shift)?
		Ok(Value({ val, latch_update }))
	}

	write8 : Bus,
	U32,
	U8,
	BusTypes.ReqKind -> Try(
		Bus,
		[OutOfBounds, UnsupportedIORegOffset(U32)],
	)
	write8 = |bus, addr, cxt, req_kind| {
		{ region, relative_addr } = MemoryRegion.memory_map_decode(addr)
		new_signal = BusSignals.record_write8(bus.signal, addr, cxt)
		match region {
			CPUExternalRAM => Ok({
				..bus,
				ewram: (bus.ewram).set(relative_addr.to_u64(), cxt)?,
				signal: new_signal,
			})
			CPUInternalRAM => Ok({
				..bus,
				iwram: (bus.iwram).set(relative_addr.to_u64(), cxt)?,
				signal: new_signal,
			})
			PaletteRAM => {
				aligned_addr = if relative_addr.mod_by(2) == 0 {
					relative_addr
				} else {
					relative_addr - 1
				}
				Ok({
					..bus,
					paletteram: (bus.paletteram).set(aligned_addr.to_u64(), cxt)?.set(aligned_addr.plus(1).to_u64(), cxt)?,
					signal: new_signal,
				})
			}
			VRAM => {
				mode = DisplayRegs.get_bg_mode(bus.io_regs.display)
				window_offset = (addr - 0x06000000).mod_by(0x20000)
				maximum_addr = if mode < 3 {
					0x10000
				} else if mode < 6 {
					0x14000
				} else {
					0x14000 # technically banned, but somehow mGBA allows it
				}
				aligned_addr = if relative_addr.mod_by(2) == 0 {
					relative_addr
				} else {
					relative_addr - 1
				}
				if window_offset >= maximum_addr {
					Ok({ ..bus, signal: new_signal })
				} else {
					Ok({
						..bus,
						vram: (bus.vram).set(aligned_addr.to_u64(), cxt)?.set(
							aligned_addr.plus(1).to_u64(),
							cxt,
						)?,
						signal: new_signal,
					})
				}
			}
			OAM => Ok({ ..bus, signal: new_signal }) # GBAtek explicitly said no 1byte write
			GamePakROMWS0 | GamePakROMWS1 | GamePakROMWS2 => {
				match bus.save {
					EEPROM(chip) if hits_eeprom(bus.eeprom_window_base, addr) =>
						Ok({ ..bus, save: EEPROM(EEPROM.write16(chip, cxt.to_u16())?), signal: new_signal })
					_ => {
						update =
							BusSignals.rom_write_latch_update(bus.signal, addr, CpuData, req_kind)
						Ok({ ..bus, signal: BusSignals.apply_latch_update(new_signal, update) })
					}
				}
			}
			SystemROM => Ok({ ..bus, signal: new_signal })
			IORegs => Ok({
				..bus,
				io_regs: IoRegs.write8(bus.io_regs, relative_addr, cxt)?,
				signal: new_signal,
			})
			GamePakRAM => Ok({ ..bus, save: Save.write_gamepak_ram8(bus.save, relative_addr, cxt)?, signal: new_signal })
			Unused => Ok({ ..bus, signal: new_signal })
		}
	}

	read16 : Bus,
	U32,
	U8,
	BusTypes.ReadPurpose,
	BusTypes.ReqKind,
	BusTypes.ReadContext -> Try(
		ReadResult(U16, Bus),
		[
			OutOfBounds,
			MisalignedAddress(U32),
			UnsupportedIORegOffset(U32),
			MissingBIOSLatch,
			MissingOpenBus,
		],
	)
	read16 = |bus, addr, addr_low, purpose, req_kind, cxt| {
		if (addr.mod_by(2) == 1) return Err(MisalignedAddress(addr))
		{ region, relative_addr } = MemoryRegion.memory_map_decode(addr)
		(device_val, device_mask, state, latch_update) = match region {
			CPUExternalRAM => (read_le16(bus.ewram, relative_addr)?, U16.highest, Unchanged, Unchanged)
			CPUInternalRAM => (read_le16(bus.iwram, relative_addr)?, U16.highest, Unchanged, Unchanged)
			PaletteRAM => (read_le16(bus.paletteram, relative_addr)?, U16.highest, Unchanged, Unchanged)
			VRAM => {
				mode = DisplayRegs.get_bg_mode(bus.io_regs.display)
				if is_vram_hole(mode, addr) {
					(0, U16.highest, Unchanged, Unchanged)
				} else {
					(read_le16(bus.vram, relative_addr)?, U16.highest, Unchanged, Unchanged)
				}
			}
			OAM => (read_le16(bus.oam, relative_addr)?, U16.highest, Unchanged, Unchanged)
			GamePakROMWS0 | GamePakROMWS1 | GamePakROMWS2 => {
				match bus.save {
					EEPROM(chip) if hits_eeprom(bus.eeprom_window_base, addr) => {
						(eeprom_nxt, bit) = EEPROM.read16(chip)?
						(
							bit,
							U16.highest,
							Updated(Box.box({ ..bus, save: EEPROM(eeprom_nxt) })),
							Unchanged,
						)
					}
					_ => {
						source =
							BusSignals.rom_source(bus.signal, purpose == Fetch or purpose == CpuData, req_kind)
						rom_read =
							read_gamepak_rom(bus.gamepak_rom, addr, W16, source)?
						(rom_read.val.to_u16_wrap(), U16.highest, Unchanged, RomNext(rom_read.next_offset))
					}
				}
			}
			SystemROM => {
				word = read_bios_word(bus.bios, relative_addr, cxt)?
				offset = addr.to_u8_wrap().bitwise_and(0b10) * 8
				value = word.shr_wrap(offset).to_u16_wrap()
				(value, U16.highest, Unchanged, if (cxt.bios_readable) BiosLatch(word) else Unchanged)
			}
			IORegs => {
				intermediate = IoRegs.read16(bus.io_regs, relative_addr)?
				(
					intermediate.val,
					intermediate.device_mask,
					match intermediate.reg {
						Unchanged => Unchanged
						Updated(x) => Updated(Box.box({ ..bus, io_regs: x }))
					},
					Unchanged,
				)
			}
			GamePakRAM => {
				# There is no real R16 for SRAM in GBA hardware, so the return result is just duplicated
				# https://problemkaputt.de/gbatek-gba-unpredictable-things.htm
				byte = Save.read_gamepak_ram8(bus.save, relative_addr.bitwise_or(addr_low.to_u32()))?.to_u16()
				(byte.shl_wrap(8).bitwise_or(byte), U16.highest, Unchanged, Unchanged)
			}
			Unused => (0, 0, Unchanged, Unchanged)
		}
		shift = addr.to_u8_wrap().bitwise_and(2) * 8
		val = resolve_read16(device_val, device_mask, cxt.open_bus, shift)?
		after_latch = BusSignals.apply_latch_update(bus.signal, latch_update)
		Ok({ val: val, state: state, signal: BusSignals.record_read16(after_latch, purpose, addr, val) })
	}

	read_view16 : MemoryView,
	U32,
	BusSignals.RomSource,
	BusTypes.ReadContext -> Try(
		ViewReadResult(U16),
		_,
	)
	read_view16 = |mv, addr, source, cxt| {
		if (addr.mod_by(2) == 1) return Err(MisalignedAddress(addr))
		{ region, relative_addr } = MemoryRegion.memory_map_decode(addr)
		(device_val, device_mask, latch_update) = match region {
			CPUExternalRAM => (read_le16(mv.ewram, relative_addr)?, U16.highest, Unchanged)
			CPUInternalRAM => (read_le16(mv.iwram, relative_addr)?, U16.highest, Unchanged)
			PaletteRAM => (read_le16(mv.paletteram, relative_addr)?, U16.highest, Unchanged)
			VRAM => {
				mode = DisplayRegs.get_bg_mode(mv.display)
				if is_vram_hole(mode, addr) {
					(0, U16.highest, Unchanged)
				} else {
					(read_le16(mv.vram, relative_addr)?, U16.highest, Unchanged)
				}
			}
			OAM => (read_le16(mv.oam, relative_addr)?, U16.highest, Unchanged)
			GamePakROMWS0 | GamePakROMWS1 | GamePakROMWS2 => {
				if (hits_eeprom(mv.eeprom_window_base, addr)) return Ok(NeedsSlow)
				rom_read =
					read_gamepak_rom(mv.gamepak_rom, addr, W16, source)?
				(rom_read.val.to_u16_wrap(), U16.highest, RomNext(rom_read.next_offset))
			}
			SystemROM => {
				word = read_bios_word(mv.bios, relative_addr, cxt)?
				offset = addr.to_u8_wrap().bitwise_and(0b10) * 8
				value = word.shr_wrap(offset).to_u16_wrap()
				(value, U16.highest, if (cxt.bios_readable) BiosLatch(word) else Unchanged)
			}
			IORegs if relative_addr == 0x130 => (mv.keyinputs, U16.highest, Unchanged) # No point of exiting fast path for keys
			IORegs => {
				if (relative_addr >= 0x60) return Ok(NeedsSlow)
				rtn = DisplayRegs.read_bus16(mv.display, relative_addr)?
				(rtn.val, rtn.device_mask, Unchanged)
			}
			GamePakRAM => return Ok(NeedsSlow)
			Unused => (0, 0, Unchanged)
		}
		shift = addr.to_u8_wrap().bitwise_and(2) * 8
		val = resolve_read16(device_val, device_mask, cxt.open_bus, shift)?
		Ok(Value({ val, latch_update }))
	}

	write16 : Bus,
	U32,
	U8,
	U16,
	BusTypes.WritePurpose,
	BusTypes.ReqKind -> Try(
		Bus,
		[
			OutOfBounds,
			MisalignedAddress(U32),
			UnsupportedIORegOffset(U32),
		],
	)
	write16 = |bus, addr, addr_low, cxt, purpose, req_kind| {
		if (addr.mod_by(2) == 1) return Err(MisalignedAddress(addr))
		new_signal = BusSignals.record_write16(bus.signal, purpose, addr, cxt)
		{ region, relative_addr } = MemoryRegion.memory_map_decode(addr)
		match region {
			CPUExternalRAM => Ok({
				..bus,
				ewram: write_le16(bus.ewram, relative_addr, cxt)?,
				signal: new_signal,
			})
			CPUInternalRAM => Ok({
				..bus,
				iwram: write_le16(bus.iwram, relative_addr, cxt)?,
				signal: new_signal,
			})
			PaletteRAM => Ok({
				..bus,
				paletteram: write_le16(bus.paletteram, relative_addr, cxt)?,
				signal: new_signal,
			})
			VRAM => {
				mode = DisplayRegs.get_bg_mode(bus.io_regs.display)
				if is_vram_hole(mode, addr) {
					Ok({ ..bus, signal: new_signal })
				} else {
					Ok({
						..bus,
						vram: write_le16(bus.vram, relative_addr, cxt)?,
						signal: new_signal,
					})
				}
			}
			OAM => Ok({
				..bus,
				oam: write_le16(bus.oam, relative_addr, cxt)?,
				signal: new_signal,
			})
			GamePakROMWS0 | GamePakROMWS1 | GamePakROMWS2 => {
				match bus.save {
					EEPROM(chip) if hits_eeprom(bus.eeprom_window_base, addr) =>
						Ok({ ..bus, save: EEPROM(EEPROM.write16(chip, cxt)?), signal: new_signal })
					_ => {
						update =
							BusSignals.rom_write_latch_update(bus.signal, addr, purpose, req_kind)
						Ok({ ..bus, signal: BusSignals.apply_latch_update(new_signal, update) })
					}

				}
			}
			SystemROM => Ok({ ..bus, signal: new_signal })
			IORegs => Ok({
				..bus,
				io_regs: IoRegs.write16(bus.io_regs, relative_addr, cxt)?,
				signal: new_signal,
			})
			GamePakRAM => {
				offset = relative_addr.bitwise_or(addr_low.to_u32())
				byte = cxt.shr_wrap(addr_low * 8).to_u8_wrap()
				Ok({
					..bus,
					signal: BusSignals.record_write16(
						bus.signal,
						purpose,
						addr.bitwise_or(addr_low.to_u32()),
						cxt,
					),
					save: Save.write_gamepak_ram8(bus.save, offset, byte)?,
				})
			}
			Unused => Ok({ ..bus, signal: new_signal })
		}
	}

	read32 : Bus,
	U32,
	U8,
	BusTypes.ReadPurpose,
	BusTypes.ReqKind,
	BusTypes.ReadContext -> Try(
		ReadResult(U32, Bus),
		[
			OutOfBounds,
			MisalignedAddress(U32),
			UnsupportedIORegOffset(U32),
			MissingOpenBus,
			MissingBIOSLatch,
		],
	)
	read32 = |bus, addr, addr_low, purpose, req_kind, cxt| {
		if (addr.mod_by(4) > 0) return Err(MisalignedAddress(addr))
		{ region, relative_addr } = MemoryRegion.memory_map_decode(addr)
		(device_val, device_mask, state, latch_update) = match region {
			CPUExternalRAM => (read_le32(bus.ewram, relative_addr)?, U32.highest, Unchanged, Unchanged)
			CPUInternalRAM => (read_le32(bus.iwram, relative_addr)?, U32.highest, Unchanged, Unchanged)
			PaletteRAM => (read_le32(bus.paletteram, relative_addr)?, U32.highest, Unchanged, Unchanged)
			VRAM => {
				mode = DisplayRegs.get_bg_mode(bus.io_regs.display)
				if is_vram_hole(mode, addr) {
					(0, U32.highest, Unchanged, Unchanged)
				} else {
					(read_le32(bus.vram, relative_addr)?, U32.highest, Unchanged, Unchanged)
				}
			}
			OAM => (read_le32(bus.oam, relative_addr)?, U32.highest, Unchanged, Unchanged)
			GamePakROMWS0 | GamePakROMWS1 | GamePakROMWS2 => {
				match bus.save {
					EEPROM(chip) if hits_eeprom(bus.eeprom_window_base, addr) => {
						(after_lo, lo) = EEPROM.read16(chip)?
						(after_hi, hi) = EEPROM.read16(after_lo)?
						word = hi.to_u32().shl_wrap(16).bitwise_or(lo.to_u32())
						(word, U32.highest, Updated(Box.box({ ..bus, save: EEPROM(after_hi) })), Unchanged)
					}
					_ => {
						source =
							BusSignals.rom_source(bus.signal, purpose == Fetch or purpose == CpuData, req_kind)
						rom_read =
							read_gamepak_rom(bus.gamepak_rom, addr, W32, source)?
						(rom_read.val, U32.highest, Unchanged, RomNext(rom_read.next_offset))
					}
				}
			}
			SystemROM => {
				value = read_bios_word(bus.bios, relative_addr, cxt)?
				(value, U32.highest, Unchanged, if (cxt.bios_readable) BiosLatch(value) else Unchanged)
			}
			IORegs => {
				intermediate = IoRegs.read32(bus.io_regs, relative_addr)?
				(
					intermediate.val,
					intermediate.device_mask,
					match intermediate.reg {
						Unchanged => Unchanged
						Updated(x) => Updated(Box.box({ ..bus, io_regs: x }))
					},
					Unchanged,
				)
			}
			GamePakRAM => {
				byte = Save.read_gamepak_ram8(bus.save, relative_addr.bitwise_or(addr_low.to_u32()))?.to_u32()
				(
					byte.shl_wrap(24).bitwise_or(byte.shl_wrap(16)).bitwise_or(byte.shl_wrap(8)).bitwise_or(byte),
					U32.highest,
					Unchanged,
					Unchanged,
				)
			}
			Unused => (0, 0, Unchanged, Unchanged)
		}
		val = resolve_read32(device_val, device_mask, cxt.open_bus)?
		after_latch = BusSignals.apply_latch_update(bus.signal, latch_update)
		Ok({ val, state, signal: BusSignals.record_read32(after_latch, purpose, addr, val) })
	}

	read_view32 : MemoryView,
	U32,
	BusSignals.RomSource,
	BusTypes.ReadContext -> Try(
		ViewReadResult(U32),
		_,
	)
	read_view32 = |mv, addr, source, cxt| {
		if (addr.mod_by(4) > 0) return Err(MisalignedAddress(addr))
		{ region, relative_addr } = MemoryRegion.memory_map_decode(addr)
		(device_val, device_mask, latch_update) = match region {
			CPUExternalRAM => (read_le32(mv.ewram, relative_addr)?, U32.highest, Unchanged)
			CPUInternalRAM => (read_le32(mv.iwram, relative_addr)?, U32.highest, Unchanged)
			PaletteRAM => (read_le32(mv.paletteram, relative_addr)?, U32.highest, Unchanged)
			VRAM => {
				mode = DisplayRegs.get_bg_mode(mv.display)
				if is_vram_hole(mode, addr) {
					(0, U32.highest, Unchanged)
				} else {
					(read_le32(mv.vram, relative_addr)?, U32.highest, Unchanged)
				}
			}
			OAM => (read_le32(mv.oam, relative_addr)?, U32.highest, Unchanged)
			GamePakROMWS0 | GamePakROMWS1 | GamePakROMWS2 => {
				if (hits_eeprom(mv.eeprom_window_base, addr)) return Ok(NeedsSlow)
				rom_read =
					read_gamepak_rom(mv.gamepak_rom, addr, W32, source)?
				(rom_read.val, U32.highest, RomNext(rom_read.next_offset))
			}
			SystemROM => { # That's right, if not readable openbus kicks in with its latch
				word = read_bios_word(mv.bios, relative_addr, cxt)?
				(word, U32.highest, if (cxt.bios_readable) BiosLatch(word) else Unchanged)
			}
			IORegs => if relative_addr < 0x60 {
				rtn = DisplayRegs.read_bus32(mv.display, relative_addr)?
				(rtn.val, rtn.device_mask, Unchanged)
			} else {
				return Ok(NeedsSlow)
			}
			GamePakRAM => return Ok(NeedsSlow)
			Unused => (0, 0, Unchanged)
		}
		val = resolve_read32(device_val, device_mask, cxt.open_bus)?
		Ok(Value({ val, latch_update }))
	}

	write32 : Bus,
	U32,
	U8,
	U32,
	BusTypes.WritePurpose,
	BusTypes.ReqKind -> Try(
		Bus,
		[
			OutOfBounds,
			MisalignedAddress(U32),
			UnsupportedIORegOffset(U32),
		],
	)
	write32 = |bus, addr, addr_low, cxt, purpose, req_kind| {
		chopper = |i| {
			{
				semel: i.to_u8_wrap(),
				bis: i.shr_wrap(8).to_u8_wrap(),
				ter: i.shr_wrap(16).to_u8_wrap(),
				quater: i.shr_wrap(24).to_u8_wrap(),
			}
		}
		if (addr.mod_by(4) > 0) return Err(MisalignedAddress(addr))
		new_signal = BusSignals.record_write32(bus.signal, purpose, addr, cxt)
		{ region, relative_addr } = MemoryRegion.memory_map_decode(addr)
		{ semel, bis, ter, quater } = chopper(cxt)
		match region {
			CPUExternalRAM => Ok({
				..bus,
				ewram: (bus.ewram).set(relative_addr.to_u64(), semel)?.set(relative_addr.plus(1).to_u64(), bis)?.set(relative_addr.plus(2).to_u64(), ter)?.set(relative_addr.plus(3).to_u64(), quater)?,
				signal: new_signal,
			})
			CPUInternalRAM => Ok({
				..bus,
				iwram: (bus.iwram).set(relative_addr.to_u64(), semel)?.set(relative_addr.plus(1).to_u64(), bis)?.set(relative_addr.plus(2).to_u64(), ter)?.set(relative_addr.plus(3).to_u64(), quater)?,
				signal: new_signal,
			})
			PaletteRAM => Ok({
				..bus,
				paletteram: (bus.paletteram).set(relative_addr.to_u64(), semel)?.set(relative_addr.plus(1).to_u64(), bis)?.set(relative_addr.plus(2).to_u64(), ter)?.set(relative_addr.plus(3).to_u64(), quater)?,
				signal: new_signal,
			})
			VRAM => {
				mode = DisplayRegs.get_bg_mode(bus.io_regs.display)
				if is_vram_hole(mode, addr) {
					Ok({ ..bus, signal: new_signal })
				} else {
					Ok({
						..bus,
						vram: (bus.vram).set(relative_addr.to_u64(), semel)?.set(relative_addr.plus(1).to_u64(), bis)?.set(relative_addr.plus(2).to_u64(), ter)?.set(relative_addr.plus(3).to_u64(), quater)?,
						signal: new_signal,
					})
				}
			}
			OAM => Ok({
				..bus,
				oam: (bus.oam).set(relative_addr.to_u64(), semel)?.set(relative_addr.plus(1).to_u64(), bis)?.set(relative_addr.plus(2).to_u64(), ter)?.set(relative_addr.plus(3).to_u64(), quater)?,
				signal: new_signal,
			})
			GamePakROMWS0 | GamePakROMWS1 | GamePakROMWS2 => {
				match bus.save {
					EEPROM(chip) if hits_eeprom(bus.eeprom_window_base, addr) => Ok({
						..bus,
						save: EEPROM(
							EEPROM.write16(chip, cxt.to_u16_wrap())?
								|> EEPROM.write16(cxt.shr_wrap(16).to_u16_wrap())?,
						),
						signal: new_signal,
					})
					_ => {
						update =
							BusSignals.rom_write_latch_update(bus.signal, addr, purpose, req_kind)
						Ok({ ..bus, signal: BusSignals.apply_latch_update(new_signal, update) })
					}
				}
			}
			SystemROM => Ok({ ..bus, signal: new_signal })
			IORegs => Ok({
				..bus,
				io_regs: IoRegs.write32(bus.io_regs, relative_addr, cxt)?,
				signal: new_signal,
			})
			GamePakRAM => {
				offset = relative_addr.bitwise_or(addr_low.to_u32())
				byte = cxt.shr_wrap(addr_low * 8).to_u8_wrap()
				Ok({
					..bus,
					signal: BusSignals.record_write32(
						bus.signal,
						purpose,
						addr.bitwise_or(addr_low.to_u32()),
						cxt,
					),
					save: Save.write_gamepak_ram8(bus.save, offset, byte)?,
				})
			}
			Unused => Ok({ ..bus, signal: new_signal })
		}
	}

	supports_view_write : U32 -> Bool
	supports_view_write = |addr| {
		region = addr.shr_wrap(24)
		region == 0x2 or region == 0x3
	}

	write_view_ram : List(U8), BusTypes.Width, U32, U32 -> Try(List(U8), _)
	write_view_ram = |memory, width, addr, cxt| {
		if ((width == W16 and addr.mod_by(2) > 0) or (width == W32 and addr.mod_by(4) > 0))
			return Err(MisalignedAddress(addr))
		store_ram : List(U8), U64 -> Try(List(U8), [OutOfBounds])
		store_ram = |mem, offset| {
			match width {
				W8 => mem.set(offset, cxt.to_u8_wrap())
				W16 => write_le16(mem, offset.to_u32_wrap(), cxt.to_u16_wrap())
				W32 => mem.set(offset, cxt.to_u8_wrap())?
					.set(offset.plus(1), cxt.shr_wrap(8).to_u8_wrap())?
					.set(offset.plus(2), cxt.shr_wrap(16).to_u8_wrap())?
					.set(offset.plus(3), cxt.shr_wrap(24).to_u8_wrap())
			}
		}
		{ region, relative_addr } = MemoryRegion.memory_map_decode(addr)
		match region {
			CPUExternalRAM | CPUInternalRAM => store_ram(memory, relative_addr.to_u64())
			_ => Err(UnsupportedRegion(region))
		}
	}

	write_view : MemoryView, BusTypes.Width, U32, U32 -> Try(MemoryView, _)
	write_view = |mv, width, addr, cxt| {
		if ((width == W16 and addr.mod_by(2) > 0) or (width == W32 and addr.mod_by(4) > 0))
			return Err(MisalignedAddress(addr))
		region = MemoryRegion.memory_map_decode(addr).region
		match region {
			CPUExternalRAM => Ok({ ..mv, ewram: write_view_ram(mv.ewram, width, addr, cxt)? })
			CPUInternalRAM => Ok({ ..mv, iwram: write_view_ram(mv.iwram, width, addr, cxt)? })
			_ => Err(UnsupportedRegion(region))
		}
	}

	requires_bios : BusTypes.Width, U32 -> Bool
	requires_bios = |width, addr| {
		match width {
			W8 => addr == 0x4000300 or addr == 0x4000301
			W16 | W32 => addr == 0x4000300
		}
	}

	# Stolen from mGBA and NoCashGBA author's tech manual
	# https://mgba-emu.github.io/gbatek/gba.html#gbamemorymap
	# https://mgba-emu.github.io/gbatek/gba.html#gbasystemcontrol
	access_cycles : U16, BusTypes.Width, U32, BusTypes.ReqKind -> U64
	access_cycles = |wait_cnt, width, addr, kind| {
		region = MemoryRegion.memory_map_decode(addr).region
		match region {
			SystemROM | CPUInternalRAM | IORegs | OAM => 1
			CPUExternalRAM => match width {
				W32 => 6
				_ => 3
			}
			PaletteRAM | VRAM => match width {
				W32 => 2
				_ => 1
			}
			GamePakROMWS0 | GamePakROMWS1 | GamePakROMWS2 => {
				# Just to save some memcpy I had to break the encapsulation :)
				two_bits = match region {
					GamePakROMWS0 => Bits.get_seg_of_u16_certain(wait_cnt, 2, 2)
					GamePakROMWS1 => Bits.get_seg_of_u16_certain(wait_cnt, 5, 2)
					_ => Bits.get_seg_of_u16_certain(wait_cnt, 8, 2)
				}
				# n(onsequential)_cycles
				n_cycles = match two_bits {
					0 => 5
					1 => 4
					2 => 3
					_ => 9
				}
				s_cycles = match region {
					GamePakROMWS0 => if (Bits.get_ith_bit_u16_certain(wait_cnt, 4)) 2 else 3
					GamePakROMWS1 => if (Bits.get_ith_bit_u16_certain(wait_cnt, 7)) 2 else 5
					_ => if (Bits.get_ith_bit_u16_certain(wait_cnt, 10)) 2 else 9
				}
				first_cycles = if (kind == NonSequential or addr.mod_by(0x20000) == 0) n_cycles else s_cycles
				if (width == W32) first_cycles + s_cycles else first_cycles
			}
			GamePakRAM => match wait_cnt.bitwise_and(3) {
				0 => 5
				1 => 4
				2 => 3
				_ => 9
			}
			Unused => 1
		}
	}

	base_access_cycles : Bus, BusTypes.Width, U32, BusTypes.ReqKind -> U64
	base_access_cycles = |bus, width, addr, kind| {
		wait_cnt = SystemRegs.get_waitcnt(bus.io_regs.system)
		access_cycles(wait_cnt, width, addr, kind)
	}

	hint_eeprom_size : Bus, U32, U32 -> Bus
	hint_eeprom_size = |bus, dest_addr, halfword_count| {
		match bus.save {
			EEPROM(chip) if hits_eeprom(bus.eeprom_window_base, dest_addr) =>
				{ ..bus, save: EEPROM(EEPROM.hint_size_from_dma(chip, halfword_count)) }
			_ => bus
		}
	}
}

# cond directly stolen from mGBA
is_vram_hole : U16, U32 -> Bool
is_vram_hole = |mode, addr| {
	window_offset = (addr - 0x6000000).mod_by(0x20000)
	mode >= 3 and window_offset >= 0x18000 and window_offset < 0x1c000
}

hits_eeprom : [None, Some(U32)], U32 -> Bool
hits_eeprom = |eeprom_window_base, addr| {
	match eeprom_window_base {
		None => False
		# Note that what determines the write-in result is the passed in val
		# if you fall in the range of base to 0xE000000,
		# behavior should be the same as long as val + pre-write state is the same
		Some(base) => base <= addr and addr < 0xE000000
	}
}

write_le16 : List(U8), U32, U16 -> Try(List(U8), [OutOfBounds])
write_le16 = |lst, relative_addr, cxt| {
	(lo, hi) = (cxt.to_u8_wrap(), cxt.shr_wrap(8).to_u8_wrap())
	lst.set(relative_addr.to_u64(), lo)?.set(relative_addr.plus(1).to_u64(), hi)
}

read_le16 : List(U8), U32 -> Try(U16, [OutOfBounds])
read_le16 = |lst, relative_addr| {
	i = lst.get(relative_addr.plus(1).to_u64())?
	j = lst.get(relative_addr.to_u64())?
	Ok(i.to_u16().shl_wrap(8) + j.to_u16())
}

read_le32 : List(U8), U32 -> Try(U32, [OutOfBounds])
read_le32 = |lst, relative_addr| {
	i = lst.get(relative_addr.plus(3).to_u64())?.to_u32()
	j = lst.get(relative_addr.plus(2).to_u64())?.to_u32()
	k = lst.get(relative_addr.plus(1).to_u64())?.to_u32()
	l = lst.get(relative_addr.to_u64())?.to_u32()
	Ok(i.shl_wrap(24) + j.shl_wrap(16) + k.shl_wrap(8) + l)
}

read_gamepak16 : List(U8), U32 -> Try(U16, [OutOfBounds])
read_gamepak16 = |rom, offset| {
	if (offset.to_u64() + 2 <= rom.len()) return read_le16(rom, offset)
	# If you dash out of gamepak content len, rtn (byte offset / 2) & 0xFFFF
	# ^ Right what kind of hardware behavior is that? Why not just 0xFFFF or 0?
	# GBATEK: https://mgba-emu.github.io/gbatek/#reading-from-gamepak-rom-when-no-cartridge-is-inserted
	Ok(offset.shr_wrap(1).to_u16_wrap())
}

read_gamepak_rom : List(U8),
U32,
BusTypes.Width,
BusSignals.RomSource -> Try(
	{ val : U32, next_offset : U32 },
	[OutOfBounds],
)
read_gamepak_rom = |rom, addr, width, source| {
	# N -> update latch with passed-in addr
	# S -> uses the incremented halfword address in latch, rather than passed-in addr
	# Why? Well GamePak has its own regs inside, this is an emualtion of cart's behavior
	# https://mgba-emu.github.io/gbatek/#aux-gba-game-pak-bus
	offset = match BusSignals.rom_source_at(source, addr) {
		UseRequest => addr.bitwise_and(if (width == W32) 0x1FF_FFFC else 0x1FF_FFFE)
		UseLatch(x) => x
	}
	val = match width {
		W8 => {
			odd = addr.is_odd()
			index = offset.to_u64() + (if (odd) 1 else 0)
			if index < rom.len() {
				rom.get(index)?.to_u32()
			} else {
				half = offset.shr_wrap(1).to_u16_wrap()
				if (odd) half.shr_wrap(8).to_u32() else half.bitwise_and(0xFF).to_u32()
			}
		}
		# One halfword advances the byte offset by 2, even past the end of the ROM image
		# The offset wraps at the end of the 32 MiB Game Pak ROM window.
		# https://mgba-emu.github.io/gbatek/#external-memory-game-pak
		W16 => read_gamepak16(rom, offset)?.to_u32()
		W32 => {
			if offset.to_u64() + 4 <= rom.len() {
				read_le32(rom, offset)?
			} else {
				lo = read_gamepak16(rom, offset)?
				hi = read_gamepak16(rom, (offset + 2).mod_by(0x2000000))?
				hi.to_u32().shl_wrap(16).bitwise_or(lo.to_u32())
			}
		}
	}
	step = if (width == W32) 4 else 2.U32
	Ok({ val, next_offset: (offset + step).mod_by(0x2000000) })
}

resolve_read8 : U8, U8, [None, Value(U32)], U8 -> Try(U8, [MissingOpenBus])
resolve_read8 = |val, device_mask, open_bus, shift| {
	if (device_mask == U8.highest) return Ok(val)
	match open_bus {
		None => Err(MissingOpenBus)
		Value(bus) => {
			quad = bus.shr_wrap(shift).to_u8_wrap()
			bus_bits = quad.bitwise_and(device_mask.bitwise_not())
			device_bits = val.bitwise_and(device_mask)
			Ok(device_bits.bitwise_or(bus_bits))
		}
	}
}

resolve_read16 : U16, U16, [None, Value(U32)], U8 -> Try(U16, [MissingOpenBus])
resolve_read16 = |val, device_mask, open_bus, shift| {
	if (device_mask == U16.highest) return Ok(val)
	match open_bus {
		None => Err(MissingOpenBus)
		Value(bus) => {
			half = bus.shr_wrap(shift).to_u16_wrap()
			bus_bits = half.bitwise_and(device_mask.bitwise_not())
			device_bits = val.bitwise_and(device_mask)
			Ok(device_bits.bitwise_or(bus_bits))
		}
	}
}

resolve_read32 : U32, U32, [None, Value(U32)] -> Try(U32, [MissingOpenBus])
resolve_read32 = |val, device_mask, open_bus| {
	if (device_mask == U32.highest) return Ok(val)
	match open_bus {
		None => Err(MissingOpenBus)
		Value(bus) => {
			device_bits = val.bitwise_and(device_mask)
			bus_bits = bus.bitwise_and(device_mask.bitwise_not())
			Ok(device_bits.bitwise_or(bus_bits))
		}
	}
}
