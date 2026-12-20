import Bits
import PpuTypes

Pixel : [Transparent, Color(U16)]

PreparedObj := {
	attr0 : U16,
	attr1 : U16,
	attr2 : U16,
	affine : [None, Matrix({ pa : I32, pb : I32, pc : I32, pd : I32 })],
	width : U64,
	height : U64,
}

LayerCandidate := {
	pixel : Pixel,
	priority : U16,
	layer : U8,
}

AffineParams := { pa : I32, pb : I32, pc : I32, pd : I32, x : I32, y : I32 }

Mode0TileRow : { next_addr : U64, halfwords_left : U8 }

Mode0BgFetchState : {
	entry : U16,
	row : Mode0TileRow,
	raw : U16,
	pixels_left : U8,
}

Mode0BgStepResult : { index : U8, state : Mode0BgFetchState, latch : U16 }

empty_mode0_bg_fetch_state : Mode0BgFetchState
empty_mode0_bg_fetch_state = {
	entry: 0,
	row: { next_addr: 0, halfwords_left: 0 },
	raw: 0,
	pixels_left: 0,
}

BgRegs : {
	bg0 : PpuTypes.TextBgRegs,
	bg1 : PpuTypes.TextBgRegs,
	bg2 : PpuTypes.TextBgRegs,
	bg3 : PpuTypes.TextBgRegs,
}

RenderPath : [Backdrop, SingleBg(U64), Composite]

