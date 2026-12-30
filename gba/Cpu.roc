import Utils/Bits
import Io/DmaRegs
import Memory/BusSignals
import Memory/BusTypes
import Memory/MemoryRegion
import Cpu/ARM7TDMI
import Cpu/CpuTypes exposing [EngineState, FetchState, GamePakPrefetch, Pipeline, PrefetchFields]
import Bus
import Cycles exposing [Duration, EventTime, Instant]

BlockPhase : [Fetch, AfterDataAccess(ARM7TDMI.Execution_state)]

# Cpu execution engine for mergable opcode blocks
Cpu := {
	hot : CpuTypes.HotState,
	suspended : CpuTypes.Suspended,
}.{
	BlockResult : {
		state : CpuTypes.RunState,
		actions_completed : U32,
		exit : CpuTypes.BlockExit,
		memory : Bus.MemoryView,
		# First fast RAM write's completion time if DMA scheduling is needed
		# schedule_pending adds DmaRegs.start_delay to mimic the DMA delay
		# Machine uses min(write_at, next_timer_at) when a timer event exists
		dma_schedule_at : EventTime,
	}

	init : () -> Cpu
	init = || { hot: init_hot(), suspended: None }

	get_core : Cpu -> ARM7TDMI
	get_core = |c| c.hot.core

	data_read_context : ARM7TDMI, Pipeline, BusSignals -> BusTypes.ReadContext
	data_read_context = |core, pipe, signal| {
		thumb = ARM7TDMI.is_thumb(core)
		{
			open_bus: if thumb {
				thumb_open_bus_candidate(ARM7TDMI.getPC(core), pipe)
			} else {
				arm_open_bus_candidate(pipe)
			},
			bios_latch: BusSignals.get_bios_latch(signal),
			# Ok so the current model of PC is pting at the opcode being executed
			# Say executing instr at 0x10, the PC of birbGBA will be at 0x10
			# An ARM instruction at 0x10 prefetches 0x10 + 4 + 4 = 0x18
			# Extra +2/+4 comes from pc prefetch pting at nxt nxt nxt when the opcode is being executed
			bios_readable: ARM7TDMI.getPC(core).plus_wrap(if (thumb) 6 else 12) < 0x4000,
		}
	}

	advance_prefetch_fill : Duration, Duration -> [Pending(Duration), Filled(Duration)]
	advance_prefetch_fill = |cycles_left, idle_cycles| {
		if idle_cycles < cycles_left {
			Pending(cycles_left - idle_cycles)
		} else {
			Filled(idle_cycles - cycles_left)
		}
	}

	# fill_addr should be halfword aligned
	# ROM address the prefetch flow is about to read
	start_prefetch_fill : U16, U32 -> CpuTypes.PrefetchInFlight
	start_prefetch_fill = |waitcnt, fill_addr| {
		if (fill_addr.mod_by(2) != 0 or fill_addr < 0x8000000 or fill_addr >= 0xE000000) return Idle
		if (!Bits.get_ith_bit_u16_certain(waitcnt, 14)) return Idle
		Filling({ addr: fill_addr, cycles_left: Bus.access_cycles(waitcnt, W16, fill_addr, Sequential) })
	}

	# Cpu got the opcode from a new or already in-flight Game Pak read
	# Start prefetching right after that opcode
	start_prefetch_stream_after_rom_fetch : U16, U32, BusTypes.HalfOrWord -> GamePakPrefetch
	start_prefetch_stream_after_rom_fetch = |waitcnt, fetched_addr, width| {
		nxt_addr = if (width == W16) fetched_addr + 2 else fetched_addr + 4
		match start_prefetch_fill(waitcnt, nxt_addr) {
			Idle => Nothing
			Filling({ addr, cycles_left }) => # nxt_addr == addr here
				Stream({ head_addr: addr, ready_count: 0, in_flight: Filling({ addr, cycles_left }) })
		}
	}

	advance_prefetch_stream : GamePakPrefetch, U16, Duration -> GamePakPrefetch
	advance_prefetch_stream = |pref, waitcnt, idle_cycles| {
		if (idle_cycles == Duration.zero) return pref
		match pref {
			Nothing => Nothing
			Stream({ head_addr, ready_count, in_flight }) => {
				fill_to_advance = match in_flight {
					Idle if ready_count == 8 => return pref
					# Stolen from NAB, ready_count++ even though no new halfword was read
					# Why? TBF no clue
					Idle if !Bits.get_ith_bit_u16_certain(waitcnt, 14) =>
						return Stream({ head_addr, ready_count: ready_count + 1, in_flight })
					Idle => start_prefetch_fill(waitcnt, head_addr + 2 * ready_count.to_u32())
					Filling(_) => in_flight
				}
				match fill_to_advance {
					Idle => pref
					Filling({ addr, cycles_left }) => {
						match advance_prefetch_fill(cycles_left, idle_cycles) {
							Pending(left) => Stream({
								head_addr,
								ready_count,
								in_flight: Filling({ addr, cycles_left: left }),
							})
							Filled(remaining) => {
								if (ready_count == 7) return Stream({ head_addr, ready_count: 8, in_flight: Idle })
								# Early rtn as the next recursive call with leftover cycles might add another count
								# as it will hit Idle branch
								if (!Bits.get_ith_bit_u16_certain(waitcnt, 14))
									return Stream({ head_addr, ready_count: ready_count + 1, in_flight: Idle })
								advance_prefetch_stream(
									Stream({
										head_addr,
										ready_count: ready_count + 1,
										in_flight: start_prefetch_fill(waitcnt, addr + 2),
									}),
									waitcnt,
									remaining,
								)
							}
						}
					}
				}
			}
		}
	}

	# Do not confuse with CPU pipeline
	# This is Cpu consuming a prefetched halfword by Bus of Game Pak ROM
	take_prefetched_opcode_halfword : GamePakPrefetch, U32 -> [Ready(GamePakPrefetch), WaitForFill(Duration), Nothing]
	take_prefetched_opcode_halfword = |pref, addr_requested| {
		match pref {
			Nothing => Nothing
			Stream({ head_addr, ready_count, in_flight }) => {
				if ready_count > 0 and addr_requested == head_addr {
					return Ready(Stream({ head_addr: head_addr + 2, ready_count: ready_count.minus_wrap(1), in_flight }))
				}
				match in_flight {
					Filling({ addr, cycles_left }) if addr == addr_requested => WaitForFill(cycles_left)
					_ => Nothing # != flush the prefetch pool
				}
			}
		}
	}

	plan_fetch16_fields : PrefetchFields,
	U16,
	U32,
	ARM7TDMI.ReqKind -> {
		cycles : Duration,
		next_prefetch : PrefetchFields,
	}
	# So the Cpu decided to read addr_requested, fair
	# How many cycles needed? What happen to the FIFO of GamePak prefetcher?
	plan_fetch16_fields = |f, waitcnt, addr_requested, req_kind| {
		pref = prefetch_from_fields(f)
		match take_prefetched_opcode_halfword(pref, addr_requested) {
			Ready(next) =>
				{
					cycles: Duration.one,
					next_prefetch: advance_prefetch_stream(next, waitcnt, Duration.one)
						|> prefetch_to_fields(f.force_next_rom_fetch_nonseq),
				}
			WaitForFill(n) => {
				cycles: n,
				next_prefetch: start_prefetch_stream_after_rom_fetch(waitcnt, addr_requested, W16)
					|> prefetch_to_fields(f.force_next_rom_fetch_nonseq),
			}
			Nothing => {
				# Stolen from NBA, somehow if old prefetch has one cycle til finish
				# And Cpu wants a different address, termination action will take one cycle
				# Does not apply to prefetch with more cycles til finish
				abort_cycles = match pref {
					Stream({ in_flight: Filling({ cycles_left, .. }), .. }) if cycles_left == Duration.one =>
						Duration.one
					_ => Duration.zero
				}
				kind_for_miss =
					if (f.force_next_rom_fetch_nonseq) NonSequential else req_kind
				{
					cycles: fetch_cycles(waitcnt, addr_requested, W16, kind_for_miss) + abort_cycles,
					next_prefetch: start_prefetch_stream_after_rom_fetch(waitcnt, addr_requested, W16)
						|> prefetch_to_fields(False),
				}
			}
		}
	}

	plan_fetch32_fields : PrefetchFields,
	U16,
	U32,
	ARM7TDMI.ReqKind -> {
		cycles : Duration,
		next_prefetch : PrefetchFields,
	}
	plan_fetch32_fields = |f, waitcnt, addr_requested, req_kind| {
		pref = prefetch_from_fields(f)
		lo = take_prefetched_opcode_halfword(pref, addr_requested)
		hi = match lo {
			Ready(after_lo) =>
				take_prefetched_opcode_halfword(after_lo, addr_requested + 2)
			Nothing | WaitForFill(_) => Nothing
		}
		match (lo, hi) {
			(Ready(_), Ready(after_both)) =>
				{
					cycles: Duration.one,
					next_prefetch: advance_prefetch_stream(after_both, waitcnt, Duration.one)
						|> prefetch_to_fields(f.force_next_rom_fetch_nonseq),
				}
			(Ready(_), WaitForFill(n)) =>
				{
					cycles: n,
					next_prefetch: start_prefetch_stream_after_rom_fetch(waitcnt, addr_requested, W32)
						|> prefetch_to_fields(f.force_next_rom_fetch_nonseq),
				}
			(Ready(_), Nothing) =>
				{
					cycles: fetch_cycles(waitcnt, addr_requested + 2, W16, Sequential),
					next_prefetch: start_prefetch_stream_after_rom_fetch(waitcnt, addr_requested, W32)
						|> prefetch_to_fields(f.force_next_rom_fetch_nonseq),
				}
			(WaitForFill(n), _) =>
				{ # Technically the 2nd half can only be Nothing, anything else means there are batshit crazy bugs
					cycles: fetch_cycles(waitcnt, addr_requested + 2, W16, Sequential) + n,
					next_prefetch: start_prefetch_stream_after_rom_fetch(waitcnt, addr_requested, W32)
						|> prefetch_to_fields(f.force_next_rom_fetch_nonseq),
				}
			(Nothing, _) => {
				abort_cycles = match pref {
					Stream({ in_flight: Filling({ cycles_left, .. }), .. }) if cycles_left == Duration.one =>
						Duration.one
					_ => Duration.zero
				}
				kind_for_miss =
					if (f.force_next_rom_fetch_nonseq) NonSequential else req_kind
				{
					cycles: fetch_cycles(waitcnt, addr_requested, W32, kind_for_miss) + abort_cycles,
					next_prefetch: start_prefetch_stream_after_rom_fetch(waitcnt, addr_requested, W32)
						|> prefetch_to_fields(False),
				}
			}
		}
	}

	advance_prefetch_fields : PrefetchFields, U16, Duration -> PrefetchFields
	advance_prefetch_fields = |f, waitcnt, cycles| {
		prefetch_from_fields(f)
			|> advance_prefetch_stream(waitcnt, cycles)
			|> prefetch_to_fields(f.force_next_rom_fetch_nonseq)
	}

	plan_cpu_data_access_fields : PrefetchFields, U16, U32, U32, Duration -> { cycles : Duration, next_prefetch : PrefetchFields }
	plan_cpu_data_access_fields = |f, waitcnt, pc, addr, base_cycles| {
		region = addr.shr_wrap(24)

		if region >= 0x8 and region <= 0xF { # GamePAK?
			executing_from_rom = pc >= 0x8000000 and pc < 0xE000000
			penalty = if executing_from_rom and f.head_addr != 0 and f.fill_left == 1 {
				Duration.one
			} else {
				Duration.zero
			}
			return {
				cycles: base_cycles + penalty,
				next_prefetch: { ..f, head_addr: 0, ready_count: 0, fill_left: 0 },
			}
		}

		{
			cycles: base_cycles,
			# Work RAM, I/O, and video memory -> Game Pak bus free
			next_prefetch: if (region >= 2 and region <= 7) advance_prefetch_fields(f, waitcnt, base_cycles) else f,
		}
	}

	run_block : Bus.MemoryView, CpuTypes.RunState, CpuTypes.Limits, Bool -> Try(BlockResult, _)
	run_block = |mv, rs, limits, irq_asserted| {
		# Pass MemoryView explicitly to reduce per-instruction MemoryView RC overhead.
		loop : Bus.MemoryView, ARM7TDMI, EngineState, BlockPhase, U32, Instant, EventTime -> Try(BlockResult, _)
		loop = |
			current_mv,
			core,
			engine,
			phase,
			actions_completed,
			event_at,
			dma_scheduled_at,
		| {
			(engine_at_dispatch, execution_state) = match phase {
				Fetch => {
					stop = match limits.target {
						At(t) if engine.now >= t => Stop(ReachedTarget)
						_ if actions_completed >= limits.budget => Stop(BudgetExhausted)
						_ if (irq_asserted and core.cpsr.bitwise_and(0b1000_0000) == 0)
							or engine.now >= event_at => Stop(NeedsSlow)
						_ => Continue
					}
					match stop {
						Stop(reason) => return Ok(
							finish_block(core, engine, actions_completed, Boundary(reason), current_mv, dma_scheduled_at),
						)
						Continue => {}
					}

					match take_opcode(current_mv, engine, ARM7TDMI.getPC(core), core.is_thumb(), event_at)? {
						NeedsSlow => return Ok(
							finish_block(
								core,
								engine,
								actions_completed,
								Boundary(NeedsSlow),
								current_mv,
								dma_scheduled_at,
							),
						)
						Fetched({ code: Unmapped(addr), .. }) => return Err(UnmappedInstructionFetch(addr))
						Fetched({ code: Opcode(opcode), state: fetched_state }) => {
							if core.is_thumb() {
								(fetched_state, ARM7TDMI.execute_thumb_opcode(core, opcode.to_u16_wrap())?)
							} else {
								(fetched_state, ARM7TDMI.execute_arm_opcode(core, opcode)?)
							}
						}
					}
				}
				AfterDataAccess(state) => (engine, state)
			}
			# In here, engine_at_dispatch.now should always be < event_at
			# Both instruction fetch and data accesses reject completion at or beyond event_at;
			# A newly scheduled DMA deadline is also strictly after the write.
			match execution_state {
				W(request) => {
					# Only supports RAM reigon fast write
					if (!Bus.supports_view_write(request.addr))
						return Ok(
							finish_block(
								core,
								engine_at_dispatch,
								actions_completed,
								Pending(execution_state),
								current_mv,
								dma_scheduled_at,
							),
						)
					cycles_needed =
						Bus.access_cycles(current_mv.wait_cnt, request.width, request.addr, request.access_kind)
					if (cycles_needed >= event_at.since(engine_at_dispatch.now))
						return Ok(
							finish_block(
								core,
								engine_at_dispatch,
								actions_completed,
								Pending(execution_state),
								current_mv,
								dma_scheduled_at,
							),
						)

					first_dma_write = limits.schedule_dma and dma_scheduled_at == None
					dma_delay = DmaRegs.start_delay
					write_at = engine_at_dispatch.now.advance(cycles_needed)
					if (first_dma_write and write_at > Instant.highest.retreat(dma_delay))
						return Ok(
							finish_block(
								core,
								engine_at_dispatch,
								actions_completed,
								Pending(execution_state),
								current_mv,
								dma_scheduled_at,
							),
						)
					# the write_view_ram method uses much smaller param and returns a List rathe than full mv
					# And yes, it does save memcpy amount comparing to passing full MV.
					new_mv = if request.addr.shr_wrap(24) == 2 {
						{
							..current_mv,
							ewram: Bus.write_view_ram(current_mv.ewram, request.width, request.addr, request.val)?,
						}
					} else {
						{
							..current_mv,
							iwram: Bus.write_view_ram(current_mv.iwram, request.width, request.addr, request.val)?,
						}
					}
					new_signal = match request.width {
						W8 => BusSignals.record_write8(engine_at_dispatch.signal, request.addr, request.val.to_u8_wrap())
						W16 => BusSignals.record_write16(engine_at_dispatch.signal, CpuData, request.addr, request.val.to_u16_wrap())
						W32 => BusSignals.record_write32(engine_at_dispatch.signal, CpuData, request.addr, request.val)
					}
					after_write = {
						now: write_at,
						signal: new_signal,
						pipeline: mark_fetch_nonsequential(engine_at_dispatch.pipeline),
						gamepak_prefetch: advance_prefetch_fields(
							engine_at_dispatch.gamepak_prefetch,
							current_mv.wait_cnt,
							cycles_needed,
						),
					}
					next_execution =
						ARM7TDMI.resume_write(request.core, request.continuation)?
					loop(
						new_mv,
						core,
						after_write,
						AfterDataAccess(next_execution),
						actions_completed,
						if (first_dma_write) event_at.min(write_at.advance(dma_delay)) else event_at,
						if (first_dma_write) At(write_at) else dma_scheduled_at,
					)
				}
				Complete(outcome) => {
					remaining = outcome.remaining_cycles.to_u64() |> Duration.from_u64
					if remaining >= event_at.since(engine_at_dispatch.now) {
						return Ok(
							finish_block(
								core,
								engine_at_dispatch,
								actions_completed,
								Pending(execution_state),
								current_mv,
								dma_scheduled_at,
							),
						)
					}

					completed = {
						..engine_at_dispatch,
						now: engine_at_dispatch.now.advance(remaining),
					}
					marked = if remaining > Duration.zero {
						{
							..completed,
							pipeline: mark_fetch_nonsequential(completed.pipeline),
							gamepak_prefetch: advance_prefetch_fields(
								completed.gamepak_prefetch,
								current_mv.wait_cnt,
								remaining,
							),
						}
					} else {
						completed
					}
					after = match outcome.pc_status {
						PCSequential => marked
						PCWritten => {
							match reload_pipeline(
								current_mv,
								{ now: marked.now, signal: marked.signal, gamepak_prefetch: marked.gamepak_prefetch },
								ARM7TDMI.getPC(outcome.core),
								outcome.core.is_thumb(),
								event_at,
							)? {
								# Return the original state so the slow path charges completion cycles only once.
								NeedsSlow => return Ok(
									finish_block(
										core,
										engine_at_dispatch,
										actions_completed,
										Pending(execution_state),
										current_mv,
										dma_scheduled_at,
									),
								)
								Reloaded(access, pipeline) => {
									now: access.now,
									signal: access.signal,
									pipeline: Ready(pipeline),
									gamepak_prefetch: access.gamepak_prefetch,
								}
							}
						}
					}
					loop(current_mv, outcome.core, after, Fetch, actions_completed + 1, event_at, dma_scheduled_at)
				}
				R(request) => {
					base_cycles =
						Bus.access_cycles(current_mv.wait_cnt, request.width, request.addr, request.access_kind)
					plan = plan_cpu_data_access_fields(
						engine_at_dispatch.gamepak_prefetch,
						current_mv.wait_cnt,
						ARM7TDMI.getPC(core),
						request.addr,
						base_cycles,
					)
					if plan.cycles >= event_at.since(engine_at_dispatch.now) {
						return Ok(
							finish_block(
								core,
								engine_at_dispatch,
								actions_completed,
								Pending(execution_state),
								current_mv,
								dma_scheduled_at,
							),
						)
					}

					cxt =
						data_read_context(request.core, engine_at_dispatch.pipeline, engine_at_dispatch.signal)
					source =
						BusSignals.rom_source(engine_at_dispatch.signal, True, request.access_kind)
					(raw_val, signal) = match request.width {
						W8 => {
							match Bus.read_view8(current_mv, request.addr, source, cxt)? {
								NeedsSlow =>
									return Ok(
										finish_block(
											core,
											engine_at_dispatch,
											actions_completed,
											Pending(execution_state),
											current_mv,
											dma_scheduled_at,
										),
									)
								Value(result) => {
									after_latch =
										BusSignals.apply_latch_update(engine_at_dispatch.signal, result.latch_update)
									after_access =
										BusSignals.record_read8(after_latch, request.addr, result.val)
									(result.val.to_u32(), after_access)
								}
							}
						}
						W16 => {
							match Bus.read_view16(current_mv, request.addr, source, cxt)? {
								NeedsSlow => return Ok(
									finish_block(
										core,
										engine_at_dispatch,
										actions_completed,
										Pending(execution_state),
										current_mv,
										dma_scheduled_at,
									),
								)
								Value(result) => {
									after_latch =
										BusSignals.apply_latch_update(engine_at_dispatch.signal, result.latch_update)
									after_access =
										BusSignals.record_read16(after_latch, CpuData, request.addr, result.val)
									(result.val.to_u32(), after_access)
								}
							}
						}
						W32 => {
							match Bus.read_view32(current_mv, request.addr, source, cxt)? {
								NeedsSlow => return Ok(
									finish_block(
										core,
										engine_at_dispatch,
										actions_completed,
										Pending(execution_state),
										current_mv,
										dma_scheduled_at,
									),
								)
								Value(result) => {
									after_latch =
										BusSignals.apply_latch_update(engine_at_dispatch.signal, result.latch_update)
									after_access =
										BusSignals.record_read32(after_latch, CpuData, request.addr, result.val)
									(result.val, after_access)
								}
							}
						}
					}
					after_read = {
						now: engine_at_dispatch.now.advance(plan.cycles),
						signal,
						pipeline: mark_fetch_nonsequential(engine_at_dispatch.pipeline),
						gamepak_prefetch: plan.next_prefetch,
					}
					next_execution =
						ARM7TDMI.resume_read(request.core, raw_val, request.continuation)?
					loop(
						current_mv,
						core,
						after_read,
						AfterDataAccess(next_execution),
						actions_completed,
						event_at,
						dma_scheduled_at,
					)
				}
			}
		}
		loop(
			mv,
			rs.hot.core,
			{ now: rs.now, signal: rs.signal, pipeline: rs.hot.pipeline, gamepak_prefetch: rs.hot.gamepak_prefetch },
			Fetch,
			0,
			limits.event_at,
			None,
		)
	}

	take_opcode : Bus.MemoryView,
	EngineState,
	U32,
	Bool,
	Instant -> Try(
		CpuTypes.FetchResult(EngineState),
		_,
	)
	take_opcode = |mv, fs, pc, is_thumb, event_at| {
		if (fs.now >= event_at) return Ok(NeedsSlow)

		initial_access =
			{ now: fs.now, signal: fs.signal, gamepak_prefetch: fs.gamepak_prefetch }
		(access, pipeline) = match fs.pipeline {
			Ready(p) => (initial_access, p)
			Empty => match reload_pipeline(mv, initial_access, pc, is_thumb, event_at)? {
				NeedsSlow => return Ok(NeedsSlow)
				Reloaded(next_access, p) => (next_access, p)
			}
		}
		first = pipeline.first
		second = pipeline.second
		(next_addr, next_width) = if (is_thumb) (pc.plus_wrap(4), W16) else (pc.plus_wrap(8), W32)
		(new_state, third) =
			match fetch_opcode(mv, access, next_addr, next_width, pipeline.access_kind, event_at)? {
				NeedsSlow => return Ok(NeedsSlow)
				Fetched(y) => (y.state, y.code)
			}
		Ok(
			Fetched({
				state: {
					now: new_state.now,
					signal: new_state.signal,
					pipeline: Ready({ first: second, second: third, access_kind: Sequential }),
					gamepak_prefetch: new_state.gamepak_prefetch,
				},
				code: first,
			}),
		)
	}

	fetch_opcode : Bus.MemoryView,
	FetchState,
	U32,
	BusTypes.HalfOrWord,
	BusTypes.ReqKind,
	Instant -> Try(
		CpuTypes.FetchResult(FetchState),
		_,
	)
	fetch_opcode = |mv, rs, addr, width, req_kind, event_at| {
		if (rs.now >= event_at) return Ok(NeedsSlow)

		is_gamepak_rom = addr >= 0x8000000 and addr < 0xE000000
		plan = if is_gamepak_rom {
			match width {
				W16 => plan_fetch16_fields(rs.gamepak_prefetch, mv.wait_cnt, addr, req_kind)
				W32 => plan_fetch32_fields(rs.gamepak_prefetch, mv.wait_cnt, addr, req_kind)
			}
		} else {
			{ cycles: fetch_cycles(mv.wait_cnt, addr, width, req_kind), next_prefetch: rs.gamepak_prefetch }
		}
		cycles_needed = plan.cycles
		if (cycles_needed >= event_at.since(rs.now)) return Ok(NeedsSlow)

		if addr >= 0x4000 and addr < 0x100_0000 { # Unmapped reigon right after BIOS
			alignment = if (width == W16) 2 else 4
			if (addr.mod_by(alignment) != 0) return Err(MisalignedAddress(addr))
			new_rs = { ..rs, now: rs.now.advance(cycles_needed) }
			Ok(Fetched({ state: new_rs, code: Unmapped(addr) }))
		} else {
			cxt = {
				open_bus: None, # Not entirely done yet, so still None
				bios_latch: BusSignals.get_bios_latch(rs.signal),
				bios_readable: addr < 0x4000,
			}
			source =
				if (is_gamepak_rom) BusSignals.rom_source(rs.signal, True, req_kind) else UseRequest
			(value, signal) = match width {
				W16 => {
					match Bus.read_view16(mv, addr, source, cxt)? {
						NeedsSlow => return Ok(NeedsSlow)
						Value(result) => {
							after_latch =
								BusSignals.apply_latch_update(rs.signal, result.latch_update)
							after_access =
								BusSignals.record_read16(after_latch, Fetch, addr, result.val)
							(result.val.to_u32(), after_access)
						}
					}
				}
				W32 => {
					match Bus.read_view32(mv, addr, source, cxt)? {
						NeedsSlow => return Ok(NeedsSlow)
						Value(result) => {
							after_latch =
								BusSignals.apply_latch_update(rs.signal, result.latch_update)
							after_access =
								BusSignals.record_read32(after_latch, Fetch, addr, result.val)
							(result.val, after_access)
						}
					}
				}
			}
			Ok(
				Fetched({
					state: {
						..rs,
						now: rs.now.advance(cycles_needed),
						signal,
						gamepak_prefetch: plan.next_prefetch,
					},
					code: Opcode(value),
				}),
			)
		}
	}

	reload_pipeline : Bus.MemoryView,
	FetchState,
	U32,
	Bool,
	Instant -> Try(
		[Reloaded(FetchState, CpuTypes.ReadyPipeline), NeedsSlow],
		_,
	)
	reload_pipeline = |mv, fs, cur_pc, is_thumb, event_at| {
		if (fs.now >= event_at) return Ok(NeedsSlow)
		(width, steps) = if (is_thumb) (W16, 2.U32) else (W32, 4)

		first_opcode =
			match fetch_opcode(
				mv,
				fs,
				cur_pc,
				width,
				NonSequential,
				event_at,
			)? {
				NeedsSlow => return Ok(NeedsSlow)
				Fetched(result) => result
			}
		second_opcode =
			match fetch_opcode(mv, first_opcode.state, cur_pc.plus_wrap(steps), width, Sequential, event_at)? {
				NeedsSlow => return Ok(NeedsSlow)
				Fetched(result) => result
			}
		Ok(
			Reloaded(
				second_opcode.state,
				{ first: first_opcode.code, second: second_opcode.code, access_kind: Sequential },
			),
		)
	}

	pipeline_open_bus : U32, Bool, Pipeline -> [None, Value(U32)]
	pipeline_open_bus = |pc, isThumb, pipeline| {
		if isThumb {
			thumb_open_bus_candidate(pc, pipeline)
		} else {
			arm_open_bus_candidate(pipeline)
		}
	}
}

