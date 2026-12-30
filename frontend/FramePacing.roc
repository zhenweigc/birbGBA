import gba.Cycles exposing [Duration, Instant]

Baseline : { host_ns : U64, gba_cycles : Instant }

FramePacing :: {
	speed_baseline : [None, Some(Baseline)],
	pacing_baseline : [None, Some(Baseline)],
	cycles_per_second : F64,
}.{
	init : () -> FramePacing
	init = || {
		{
			speed_baseline: None,
			pacing_baseline: None,
			cycles_per_second: 0,
		}
	}

	update : FramePacing, U64, Instant -> { pacing : FramePacing, target_cycles : Instant }
	update = |pacing, host_ns, gba_cycles| {
		now = { host_ns, gba_cycles }
		pacing_baseline = match pacing.pacing_baseline {
			Some(x) if host_ns >= x.host_ns and gba_cycles >= x.gba_cycles => x
			_ => now
		}

		elapsed_ns = host_ns.minus_wrap(pacing_baseline.host_ns)
		elapsed_cycles =
			(elapsed_ns.to_u128().times_wrap(16_777_216) // 1_000_000_000).to_u64_wrap() |> Duration.from_u64
		target_cycles = pacing_baseline.gba_cycles.advance(elapsed_cycles)

		(speed_baseline, cycles_per_second) = match pacing.speed_baseline {
			None => (Some(now), pacing.cycles_per_second)
			Some(x) => {
				if host_ns < x.host_ns or gba_cycles < x.gba_cycles {
					# I do not think this is ever possible though
					# what kind of people play an emulator and wraps around entire U64?
					(Some(now), 0.F64)
				}
				else {
					(diff_ns, diff_cycles) = (host_ns.minus_wrap(x.host_ns), gba_cycles.since(x.gba_cycles))
					if diff_ns >= 1_000_000_000 {
						cps = diff_cycles.to_f64() * 1_000_000_000 / diff_ns.to_f64()
						(Some(now), cps)
					} else {
						(pacing.speed_baseline, pacing.cycles_per_second)
					}
				}
			}
		}
		{
			pacing: {
				speed_baseline,
				cycles_per_second,
				pacing_baseline: Some(pacing_baseline),
			},
			target_cycles,
		}
	}

	speed_percent : FramePacing -> F64
	speed_percent = |fp| (fp.cycles_per_second / 16_777_216) * 100
}
