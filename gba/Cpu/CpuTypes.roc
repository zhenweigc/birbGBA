import ../Memory/BusSignals
import ../Cycles exposing [Duration, Instant, RunTarget]
import ARM7TDMI

CpuTypes :: [].{
	FetchedCode : [Opcode(U32), Unmapped(U32)] # The 2nd option is really a placeholder for open bus

	# GamePak read, Idle -> no read in flight rn
	PrefetchInFlight : [Idle, Filling({ addr : U32, cycles_left : Duration })]

	# https://problemkaputt.de/gbatek-gba-gamepak-prefetch.htm
	# Thank god at most 8 halfwords can be prefetched
	GamePakPrefetch : [
		Nothing,
		Stream({ head_addr : U32, ready_count : U8, in_flight : PrefetchInFlight }),
	]

	PrefetchFields : {
		head_addr : U32, # == 0 -> Nothing, as 0 not in game PAK addr
		ready_count : U8,
		fill_left : U8, # 0 -> Idle; this thing IS a duration, but we gotta keep it as U8 to save space
		force_next_rom_fetch_nonseq : Bool,
	}

	ReadyPipeline : {
		first : FetchedCode,
		second : FetchedCode,
		access_kind : ARM7TDMI.ReqKind,
	}

	Pipeline : [Empty, Ready(ReadyPipeline)]

	FetchState : { now : Instant, signal : BusSignals, gamepak_prefetch : PrefetchFields }

	EngineState : {
		now : Instant,
		signal : BusSignals,
		pipeline : Pipeline,
		gamepak_prefetch : PrefetchFields,
	}

	FetchResult(state_type) : [
		NeedsSlow,
		Fetched({ state : state_type, code : FetchedCode }),
	]

	HotState : { core : ARM7TDMI, pipeline : Pipeline, gamepak_prefetch : PrefetchFields }

	Suspended : [None, Resume(Box(ARM7TDMI.Execution_state))]

	RunState : {
		hot : HotState,
		now : Instant,
		signal : BusSignals,
	}

	Limits : {
		event_at : Instant,
		target : RunTarget,
		budget : U32,
		schedule_dma : Bool,
	}

	BlockExit : [
		Boundary([ReachedTarget, BudgetExhausted, NeedsSlow]),
		Pending(ARM7TDMI.Execution_state),
	]
}