Ppu :: { framebuffer : List(U16), bg_vram_latch : U16 }.{
	init : () -> Ppu
	init = || { framebuffer: List.repeat(0, 240 * 160), bg_vram_latch: 0 }

	get_framebuffer : Ppu -> List(U16)
	get_framebuffer = |ppu| ppu.framebuffer

	render_scanline : Ppu,
	U16,
	List(U8),
	List(U8),
	U64,
	BgRegs,
	AffineParams,
	AffineParams,
	List(U8),
	{
		win0h : U16,
		win1h : U16,
		win0v : U16,
		win1v : U16,
		winin : U16,
		winout : U16,
		win0_y_active : Bool,
		win1_y_active : Bool,
	},
	U16,
	{ bldcnt : U16, bldalpha : U16, bldy : U16, green_swap : U16 } -> Try(
		Ppu,
		[
			InvalidScanline(U64),
			OutOfBounds,
			ProhibitedCode,
			TempNotSupportedObj,
		],
	)
	render_scanline = |
		ppu,
		dispcnt,
		vram,
		paletteram,
		row_num,
		bg_rgs,
		bg2,
		bg3,
		oam,
		windows,
		mosaic,
		effects,
	| {
		if row_num >= 160 {
			Err(InvalidScanline(row_num))
		} else {
			var $new_fb = ppu.framebuffer
			var $bg_latch = ppu.bg_vram_latch
			starting_idx = 240 * row_num
			var $i = 0.U64
			if Bits.get_ith_bit_u16_certain(dispcnt, 7) {
				# I cannot believe ROC does not have sublist replacing.
				while $i < 240 {
					$new_fb = $new_fb.set(starting_idx.plus_wrap($i), 0x7FFF)?
					$i = $i + 1
				}
			} else {
				mode = Bits.get_seg_of_u16_certain(dispcnt, 0, 3)
				backdrop_color = read_rgb555(paletteram, 0)
				effect_mode = Bits.get_seg_of_u16_certain(effects.bldcnt, 6, 2)
				valid_bg_mask = match mode {
					0 => 0b1111.U16
					1 => 0b111
					2 => 0b1100
					3 | 4 | 5 => 0b100
					_ => 0
				}
				active_bg_mask = Bits.get_seg_of_u16_certain(dispcnt, 8, 4).bitwise_and(valid_bg_mask)
				bgs = [bg_rgs.bg0, bg_rgs.bg1, bg_rgs.bg2, bg_rgs.bg3]
				mode0_line = if mode == 0 and active_bg_mask != 0 {
					# Is it in mode 0 + at least one bg is on?
					mode0_fetch_scanline(vram, bgs, active_bg_mask, row_num, mosaic, ppu.bg_vram_latch)?
				} else {
					{ indices: [], latch: ppu.bg_vram_latch } # If no then nothing burger
				}
				$bg_latch = mode0_line.latch

				match select_render_path(dispcnt, active_bg_mask, effect_mode, bg_rgs) {
					Backdrop => {
						# Backdrop mode
						# Color 0 of BG Palette 0 is used as backdrop color
						# Allows mode 6/7 now to mimic mGBA & NBA, mode 6/7 does not really exist in a valid ROM
						adjusted_backdrop_color = brightness_rgb555(backdrop_color?, effects.bldy, effect_mode == 2)
						while $i < 240 {
							layer_mask = select_windows_mask(dispcnt, windows, $i, False)
							$new_fb = $new_fb.set(
								starting_idx.plus_wrap($i),
								if effect_mode >= 2 and Bits.get_ith_bit_u16_certain(layer_mask, 5)
									and Bits.get_ith_bit_u16_certain(effects.bldcnt, 5) {
									adjusted_backdrop_color
								}
								else {
									backdrop_color?
								},
							)?
							$i = $i + 1
						}
					}
					SingleBg(bg_id) => {
						selected_bg = bgs.get(bg_id)?
						is_text = mode == 0 or bg_id < 2
						if is_text {
							while $i < 240 {
								pixel = if mode == 0 {
									palette_index = mode0_line.indices.get($i * 4 + bg_id)?
									bg_palette_pixel(paletteram, palette_index)?
								} else {
									sample_text_bg(vram, paletteram, selected_bg, $i, row_num)?
								}
								color = pixel_or_backdrop(pixel, backdrop_color)?
								$new_fb = $new_fb.set(starting_idx.plus_wrap($i), color)?
								$i = $i + 1
							}
						} else {
							selected_affine = if (bg_id == 3) bg3 else bg2
							var $x = selected_affine.x
							var $y = selected_affine.y
							while $i < 240 {
								pixel = if mode <= 2 {
									sample_affine_bg(vram, paletteram, selected_bg.cnt, $x, $y)?
								} else {
									sample_bitmap_bg(vram, paletteram, dispcnt, mode, $x, $y)?
								}
								color = pixel_or_backdrop(pixel, backdrop_color)?
								$new_fb = $new_fb.set(starting_idx.plus_wrap($i), color)?
								$x = $x.plus_wrap(selected_affine.pa)
								$y = $y.plus_wrap(selected_affine.pc)
								$i = $i + 1
							}
						}
					}
					Composite => {
						objs = prepare_obj_line(oam, dispcnt, row_num)?
						mosaic_h = Bits.get_seg_of_u16_certain(mosaic, 0, 4).plus_wrap(1)
						mosaic_v = Bits.get_seg_of_u16_certain(mosaic, 4, 4).plus_wrap(1)
						# Text BGs sample directly at the mosaic block's top-left screen coordinates;
						# Affine BGs rewind their source coordinates by dy rows (PB, PD)
						# and dx columns (PA, PC) to sample the same position.
						bg_mosaic_dy = row_num.mod_by(mosaic_v.to_u64())
						mosaic_y = row_num.minus_wrap(bg_mosaic_dy)
						obj_mosaic_h = Bits.get_seg_of_u16_certain(mosaic, 8, 4).plus_wrap(1)
						obj_mosaic_v = Bits.get_seg_of_u16_certain(mosaic, 12, 4).plus_wrap(1)
						obj_mosaic_dy = row_num.mod_by(obj_mosaic_v.to_u64())
						var $bg2_fixed_x : I32
						var $bg2_fixed_y : I32
						bg2_mosaic_on = Bits.get_ith_bit_u16_certain(bg_rgs.bg2.cnt, 6)
						var $bg3_fixed_x : I32
						var $bg3_fixed_y : I32
						bg3_mosaic_on = Bits.get_ith_bit_u16_certain(bg_rgs.bg3.cnt, 6)
						dy = bg_mosaic_dy.to_i32_wrap()
						($bg2_fixed_x, $bg2_fixed_y) = affine_row_start(bg2, bg2_mosaic_on, dy)
						($bg3_fixed_x, $bg3_fixed_y) = affine_row_start(bg3, bg3_mosaic_on, dy)
						var $obj_latch = {
							pixel: Transparent,
							priority: 4.U16,
							mosaic_on: False,
							obj_window: False,
							semi_transparent: False,
						}
						while $i < 240 {
							bg_mosaic_dx = $i.mod_by(mosaic_h.to_u64())
							mosaic_x = $i.minus_wrap(bg_mosaic_dx)
							obj_layer =
								sample_obj_layer(vram, paletteram, dispcnt, objs, $i, row_num, obj_mosaic_dy)?
							if !obj_layer.mosaic_on
								or !$obj_latch.mosaic_on
								or obj_layer.priority < $obj_latch.priority
								or $i.mod_by(obj_mosaic_h.to_u64()) == 0 {
								$obj_latch = obj_layer
							}
							layer_mask = select_windows_mask(dispcnt, windows, $i, obj_layer.obj_window)
							visible_bg_mask = active_bg_mask.bitwise_and(layer_mask)
							var $top = { pixel: Transparent, priority: 4, layer: 5 }
							var $second = $top
							dx = bg_mosaic_dx.to_i32_wrap()
							(sample_bg2_fixed_x, sample_bg2_fixed_y) =
								affine_sample_position(bg2, $bg2_fixed_x, $bg2_fixed_y, bg2_mosaic_on, dx)
							(sample_bg3_fixed_x, sample_bg3_fixed_y) =
								affine_sample_position(bg3, $bg3_fixed_x, $bg3_fixed_y, bg3_mosaic_on, dx)
							if mode <= 2 {
								var $j = if (mode == 2) 2.U64 else 0.U64 # Iterating BGs
								while $j < (if (mode == 1) 3 else 4) {
									# Does the game have this BG on & allowed by the window mask at this pixel?
									# No point of check (8 + $j) of dispcnt as L125 included that
									if Bits.get_ith_bit_u16_certain(visible_bg_mask, $j.to_u8_wrap()) {
										bg = bgs.get($j)?
										bg_pixel = if mode == 0 {
											sample_x = if (Bits.get_ith_bit_u16_certain(bg.cnt, 6)) mosaic_x else $i
											palette_index = mode0_line.indices.get(sample_x * 4 + $j)?
											bg_palette_pixel(paletteram, palette_index)?
										} else if $j == 2 {
											sample_affine_bg(vram, paletteram, bg.cnt, sample_bg2_fixed_x, sample_bg2_fixed_y)?
										} else if $j == 3 {
											# deleted mode == 2 check here, as only mode 2 can reach here with bg = 3
											sample_affine_bg(vram, paletteram, bg.cnt, sample_bg3_fixed_x, sample_bg3_fixed_y)?
										} else if Bits.get_ith_bit_u16_certain(bg.cnt, 6) {
											sample_text_bg(vram, paletteram, bg, mosaic_x, mosaic_y)?
										} else {
											sample_text_bg(vram, paletteram, bg, $i, row_num)?
										}
										priority = Bits.get_seg_of_u16_certain(bg.cnt, 0, 2)
										if bg_pixel != Transparent and priority < $top.priority {
											$second = $top
											$top = { pixel: bg_pixel, layer: $j.to_u8_wrap(), priority: priority }
										} else if bg_pixel != Transparent and priority < $second.priority {
											$second = { pixel: bg_pixel, layer: $j.to_u8_wrap(), priority: priority }
										}
									}
									$j = $j + 1
								}
							} else if visible_bg_mask != 0 {
								# no need to check if mode < 6 as it cannot be mode 0 - 2 when reaching here
								# plus mode 6/7 has valid bg mask = 0
								# So != 0 --> mode 3/4/5 --> 0b100 -> BG2 is on
								bg_pixel =
									sample_bitmap_bg(vram, paletteram, dispcnt, mode, sample_bg2_fixed_x, sample_bg2_fixed_y)?
								if bg_pixel != Transparent {
									$top = {
										pixel: bg_pixel,
										layer: 2,
										priority: Bits.get_seg_of_u16_certain(bg_rgs.bg2.cnt, 0, 2),
									}
								}
							}
							if $obj_latch.pixel != Transparent and Bits.get_ith_bit_u16_certain(layer_mask, 4) {
								if $obj_latch.priority <= $top.priority {
									$second = $top
									$top = { pixel: $obj_latch.pixel, priority: $obj_latch.priority, layer: 4 }
								} else if $obj_latch.priority <= $second.priority {
									$second = { pixel: $obj_latch.pixel, priority: $obj_latch.priority, layer: 4 }
								}
							}
							final_color = resolve_color(
								$top,
								$second,
								$obj_latch.semi_transparent,
								layer_mask,
								effect_mode,
								effects,
								backdrop_color,
							)?
							$new_fb = $new_fb.set(starting_idx.plus_wrap($i), final_color)?
							if mode >= 1 and mode <= 5 {
								$bg2_fixed_x = $bg2_fixed_x.plus_wrap(bg2.pa)
								$bg2_fixed_y = $bg2_fixed_y.plus_wrap(bg2.pc)
							}
							if mode == 2 {
								$bg3_fixed_x = $bg3_fixed_x.plus_wrap(bg3.pa)
								$bg3_fixed_y = $bg3_fixed_y.plus_wrap(bg3.pc)
							}
							$i = $i + 1
						}
					}
				}
			}
			if Bits.get_ith_bit_u16_certain(effects.green_swap, 0) {
				$new_fb = apply_green_swap($new_fb, starting_idx)?
			}
			Ok({ ..ppu, framebuffer: $new_fb, bg_vram_latch: $bg_latch })
		}
	}

	sample_text_bg : List(U8),
	List(U8),
	PpuTypes.TextBgRegs,
	U64,
	U64 -> Try(
		Pixel,
		[OutOfBounds],
	)
	sample_text_bg = |vram, paletteram, bg, screen_x, screen_y| {
		is_8bpp = Bits.get_ith_bit_u16_certain(bg.cnt, 7)
		if (screen_x > 239 or screen_y > 159) return Err(OutOfBounds)
		width = if (Bits.get_ith_bit_u16_certain(bg.cnt, 14)) 512 else 256
		height = if (Bits.get_ith_bit_u16_certain(bg.cnt, 15)) 512 else 256
		source_x = screen_x.plus_wrap(bg.hofs.to_u64()).mod_by(width)
		source_y = screen_y.plus_wrap(bg.vofs.to_u64()).mod_by(height)
		(tile_x, tile_y) = (source_x // 8, source_y // 8)
		(pixel_x, pixel_y) = (source_x.mod_by(8), source_y.mod_by(8))
		entry_offset = mode0_map_entry_offset(bg.cnt, tile_x, tile_y)
		if (entry_offset.plus_wrap(1) >= 65536) return Err(OutOfBounds)
		entry = read_u16_le(vram, entry_offset)?
		flip_x = Bits.get_ith_bit_u16_certain(entry, 10)
		sample_x = if (flip_x) 7 - pixel_x else pixel_x
		row_offset = mode0_tile_row_offset(bg.cnt, entry, pixel_y)
		pixel_offset = row_offset + (if (is_8bpp) sample_x else sample_x // 2)
		if (pixel_offset >= 65536) return Err(OutOfBounds)
		raw_idx = vram.get(pixel_offset)?
		final_idx = if is_8bpp {
			raw_idx
		} else {
			lsb = if (sample_x.mod_by(2) == 0) 0 else 4
			Bits.get_seg_of_u8_certain(raw_idx, lsb, 4)
		}
		bg_palette_pixel(paletteram, mode0_palette_index(is_8bpp, entry, final_idx))
	}
}

is_mode0_tilemap_fetch_cycle : U64, U16 -> Bool
is_mode0_tilemap_fetch_cycle = |cycle, hofs| {
	step = cycle // 4 + (hofs.mod_by(8).to_u64())
	cycle < 1007 and step >= 8 and step.mod_by(8) == 0
}

mode0_map_entry_offset : U16, U64, U64 -> U64
mode0_map_entry_offset = |bgcnt, tile_x, tile_y| {
	map_base = Bits.get_seg_of_u16_certain(bgcnt, 8, 5) * (2 * 1024)
	width = if (Bits.get_ith_bit_u16_certain(bgcnt, 14)) 512 else 256
	block = ((tile_y // 32).times_wrap(width // 256)).plus_wrap(tile_x // 32)
	within_block = tile_y.mod_by(32).times_wrap(32).plus_wrap(tile_x.mod_by(32))
	map_base.to_u64().plus_wrap(block.times_wrap(32 * 32 * 2)).plus_wrap(within_block.times_wrap(2))
}

mode0_tile_row_offset : U16, U16, U64 -> U64
mode0_tile_row_offset = |bgcnt, entry, pixel_y| {
	is_8bpp = Bits.get_ith_bit_u16_certain(bgcnt, 7)
	tile_base = Bits.get_seg_of_u16_certain(bgcnt, 2, 2) * (16 * 1024)
	tile_num = Bits.get_seg_of_u16_certain(entry, 0, 10).to_u64()
	flip_y = Bits.get_ith_bit_u16_certain(entry, 11)
	sample_y = if (flip_y) 7 - pixel_y else pixel_y
	bytes_per_row = if (is_8bpp) 8 else 4.U64
	tile_base.to_u64() + (tile_num * 8 + sample_y) * bytes_per_row
}

mode0_map_fetch_position : U64, PpuTypes.TextBgRegs, U64 -> { entry_offset : U64, pixel_y : U64 }
mode0_map_fetch_position = |cycle, bg, sample_line| {
	width_tiles = if (Bits.get_ith_bit_u16_certain(bg.cnt, 14)) 64 else 32.U64
	height_tiles = if (Bits.get_ith_bit_u16_certain(bg.cnt, 15)) 64 else 32.U64

	step = cycle // 4 + bg.hofs.mod_by(8).to_u64()
	# The first tilemap fetch is at step 8.
	tiles_since_first_fetch = (step - 8) // 8
	unwrapped_tile_x = bg.hofs.to_u64() // 8 + tiles_since_first_fetch
	y = sample_line.plus_wrap(bg.vofs.to_u64())
	tile_x = unwrapped_tile_x.mod_by(width_tiles)
	tile_y = (y // 8).mod_by(height_tiles)

	{ entry_offset: mode0_map_entry_offset(bg.cnt, tile_x, tile_y), pixel_y: y.mod_by(8) }
}

mode0_begin_tile_row : U16, U16, U64 -> { next_addr : U64, halfwords_left : U8 }
mode0_begin_tile_row = |bgcnt, entry, pixel_y| {
	row_start = mode0_tile_row_offset(bgcnt, entry, pixel_y)
	is_8bpp = Bits.get_ith_bit_u16_certain(bgcnt, 7)
	flip_x = Bits.get_ith_bit_u16_certain(entry, 10)
	match (is_8bpp, flip_x) { # horizontally flipped tile starts at the last halfword and is read backwards
		(True, True) => { next_addr: row_start.plus_wrap(6), halfwords_left: 4 }
		(True, False) => { next_addr: row_start, halfwords_left: 4 }
		(False, True) => { next_addr: row_start.plus_wrap(2), halfwords_left: 2 }
		(False, False) => { next_addr: row_start, halfwords_left: 2 }
	}
}

mode0_fetch_tilemap_entry : List(U8),
U64,
PpuTypes.TextBgRegs,
U64,
Mode0BgFetchState,
U16 -> Try(
	{ state : Mode0BgFetchState, latch : U16 },
	[OutOfBounds],
)
mode0_fetch_tilemap_entry = |vram, cycle, bg, sample_line, state, prev_latch| {
	# Better call s_mode0_tilemap_fetch() to make sure you're reading tilemaps
	pos = mode0_map_fetch_position(cycle, bg, sample_line)
	entry = fetch_mode0_bg_halfword(vram, pos.entry_offset, prev_latch)?
	if (cycle >= 1004) return Ok({ state, latch: entry })
	row = mode0_begin_tile_row(bg.cnt, entry, pos.pixel_y)
	Ok({ state: { ..state, entry, row, pixels_left: 0 }, latch: entry })
}

mode0_fetch_tile_halfword : List(U8), Mode0TileRow, Bool, U16 -> Try({ raw : U16, row : Mode0TileRow }, [OutOfBounds])
mode0_fetch_tile_halfword = |vram, row, flip_x, prev_latch| {
	raw = fetch_mode0_bg_halfword(vram, row.next_addr, prev_latch)?
	# Caller please make sure halfwords_left != 0
	if (row.halfwords_left == 1) return Ok({ raw, row: { ..row, halfwords_left: 0 } })
	Ok({
		row: {
			next_addr: if (flip_x) row.next_addr.minus_wrap(2) else row.next_addr.plus_wrap(2),
			halfwords_left: row.halfwords_left - 1,
		},
		raw,
	})
}

mode0_unpack_tile_pixel : U16, U16, U16, U8 -> U8
mode0_unpack_tile_pixel = |bgcnt, entry, raw, pixel_in_halfword| {
	is_8bpp = Bits.get_ith_bit_u16_certain(bgcnt, 7)
	flip_x = Bits.get_ith_bit_u16_certain(entry, 10)
	if is_8bpp {
		byte_index = if (flip_x) 1 - pixel_in_halfword else pixel_in_halfword
		raw.shr_wrap(byte_index * 8).to_u8_wrap()
	} else {
		half_byte_index = if (flip_x) 3 - pixel_in_halfword else pixel_in_halfword
		Bits.get_seg_of_u16_certain(raw, half_byte_index * 4, 4).to_u8_wrap()
	}
}

mode0_palette_index : Bool, U16, U8 -> U8
mode0_palette_index = |is_8bpp, entry, pixel| {
	if (pixel == 0 or is_8bpp) return pixel
	Bits.get_seg_of_u16_certain(entry, 12, 4).to_u8_wrap().times_wrap(16).plus_wrap(pixel)
}

mode0_next_bg_pixel : List(U8),
U16,
Mode0BgFetchState,
U16 -> Try(
	Mode0BgStepResult,
	[OutOfBounds],
)
mode0_next_bg_pixel = |vram, bgcnt, state, prev_latch| {
	is_8bpp = Bits.get_ith_bit_u16_certain(bgcnt, 7)
	pixels_per_halfword = if (is_8bpp) 2.U8 else 4.U8
	(state_for_pixel, next_latch) = match (state.pixels_left, (state.row).halfwords_left) {
		(0, 0) => return Ok({ index: 0, state, latch: prev_latch })
		(0, _) => {
			flip_x = Bits.get_ith_bit_u16_certain(state.entry, 10)
			fetched =
				mode0_fetch_tile_halfword(vram, state.row, flip_x, prev_latch)?
			(
				{ ..state, row: fetched.row, raw: fetched.raw, pixels_left: pixels_per_halfword },
				fetched.raw,
			)
		}
		(_, _) => (state, prev_latch)
	}
	pixel_in_halfword = pixels_per_halfword - state_for_pixel.pixels_left
	pixel = mode0_unpack_tile_pixel(bgcnt, state_for_pixel.entry, state_for_pixel.raw, pixel_in_halfword)
	index = mode0_palette_index(is_8bpp, state_for_pixel.entry, pixel)

	Ok({
		index,
		state: { ..state_for_pixel, pixels_left: state_for_pixel.pixels_left - 1 },
		latch: next_latch,
	})
}

mode0_step_bg_slot : List(U8),
U64,
PpuTypes.TextBgRegs,
U64,
Mode0BgFetchState,
U16 -> Try(
	Mode0BgStepResult,
	[OutOfBounds],
)
mode0_step_bg_slot = |vram, cycle, bg, sample_line, state, prev_latch| {
	pixel_step = mode0_next_bg_pixel(vram, bg.cnt, state, prev_latch)?
	if (!is_mode0_tilemap_fetch_cycle(cycle, bg.hofs)) return Ok(pixel_step)
	tilemap_step =
		mode0_fetch_tilemap_entry(vram, cycle, bg, sample_line, pixel_step.state, pixel_step.latch)?
	Ok({ index: pixel_step.index, state: tilemap_step.state, latch: tilemap_step.latch })
}

mode0_fetch_scanline : List(U8),
List(PpuTypes.TextBgRegs),
U16,
U64,
U16,
U16 -> Try(
	{ indices : List(U8), latch : U16 },
	[OutOfBounds],
)
mode0_fetch_scanline = |vram, bgs, active_bg_mask, row_num, mosaic, initial_latch| {
	# Given this row num, what 4 pixel per bg give?
	mosaic_v = Bits.get_seg_of_u16_certain(mosaic, 4, 4).plus_wrap(1)
	mosaic_y = row_num.minus_wrap(row_num.mod_by(mosaic_v.to_u64()))

	var $states = List.repeat(empty_mode0_bg_fetch_state, 4)
	var $latch = initial_latch
	var $indices = List.repeat(0.U8, 240 * 4)
	var $cycle = 1.U64

	while $cycle <= 1232 {
		bg_id = $cycle.mod_by(4)
		# Is bro awake?
		if Bits.get_ith_bit_u16_certain(active_bg_mask, bg_id.to_u8_wrap()) {
			rgs = bgs.get(bg_id)?
			sample_line = if (Bits.get_ith_bit_u16_certain(rgs.cnt, 6)) mosaic_y else row_num
			{ index, state, latch } =
				mode0_step_bg_slot(vram, $cycle, rgs, sample_line, $states.get(bg_id)?, $latch)?
			$states = $states.set(bg_id, state)?
			$latch = latch
			# 4 cycles -> 1 dot, 1 slot per BG
			# 0..7 dots -> no tilemap read yet for BGs with no horizontal scroll
			# 8th dot -> reading first tilemap entry
			# 9..248 -> giving pixel of different bgs for x = dot - 9
			dot = $cycle // 4
			if dot >= 9 and dot < 249 {
				$indices = $indices.set((dot - 9) * 4 + bg_id, index)?
			}
		}
		$cycle = $cycle + 1
	}
	Ok({ indices: $indices, latch: $latch })
}

decode_size : U16, U16 -> Try((U64, U64), [OutOfBounds, ProhibitedCode])
decode_size = |shape, size| {
	# P67, OBJ Size
	if (shape > 2 or size > 3) return Err(ProhibitedCode)
	sizes = [
		(8, 8),
		(16, 16),
		(32, 32),
		(64, 64),
		(16, 8),
		(32, 8),
		(32, 16),
		(64, 32),
		(8, 16),
		(8, 32),
		(16, 32),
		(32.U64, 64.U64),
	]
	sizes.get(shape.to_u64() * 4 + size.to_u64())
}

read_obj : List(U8),
U64 -> Try(
	{ attr0 : U16, attr1 : U16, attr2 : U16 },
	[OutOfBounds],
)
read_obj = |oam, obj_num| {
	if obj_num >= 128 {
		Err(OutOfBounds)
	} else {
		base = obj_num * 8
		Ok({
			attr0: read_u16_le(oam, base)?,
			attr1: read_u16_le(oam, base.plus_wrap(2))?,
			attr2: read_u16_le(oam, base.plus_wrap(4))?,
		})
	}
}

sample_obj_index : List(U8),
U16,
PreparedObj,
U64,
U64,
U64 -> Try(
	[Outside, Transparent, Index(U8)],
	[
		OutOfBounds,
		TempNotSupportedObj,
		ProhibitedCode,
	],
)
sample_obj_index = |vram, dispcnt, obj, screen_x, screen_y, obj_mosaic_dy| {
	if (screen_x >= 240 or screen_y >= 160) return Err(OutOfBounds)
	is_8bpp = Bits.get_ith_bit_u16_certain(obj.attr0, 13)
	is_2d = !Bits.get_ith_bit_u16_certain(dispcnt, 6)
	if (Bits.get_seg_of_u16_certain(obj.attr0, 8, 2) == 2) return Ok(Outside)
	obj_mode = Bits.get_seg_of_u16_certain(obj.attr0, 10, 2)
	if (obj_mode == 3) return Err(TempNotSupportedObj)
	mode = Bits.get_seg_of_u16_certain(dispcnt, 0, 3)
	obj_x = Bits.get_seg_of_u16_certain(obj.attr1, 0, 9)
	obj_y = Bits.get_seg_of_u16_certain(obj.attr0, 0, 8)
	shape = Bits.get_seg_of_u16_certain(obj.attr0, 14, 2)
	flip_x = Bits.get_ith_bit_u16_certain(obj.attr1, 12)
	flip_y = Bits.get_ith_bit_u16_certain(obj.attr1, 13)
	local_x = screen_x.plus_wrap(512).minus_wrap(obj_x.to_u64()).mod_by(512)
	local_y = screen_y.plus_wrap(256).minus_wrap(obj_y.to_u64()).mod_by(256)
	if (shape == 3) return Err(ProhibitedCode)
	(width, height) = (obj.width, obj.height)
	box_height = if (Bits.get_seg_of_u16_certain(obj.attr0, 8, 2) == 3) height * 2 else height
	box_width = if (Bits.get_seg_of_u16_certain(obj.attr0, 8, 2) == 3) width * 2 else width
	# Current screen pixel is outside this OBJ
	if (local_x >= box_width or local_y >= box_height) return Ok(Outside)
	adjusted_y = if (obj_mode != 2
		and Bits.get_ith_bit_u16_certain(obj.attr0, 12)) local_y.minus_wrap(local_y.min(obj_mosaic_dy)) else local_y
	(sample_x, sample_y) = match obj.affine {
		None => {
			x = if (flip_x) width.minus_wrap(1).minus_wrap(local_x) else local_x
			y = if (flip_y) height.minus_wrap(1).minus_wrap(adjusted_y) else adjusted_y
			(x, y)
		}
		Matrix(p) => {
			dx = local_x.to_i32_wrap().minus_wrap((box_width // 2).to_i32_wrap())
			dy = adjusted_y.to_i32_wrap().minus_wrap((box_height // 2).to_i32_wrap())
			fixed_x = p.pa * dx + p.pb * dy + width.to_i32_wrap() * 128
			fixed_y = p.pc * dx + p.pd * dy + height.to_i32_wrap() * 128
			if fixed_x < 0 or fixed_x >= (width * 256).to_i32_wrap()
				or fixed_y < 0 or fixed_y >= (height * 256).to_i32_wrap() {
				return Ok(Outside)
			} else {
				((fixed_x // 256).to_u64_wrap(), (fixed_y // 256).to_u64_wrap())
			}
		}
	}
	tile_x = sample_x // 8
	tile_y = sample_y // 8
	tile_units = if (is_8bpp) 2 else 1
	raw_tile_num = Bits.get_seg_of_u16_certain(obj.attr2, 0, 10).to_u64()
	if (mode > 2 and raw_tile_num < 512) return Ok(Outside)
	base_tile_num = if (is_8bpp and is_2d) raw_tile_num.bitwise_and(0b1111_1111_1111_1110) else raw_tile_num
	tile_num = if is_2d {
		column = (base_tile_num.mod_by(32).plus_wrap(tile_x.times_wrap(tile_units))).mod_by(32)
		row = (base_tile_num // 32).plus_wrap(tile_y).mod_by(32)
		row.times_wrap(32).plus_wrap(column)
	} else {
		tile_row_stride = (width // 8).times_wrap(tile_units)
		tile_offset_units = tile_y.times_wrap(tile_row_stride).plus_wrap(tile_x.times_wrap(tile_units))
		base_tile_num.plus_wrap(tile_offset_units).mod_by(1024)
	}
	tile_start = (0x10000.U64).plus_wrap(tile_num.times_wrap(32))
	pixel_x = sample_x.mod_by(8)
	pixel_y = sample_y.mod_by(8)
	byte_offset = if (is_8bpp) pixel_y.times_wrap(8).plus_wrap(pixel_x) else pixel_y.times_wrap(4).plus_wrap(pixel_x // 2)
	pixel_addr = (0x10000.U64).plus_wrap(tile_start.plus_wrap(byte_offset).mod_by(0x8000))
	pixel_byte = vram.get(pixel_addr)?
	final_idx = if is_8bpp {
		pixel_byte
	} else {
		lsb = if (pixel_x.mod_by(2) == 0) 0 else 4
		Bits.get_seg_of_u8_certain(pixel_byte, lsb, 4)
	}
	if (final_idx == 0) Ok(Transparent) else Ok(Index(final_idx))
}

sample_obj : List(U8),
List(U8),
U16,
PreparedObj,
U64,
U64,
U64 -> Try(
	[Outside, Transparent, Color(U16), ObjWindow],
	[
		OutOfBounds,
		TempNotSupportedObj,
		ProhibitedCode,
	],
)
sample_obj = |vram, paletteram, dispcnt, obj, screen_x, screen_y, obj_mosaic_dy| {
	match sample_obj_index(vram, dispcnt, obj, screen_x, screen_y, obj_mosaic_dy)? {
		Index(final_idx) => {
			obj_mode = Bits.get_seg_of_u16_certain(obj.attr0, 10, 2)
			# Impossible to have mode 3 here
			if obj_mode == 2 {
				Ok(ObjWindow)
			} else {
				is_8bpp = Bits.get_ith_bit_u16_certain(obj.attr0, 13)
				palette_num = Bits.get_seg_of_u16_certain(obj.attr2, 12, 4)
				p_idx = if is_8bpp {
					final_idx.to_u64()
				} else {
					palette_num.times_wrap(16).plus_wrap(final_idx.to_u16()).to_u64()
				}
				p_offset = p_idx.times_wrap(2) + 0x200
				color = read_rgb555(paletteram, p_offset)?
				Ok(Color(color))
			}
		}
		Outside => Ok(Outside)
		Transparent => Ok(Transparent)
	}
}

sample_obj_layer : List(U8),
List(U8),
U16,
List(PreparedObj),
U64,
U64,
U64 -> Try(
	{
		pixel : Pixel,
		priority : U16,
		mosaic_on : Bool,
		obj_window : Bool,
		semi_transparent : Bool,
	},
	[OutOfBounds, TempNotSupportedObj, ProhibitedCode],
)
sample_obj_layer = |vram, paletteram, dispcnt, objs, screen_x, screen_y, obj_mosaic_dy| {
	if Bits.get_ith_bit_u16_certain(dispcnt, 12) {
		var $pixel = Transparent
		var $priority = 4.U16
		var $obj_window = False
		obj_count = objs.len()
		var $obj_idx = 0.U64
		var $mosaic_on = False
		var $semi_transparent = False
		while $obj_idx < obj_count {
			obj = objs.get($obj_idx)?
			obj_mode = Bits.get_seg_of_u16_certain(obj.attr0, 10, 2)
			cur_priority = Bits.get_seg_of_u16_certain(obj.attr2, 10, 2)
			cur_mosaic_on = obj_mode != 2 and Bits.get_ith_bit_u16_certain(obj.attr0, 12)
			sampled = sample_obj(vram, paletteram, dispcnt, obj, screen_x, screen_y, obj_mosaic_dy)?
			# Transparent OBJ texels may update priority/mosaic without replacing color or its alpha flag.
			if (sampled == Outside) {} else if sampled == Transparent {
				if cur_priority < $priority or $pixel == Transparent {
					$priority = cur_priority
					$mosaic_on = cur_mosaic_on
				}
			} else if sampled == ObjWindow {
				$obj_window = True
			} else {
				if cur_priority < $priority or $pixel == Transparent {
					$priority = cur_priority
					$pixel = sampled
					$mosaic_on = cur_mosaic_on
					$semi_transparent = obj_mode == 1
				}
			}
			$obj_idx = $obj_idx + 1
		}
		match $pixel {
			Color(c) => Ok({ pixel: Color(c), priority: $priority, mosaic_on: $mosaic_on, obj_window: $obj_window, semi_transparent: $semi_transparent })
			_ => Ok({ pixel: Transparent, priority: $priority, mosaic_on: $mosaic_on, obj_window: $obj_window, semi_transparent: $semi_transparent })
		}
	} else {
		Ok({ pixel: Transparent, priority: 4.U16, mosaic_on: False, obj_window: False, semi_transparent: False }) # again, 4 is a fake priority.
	}
}

prepare_obj_line : List(U8),
U16,
U64 -> Try(
	List(PreparedObj),
	[OutOfBounds, ProhibitedCode],
)
prepare_obj_line = |oam, dispcnt, row_num| {
	if !Bits.get_ith_bit_u16_certain(dispcnt, 12) {
		Ok([])
	} else if row_num >= 160 {
		Err(OutOfBounds)
	} else {
		var $objs = []
		var $i = 0.U64
		while $i < 128 {
			obj = read_obj(oam, $i)?
			if Bits.get_seg_of_u16_certain(obj.attr0, 8, 2) != 2 {
				shape = Bits.get_seg_of_u16_certain(obj.attr0, 14, 2)
				size = Bits.get_seg_of_u16_certain(obj.attr1, 14, 2)
				(width, height) = decode_size(shape, size)?
				box_height = if (Bits.get_seg_of_u16_certain(obj.attr0, 8, 2) == 3) height * 2 else height
				obj_y = Bits.get_seg_of_u16_certain(obj.attr0, 0, 8).to_u64()
				end_y = obj_y.plus_wrap(box_height).mod_by(256)
				# a wrapped OBJ end Y keeps only the top segment, stolen from NBA
				if (row_num >= obj_y or end_y < obj_y) and row_num < end_y {
					affine = if Bits.get_ith_bit_u16_certain(obj.attr0, 8) {
						matrix_idx = Bits.get_seg_of_u16_certain(obj.attr1, 9, 5).to_u64()
						Matrix(read_obj_affine(oam, matrix_idx)?)
					} else {
						None
					}
					$objs = $objs.append({
						attr0: obj.attr0,
						attr1: obj.attr1,
						attr2: obj.attr2,
						affine: affine,
						width: width,
						height: height,
					})
				}
			}
			$i = $i + 1
		}
		Ok($objs)
	}
}

window_x_contains : U16, U64 -> Bool
window_x_contains = |winh, screen_x| {
	left = Bits.get_seg_of_u16_certain(winh, 8, 8).to_u64()
	right = Bits.get_seg_of_u16_certain(winh, 0, 8).to_u64()
	if left < right {
		screen_x >= left and screen_x < right
	} else if left > right {
		screen_x >= left or screen_x < right
	} else False
}

select_windows_mask : U16,
{
	win0h : U16,
	win1h : U16,
	win0v : U16,
	win1v : U16,
	winin : U16,
	winout : U16,
	win0_y_active : Bool,
	win1_y_active : Bool,
},
U64,
Bool -> U16
select_windows_mask = |dispcnt, windows, screen_x, obj_window| {
	if Bits.get_seg_of_u16_certain(dispcnt, 13, 3) == 0 {
		# Effects Obj BG3 ... BG0, 1 -> Layer in the composition of this pixel
		0b11_1111.U16
	} else if windows.win0_y_active
		and Bits.get_ith_bit_u16_certain(dispcnt, 13)
		and window_x_contains(windows.win0h, screen_x) {
		Bits.get_seg_of_u16_certain(windows.winin, 0, 6)
	} else if windows.win1_y_active
		and Bits.get_ith_bit_u16_certain(dispcnt, 14)
		and window_x_contains(windows.win1h, screen_x) {
		Bits.get_seg_of_u16_certain(windows.winin, 8, 6)
	} else if obj_window and Bits.get_ith_bit_u16_certain(dispcnt, 15) {
		Bits.get_seg_of_u16_certain(windows.winout, 8, 6)
	} else {
		Bits.get_seg_of_u16_certain(windows.winout, 0, 6)
	}
}

sample_bitmap_bg : List(U8), List(U8), U16, U16, I32, I32 -> Try(Pixel, [OutOfBounds])
sample_bitmap_bg = |vram, paletteram, dispcnt, mode, fixed_x, fixed_y| {
	match mode {
		3 => sample_mode3_bg(vram, fixed_x, fixed_y)
		4 => sample_mode4_bg(vram, paletteram, dispcnt, fixed_x, fixed_y)
		_ => sample_mode5_bg(vram, dispcnt, fixed_x, fixed_y)
	}
}

sample_mode3_bg : List(U8), I32, I32 -> Try(Pixel, [OutOfBounds])
sample_mode3_bg = |vram, fixed_x, fixed_y| {
	if fixed_x >= 240 * 256 or fixed_x < 0 or fixed_y >= 160 * 256 or fixed_y < 0 {
		Ok(Transparent)
	} else {
		(source_x, source_y) = (fixed_x // 256, fixed_y // 256)
		offset = 2 * (source_y * 240 + source_x)
		Ok(Color(read_rgb555(vram, offset.to_u64_wrap())?))
	}
}

sample_mode4_bg : List(U8), List(U8), U16, I32, I32 -> Try(Pixel, [OutOfBounds])
sample_mode4_bg = |vram, paletteram, dispcnt, fixed_x, fixed_y| {
	if fixed_x >= 240 * 256 or fixed_x < 0 or fixed_y >= 160 * 256 or fixed_y < 0 {
		Ok(Transparent)
	} else {
		(source_x, source_y) = (fixed_x // 256, fixed_y // 256)
		# 0xA000 is literally some value set by GBA hardware, ok I guess.
		page_base = if (Bits.get_ith_bit_u16_certain(dispcnt, 4)) 0xA000.I32 else 0
		offset = (page_base.plus_wrap(source_y.times_wrap(240)).plus_wrap(source_x)).to_u64_wrap()
		bg_palette_pixel(paletteram, List.get(vram, offset)?)
	}
}

sample_mode5_bg : List(U8), U16, I32, I32 -> Try(Pixel, [OutOfBounds])
sample_mode5_bg = |vram, dispcnt, fixed_x, fixed_y| {
	if fixed_x >= 160 * 256 or fixed_x < 0 or fixed_y >= 128 * 256 or fixed_y < 0 {
		Ok(Transparent)
	} else {
		(source_x, source_y) = (fixed_x // 256, fixed_y // 256)
		# 0xA000 is literally some value set by GBA hardware, ok I guess.
		page_base = if (Bits.get_ith_bit_u16_certain(dispcnt, 4)) 0xA000.I32 else 0
		offset = page_base.plus_wrap(source_y.times_wrap(160).plus_wrap(source_x).times_wrap(2)).to_u64_wrap()
		Ok(Color(read_rgb555(vram, offset)?))
	}
}

sample_affine_bg : List(U8), List(U8), U16, I32, I32 -> Try(Pixel, [OutOfBounds])
sample_affine_bg = |vram, paletteram, cnt, fixed_x, fixed_y| {
	tile_base = Bits.get_seg_of_u16_certain(cnt, 2, 2).times_wrap(0x4000).to_u64()
	map_base = Bits.get_seg_of_u16_certain(cnt, 8, 5).times_wrap(0x800).to_u64()
	size = (128.U32).shl_wrap(Bits.get_seg_of_u16_certain(cnt, 14, 2).to_u8_wrap())
	fixed_size = size * 256
	if !Bits.get_ith_bit_u16_certain(cnt, 13) and
		(fixed_x >= fixed_size.to_i32_wrap() or fixed_y >= fixed_size.to_i32_wrap() or fixed_x < 0 or fixed_y < 0) {
		Ok(Transparent)
	} else {
		source_x = (fixed_x.to_u32_wrap().bitwise_and(fixed_size - 1) // 256).to_u64()
		source_y = (fixed_y.to_u32_wrap().bitwise_and(fixed_size - 1) // 256).to_u64()
		tile_x = source_x // 8
		tile_y = source_y // 8
		pixel_x = source_x.mod_by(8)
		pixel_y = source_y.mod_by(8)
		entry_offset = map_base.plus_wrap(tile_y.times_wrap(size.to_u64() // 8)).plus_wrap(tile_x)
		if (entry_offset >= 0x10000) return Err(OutOfBounds) # No more than 64KiB
		tile_num = List.get(vram, entry_offset)?
		pixel_offset = tile_base.plus_wrap(tile_num.to_u64() * 64).plus_wrap(pixel_y * 8).plus_wrap(pixel_x)
		idx = List.get(vram, pixel_offset)?
		bg_palette_pixel(paletteram, idx)
	}
}

read_obj_affine : List(U8),
U64 -> Try(
	{ pa : I32, pb : I32, pc : I32, pd : I32 },
	[OutOfBounds],
)
read_obj_affine = |oam, matrix_idx| {
	two_comp_transform_u16 = |x| if (Bits.get_ith_bit_u16_certain(x, 15)) x.to_i32().minus_wrap(65536) else x.to_i32()
	if matrix_idx >= 32 {
		Err(OutOfBounds)
	} else {
		base = matrix_idx * 32
		Ok({
			pa: two_comp_transform_u16(read_u16_le(oam, base + 0x6)?),
			pb: two_comp_transform_u16(read_u16_le(oam, base + 0xE)?),
			pc: two_comp_transform_u16(read_u16_le(oam, base + 0x16)?),
			pd: two_comp_transform_u16(read_u16_le(oam, base + 0x1E)?),
		})
	}
}

blend_rgb555 : U16, U16, U16 -> U16
blend_rgb555 = |color_1, color_2, bldalpha| {
	# RGB555 policy: sum weighted channels before truncation, then saturate to 31.
	ev1 = Bits.get_seg_of_u16_certain(bldalpha, 0, 5).min(16)
	ev2 = Bits.get_seg_of_u16_certain(bldalpha, 8, 5).min(16)
	mixed_r = (31.U16).min(
		(Bits.get_seg_of_u16_certain(color_1, 0, 5) * ev1
			+ Bits.get_seg_of_u16_certain(color_2, 0, 5) * ev2) // 16,
	)
	mixed_g = (31.U16).min(
		(Bits.get_seg_of_u16_certain(color_1, 5, 5) * ev1
			+ Bits.get_seg_of_u16_certain(color_2, 5, 5) * ev2) // 16,
	)
	mixed_b = (31.U16).min(
		(Bits.get_seg_of_u16_certain(color_1, 10, 5) * ev1
			+ Bits.get_seg_of_u16_certain(color_2, 10, 5) * ev2) // 16,
	)
	mixed_r + mixed_g * 32 + mixed_b * 1024
}

brightness_rgb555 : U16, U16, Bool -> U16
brightness_rgb555 = |color, bldy, increase| {
	# Truncate the brightness adjustment before adding or subtracting it.
	evy = Bits.get_seg_of_u16_certain(bldy, 0, 5).min(16)
	r = Bits.get_seg_of_u16_certain(color, 0, 5)
	g = Bits.get_seg_of_u16_certain(color, 5, 5)
	b = Bits.get_seg_of_u16_certain(color, 10, 5)
	(r_adjusted, g_adjusted, b_adjusted) = if increase {
		(
			r + ((31 - r) * evy // 16),
			g + ((31 - g) * evy // 16),
			b + ((31 - b) * evy // 16),
		)
	} else {
		(
			r - (r * evy // 16),
			g - (g * evy // 16),
			b - (b * evy // 16),
		)
	}
	r_adjusted + g_adjusted * 32 + b_adjusted * 1024
}

resolve_color : LayerCandidate,
LayerCandidate,
Bool,
U16,
U16,
{ bldcnt : U16, bldalpha : U16, bldy : U16, green_swap : U16 },
Try(U16, [OutOfBounds]) -> Try(
	U16,
	[OutOfBounds],
)
resolve_color = |
	top,
	second,
	obj_semi_transparent,
	layer_mask,
	effect_mode,
	effects,
	backdrop_color,
| {
	best_pixel = top.pixel
	best_layer = top.layer
	second_pixel = second.pixel
	second_layer = second.layer
	color = pixel_or_backdrop(best_pixel, backdrop_color)?
	normal_alpha = effect_mode == 1 and Bits.get_ith_bit_u16_certain(layer_mask, 5)
		and Bits.get_ith_bit_u16_certain(effects.bldcnt, best_layer)
	# In NBA a topmost semi-transparent OBJ can bypass normal SFX gates.
	force_alpha = best_layer == 4 and obj_semi_transparent
	if best_layer != 5
		and (force_alpha or normal_alpha)
		and Bits.get_ith_bit_u16_certain(effects.bldcnt, 8 + second_layer) {
		second_color = pixel_or_backdrop(second_pixel, backdrop_color)?
		Ok(blend_rgb555(color, second_color, effects.bldalpha))
	} else if Bits.get_ith_bit_u16_certain(layer_mask, 5)
		and effect_mode >= 2
		and Bits.get_ith_bit_u16_certain(effects.bldcnt, best_layer) {
		Ok(brightness_rgb555(color, effects.bldy, effect_mode == 2))
	} else {
		Ok(color)
	}
}

fetch_mode0_bg_halfword : List(U8), U64, U16 -> Try(U16, [OutOfBounds])
fetch_mode0_bg_halfword = |vram, aligned_offset, prev_latch| {
	# You cannot read OBJ bro in mode 0 bro, so the same latch story
	# NBA really figured out anything
	if (aligned_offset >= 0x10000) return Ok(prev_latch)
	read_u16_le(vram, aligned_offset)
}

read_u16_le_masked : List(U8), U64, U16 -> Try(U16, [OutOfBounds])
read_u16_le_masked = |lst, idx, mask| {
	Ok((List.get(lst, idx)?.to_u16()
		+ List.get(lst, idx.plus_wrap(1))?.to_u16().shl_wrap(8)).bitwise_and(mask))
}

read_u16_le : List(U8), U64 -> Try(U16, [OutOfBounds])
read_u16_le = |lst, idx| read_u16_le_masked(lst, idx, 0xFFFF)

read_rgb555 : List(U8), U64 -> Try(U16, [OutOfBounds])
read_rgb555 = |lst, idx| read_u16_le_masked(lst, idx, 0b111_1111_1111_1111)

bg_palette_pixel : List(U8), U8 -> Try(Pixel, [OutOfBounds])
bg_palette_pixel = |paletteram, palette_index| {
	if (palette_index == 0) return Ok(Transparent)
	Ok(Color(read_rgb555(paletteram, palette_index.to_u64() * 2)?))
}

affine_row_start : AffineParams, Bool, I32 -> (I32, I32)
affine_row_start = |affine, mosaic_on, dy| {
	if mosaic_on {
		(affine.x.minus_wrap(affine.pb.times_wrap(dy)), affine.y.minus_wrap(affine.pd.times_wrap(dy)))
	} else {
		(affine.x, affine.y)
	}
}

affine_sample_position : AffineParams, I32, I32, Bool, I32 -> (I32, I32)
affine_sample_position = |affine, fixed_x, fixed_y, mosaic_on, dx| {
	if mosaic_on {
		(fixed_x.minus_wrap(affine.pa.times_wrap(dx)), fixed_y.minus_wrap(affine.pc.times_wrap(dx)))
	} else {
		(fixed_x, fixed_y)
	}
}

select_render_path : U16, U16, U16, BgRegs -> RenderPath
select_render_path = |dispcnt, active_bg_mask, effect_mode, bg_rgs| {
	if (Bits.get_seg_of_u16_certain(dispcnt, 8, 5) == 0) return Backdrop
	if effect_mode != 0
		or dispcnt.bitwise_and(0xF000) != 0 {
		Composite
	} else {
		match active_bg_mask {
			1 if !Bits.get_ith_bit_u16_certain(bg_rgs.bg0.cnt, 6) => SingleBg(0.U64)
			2 if !Bits.get_ith_bit_u16_certain(bg_rgs.bg1.cnt, 6) => SingleBg(1)
			4 if !Bits.get_ith_bit_u16_certain(bg_rgs.bg2.cnt, 6) => SingleBg(2)
			8 if !Bits.get_ith_bit_u16_certain(bg_rgs.bg3.cnt, 6) => SingleBg(3)
			_ => Composite
		}
	}
}

pixel_or_backdrop : Pixel, Try(U16, [OutOfBounds]) -> Try(U16, [OutOfBounds])
pixel_or_backdrop = |pixel, backdrop_color| {
	match pixel {
		Color(c) => Ok(c)
		Transparent => backdrop_color
	}
}

apply_green_swap : List(U16), U64 -> Try(List(U16), [OutOfBounds])
apply_green_swap = |framebuffer, starting_idx| {
	var $i = 0
	green_mask = 0b0000_0011_1110_0000
	rb_mask = 0b0111_1100_0001_1111
	var $new_fb = framebuffer
	while $i <= 238 {
		a = $new_fb.get(starting_idx + $i)?
		b = $new_fb.get(starting_idx + $i + 1)?
		new_a = a.bitwise_and(rb_mask).bitwise_or(b.bitwise_and(green_mask))
		new_b = b.bitwise_and(rb_mask).bitwise_or(a.bitwise_and(green_mask))
		$new_fb = $new_fb.set(starting_idx + $i, new_a)?.set(starting_idx + $i + 1, new_b)?
		$i = $i + 2
	}
	Ok($new_fb)
}
