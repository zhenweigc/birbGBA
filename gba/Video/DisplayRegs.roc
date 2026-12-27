import ../Utils/Bits
import PpuTypes

DisplayRegs :: {
	dispcnt : U16,
	green_swap : U16,
	dispstat : U16,
	vcount : U16,
	bg0cnt : U16,
	bg1cnt : U16,
	bg2cnt : U16,
	bg3cnt : U16,
	bg0hofs : U16,
	bg0vofs : U16,
	bg1hofs : U16,
	bg1vofs : U16,
	bg2hofs : U16,
	bg2vofs : U16,
	bg3hofs : U16,
	bg3vofs : U16,
	bg2pa : U16,
	bg2pb : U16,
	bg2pc : U16,
	bg2pd : U16,
	bg2xl : U16,
	bg2xh : U16,
	bg2yl : U16,
	bg2yh : U16,
	bg2_internal_x : I32,
	bg2_internal_y : I32,
	bg2_x_written_in_hblank : Bool,
	bg2_y_written_in_hblank : Bool,
	bg3pa : U16,
	bg3pb : U16,
	bg3pc : U16,
	bg3pd : U16,
	bg3xl : U16,
	bg3xh : U16,
	bg3yl : U16,
	bg3yh : U16,
	bg3_internal_x : I32,
	bg3_internal_y : I32,
	bg3_x_written_in_hblank : Bool,
	bg3_y_written_in_hblank : Bool,
	win0h : U16,
	win1h : U16,
	win0v : U16,
	win0_y_active : Bool,
	win1v : U16,
	win1_y_active : Bool,
	winin : U16,
	winout : U16,
	mosaic : U16,
	bldcnt : U16,
	bldalpha : U16,
	bldy : U16,
}.{
	init : () -> DisplayRegs
	init = || {
		{
			dispcnt: 0x80,
			green_swap: 0,
			dispstat: 0,
			vcount: 0,
			bg0cnt: 0,
			bg1cnt: 0,
			bg2cnt: 0,
			bg3cnt: 0,
			bg0hofs: 0,
			bg0vofs: 0,
			bg1hofs: 0,
			bg1vofs: 0,
			bg2hofs: 0,
			bg2vofs: 0,
			bg3hofs: 0,
			bg3vofs: 0,
			bg2pa: 0x100,
			bg2pb: 0,
			bg2pc: 0,
			bg2pd: 0x100,
			bg2xl: 0,
			bg2xh: 0,
			bg2yl: 0,
			bg2yh: 0,
			bg2_internal_x: 0,
			bg2_internal_y: 0,
			bg2_x_written_in_hblank: False,
			bg2_y_written_in_hblank: False,
			bg3pa: 0x100,
			bg3pb: 0,
			bg3pc: 0,
			bg3pd: 0x100,
			bg3xl: 0,
			bg3xh: 0,
			bg3yl: 0,
			bg3yh: 0,
			bg3_internal_x: 0,
			bg3_internal_y: 0,
			bg3_x_written_in_hblank: False,
			bg3_y_written_in_hblank: False,
			win0h: 0,
			win1h: 0,
			win0v: 0,
			win0_y_active: False,
			win1v: 0,
			win1_y_active: False,
			winin: 0,
			winout: 0,
			mosaic: 0,
			bldcnt: 0,
			bldalpha: 0,
			bldy: 0,
		}
	}

	read_bus8 : DisplayRegs, U32 -> Try({ val : U8, device_mask : U8 }, [UnsupportedIORegOffset(U32)])
	read_bus8 = |rgs, addr| {
		shift = addr.to_u8_wrap().bitwise_and(0b11).times_wrap(8)
		{ val, device_mask } = read_bus_word(rgs, addr)?
		Ok({ val: val.shr_wrap(shift).to_u8_wrap(), device_mask: device_mask.shr_wrap(shift).to_u8_wrap() })
	}

	# The fast and slow paths share this helper so their open-bus masks stay in sync
	# elsewise passing openbus masking becomes a big hassle
	read_bus16 : DisplayRegs, U32 -> Try({ val : U16, device_mask : U16 }, [UnsupportedIORegOffset(U32)])
	read_bus16 = |rgs, addr| {
		if addr.mod_by(2) != 0 {
			Err(UnsupportedIORegOffset(addr))
		} else {
			shift = addr.to_u8_wrap().bitwise_and(0b10).times_wrap(8)
			{ val, device_mask } = read_bus_word(rgs, addr)?
			Ok({ val: val.shr_wrap(shift).to_u16_wrap(), device_mask: device_mask.shr_wrap(shift).to_u16_wrap() })
		}
	}

	read_bus32 : DisplayRegs, U32 -> Try({ val : U32, device_mask : U32 }, [UnsupportedIORegOffset(U32)])
	read_bus32 = |rgs, addr| {
		if addr.mod_by(4) != 0 {
			Err(UnsupportedIORegOffset(addr))
		} else {
			read_bus_word(rgs, addr)
		}
	}

	write8 : DisplayRegs, U32, U8 -> Try(DisplayRegs, [UnsupportedIORegOffset(U32)])
	write8 = |rgs, addr, val| {
		isHi = addr.mod_by(2) == 1
		aligned_addr = addr.bitwise_and(0xFFFF_FFFE)
		old_val = match aligned_addr {
			0 => rgs.dispcnt
			0x2 => rgs.green_swap
			0x4 => rgs.dispstat
			0x6 => return Ok(rgs)
			0x8 => rgs.bg0cnt
			0xA => rgs.bg1cnt
			0xC => rgs.bg2cnt
			0xE => rgs.bg3cnt
			0x10 => rgs.bg0hofs
			0x12 => rgs.bg0vofs
			0x14 => rgs.bg1hofs
			0x16 => rgs.bg1vofs
			0x18 => rgs.bg2hofs
			0x1A => rgs.bg2vofs
			0x1C => rgs.bg3hofs
			0x1E => rgs.bg3vofs
			0x20 => rgs.bg2pa
			0x22 => rgs.bg2pb
			0x24 => rgs.bg2pc
			0x26 => rgs.bg2pd
			0x28 => rgs.bg2xl
			0x2A => rgs.bg2xh
			0x2C => rgs.bg2yl
			0x2E => rgs.bg2yh
			0x30 => rgs.bg3pa
			0x32 => rgs.bg3pb
			0x34 => rgs.bg3pc
			0x36 => rgs.bg3pd
			0x38 => rgs.bg3xl
			0x3A => rgs.bg3xh
			0x3C => rgs.bg3yl
			0x3E => rgs.bg3yh
			0x40 => rgs.win0h
			0x42 => rgs.win1h
			0x44 => rgs.win0v
			0x46 => rgs.win1v
			0x48 => rgs.winin
			0x4A => rgs.winout
			0x4C => rgs.mosaic
			0x4E => return Ok(rgs)
			0x50 => rgs.bldcnt
			0x52 => rgs.bldalpha
			0x54 => rgs.bldy
			0x56 | 0x58 | 0x5A | 0x5C | 0x5E => return Ok(rgs)
			_ => return Err(UnsupportedIORegOffset(addr))
		}
		adjusted_val = Bits.replace_byte(old_val, isHi, val)
		write16(rgs, aligned_addr, adjusted_val)
	}

	write16 : DisplayRegs, U32, U16 -> Try(DisplayRegs, [UnsupportedIORegOffset(U32)])
	write16 = |rgs, addr, val| {
		match addr {
			0 => Ok({ ..rgs, dispcnt: val.bitwise_and(0b1111_1111_1111_0111) })
			0x2 => Ok({ ..rgs, green_swap: val })
			0x4 => {
				adjusted_val = Bits.replace_masked_u16(rgs.dispstat, 0b1111_1111_0011_1000, val)
				if adjusted_val.shr_wrap(8) == rgs.vcount {
					Ok({ ..rgs, dispstat: adjusted_val.bitwise_or(0b100) })
				} else {
					Ok({ ..rgs, dispstat: adjusted_val.bitwise_and(0b1111_1111_1111_1011) })
				}
			}
			0x6 => Ok(rgs)
			0x008 => Ok({ ..rgs, bg0cnt: val.bitwise_and(0b1101_1111_1111_1111) }) # Directly stolen from mGBA
			0x00A => Ok({ ..rgs, bg1cnt: val.bitwise_and(0b1101_1111_1111_1111) })
			0x00C => Ok({ ..rgs, bg2cnt: val })
			0x00E => Ok({ ..rgs, bg3cnt: val })
			0x10 => Ok({ ..rgs, bg0hofs: val.bitwise_and(0b0000_0001_1111_1111) })
			0x12 => Ok({ ..rgs, bg0vofs: val.bitwise_and(0b0000_0001_1111_1111) })
			0x14 => Ok({ ..rgs, bg1hofs: val.bitwise_and(0b0000_0001_1111_1111) })
			0x16 => Ok({ ..rgs, bg1vofs: val.bitwise_and(0b0000_0001_1111_1111) })
			0x18 => Ok({ ..rgs, bg2hofs: val.bitwise_and(0b0000_0001_1111_1111) })
			0x1A => Ok({ ..rgs, bg2vofs: val.bitwise_and(0b0000_0001_1111_1111) })
			0x1C => Ok({ ..rgs, bg3hofs: val.bitwise_and(0b0000_0001_1111_1111) })
			0x1E => Ok({ ..rgs, bg3vofs: val.bitwise_and(0b0000_0001_1111_1111) })
			0x20 => Ok({ ..rgs, bg2pa: val })
			0x22 => Ok({ ..rgs, bg2pb: val })
			0x24 => Ok({ ..rgs, bg2pc: val })
			0x26 => Ok({ ..rgs, bg2pd: val })
			0x28 => {
				new_rgs = { ..rgs, bg2xl: val }
				i32s = get_bg2_affine(new_rgs)
				Ok({ ..new_rgs, bg2_internal_x: i32s.x, bg2_x_written_in_hblank: Bits.get_ith_bit_u16_certain(rgs.dispstat, 1) })
			}
			0x2A => {
				new_rgs = { ..rgs, bg2xh: val.bitwise_and(0x0FFF) }
				i32s = get_bg2_affine(new_rgs)
				Ok({ ..new_rgs, bg2_internal_x: i32s.x, bg2_x_written_in_hblank: Bits.get_ith_bit_u16_certain(rgs.dispstat, 1) })
			}
			0x2C => {
				new_rgs = { ..rgs, bg2yl: val }
				i32s = get_bg2_affine(new_rgs)
				Ok({ ..new_rgs, bg2_internal_y: i32s.y, bg2_y_written_in_hblank: Bits.get_ith_bit_u16_certain(rgs.dispstat, 1) })
			}
			0x2E => {
				new_rgs = { ..rgs, bg2yh: val.bitwise_and(0x0FFF) }
				i32s = get_bg2_affine(new_rgs)
				Ok({ ..new_rgs, bg2_internal_y: i32s.y, bg2_y_written_in_hblank: Bits.get_ith_bit_u16_certain(rgs.dispstat, 1) })
			}
			0x30 => Ok({ ..rgs, bg3pa: val })
			0x32 => Ok({ ..rgs, bg3pb: val })
			0x34 => Ok({ ..rgs, bg3pc: val })
			0x36 => Ok({ ..rgs, bg3pd: val })
			0x38 => {
				new_rgs = { ..rgs, bg3xl: val }
				i32s = get_bg3_affine(new_rgs)
				Ok({ ..new_rgs, bg3_internal_x: i32s.x, bg3_x_written_in_hblank: Bits.get_ith_bit_u16_certain(rgs.dispstat, 1) })
			}
			0x3A => {
				new_rgs = { ..rgs, bg3xh: val.bitwise_and(0x0FFF) }
				i32s = get_bg3_affine(new_rgs)
				Ok({ ..new_rgs, bg3_internal_x: i32s.x, bg3_x_written_in_hblank: Bits.get_ith_bit_u16_certain(rgs.dispstat, 1) })
			}
			0x3C => {
				new_rgs = { ..rgs, bg3yl: val }
				i32s = get_bg3_affine(new_rgs)
				Ok({ ..new_rgs, bg3_internal_y: i32s.y, bg3_y_written_in_hblank: Bits.get_ith_bit_u16_certain(rgs.dispstat, 1) })
			}
			0x3E => {
				new_rgs = { ..rgs, bg3yh: val.bitwise_and(0x0FFF) }
				i32s = get_bg3_affine(new_rgs)
				Ok({ ..new_rgs, bg3_internal_y: i32s.y, bg3_y_written_in_hblank: Bits.get_ith_bit_u16_certain(rgs.dispstat, 1) })
			}
			0x40 => Ok({ ..rgs, win0h: val })
			0x42 => Ok({ ..rgs, win1h: val })
			0x44 => Ok({ ..rgs, win0v: val })
			0x46 => Ok({ ..rgs, win1v: val })
			0x48 => Ok({ ..rgs, winin: val.bitwise_and(0b0011_1111_0011_1111) })
			0x4A => Ok({ ..rgs, winout: val.bitwise_and(0b0011_1111_0011_1111) })
			0x4C => Ok({ ..rgs, mosaic: val })
			0x04E => Ok(rgs)
			0x50 => Ok({ ..rgs, bldcnt: val.bitwise_and(0b0011_1111_1111_1111) })
			0x52 => Ok({ ..rgs, bldalpha: val.bitwise_and(0b0001_1111_0001_1111) }) # turns out this is writable according to mGBA
			0x54 => Ok({ ..rgs, bldy: val.bitwise_and(0b0000_0000_0001_1111) })
			offset if offset >= 0x056 and offset <= 0x05E and offset.mod_by(2) == 0 => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write32 : DisplayRegs, U32, U32 -> Try(DisplayRegs, [UnsupportedIORegOffset(U32)])
	write32 = |rgs, addr, val| {
		lo = val.to_u16_wrap()
		hi = val.shr_wrap(16).to_u16_wrap()
		write_pair : U32 -> Try(DisplayRegs, [UnsupportedIORegOffset(U32)])
		write_pair = |base_addr| {
			write16(write16(rgs, base_addr, lo)?, base_addr.plus_wrap(2), hi)
		}
		match addr {
			0x0 => write_pair(0x0)
			0x4 => write16(rgs, 0x4, lo)
			0x8 => write_pair(0x8)
			0xC => write_pair(0xC)
			0x10 => write_pair(0x10)
			0x14 => write_pair(0x14)
			0x18 => write_pair(0x18)
			0x1C => write_pair(0x1C)
			0x20 => write_pair(0x20)
			0x24 => write_pair(0x24)
			0x28 => write_pair(0x28)
			0x2C => write_pair(0x2C)
			0x30 => write_pair(0x30)
			0x34 => write_pair(0x34)
			0x38 => write_pair(0x38)
			0x3C => write_pair(0x3C)
			0x40 => write_pair(0x40)
			0x44 => write_pair(0x44)
			0x48 => write_pair(0x48)
			0x4C => write16(rgs, 0x4C, lo)
			0x50 => write_pair(0x50)
			0x54 => write16(rgs, 0x54, lo)
			0x58 | 0x5C => Ok(rgs) # Unused addr
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	advance_scanline : DisplayRegs -> (DisplayRegs, U16)
	advance_scanline = |rgs| {
		advanced_vcount = (rgs.vcount + 1).mod_by(228)
		bit0 = if (advanced_vcount > 159 and advanced_vcount < 227) 1.U16 else 0
		bit2 = if (advanced_vcount == Bits.get_seg_of_u16_certain(rgs.dispstat, 8, 8)) 1.U16 else 0
		low_3_bit = bit0 + bit2.shl_wrap(2)
		mode = Bits.get_seg_of_u16_certain(rgs.dispcnt, 0, 3)
		mask =
			(if (advanced_vcount == 160 and Bits.get_ith_bit_u16_certain(rgs.dispstat, 3)) 1 else 0)
				+ (if (bit2 == 1 and Bits.get_ith_bit_u16_certain(rgs.dispstat, 5)) 0b100 else 0)
		stepped_bg2_rgs = if rgs.vcount < 160
			and Bits.get_ith_bit_u16_certain(rgs.dispcnt, 10)
			and (mode <= 5 and mode >= 1) {
			advance_bg2_reference(rgs)
		} else {
			rgs
		}
		stepped_rgs = if stepped_bg2_rgs.vcount < 160
			and mode == 2
			and Bits.get_ith_bit_u16_certain(stepped_bg2_rgs.dispcnt, 11) {
			advance_bg3_reference(stepped_bg2_rgs)
		} else {
			stepped_bg2_rgs
		}
		new_rgs = {
			..stepped_rgs,
			vcount: advanced_vcount,
			dispstat: rgs.dispstat.bitwise_and(0b1111_1111_1111_1000) + low_3_bit,
			bg2_internal_x: if (rgs.bg2_x_written_in_hblank) rgs.bg2_internal_x else stepped_rgs.bg2_internal_x,
			bg2_internal_y: if (rgs.bg2_y_written_in_hblank) rgs.bg2_internal_y else stepped_rgs.bg2_internal_y,
			bg2_x_written_in_hblank: False,
			bg2_y_written_in_hblank: False,
			bg3_internal_x: if (rgs.bg3_x_written_in_hblank) rgs.bg3_internal_x else stepped_rgs.bg3_internal_x,
			bg3_internal_y: if (rgs.bg3_y_written_in_hblank) rgs.bg3_internal_y else stepped_rgs.bg3_internal_y,
			bg3_x_written_in_hblank: False,
			bg3_y_written_in_hblank: False,
			win0_y_active: step_window_y(rgs.win0_y_active, rgs.win0v, advanced_vcount),
			win1_y_active: step_window_y(rgs.win1_y_active, rgs.win1v, advanced_vcount),
		}
		(if (advanced_vcount == 0) reload_bg3_reference(reload_bg2_reference(new_rgs)) else new_rgs, mask)
	}

	enter_hblank : DisplayRegs -> (DisplayRegs, U16)
	enter_hblank = |rgs| {
		new_rgs = { ..rgs, dispstat: rgs.dispstat.bitwise_or(0b10) }
		(
			new_rgs,
			if (Bits.get_ith_bit_u16_certain(rgs.dispstat, 4)) 0b10 else 0,
		)
	}

	get_dispcnt : DisplayRegs -> U16
	get_dispcnt = |rgs| rgs.dispcnt

	get_bg_mode : DisplayRegs -> U16
	get_bg_mode = |rgs| rgs.dispcnt.bitwise_and(0b111)

	get_vcount : DisplayRegs -> U16
	get_vcount = |rgs| rgs.vcount

	get_mosaic : DisplayRegs -> U16
	get_mosaic = |rgs| rgs.mosaic

	get_color_effects : DisplayRegs -> PpuTypes.ColorEffects
	get_color_effects = |rgs| { bldcnt: rgs.bldcnt, bldalpha: rgs.bldalpha, bldy: rgs.bldy, green_swap: rgs.green_swap }

	get_windows : DisplayRegs -> PpuTypes.WindowState
	get_windows = |rgs| {
		{
			win0h: rgs.win0h,
			win1h: rgs.win1h,
			win0v: rgs.win0v,
			win1v: rgs.win1v,
			winin: rgs.winin,
			winout: rgs.winout,
			win0_y_active: rgs.win0_y_active,
			win1_y_active: rgs.win1_y_active,
		}
	}

	get_text_bgs : DisplayRegs -> PpuTypes.BgRegs
	get_text_bgs = |rgs| {
		{
			bg0: { cnt: rgs.bg0cnt, hofs: rgs.bg0hofs, vofs: rgs.bg0vofs },
			bg1: { cnt: rgs.bg1cnt, hofs: rgs.bg1hofs, vofs: rgs.bg1vofs },
			bg2: { cnt: rgs.bg2cnt, hofs: rgs.bg2hofs, vofs: rgs.bg2vofs },
			bg3: { cnt: rgs.bg3cnt, hofs: rgs.bg3hofs, vofs: rgs.bg3vofs },
		}
	}

	get_bg0_text : DisplayRegs -> PpuTypes.TextBgRegs
	get_bg0_text = |rgs| { cnt: rgs.bg0cnt, hofs: rgs.bg0hofs, vofs: rgs.bg0vofs }

	get_bg2_affine : DisplayRegs -> {
		pa : I32,
		pb : I32,
		pc : I32,
		pd : I32,
		x : I32,
		y : I32,
	}
	get_bg2_affine = |rgs| {
		two_comp_transform_u16 : U16 -> I32
		two_comp_transform_u16 = |x| if (Bits.get_ith_bit_u16_certain(x, 15)) x.to_i32().minus_wrap(65536) else x.to_i32()
		two_comp_transform_u32 : U16, U16 -> I32
		two_comp_transform_u32 = |lo, hi| {
			if Bits.get_ith_bit_u16_certain(hi, 11) {
				lo.to_i32() + hi.bitwise_and(0b1111_1111_1111).to_i32().shl_wrap(16) - 0x10000000
			} else {
				lo.to_i32() + hi.bitwise_and(0b1111_1111_1111).to_i32().shl_wrap(16)
			}
		}
		{
			pa: two_comp_transform_u16(rgs.bg2pa),
			pb: two_comp_transform_u16(rgs.bg2pb),
			pc: two_comp_transform_u16(rgs.bg2pc),
			pd: two_comp_transform_u16(rgs.bg2pd),
			x: two_comp_transform_u32(rgs.bg2xl, rgs.bg2xh),
			y: two_comp_transform_u32(rgs.bg2yl, rgs.bg2yh),
		}
	}

	get_bg2_internal_reference : DisplayRegs -> { x : I32, y : I32 }
	get_bg2_internal_reference = |rgs| { x: rgs.bg2_internal_x, y: rgs.bg2_internal_y }

	advance_bg2_reference : DisplayRegs -> DisplayRegs
	advance_bg2_reference = |rgs| {
		i32s = get_bg2_affine(rgs)
		{ ..rgs, bg2_internal_x: rgs.bg2_internal_x.plus_wrap(i32s.pb), bg2_internal_y: rgs.bg2_internal_y.plus_wrap(i32s.pd) }
	}

	reload_bg2_reference : DisplayRegs -> DisplayRegs
	reload_bg2_reference = |rgs| {
		i32s = get_bg2_affine(rgs)
		{ ..rgs, bg2_internal_x: i32s.x, bg2_internal_y: i32s.y }
	}

	get_bg3_affine : DisplayRegs -> {
		pa : I32,
		pb : I32,
		pc : I32,
		pd : I32,
		x : I32,
		y : I32,
	}
	get_bg3_affine = |rgs| {
		two_comp_transform_u16 : U16 -> I32
		two_comp_transform_u16 = |x| if (Bits.get_ith_bit_u16_certain(x, 15)) x.to_i32().minus_wrap(65536) else x.to_i32()
		two_comp_transform_u32 : U16, U16 -> I32
		two_comp_transform_u32 = |lo, hi| {
			if Bits.get_ith_bit_u16_certain(hi, 11) {
				lo.to_i32() + hi.bitwise_and(0b1111_1111_1111).to_i32().shl_wrap(16) - 0x10000000
			} else {
				lo.to_i32() + hi.bitwise_and(0b1111_1111_1111).to_i32().shl_wrap(16)
			}
		}
		{
			pa: two_comp_transform_u16(rgs.bg3pa),
			pb: two_comp_transform_u16(rgs.bg3pb),
			pc: two_comp_transform_u16(rgs.bg3pc),
			pd: two_comp_transform_u16(rgs.bg3pd),
			x: two_comp_transform_u32(rgs.bg3xl, rgs.bg3xh),
			y: two_comp_transform_u32(rgs.bg3yl, rgs.bg3yh),
		}
	}

	get_bg3_internal_reference : DisplayRegs -> { x : I32, y : I32 }
	get_bg3_internal_reference = |rgs| { x: rgs.bg3_internal_x, y: rgs.bg3_internal_y }

	advance_bg3_reference : DisplayRegs -> DisplayRegs
	advance_bg3_reference = |rgs| {
		i32s = get_bg3_affine(rgs)
		{ ..rgs, bg3_internal_x: rgs.bg3_internal_x.plus_wrap(i32s.pb), bg3_internal_y: rgs.bg3_internal_y.plus_wrap(i32s.pd) }
	}

	reload_bg3_reference : DisplayRegs -> DisplayRegs
	reload_bg3_reference = |rgs| {
		i32s = get_bg3_affine(rgs)
		{ ..rgs, bg3_internal_x: i32s.x, bg3_internal_y: i32s.y }
	}
}

read_bus_word : DisplayRegs, U32 -> Try({ val : U32, device_mask : U32 }, [UnsupportedIORegOffset(U32)])
read_bus_word = |rgs, raw_addr| {
	match raw_addr.bitwise_and(0xFFFF_FFFC) {
		0 => Ok({ val: Bits.combine_u16(rgs.dispcnt, rgs.green_swap), device_mask: U32.highest })
		0x4 => Ok({ val: Bits.combine_u16(rgs.dispstat, rgs.vcount), device_mask: U32.highest })
		0x8 => Ok({ val: Bits.combine_u16(rgs.bg0cnt, rgs.bg1cnt), device_mask: U32.highest })
		0xC => Ok({ val: Bits.combine_u16(rgs.bg2cnt, rgs.bg3cnt), device_mask: U32.highest })
		0x48 => Ok({ val: Bits.combine_u16(rgs.winin, rgs.winout), device_mask: U32.highest })
		0x50 => Ok({ val: Bits.combine_u16(rgs.bldcnt, rgs.bldalpha), device_mask: U32.highest })
		offset if offset < 0x60 => Ok({ val: 0, device_mask: 0 })
		_ => Err(UnsupportedIORegOffset(raw_addr))
	}
}

step_window_y : Bool, U16, U16 -> Bool
step_window_y = |was_active, winv, vcount| {
	(top, bottom) = (Bits.get_seg_of_u16_certain(winv, 8, 8), Bits.get_seg_of_u16_certain(winv, 0, 8))
	if vcount == bottom {
		False
	} else if vcount == top {
		True
	} else was_active
}