init_hot : () -> CpuTypes.HotState
init_hot = || {
	{
		core: ARM7TDMI.init(),
		pipeline: Empty,
		gamepak_prefetch: {
			head_addr: 0,
			ready_count: 0,
			fill_left: 0,
			force_next_rom_fetch_nonseq: False,
		},
	}
}

fetch_cycles : U16, U32, BusTypes.HalfOrWord, BusTypes.ReqKind -> Duration
fetch_cycles = |wait_cnt, addr, width, req_kind| {
	if (addr >= 0x4000 and addr < 0x100_0000) Duration.one else Bus.access_cycles(wait_cnt, BusTypes.to_bus_width(width), addr, req_kind)
}

finish_block : ARM7TDMI, EngineState, U32, CpuTypes.BlockExit, Bus.MemoryView, EventTime -> BlockResult
finish_block = |core, engine, actions_completed, exit_reason, mv, dma_schedule_at| {
	{ # Literally just put pieces back, nothing special
		state: {
			hot: {
				core,
				pipeline: engine.pipeline,
				gamepak_prefetch: engine.gamepak_prefetch,
			},
			now: engine.now,
			signal: engine.signal,
		},
		actions_completed,
		exit: exit_reason,
		memory: mv,
		dma_schedule_at: dma_schedule_at,
	}
}

