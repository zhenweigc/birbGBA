PpuTypes :: {}.{
	TextBgRegs : { cnt : U16, hofs : U16, vofs : U16 }

	BgRegs : {
		bg0 : PpuTypes.TextBgRegs,
		bg1 : PpuTypes.TextBgRegs,
		bg2 : PpuTypes.TextBgRegs,
		bg3 : PpuTypes.TextBgRegs,
	}

	WindowState : {
		win0h : U16,
		win1h : U16,
		win0v : U16,
		win1v : U16,
		winin : U16,
		winout : U16,
		win0_y_active : Bool,
		win1_y_active : Bool,
	}

	ColorEffects : { bldcnt : U16, bldalpha : U16, bldy : U16, green_swap : U16 }
}
