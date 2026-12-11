import Bits
import SoundTypes
import SoundSquare
import SoundNoise

Sound1Reg : {
	sound1_cntl : U16,
	sound1_cnth : U16,
	sound1_cntx : U16,
}

Sound1State : {
	enabled : Bool,
	length_counter : U8,
	envelope : SoundTypes.EnvelopeState,
	frequency_timer : U32,
	duty_position : U8,
	sweep_shadow : U16,
	sweep_timer : U8,
	sweep_enabled : Bool,
	sweep_negate_used : Bool,
}

Sound2Reg : {
	sound2_cntl : U16,
	sound2_cnth : U16,
}

Sound2State : {
	enabled : Bool,
	length_counter : U8,
	envelope : SoundTypes.EnvelopeState,
	frequency_timer : U32,
	duty_position : U8,
}

Sound3Reg : {
	sound3_cntl : U16,
	sound3_cnth : U16,
	sound3_cntx : U16,
}

Sound3State : {
	enabled : Bool,
	length_counter : U16,
	frequency_timer : U32,
	wave_position : U8,
	current_sample : U8,
}

Sound4Reg : {
	sound4_cntl : U16,
	sound4_cnth : U16,
}

Sound4State : {
	enabled : Bool,
	length_counter : U8,
	envelope : SoundTypes.EnvelopeState,
	frequency_timer : U32,
	lfsr : U16,
	output_high : Bool,
	# Shutdown PSG4 DAC does clear enable bit
	# but the last level until the next noise tick
	held_level : U8,
}

SoundFIFO :: {
	buffer : List(U32),
	read_pos : U8,
	# valid data #, Do not confuse with len of buffer
	count : U8,
	pipe_word : U32,
	pipe_remaining : U8,
	sample : U8,
}