arm_open_bus_candidate : Pipeline -> [None, Value(U32)]
arm_open_bus_candidate = |pipe| {
	match pipe {
		Ready({ second: Opcode(word), .. }) => Value(word)
		_ => None
	}
}

# https://problemkaputt.de/gbatek-gba-unpredictable-things.htm
thumb_open_bus_candidate : U32, Pipeline -> [None, Value(U32)]
thumb_open_bus_candidate = |pc, pipe| {
	match pipe { # word* seems to be U32, but hey it's thumb, so....
		Ready({ first, second: Opcode(word2), .. }) => {
			match MemoryRegion.memory_map_decode(pc.plus_wrap(4)).region {
				CPUExternalRAM | PaletteRAM | VRAM | GamePakROMWS0 | GamePakROMWS1 | GamePakROMWS2 =>
					Value(word2.shl_wrap(16).bitwise_or(word2))
				CPUInternalRAM => match first {
					Opcode(word1) => if pc.bitwise_and(0b11) == 0 {
						Value(word1.shl_wrap(16).bitwise_or(word2))
					} else {
						Value(word2.shl_wrap(16).bitwise_or(word1))
					}
					_ => None
				}
				SystemROM | OAM => match first {
					Opcode(word1) if pc.bitwise_and(0b10) != 0 =>
						Value(word2.shl_wrap(16).bitwise_or(word1))
					_ => None # Higher halfword needs PC+6, well I do not have it here.
				}
				_ => None
			}
		}
		_ => None
	}
}

