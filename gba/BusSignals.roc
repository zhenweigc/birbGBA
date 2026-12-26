import BusTypes

AccessKind : [
	None,
	Fetch,
	CpuData(BusTypes.Direction, BusTypes.Width),
	Dma(U8, BusTypes.Direction, BusTypes.HalfOrWord),
]

BusSignals :: {
	fetch : U64,
	access : U64,
	fetch_width : [None, W16, W32],
	access_kind : AccessKind,
	bios_latch : [None, BIOS(U32)],
	rom_next_fetch : U32,
}.{
	LatchUpdate : [Unchanged, BiosLatch(U32), RomNext(U32)]

	RomSource : [UseRequest, UseLatch(U32)]

	init : () -> BusSignals
	init = || { fetch: 0, access: 0, fetch_width: None, access_kind: None, bios_latch: None, rom_next_fetch: 0 }

	get_bios_latch : BusSignals -> [None, BIOS(U32)]
	get_bios_latch = |bus| bus.bios_latch

	get_access_kind : BusSignals -> AccessKind
	get_access_kind = |signal| signal.access_kind

	apply_latch_update : BusSignals, LatchUpdate -> BusSignals
	apply_latch_update = |old, update| match update {
		Unchanged => old
		BiosLatch(word) => { ..old, bios_latch: BIOS(word) }
		RomNext(offset) => { ..old, rom_next_fetch: offset }
	}

	record_read8 : BusSignals, U32, U8 -> BusSignals
	record_read8 = |old, addr, val| {
		{ ..old, access: pair(addr, val.to_u32()), access_kind: CpuData(Read, W8) }
	}

	record_write8 : BusSignals, U32, U8 -> BusSignals
	record_write8 = |old, addr, val| {
		{ ..old, access: pair(addr, val.to_u32()), access_kind: CpuData(Write, W8) }
	}

	record_read16 : BusSignals, BusTypes.ReadPurpose, U32, U16 -> BusSignals
	record_read16 = |old, purpose, addr, val| {
		kind = match purpose {
			Fetch => return {
				..old,
				fetch: pair(addr, val.to_u32()),
				fetch_width: W16,
				access_kind: Fetch,
			}
			CpuData => CpuData(Read, W16)
			Dma(selection) => Dma(selection, Read, W16)
		}
		{ ..old, access: pair(addr, val.to_u32()), access_kind: kind }
	}

	record_write16 : BusSignals, BusTypes.WritePurpose, U32, U16 -> BusSignals
	record_write16 = |old, purpose, addr, val| {
		{
			..old,
			access: pair(addr, val.to_u32()),
			access_kind: match purpose {
				CpuData => CpuData(Write, W16)
				Dma(selection) => Dma(selection, Write, W16)
			},
		}
	}

	record_read32 : BusSignals, BusTypes.ReadPurpose, U32, U32 -> BusSignals
	record_read32 = |old, purpose, addr, val| {
		kind = match purpose {
			Fetch => return {
				..old,
				fetch: pair(addr, val),
				fetch_width: W32,
				access_kind: Fetch,
			}
			CpuData => CpuData(Read, W32)
			Dma(x) => Dma(x, Read, W32)
		}
		{ ..old, access: pair(addr, val), access_kind: kind }
	}

	record_write32 : BusSignals, BusTypes.WritePurpose, U32, U32 -> BusSignals
	record_write32 = |old, purpose, addr, val| {
		{
			..old,
			access: pair(addr, val),
			access_kind: match purpose {
				CpuData => CpuData(Write, W32)
				Dma(selection) => Dma(selection, Write, W32)
			},
		}
	}

	rom_source : BusSignals, Bool, BusTypes.ReqKind -> RomSource
	rom_source = |signal, current_is_cpu, req_kind| {
		if (req_kind == NonSequential) return UseRequest
		match signal.access_kind {
			# NBA treats a CPU ROM access immediately following a DMA bus access as non-sequential
			Dma(_, _, _) if current_is_cpu => UseRequest
			_ => UseLatch(signal.rom_next_fetch)
		}
	}

	# "The GBA forcefully uses non-sequential timing at the beginning of each 128K-block of gamepak ROM,
	# eg. 'LDMIA [801fff8h],r0-r7' will have non-sequential timing at 8020000h."
	# ^^ GBATek
	rom_source_at : RomSource, U32 -> RomSource
	rom_source_at = |source, addr| {
		if (addr.mod_by(0x20000) == 0) UseRequest else source
	}

	rom_write_latch_update : BusSignals, U32, BusTypes.WritePurpose, BusTypes.ReqKind -> LatchUpdate
	rom_write_latch_update = |signal, addr, purpose, req_kind| {
		source = rom_source(signal, purpose == CpuData, req_kind)
		match rom_source_at(source, addr) {
			UseRequest => RomNext(addr.bitwise_and(0x01FF_FFFE))
			UseLatch(_) => Unchanged
		}
	}
}

pair : U32, U32 -> U64 # Hi-> Addr, Lo -> Val
pair = |addr, val| addr.to_u64().shl_wrap(32).bitwise_or(val.to_u64())