SoundState :: {
	sound1 : Sound1Reg,
	sound1state : Sound1State,
	sound2 : Sound2Reg,
	sound2state : Sound2State,
	sound3 : Sound3Reg,
	sound3state : Sound3State,
	sound4 : Sound4Reg,
	sound4state : Sound4State,
	sound_cntl : U16,
	sound_cnth : U16,
	sound_cntx : U16,
	sound_bias : U16,
	wave_ram : List(U8),
	fifo_a : SoundFIFO,
	fifo_b : SoundFIFO,
	next_frame_step : U8,
	cycles_to_frame_tick : U32,
}.{
	init : () -> SoundState
	init = || {
		{
			sound1: sound1_init(),
			sound1state: sound1_state_init(),
			sound2: sound2_init(),
			sound2state: sound2_state_init(),
			sound3: sound3_init(),
			sound3state: sound3_state_init(),
			sound4: sound4_init(),
			sound4state: sound4_state_init(),
			sound_cntl: 0,
			sound_cnth: 0,
			sound_cntx: 0,
			sound_bias: 0x200,
			wave_ram: List.repeat(0, 32),
			fifo_a: sound_fifo_init(),
			fifo_b: sound_fifo_init(),
			next_frame_step: 0,
			cycles_to_frame_tick: 32768,
		}
	}

	master_enabled : SoundState -> Bool
	master_enabled = |state| Bits.get_ith_bit_u16_certain(state.sound_cntx, 7)

	get_sound_bias : SoundState -> U16
	get_sound_bias = |state| state.sound_bias

	direct_mix_input : SoundState -> SoundTypes.DirectMixInput
	direct_mix_input = |state| {
		{
			fifo_a_sample: state.fifo_a.sample,
			fifo_b_sample: state.fifo_b.sample,
			cnt_h: state.sound_cnth,
			master_on: master_enabled(state),
		}
	}

	psg_mix_input : SoundState -> SoundTypes.PsgMixInput
	psg_mix_input = |state| {
		{
			sound1_level: sound1_sample_level(state.sound1, state.sound1state),
			sound2_level: sound2_sample_level(state.sound2, state.sound2state),
			sound3_level: sound3_sample_level(state.sound3, state.sound3state),
			sound4_level: sound4_sample_level(state.sound4state),
			cnt_l: state.sound_cntl,
			cnt_h: state.sound_cnth,
			master_on: master_enabled(state),
		}
	}

	psg_needs_clock : SoundState -> Bool
	psg_needs_clock = |state| {
		state.sound1state.enabled or state.sound2state.enabled or state.sound3state.enabled
			or state.sound4state.enabled or state.sound4state.held_level != 0
	}

	advance_psg : SoundState, U64 -> SoundState
	advance_psg = |state, elapsed_cycles| {
		# Master on -> the 8-step PSG clock keeps ticking, regardless PSG1/2 on/off
		# FYI the 512Hz clock for this stepping DOES tick when master off
		if (elapsed_cycles == 0) return state

		if !master_enabled(state) {
			until_tick = state.cycles_to_frame_tick.to_u64()
			remaining = if elapsed_cycles < until_tick {
				(until_tick - elapsed_cycles).to_u32_wrap()
			} else { # 32768 comes from the 512 Hz fixed clock for PSGs
				32768 - (elapsed_cycles - until_tick).mod_by(32768).to_u32_wrap()
			} # CPU needs to go this many cyces for it to tick once
			return { ..state, cycles_to_frame_tick: remaining }
		}

		var $left = elapsed_cycles
		var $cur = state
		while $left > 0 {
			until_tick = $cur.cycles_to_frame_tick.to_u64()
			chunk = $left.min(until_tick) # A sweep at the tick can change frequency/stop PSG1, handle separately
			$cur = {
				..$cur,
				sound1state: sound1_advance_phase($cur.sound1, $cur.sound1state, chunk),
				sound2state: sound2_advance_phase($cur.sound2, $cur.sound2state, chunk),
				sound3state: sound3_advance_phase($cur.sound3, $cur.sound3state, chunk, $cur.wave_ram),
				sound4state: sound4_advance_phase($cur.sound4, $cur.sound4state, chunk),
			}
			$left = $left - chunk
			if chunk < until_tick {
				$cur = { ..$cur, cycles_to_frame_tick: (until_tick - chunk).to_u32_wrap() }
			} else {
				step = $cur.next_frame_step
				$cur = psg_frame_tick($cur, step)
				$cur = { ..$cur, next_frame_step: (step + 1).mod_by(8), cycles_to_frame_tick: 32768 }
			}
		}
		$cur
	}

	fifo_timer_mask : SoundState -> U8
	fifo_timer_mask = |state| { # 0b1 -> Timer0 selected; 0b10 -> Timer1; 0b11 -> Both
		if (!master_enabled(state)) return 0
		timer_a = Bits.get_seg_of_u16_certain(state.sound_cnth, 10, 1).to_u8_wrap()
		timer_b = Bits.get_seg_of_u16_certain(state.sound_cnth, 14, 1).to_u8_wrap()
		(1.U8).shl_wrap(timer_a).bitwise_or((1.U8).shl_wrap(timer_b))
	}

	# The two bool is to tell if either fifo needs new vals to be inserted
	on_timer_overflow : SoundState, U8 -> Try((SoundState, SoundTypes.FifoRequests), [OutOfBounds])
	on_timer_overflow = |rgs, overflow_mask| {
		if master_enabled(rgs) {
			timer_a = Bits.get_seg_of_u16_certain(rgs.sound_cnth, 10, 1).to_u8_wrap()
			timer_b = Bits.get_seg_of_u16_certain(rgs.sound_cnth, 14, 1).to_u8_wrap()
			tick_a = Bits.get_ith_bit_u16_certain(overflow_mask.to_u16(), timer_a)
			tick_b = Bits.get_ith_bit_u16_certain(overflow_mask.to_u16(), timer_b)
			(new_fifo_a, bool_fifo_a) = if tick_a {
				(sound_fifo_sample(rgs.fifo_a)?, rgs.fifo_a.count < 4)
			} else {
				(rgs.fifo_a, False)
			}
			(new_fifo_b, bool_fifo_b) = if tick_b {
				(sound_fifo_sample(rgs.fifo_b)?, rgs.fifo_b.count < 4)
			} else {
				(rgs.fifo_b, False)
			}
			Ok((
				{
					..rgs,
					fifo_a: new_fifo_a,
					fifo_b: new_fifo_b,
				},
				{ fifo_a: bool_fifo_a, fifo_b: bool_fifo_b },
			))
		} else {
			Ok((rgs, { fifo_a: False, fifo_b: False }))
		}
	}

	read8 : SoundState, U32 -> Try(U8, [UnsupportedIORegOffset(U32), OutOfBounds])
	read8 = |rgs, addr| {
		match addr {
			0x60 => Ok(rgs.sound1.sound1_cntl.bitwise_and(0b111_1111).to_u8_wrap())
			0x61 => Ok(rgs.sound1.sound1_cntl.shr_wrap(8).to_u8_wrap())
			0x62 => Ok(rgs.sound1.sound1_cnth.bitwise_and(0b1111_1111_1100_0000).to_u8_wrap())
			0x63 => Ok(rgs.sound1.sound1_cnth.shr_wrap(8).to_u8_wrap())
			0x64 | 0x65 => {
				if master_enabled(rgs) {
					raw_16 = rgs.sound1.sound1_cntx.bitwise_and(0b100_0000_0000_0000)
					if addr.mod_by(2) == 0 {
						Ok(raw_16.to_u8_wrap())
					} else {
						Ok(raw_16.shr_wrap(8).to_u8_wrap())
					}
				} else {
					Ok(0)
				}
			}
			0x66 | 0x67 => Ok(0)
			0x68 => {
				if master_enabled(rgs) {
					Ok(rgs.sound2.sound2_cntl.to_u8_wrap().bitwise_and(0b1100_0000))
				} else {
					Ok(0)
				}
			}
			0x69 => {
				if master_enabled(rgs) {
					Ok(rgs.sound2.sound2_cntl.shr_wrap(8).to_u8_wrap())
				} else {
					Ok(0)
				}
			}
			0x6A | 0x6B => Ok(0)
			0x6C => Ok(0)
			0x6D => {
				if master_enabled(rgs) {
					Ok(rgs.sound2.sound2_cnth.shr_wrap(8).to_u8_wrap().bitwise_and(0b100_0000))
				} else {
					Ok(0)
				}
			}
			0x6E | 0x6F => Ok(0)
			0x70 => {
				if master_enabled(rgs) {
					Ok(rgs.sound3.sound3_cntl.bitwise_and(0b1110_0000).to_u8_wrap())
				} else {
					Ok(0)
				}
			}
			0x71 => Ok(0)
			0x72 => Ok(0)
			0x73 => {
				if master_enabled(rgs) {
					Ok(rgs.sound3.sound3_cnth.shr_wrap(8).to_u8_wrap().bitwise_and(0b1110_0000))
				} else {
					Ok(0)
				}
			}
			0x74 => Ok(0)
			0x75 => {
				if master_enabled(rgs) {
					Ok(rgs.sound3.sound3_cntx.shr_wrap(8).to_u8_wrap().bitwise_and(0b100_0000))
				} else {
					Ok(0)
				}
			}
			0x76 | 0x77 => Ok(0)
			0x78 => Ok(0)
			0x79 => {
				if master_enabled(rgs) {
					Ok(rgs.sound4.sound4_cntl.shr_wrap(8).to_u8_wrap())
				} else {
					Ok(0)
				}
			}
			0x7A | 0x7B => Ok(0)
			0x7C => {
				if master_enabled(rgs) {
					Ok(rgs.sound4.sound4_cnth.to_u8_wrap())
				} else {
					Ok(0)
				}
			}
			0x7D => {
				if master_enabled(rgs) {
					Ok(rgs.sound4.sound4_cnth.shr_wrap(8).to_u8_wrap().bitwise_and(0b100_0000))
				} else {
					Ok(0)
				}
			}
			0x7E | 0x7F => Ok(0)
			0x80 | 0x81 => {
				if master_enabled(rgs) {
					raw_16 = rgs.sound_cntl.bitwise_and(0b1111_1111_0111_0111)
					if addr.mod_by(2) == 0 {
						Ok(raw_16.to_u8_wrap())
					} else {
						Ok(raw_16.shr_wrap(8).to_u8_wrap())
					}
				} else {
					Ok(0)
				}
			}
			0x82 => Ok(rgs.sound_cnth.bitwise_and(0b111_0111_0000_1111).to_u8_wrap())
			0x83 => Ok(rgs.sound_cnth.shr_wrap(8).to_u8_wrap().bitwise_and(0b111_0111))
			0x84 => Ok(
				rgs.sound_cntx.bitwise_and(0b1000_0000).to_u8_wrap()
					+ (
						if rgs.sound1state.enabled {
							1
						} else {
							0
						}
					) + (
					if rgs.sound2state.enabled {
						0b10
					} else {
						0
					}
				) + (
					if rgs.sound3state.enabled {
						0b100
					} else {
						0
					}
				) + (
					if rgs.sound4state.enabled {
						0b1000
					} else {
						0
					}
				),
			)
			0x85 => Ok(rgs.sound_cntx.shr_wrap(8).to_u8_wrap().bitwise_and(0b1000_1111))
			0x86 | 0x87 => Ok(0)
			0x88 => Ok(rgs.sound_bias.bitwise_and(0b1100_0011_1111_1110).to_u8_wrap())
			0x89 => Ok(rgs.sound_bias.shr_wrap(8).to_u8_wrap().bitwise_and(0b1100_0011))
			offset if offset >= 0x8A and offset < 0x90 => Ok(0)
			offset if offset >= 0x90 and offset < 0xA0 => {
				idx = wave_ram_index(rgs, offset)
				rgs.wave_ram.get(idx)
			}
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	read16 : SoundState, U32 -> Try(U16, [UnsupportedIORegOffset(U32), OutOfBounds])
	read16 = |rgs, addr| {
		match addr {
			0x60 => Ok(rgs.sound1.sound1_cntl.bitwise_and(0b111_1111))
			0x62 => Ok(rgs.sound1.sound1_cnth.bitwise_and(0b1111_1111_1100_0000))
			0x64 => {
				if master_enabled(rgs) {
					Ok(rgs.sound1.sound1_cntx.bitwise_and(0b100_0000_0000_0000))
				} else {
					Ok(0)
				}
			}
			0x66 => Ok(0)
			0x68 => {
				if master_enabled(rgs) {
					Ok(rgs.sound2.sound2_cntl.bitwise_and(0b1111_1111_1100_0000))
				} else {
					Ok(0)
				}
			}
			0x6A => Ok(0)
			0x6C => {
				if master_enabled(rgs) {
					Ok(rgs.sound2.sound2_cnth.bitwise_and(0b10000_00000_00000))
				} else {
					Ok(0)
				}
			}
			0x6E => Ok(0)
			0x70 => {
				if master_enabled(rgs) {
					Ok(rgs.sound3.sound3_cntl.bitwise_and(0b1110_0000))
				} else {
					Ok(0)
				}
			}
			0x72 => {
				if master_enabled(rgs) {
					Ok(rgs.sound3.sound3_cnth.bitwise_and(0b1110_0000_0000_0000))
				} else {
					Ok(0)
				}
			}
			0x74 => {
				if master_enabled(rgs) {
					Ok(rgs.sound3.sound3_cntx.bitwise_and(0b100_0000_0000_0000))
				} else {
					Ok(0)
				}
			}
			0x76 => Ok(0)
			0x78 => {
				if master_enabled(rgs) {
					Ok(rgs.sound4.sound4_cntl.bitwise_and(0b1111_1111_0000_0000))
				} else {
					Ok(0)
				}
			}
			0x7A => Ok(0)
			0x7C => {
				if master_enabled(rgs) {
					Ok(rgs.sound4.sound4_cnth.bitwise_and(0b100_0000_1111_1111))
				} else {
					Ok(0)
				}
			}
			0x7E => Ok(0)
			0x80 => {
				if master_enabled(rgs) {
					Ok(rgs.sound_cntl.bitwise_and(0b1111_1111_0111_0111))
				} else {
					Ok(0)
				}
			}
			0x82 => Ok(rgs.sound_cnth.bitwise_and(0b111_0111_0000_1111))
			0x84 => Ok(
				rgs.sound_cntx.bitwise_and(0b1000_0000)
					+ (
						if rgs.sound1state.enabled {
							1
						} else {
							0
						}
					) + (
					if rgs.sound2state.enabled {
						0b10
					} else {
						0
					}
				) + (
					if rgs.sound3state.enabled {
						0b100
					} else {
						0
					}
				) + (
					if rgs.sound4state.enabled {
						0b1000
					} else {
						0
					}
				),
			)
			0x86 => Ok(0)
			0x88 => Ok(rgs.sound_bias.bitwise_and(0b1100_0011_1111_1110))
			0x8A | 0x8C | 0x8E => Ok(0)
			offset if offset >= 0x90 and offset < 0xA0 and offset.mod_by(2) == 0 => {
				lo = read8(rgs, offset)?.to_u16()
				hi = read8(rgs, offset + 1)?.to_u16()
				Ok(lo.bitwise_or(hi.shl_wrap(8)))
			}
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	read32 : SoundState, U32 -> Try(U32, [UnsupportedIORegOffset(U32), OutOfBounds])
	read32 = |rgs, addr| {
		match addr {
			0x60 | 0x64 | 0x68 | 0x6C | 0x70 | 0x74 | 0x78 | 0x7C | 0x80 | 0x84 | 0x88 | 0x8C | 0x90 | 0x94 | 0x98 | 0x9c => {
				low = read16(rgs, addr)?.to_u32()
				hi = read16(rgs, addr.plus_wrap(2))?.to_u32().shl_wrap(16)
				Ok(low + hi)
			}
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write8 : SoundState, U32, U8 -> Try(SoundState, [UnsupportedIORegOffset(U32), OutOfBounds])
	write8 = |rgs, addr, val| {
		isHi = addr.mod_by(2) == 1
		match addr {
			0x60 | 0x61 => if master_enabled(rgs) {
				old_val = rgs.sound1.sound1_cntl
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				write16(rgs, 0x60, adjusted_val)
			} else {
				Ok(rgs)
			}
			0x62 | 0x63 => if master_enabled(rgs) {
				old_val = rgs.sound1.sound1_cnth
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				if !isHi {
					Ok({
						..rgs,
						sound1: { ..rgs.sound1, sound1_cnth: adjusted_val },
						sound1state: {
							..rgs.sound1state,
							length_counter: 64 - Bits.get_seg_of_u8_certain(val, 0, 6).to_u8_wrap(),
						},
					})
				} else {
					Ok({
						..rgs,
						sound1: { ..rgs.sound1, sound1_cnth: adjusted_val },
						sound1state: {
							..rgs.sound1state,
							enabled: if Bits.get_seg_of_u8_certain(val, 3, 5) == 0 {
								False
							} else {
								rgs.sound1state.enabled
							},
						},
					})
				}
			} else {
				Ok(rgs)
			}
			0x64 | 0x65 => {
				if master_enabled(rgs) {
					old_val = rgs.sound1.sound1_cntx
					adjusted_val = Bits.replace_byte(old_val, isHi, val)
					write16(rgs, 0x64, adjusted_val)
				} else {
					Ok(rgs)
				}
			}
			0x66 | 0x67 => Ok(rgs)
			0x68 | 0x69 => {
				if (!master_enabled(rgs)) return Ok(rgs)
				old_val = rgs.sound2.sound2_cntl
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				new_sound2 = { ..rgs.sound2, sound2_cntl: adjusted_val }
				sound2state = if !isHi {
					{
						..rgs.sound2state,
						length_counter: 64 - Bits.get_seg_of_u8_certain(val, 0, 6).to_u8_wrap(),
					}
				} else {
					{
						..rgs.sound2state,
						enabled: rgs.sound2state.enabled and sound2_dac_on(new_sound2),
					}
				}
				Ok({ ..rgs, sound2: new_sound2, sound2state })
			}
			0x6A | 0x6B => Ok(rgs)
			0x6C | 0x6D => {
				if master_enabled(rgs) {
					old_val = rgs.sound2.sound2_cnth
					adjusted_val = Bits.replace_byte(old_val, isHi, val)
					write16(rgs, 0x6C, adjusted_val)
				} else {
					Ok(rgs)
				}
			}
			0x6E | 0x6F => Ok(rgs)
			0x70 | 0x71 => {
				if master_enabled(rgs) {
					old_val = rgs.sound3.sound3_cntl
					adjusted_val = Bits.replace_byte(old_val, isHi, val)
					write16(rgs, 0x70, adjusted_val)
				} else {
					Ok(rgs)
				}
			}
			0x72 | 0x73 => {
				if (!master_enabled(rgs)) return Ok(rgs)
				old_val = rgs.sound3.sound3_cnth
				adjusted_val = Bits.replace_byte(old_val, isHi, val).bitwise_and(0b1110_0000_1111_1111)
				new_sound3 = { ..rgs.sound3, sound3_cnth: adjusted_val }

				sound3state = if !isHi {
					{ ..rgs.sound3state, length_counter: 256 - val.to_u16() }
				} else {
					rgs.sound3state
				}
				Ok({ ..rgs, sound3: new_sound3, sound3state })
			}
			0x74 | 0x75 => {
				if master_enabled(rgs) {
					old_val = rgs.sound3.sound3_cntx
					adjusted_val = Bits.replace_byte(old_val, isHi, val)
					write16(rgs, 0x74, adjusted_val)
				} else {
					Ok(rgs)
				}
			}
			0x76 | 0x77 => Ok(rgs)
			0x78 | 0x79 => {
				if (!master_enabled(rgs)) return Ok(rgs)
				old_val = rgs.sound4.sound4_cntl
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				new_sound4 =
					{ ..rgs.sound4, sound4_cntl: adjusted_val.bitwise_and(U16.bitwise_not(0b1100_0000)) }
				sound4state = if !isHi {
					{
						..rgs.sound4state,
						length_counter: 64 - Bits.get_seg_of_u8_certain(val, 0, 6).to_u8_wrap(),
					}
				} else {
					{
						..rgs.sound4state,
						enabled: rgs.sound4state.enabled and sound4_dac_on(new_sound4),
						held_level: if rgs.sound4state.enabled and !sound4_dac_on(new_sound4) {
							sound4_sample_level(rgs.sound4state)
						} else {
							rgs.sound4state.held_level
						},
					}
				}
				Ok({ ..rgs, sound4: new_sound4, sound4state })
			}
			0x7A | 0x7B => Ok(rgs)
			0x7C | 0x7D => {
				if master_enabled(rgs) {
					old_val = rgs.sound4.sound4_cnth
					adjusted_val = Bits.replace_byte(old_val, isHi, val)
					write16(rgs, 0x7C, adjusted_val)
				} else {
					Ok(rgs)
				}
			}
			0x7E | 0x7F => Ok(rgs)
			0x80 | 0x81 => {
				old_val = rgs.sound_cntl
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				write16(rgs, 0x80, adjusted_val)
			}
			0x82 | 0x83 => {
				old_val = rgs.sound_cnth
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				write16(rgs, 0x82, adjusted_val)
			}
			0x84 => {
				old_val = rgs.sound_cntx
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				write16(rgs, 0x84, adjusted_val)
			}
			0x85 => Ok(rgs)
			0x86 | 0x87 => Ok(rgs)
			0x88 | 0x89 => {
				old_val = rgs.sound_bias
				adjusted_val = Bits.replace_byte(old_val, isHi, val)
				write16(rgs, 0x88, adjusted_val)
			}
			offset if offset >= 0x8A and offset < 0x90 => Ok(rgs)
			offset if offset >= 0x90 and offset < 0xA0 => {
				idx = wave_ram_index(rgs, offset)
				Ok({ ..rgs, wave_ram: rgs.wave_ram.set(idx, val)? })
			}
			0xA0 | 0xA1 | 0xA2 | 0xA3 => if master_enabled(rgs) {
				Ok({ ..rgs, fifo_a: sound_fifo_push_byte(rgs.fifo_a, (addr - 0xA0).to_u8_wrap(), val)? })
			} else Ok(rgs)
			0xA4 | 0xA5 | 0xA6 | 0xA7 => if master_enabled(rgs) {
				Ok({ ..rgs, fifo_b: sound_fifo_push_byte(rgs.fifo_b, (addr - 0xA4).to_u8_wrap(), val)? })
			} else Ok(rgs)
			offset if offset >= 0xA8 and offset < 0xB0 => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write16 : SoundState, U32, U16 -> Try(SoundState, [UnsupportedIORegOffset(U32), OutOfBounds])
	write16 = |rgs, addr, val| {
		match addr {
			0x60 => if master_enabled(rgs) {
				Ok({ ..rgs, sound1: { ..rgs.sound1, sound1_cntl: val.bitwise_and(0b111_1111) } })
			} else {
				Ok(rgs)
			}
			0x62 => if master_enabled(rgs) {
				Ok({
					..rgs,
					sound1: {
						..rgs.sound1,
						sound1_cnth: val,
					},
					sound1state: {
						..rgs.sound1state,
						length_counter: 64 - Bits.get_seg_of_u16_certain(val, 0, 6).to_u8_wrap(),
						enabled: if Bits.get_seg_of_u16_certain(val, 11, 5) == 0 {
							False
						} else {
							rgs.sound1state.enabled
						},
					},
				})
			} else {
				Ok(rgs)
			}
			0x64 => {
				if (!master_enabled(rgs)) return Ok(rgs)
				len_limit_just_enabled = Bits.get_ith_bit_u16_certain(val, 14) and
					!Bits.get_ith_bit_u16_certain(rgs.sound1.sound1_cntx, 14)

				new_sound1 = { ..rgs.sound1, sound1_cntx: val.bitwise_and(0b100_0111_1111_1111) }
				after_length = if len_limit_just_enabled and rgs.next_frame_step.is_odd() {
					sound1_length_tick(new_sound1, rgs.sound1state) # Stolen from mGBA
				} else {
					rgs.sound1state
				}
				sound1state = if Bits.get_ith_bit_u16_certain(val, 15) {
					sound1_trigger(new_sound1, after_length, rgs.next_frame_step)
				} else {
					after_length
				}
				Ok({ ..rgs, sound1: new_sound1, sound1state })
			}
			0x66 => Ok(rgs)
			0x68 => if master_enabled(rgs) {
				new_sound2reg = { ..rgs.sound2, sound2_cntl: val }
				Ok({
					..rgs,
					sound2: new_sound2reg,
					sound2state: {
						..rgs.sound2state,
						length_counter: 64 - Bits.get_seg_of_u16_certain(val, 0, 6).to_u8_wrap(),
						enabled: rgs.sound2state.enabled and sound2_dac_on(new_sound2reg),
					},
				})
			} else {
				Ok(rgs)
			}
			0x6A => Ok(rgs)
			0x6C => {
				if (!master_enabled(rgs)) return Ok(rgs)
				len_limit_just_enabled = Bits.get_ith_bit_u16_certain(val, 14) and
					!Bits.get_ith_bit_u16_certain(rgs.sound2.sound2_cnth, 14)

				new_sound2 = { ..rgs.sound2, sound2_cnth: val.bitwise_and(0b100_0111_1111_1111) }
				after_length = if len_limit_just_enabled and rgs.next_frame_step.is_odd() {
					sound2_length_tick(new_sound2, rgs.sound2state)
				} else {
					rgs.sound2state
				}
				sound2state = if Bits.get_ith_bit_u16_certain(val, 15) {
					sound2_trigger(new_sound2, after_length, rgs.next_frame_step)
				} else {
					after_length
				}
				Ok({ ..rgs, sound2: new_sound2, sound2state })
			}
			0x6E => Ok(rgs)
			0x70 => if master_enabled(rgs) {
				new_sound3reg = { ..rgs.sound3, sound3_cntl: val.bitwise_and(0b1110_0000) }
				Ok({
					..rgs,
					sound3: new_sound3reg,
					sound3state: {
						..rgs.sound3state,
						enabled: rgs.sound3state.enabled and sound3_dac_on(new_sound3reg),
					},
				})
			} else {
				Ok(rgs)
			}
			0x72 => if master_enabled(rgs) {
				Ok({
					..rgs,
					sound3: {
						..rgs.sound3,
						sound3_cnth: val.bitwise_and(0b1110_0000_1111_1111),
					},
					sound3state: { ..rgs.sound3state, length_counter: 256 - val.bitwise_and(0b1111_1111) },
				})
			} else {
				Ok(rgs)
			}
			0x74 => {
				if (!master_enabled(rgs)) return Ok(rgs)
				len_limit_just_enabled = Bits.get_ith_bit_u16_certain(val, 14) and
					!Bits.get_ith_bit_u16_certain(rgs.sound3.sound3_cntx, 14)

				new_sound3 = { ..rgs.sound3, sound3_cntx: val.bitwise_and(0b100_0111_1111_1111) }
				after_length = if len_limit_just_enabled and rgs.next_frame_step.is_odd() {
					sound3_length_tick(new_sound3, rgs.sound3state)
				} else {
					rgs.sound3state
				}
				sound3state = if Bits.get_ith_bit_u16_certain(val, 15) {
					sound3_trigger(new_sound3, after_length, rgs.next_frame_step)
				} else {
					after_length
				}
				Ok({ ..rgs, sound3: new_sound3, sound3state })
			}
			0x76 => Ok(rgs)
			0x78 => if master_enabled(rgs) {
				new_sound4reg = { ..rgs.sound4, sound4_cntl: val.bitwise_and(U16.bitwise_not(0b1100_0000)) }

				Ok({
					..rgs,
					sound4: new_sound4reg,
					sound4state: {
						..rgs.sound4state,
						length_counter: 64 - Bits.get_seg_of_u16_certain(val, 0, 6).to_u8_wrap(),
						enabled: rgs.sound4state.enabled and sound4_dac_on(new_sound4reg),
						held_level: if rgs.sound4state.enabled and !sound4_dac_on(new_sound4reg) {
							sound4_sample_level(rgs.sound4state)
						} else {
							rgs.sound4state.held_level
						},
					},
				})
			} else {
				Ok(rgs)
			}
			0x7A => Ok(rgs)
			0x7C => {
				if (!master_enabled(rgs)) return Ok(rgs)
				len_limit_just_enabled = Bits.get_ith_bit_u16_certain(val, 14) and
					!Bits.get_ith_bit_u16_certain(rgs.sound4.sound4_cnth, 14)

				new_sound4 = { ..rgs.sound4, sound4_cnth: val.bitwise_and(0b100_0000_1111_1111) }
				after_length = if len_limit_just_enabled and rgs.next_frame_step.is_odd() {
					sound4_length_tick(new_sound4, rgs.sound4state)
				} else {
					rgs.sound4state
				}
				sound4state = if Bits.get_ith_bit_u16_certain(val, 15) {
					sound4_trigger(new_sound4, after_length, rgs.next_frame_step)
				} else {
					after_length
				}
				Ok({ ..rgs, sound4: new_sound4, sound4state })
			}
			0x7E => Ok(rgs)
			0x80 => {
				if master_enabled(rgs) {
					Ok({ ..rgs, sound_cntl: val.bitwise_and(0b1111_1111_0111_0111) })
				} else {
					Ok(rgs)
				}
			}
			0x82 => {
				new_fifo_a = if (Bits.get_ith_bit_u16_certain(val, 11)) sound_fifo_reset(rgs.fifo_a) else rgs.fifo_a
				new_fifo_b = if (Bits.get_ith_bit_u16_certain(val, 15)) sound_fifo_reset(rgs.fifo_b) else rgs.fifo_b
				Ok({ ..rgs, sound_cnth: val.bitwise_and(0b111_0111_0000_1111), fifo_a: new_fifo_a, fifo_b: new_fifo_b })
			}
			0x84 => {
				prev_on = master_enabled(rgs)
				if Bits.get_ith_bit_u16_certain(val, 7) {
					next_frame_step = if (!prev_on) 0 else rgs.next_frame_step
					Ok({ ..rgs, sound_cntx: rgs.sound_cntx.bitwise_and(0b1111).bitwise_or(0b1000_0000), next_frame_step })
				} else {
					(new_fifo_a, new_fifo_b) = if prev_on {
						(sound_fifo_reset(rgs.fifo_a), sound_fifo_reset(rgs.fifo_b))
					} else {
						(rgs.fifo_a, rgs.fifo_b)
					}
					# Oh boy sound is off and here comes masterbroom
					Ok({
						..rgs,
						sound_cntl: 0,
						sound_cnth: rgs.sound_cnth.bitwise_and(0xFF00),
						sound_cntx: 0,
						sound1: sound1_init(),
						sound1state: sound1_state_init(),
						sound2: sound2_init(),
						sound2state: sound2_state_init(),
						sound3: sound3_init(),
						sound3state: sound3_state_init(),
						sound4: sound4_init(),
						sound4state: sound4_state_init(),
						fifo_a: new_fifo_a,
						fifo_b: new_fifo_b,
					})
				}
			}
			0x86 => Ok(rgs)
			0x88 => Ok({ ..rgs, sound_bias: val.bitwise_and(0b1100_0011_1111_1110) })
			0x8A | 0x8C | 0x8E => Ok(rgs)
			offset if offset >= 0x90 and offset < 0xA0 and offset.mod_by(2) == 0 => {
				write8(write8(rgs, offset, val.to_u8_wrap())?, offset + 1, val.shr_wrap(8).to_u8_wrap())
			}
			0xA0 | 0xA2 => if master_enabled(rgs) {
				Ok({ ..rgs, fifo_a: sound_fifo_push_half(rgs.fifo_a, (addr - 0xA0).to_u8_wrap(), val)? })
			} else Ok(rgs)
			0xA4 | 0xA6 => if master_enabled(rgs) {
				Ok({ ..rgs, fifo_b: sound_fifo_push_half(rgs.fifo_b, (addr - 0xA4).to_u8_wrap(), val)? })
			} else Ok(rgs)
			0xA8 | 0xAA | 0xAC | 0xAE => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}

	write32 : SoundState, U32, U32 -> Try(SoundState, [UnsupportedIORegOffset(U32), OutOfBounds])
	write32 = |rgs, addr, val| {
		lo = val.to_u16_wrap()
		hi = val.shr_wrap(16).to_u16_wrap()
		match addr {
			0x60 => write16(write16(rgs, 0x60, lo)?, 0x62, hi)
			0x64 => write16(write16(rgs, 0x64, lo)?, 0x66, 0)
			0x70 => write16(write16(rgs, 0x70, lo)?, 0x72, hi)
			0x74 => write16(write16(rgs, 0x74, lo)?, 0x76, 0)
			0x78 => write16(write16(rgs, 0x78, lo)?, 0x7A, hi)
			0x7C => write16(write16(rgs, 0x7C, lo)?, 0x7E, 0)
			0x80 => write16(write16(rgs, 0x80, lo)?, 0x82, hi)
			0x84 => write16(write16(rgs, 0x84, lo)?, 0x86, 0)
			0x88 => write16(write16(rgs, 0x88, lo)?, 0x8A, 0)
			0x8C => Ok(rgs)
			0x68 => write16(write16(rgs, 0x68, lo)?, 0x6A, 0)
			0x6C => write16(write16(rgs, 0x6C, lo)?, 0x6E, 0)
			offset if offset >= 0x90 and offset < 0xA0 and offset.mod_by(4) == 0 =>
				write16(write16(rgs, offset, lo)?, offset + 2, hi)
			0xA0 => if master_enabled(rgs) {
				Ok({ ..rgs, fifo_a: sound_fifo_push_word(rgs.fifo_a, val)? })
			} else Ok(rgs)
			0xA4 => if master_enabled(rgs) {
				Ok({ ..rgs, fifo_b: sound_fifo_push_word(rgs.fifo_b, val)? })
			} else Ok(rgs)
			0xA8 | 0xAC => Ok(rgs)
			_ => Err(UnsupportedIORegOffset(addr))
		}
	}
}

psg_frame_tick : SoundState, U8 -> SoundState
psg_frame_tick = |state, frame_step| {
	sound1state_length_ticked =
		if (frame_step.is_even()) sound1_length_tick(state.sound1, state.sound1state) else state.sound1state
	sound2state_length_ticked =
		if (frame_step.is_even()) sound2_length_tick(state.sound2, state.sound2state) else state.sound2state
	sound3state_length_ticked =
		if (frame_step.is_even()) sound3_length_tick(state.sound3, state.sound3state) else state.sound3state
	sound4state_length_ticked =
		if (frame_step.is_even()) sound4_length_tick(state.sound4, state.sound4state) else state.sound4state
	match frame_step {
		2 | 6 => {
			(sound1, sound1state) = sound1_sweep_tick(state.sound1, sound1state_length_ticked)
			{
				..state,
				sound1,
				sound1state,
				sound2state: sound2state_length_ticked,
				sound3state: sound3state_length_ticked,
				sound4state: sound4state_length_ticked,
			}
		}
		7 => {
			sound1state = sound1_envelope_tick(state.sound1, sound1state_length_ticked)
			sound2state = sound2_envelope_tick(state.sound2, sound2state_length_ticked)
			sound4state = sound4_envelope_tick(state.sound4, sound4state_length_ticked)
			{ ..state, sound1state, sound2state, sound4state }
		}
		_ => {
			..state,
			sound1state: sound1state_length_ticked,
			sound2state: sound2state_length_ticked,
			sound3state: sound3state_length_ticked,
			sound4state: sound4state_length_ticked,
		}
	}
}

length_tick_u8 : Bool, U8 -> { length_counter : U8, expired : Bool } # This thing is U8 only
length_tick_u8 = |length_limit_on, cur_ctr| { # PSG3 cannot really use it
	if (!length_limit_on or cur_ctr == 0) return { length_counter: cur_ctr, expired: False }
	length_counter = cur_ctr - 1
	{ length_counter, expired: length_limit_on and length_counter == 0 }
}

envelope_init : () -> SoundTypes.EnvelopeState
envelope_init = || {
	{
		current_volume: 0,
		envelope_timer: 0,
		envelope_running: False,
	}
}

envelope_tick : U16, SoundTypes.EnvelopeState -> SoundTypes.EnvelopeState
envelope_tick = |envelope_reg, envelope| {
	if (!envelope.envelope_running) return envelope

	envelope_period = Bits.get_seg_of_u16_certain(envelope_reg, 8, 3).to_u8_wrap()
	if (envelope_period == 0) return { ..envelope, envelope_running: False }

	if envelope.envelope_timer > 1 {
		return { ..envelope, envelope_timer: envelope.envelope_timer - 1 }
	}

	isIncrease = Bits.get_ith_bit_u16_certain(envelope_reg, 11)
	limit = if (isIncrease) 15 else 0
	if (envelope.current_volume == limit) return { ..envelope, envelope_running: False }

	current_volume =
		if (isIncrease) envelope.current_volume + 1 else envelope.current_volume - 1

	{ ..envelope, current_volume, envelope_running: current_volume != limit, envelope_timer: envelope_period }
}

envelope_trigger : U16 -> SoundTypes.EnvelopeState
envelope_trigger = |envelope_reg| {
	envelope_period = Bits.get_seg_of_u16_certain(envelope_reg, 8, 3).to_u8_wrap()
	envelope_increase = Bits.get_ith_bit_u16_certain(envelope_reg, 11)
	cur_vol = Bits.get_seg_of_u16_certain(envelope_reg, 12, 4).to_u8_wrap()
	{
		current_volume: cur_vol,
		envelope_running: envelope_period != 0
			and ((cur_vol < 15 and envelope_increase)
				or (cur_vol > 0 and !envelope_increase)),
		envelope_timer: envelope_period,
	}
}

sound1_init : () -> Sound1Reg
sound1_init = || { sound1_cntl: 0, sound1_cnth: 0, sound1_cntx: 0 }

sound1_state_init : () -> Sound1State
sound1_state_init = || {
	{
		enabled: False,
		length_counter: 0,
		envelope: envelope_init(),
		frequency_timer: 0,
		duty_position: 0,
		sweep_shadow: 0,
		sweep_timer: 0,
		sweep_enabled: False,
		sweep_negate_used: False,
	}
}

sound1_trigger : Sound1Reg, Sound1State, U8 -> Sound1State
sound1_trigger = |reg, state, next_frame_step| {
	dac_on = Bits.get_seg_of_u16_certain(reg.sound1_cnth, 11, 5) != 0
	envelope = envelope_trigger(reg.sound1_cnth)
	sweep_period = Bits.get_seg_of_u16_certain(reg.sound1_cntl, 4, 3).to_u8_wrap()
	sweep_shift = Bits.get_seg_of_u16_certain(reg.sound1_cntl, 0, 3).to_u8_wrap()
	sweep_decrease = Bits.get_ith_bit_u16_certain(reg.sound1_cntl, 3)
	new_sweep_shadow = Bits.get_seg_of_u16_certain(reg.sound1_cntx, 0, 11)
	{
		..state,
		enabled: dac_on and sweep_shift == 0 or
			(dac_on and sweep_shift != 0 and (sweep_decrease or
				(new_sweep_shadow.shr_wrap(sweep_shift) + new_sweep_shadow) <= 2047)),
		length_counter: if state.length_counter == 0 {
			length_enabled = Bits.get_ith_bit_u16_certain(reg.sound1_cntx, 14)
			if (length_enabled and next_frame_step.is_odd()) 63 else 64
		} else {
			state.length_counter
		},
		envelope,
		sweep_shadow: new_sweep_shadow,
		sweep_timer: if (sweep_period == 0) 8 else sweep_period, # Stolen from mGBA
		sweep_enabled: sweep_period != 0 or sweep_shift != 0, # shr&sweep_period = 0 -> PSG1 is essentially a PSG2
		sweep_negate_used: (dac_on and sweep_shift != 0 and sweep_decrease),
	}
}

# https://problemkaputt.de/gbatek-gba-sound-channel-1-tone-sweep.htm
sound1_sweep_tick : Sound1Reg, Sound1State -> (Sound1Reg, Sound1State)
sound1_sweep_tick = |reg, state| {
	if (!state.sweep_enabled) return (reg, state)

	sweep_timer = state.sweep_timer - 1
	if (sweep_timer > 0) return (reg, { ..state, sweep_timer })

	reload_period = Bits.get_seg_of_u16_certain(reg.sound1_cntl, 4, 3).to_u8_wrap() # Reload this back to sweep_timer
	# sweep time 0 disables frequency updates; mGBA reloads the timer to 8
	if (reload_period == 0) return (reg, { ..state, sweep_timer: 8 })

	isPlus = !Bits.get_ith_bit_u16_certain(reg.sound1_cntl, 3)
	shr = Bits.get_seg_of_u16_certain(reg.sound1_cntl, 0, 3).to_u8_wrap()
	delta = state.sweep_shadow.shr_wrap(shr)
	candidate_freq = # No point of wraping as sweep_shadow is only 11 bits when written back, << U16;
		if (isPlus) state.sweep_shadow + delta else state.sweep_shadow - delta # minus value is at most sweep_shadow
	# 11 bit freq overflow -> PGS1 disabled, both mGBA & NBA do that, do not write candidate freq in
	if (candidate_freq > 0b111_1111_1111) return (reg, { ..state, enabled: False, sweep_timer: reload_period })

	sweep_negate_used = state.sweep_negate_used or !isPlus
	if shr == 0 { # shr == 0 -> no sweep, but sweep_timer should recount
		return (reg, { ..state, sweep_timer: reload_period, sweep_negate_used })
	}

	sound1_cntx = Bits.replace_masked_u16(reg.sound1_cntx, 0b111_1111_1111, candidate_freq)

	# https://gbdev.io/pandocs/Audio_details.html#pulse-channel-with-sweep-ch1
	# Seems like this pre-check is succeeded from GB, at least mGBA has this check as well
	nxt_candidate_freq = candidate_freq + candidate_freq.shr_wrap(shr)
	nxt_of = isPlus and nxt_candidate_freq > 0b111_1111_1111
	(
		{ ..reg, sound1_cntx: sound1_cntx },
		{
			..state,
			sweep_timer: reload_period,
			sweep_shadow: candidate_freq,
			enabled: state.enabled and !nxt_of,
			sweep_negate_used,
		},
	)
}

sound1_advance_phase : Sound1Reg, Sound1State, U64 -> Sound1State
sound1_advance_phase = |reg, state, elapsed_cycles| {
	if (elapsed_cycles == 0 or !state.enabled) return state
	{ frequency_timer, duty_position } =
		SoundSquare.square_advance_phase(
			reg.sound1_cntx,
			state.frequency_timer,
			state.duty_position,
			elapsed_cycles,
		)
	{ ..state, frequency_timer, duty_position }
}

sound1_sample_level : Sound1Reg, Sound1State -> U8
sound1_sample_level = |reg, state| {
	if (!state.enabled) return 0

	duty_cycle = Bits.get_seg_of_u16_certain(reg.sound1_cnth, 6, 2).to_u8_wrap()
	if (SoundSquare.square_duty_high(duty_cycle, state.duty_position)) state.envelope.current_volume else 0
}

sound1_length_tick : Sound1Reg, Sound1State -> Sound1State
sound1_length_tick = |reg, state| {
	{ length_counter, expired } =
		length_tick_u8(Bits.get_ith_bit_u16_certain(reg.sound1_cntx, 14), state.length_counter)
	{ ..state, length_counter, enabled: state.enabled and !expired }
}

sound1_envelope_tick : Sound1Reg, Sound1State -> Sound1State
sound1_envelope_tick = |reg, state| {
	if (!state.enabled) return state

	envelope = envelope_tick(reg.sound1_cnth, state.envelope)
	{ ..state, envelope }
}

sound2_init : () -> Sound2Reg
sound2_init = || { sound2_cntl: 0, sound2_cnth: 0 }

sound2_state_init : () -> Sound2State
sound2_state_init = || {
	enabled: False,
	length_counter: 0,
	envelope: envelope_init(),
	frequency_timer: 0,
	duty_position: 0,
}

sound2_dac_on : Sound2Reg -> Bool
sound2_dac_on = |reg| reg.sound2_cntl.bitwise_and(0b1111_1000_0000_0000) != 0

sound2_trigger : Sound2Reg, Sound2State, U8 -> Sound2State
sound2_trigger = |reg, state, next_frame_step| {
	envelope = envelope_trigger(reg.sound2_cntl)
	{
		..state,
		enabled: sound2_dac_on(reg),
		length_counter: if state.length_counter == 0 {
			length_enabled = Bits.get_ith_bit_u16_certain(reg.sound2_cnth, 14)
			if (length_enabled and next_frame_step.is_odd()) 63 else 64
		} else {
			state.length_counter
		},
		envelope,
	}
}

# Generally called by Machine, given current state of PSG2 & this amount of cycles
# What will the PSG2 look like?
sound2_advance_phase : Sound2Reg, Sound2State, U64 -> Sound2State
sound2_advance_phase = |reg, state, elapsed_cycles| {
	if (elapsed_cycles == 0 or !state.enabled) return state
	{ frequency_timer, duty_position } =
		SoundSquare.square_advance_phase(
			reg.sound2_cnth,
			state.frequency_timer,
			state.duty_position,
			elapsed_cycles,
		)
	{ ..state, frequency_timer, duty_position }
}

sound2_sample_level : Sound2Reg, Sound2State -> U8
sound2_sample_level = |reg, state| {
	if (!state.enabled) return 0

	duty_cycle = Bits.get_seg_of_u16_certain(reg.sound2_cntl, 6, 2).to_u8_wrap()
	if (SoundSquare.square_duty_high(duty_cycle, state.duty_position)) state.envelope.current_volume else 0
}

sound2_length_tick : Sound2Reg, Sound2State -> Sound2State
sound2_length_tick = |reg, state| {
	{ length_counter, expired } =
		length_tick_u8(Bits.get_ith_bit_u16_certain(reg.sound2_cnth, 14), state.length_counter)
	{ ..state, length_counter, enabled: state.enabled and !expired }
}

sound2_envelope_tick : Sound2Reg, Sound2State -> Sound2State
sound2_envelope_tick = |reg, state| {
	if (!state.enabled) return state

	envelope = envelope_tick(reg.sound2_cntl, state.envelope)
	{ ..state, envelope }
}

sound3_init : () -> Sound3Reg
sound3_init = || { sound3_cntl: 0, sound3_cnth: 0, sound3_cntx: 0 }

sound3_state_init : () -> Sound3State
sound3_state_init = || {
	enabled: False,
	length_counter: 0,
	frequency_timer: 0,
	wave_position: 0,
	current_sample: 0,
}

sound3_dac_on : Sound3Reg -> Bool
sound3_dac_on = |reg| Bits.get_ith_bit_u16_certain(reg.sound3_cntl, 7)

sound3_trigger : Sound3Reg, Sound3State, U8 -> Sound3State
sound3_trigger = |reg, state, next_frame_step| {
	dac_on = sound3_dac_on(reg)
	{
		..state,
		enabled: dac_on,
		length_counter: if state.length_counter == 0 {
			length_enabled = Bits.get_ith_bit_u16_certain(reg.sound3_cntx, 14)
			if (length_enabled and next_frame_step.is_odd()) 255 else 256
		} else {
			state.length_counter
		},
		wave_position: if (dac_on) 0 else state.wave_position,
	}
}

sound3_advance_phase : Sound3Reg, Sound3State, U64, List(U8) -> Sound3State
sound3_advance_phase = |reg, state, elapsed_cycles, wave_ram| {
	if (elapsed_cycles == 0 or !state.enabled) return state
	frequency_timer = state.frequency_timer
	if elapsed_cycles < frequency_timer.to_u64() {
		return { ..state, frequency_timer: frequency_timer - elapsed_cycles.to_u32_wrap() }
	}

	freq = Bits.get_seg_of_u16_certain(reg.sound3_cntx, 0, 11)

	step_cycles = 8 * (2048 - freq).to_u64()
	remaining = if frequency_timer == 0 {
		step_cycles
	} else {
		frequency_timer.to_u64()
	}
	if (elapsed_cycles < remaining) return { ..state, frequency_timer: (remaining - elapsed_cycles).to_u32_wrap() }

	extra = elapsed_cycles - remaining
	steps = 1 + extra // step_cycles
	pos = (state.wave_position.to_u64() + steps - 1).mod_by(32)
	bank_for_psg3 = Bits.get_seg_of_u16_certain(reg.sound3_cntl, 6, 1).to_u64()
	byte_index = 16 * bank_for_psg3 + pos // 2
	sampled_byte = wave_ram.get(byte_index) ?? crash "Invalid wave RAM idx for PSG3"
	sampled_quad_bits =
		if (pos.is_odd()) sampled_byte.bitwise_and(0b1111) else sampled_byte.shr_wrap(4)

	{
		..state,
		current_sample: sampled_quad_bits,
		wave_position: (pos + 1).mod_by(32).to_u8_wrap(),
		frequency_timer: (step_cycles - extra.mod_by(step_cycles)).to_u32_wrap(),
	}
}

sound3_sample_level : Sound3Reg, Sound3State -> U8
sound3_sample_level = |reg, state| {
	if (!state.enabled) return 0
	sample = state.current_sample
	if (Bits.get_ith_bit_u16_certain(reg.sound3_cnth, 15)) return sample * 3 // 4
	match Bits.get_seg_of_u16_certain(reg.sound3_cnth, 13, 2) {
		0b00 => 0
		0b01 => sample
		0b10 => sample.shr_wrap(1)
		_ => sample.shr_wrap(2)
	}
}

sound3_length_tick : Sound3Reg, Sound3State -> Sound3State
sound3_length_tick = |reg, state| {
	length_limit_on = Bits.get_ith_bit_u16_certain(reg.sound3_cntx, 14)
	{ length_counter, expired } = {
		if !length_limit_on or state.length_counter == 0 {
			{ length_counter: state.length_counter, expired: False }
		} else {
			nxt_len_ctr = state.length_counter - 1
			{ length_counter: nxt_len_ctr, expired: length_limit_on and nxt_len_ctr == 0 }
		}
	}

	{ ..state, length_counter, enabled: state.enabled and !expired }
}

sound4_init : () -> Sound4Reg
sound4_init = || { sound4_cntl: 0, sound4_cnth: 0 }

sound4_dac_on : Sound4Reg -> Bool
sound4_dac_on = |reg| reg.sound4_cntl.bitwise_and(0b1111_1000_0000_0000) != 0

sound4_trigger : Sound4Reg, Sound4State, U8 -> Sound4State
sound4_trigger = |reg, state, next_frame_step| {
	envelope = envelope_trigger(reg.sound4_cntl)
	dac_on = sound4_dac_on(reg)
	frequency_timer =
		if (dac_on) SoundNoise.noise_step_cycles(reg.sound4_cnth) else state.frequency_timer
	{
		..state,
		enabled: dac_on,
		held_level: if (dac_on) 0 else state.held_level, # on -> residue should go
		lfsr: 0,
		frequency_timer,
		length_counter: if state.length_counter == 0 {
			length_enabled = Bits.get_ith_bit_u16_certain(reg.sound4_cnth, 14)
			if (length_enabled and next_frame_step.is_odd()) 63 else 64
		} else {
			state.length_counter
		},
		envelope,
	}
}

sound4_state_init : () -> Sound4State
sound4_state_init = || {
	enabled: False,
	length_counter: 0,
	envelope: envelope_init(),
	frequency_timer: 0,
	lfsr: 0,
	output_high: False,
	held_level: 0,
}

sound4_advance_phase : Sound4Reg, Sound4State, U64 -> Sound4State
sound4_advance_phase = |reg, state, elapsed_cycles| {
	if (elapsed_cycles == 0) return state

	if !state.enabled {
		if (state.held_level == 0) return state

		remaining = state.frequency_timer.to_u64()
		if elapsed_cycles >= remaining {
			return { ..state, frequency_timer: 0, held_level: 0 }
		}

		return { ..state, frequency_timer: (remaining - elapsed_cycles).to_u32_wrap() }
	}

	{ frequency_timer, lfsr, output_high } =
		SoundNoise.noise_advance_phase(
			reg.sound4_cnth,
			state.frequency_timer,
			state.lfsr,
			state.output_high,
			elapsed_cycles,
		)
	{ ..state, frequency_timer, lfsr, output_high }
}

sound4_length_tick : Sound4Reg, Sound4State -> Sound4State
sound4_length_tick = |reg, state| {
	{ length_counter, expired } =
		length_tick_u8(Bits.get_ith_bit_u16_certain(reg.sound4_cnth, 14), state.length_counter)
	{ ..state, length_counter, enabled: state.enabled and !expired }
}

sound4_sample_level : Sound4State -> U8
sound4_sample_level = |state| {
	if (!state.enabled) return state.held_level
	if (state.output_high) state.envelope.current_volume else 0
}

sound4_envelope_tick : Sound4Reg, Sound4State -> Sound4State
sound4_envelope_tick = |reg, state| {
	if (!state.enabled) return state

	envelope = envelope_tick(reg.sound4_cntl, state.envelope)
	{ ..state, envelope }
}

sound_fifo_init : () -> SoundFIFO
sound_fifo_init = || {
	{
		buffer: List.repeat(0, 7),
		read_pos: 0,
		count: 0,
		pipe_word: 0,
		pipe_remaining: 0,
		sample: 0,
	}
}

sound_fifo_push_byte : SoundFIFO, U8, U8 -> Try(SoundFIFO, [OutOfBounds])
sound_fifo_push_byte = |fifo, offset, val| {
	idx = (fifo.read_pos + fifo.count).mod_by(7).to_u64()
	old_word = fifo.buffer.get(idx)?
	mask = (0b1111_1111.U32).shl_wrap(offset * 8).bitwise_not()
	final_val = old_word.bitwise_and(mask) + val.to_u32().shl_wrap(offset * 8)
	sound_fifo_push_word(fifo, final_val)
}

sound_fifo_push_half : SoundFIFO, U8, U16 -> Try(SoundFIFO, [OutOfBounds])
sound_fifo_push_half = |fifo, offset, val| {
	idx = (fifo.read_pos + fifo.count).mod_by(7).to_u64()
	old_word = fifo.buffer.get(idx)?
	mask = (0b1111_1111_1111_1111.U32).shl_wrap(offset * 8).bitwise_not()
	final_val = old_word.bitwise_and(mask) + val.to_u32().shl_wrap(offset * 8)
	sound_fifo_push_word(fifo, final_val)
}

sound_fifo_push_word : SoundFIFO, U32 -> Try(SoundFIFO, [OutOfBounds])
sound_fifo_push_word = |fifo, val| {
	if fifo.count < 7 {
		idx = (fifo.read_pos + fifo.count).mod_by(7).to_u64()
		Ok({ ..fifo, buffer: List.set(fifo.buffer, idx, val)?, count: fifo.count + 1 })
	} else {
		# Overflow behavior, copied from NBA
		Ok(sound_fifo_reset(fifo))
	}
}

sound_fifo_sample : SoundFIFO -> Try(SoundFIFO, [OutOfBounds])
sound_fifo_sample = |fifo| {
	pipe_loaded = if fifo.pipe_remaining == 0 and fifo.count > 0 {
		{
			..fifo,
			pipe_word: fifo.buffer.get(fifo.read_pos.to_u64())?,
			pipe_remaining: 4,
			count: fifo.count - 1,
			read_pos: (fifo.read_pos + 1).mod_by(7),
		}
	} else {
		fifo
	}
	(new_pipe_word, new_pipe_remaining) = if pipe_loaded.pipe_remaining > 0 {
		(pipe_loaded.pipe_word.shr_wrap(8), pipe_loaded.pipe_remaining - 1)
	} else {
		(pipe_loaded.pipe_word, pipe_loaded.pipe_remaining)
	}
	Ok({
		..pipe_loaded,
		sample: pipe_loaded.pipe_word.to_u8_wrap(),
		pipe_word: new_pipe_word,
		pipe_remaining: new_pipe_remaining,
	})
}

sound_fifo_reset : SoundFIFO -> SoundFIFO
sound_fifo_reset = |fifo| { ..fifo, buffer: List.repeat(0, 7), read_pos: 0, count: 0 }

wave_ram_index : SoundState, U32 -> U64
wave_ram_index = |rgs, offset| {
	cpu_io_seg = Bits.get_seg_of_u16_certain(rgs.sound3.sound3_cntl, 6, 1).bitwise_xor(1).to_u64()
	(cpu_io_seg * 16).plus_wrap(offset.minus(0x90).to_u64())
}