mark_fetch_nonsequential : Pipeline -> Pipeline
mark_fetch_nonsequential = |pipeline| {
	match pipeline {
		Empty => Empty
		Ready(x) => Ready({ ..x, access_kind: NonSequential })
	}
}

# Ah yes, here we go again or else frame rate goes to hell
prefetch_to_fields : GamePakPrefetch, Bool -> PrefetchFields
prefetch_to_fields = |pref, force_next_rom_fetch_nonseq| match pref {
	Nothing => { head_addr: 0, ready_count: 0, fill_left: 0, force_next_rom_fetch_nonseq }
	Stream({ head_addr, ready_count, in_flight }) => {
		fill_left = match in_flight {
			Idle => 0
			Filling(f) => f.cycles_left.to_u8_wrap()
		}
		{ head_addr, ready_count, fill_left, force_next_rom_fetch_nonseq }
	}
}

prefetch_from_fields : PrefetchFields -> GamePakPrefetch
prefetch_from_fields = |f| {
	if (f.head_addr == 0) return Nothing

	in_flight = if f.fill_left == 0 {
		Idle
	} else {
		Filling({
			addr: f.head_addr + 2 * f.ready_count.to_u32(),
			cycles_left: f.fill_left |> Duration.from_u8,
		})
	}
	Stream({ head_addr: f.head_addr, ready_count: f.ready_count, in_flight })
}
