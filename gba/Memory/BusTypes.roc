BusTypes :: {}.{
	Width : [W8, W16, W32]
	HalfOrWord : [W16, W32]
	Direction : [Read, Write]
	ReqKind : [Sequential, NonSequential]

	ReadPurpose : [Fetch, CpuData, Dma(U8)]

	ReadContext : {
		open_bus : [None, Value(U32)],
		bios_latch : [None, BIOS(U32)],
		bios_readable : Bool,
	}

	WritePurpose : [CpuData, Dma(U8)]

	to_bus_width : HalfOrWord -> Width # All these just to calm down the compiler
	to_bus_width = |w| w
}
