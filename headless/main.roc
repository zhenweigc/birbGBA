app [main!] {
	cli: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	gba: "../gba/main.roc",
	roc: "nightly-2026-11-30-67e986d",
}

import cli.Path
import cli.Stdout
import cli.Stderr
import cli.OsStr

import gba.Cycles exposing [Duration, Instant]
import gba.Machine
import gba.Save

Mode : [Budget(U32), Frame(U32)]

first_vblank : Instant
first_vblank = Instant.from_u64(160 * 1232)

frame_duration : Duration
frame_duration = Duration.from_u64(228 * 1232)

parse_args! : List(OsStr) => Try((OsStr, OsStr, Mode), _)
parse_args! = |args| {
	match args {
		[bios, rom, budget_num] => Ok((bios, rom, Budget(OsStr.to_str_try(budget_num)? |> U32.from_str()?)))
		[bios, rom, flag, frame_num] if flag == OsStr.from_str("--frame") =>
			Ok((bios, rom, Frame(OsStr.to_str_try(frame_num)? |> U32.from_str()?)))
		_ => {
			Stderr.line!("Please use it like: ./runner bios.bin game.gba 1000000")?
			Stderr.line!("./runner bios.bin game.gba --frame 361 > frame.bin\nNumber should be a U32")?
			Err(ArgsParsingFailed)
		}
	}
}

main! : List(OsStr) => Try({}, _)
main! = |args| {
	parsed = parse_args!(args)?
	(bios_arg, rom_arg, mode) = parsed

	bios_path = Path.from_os_str(bios_arg)
	rom_path = Path.from_os_str(rom_arg)
	bios = bios_path.read_bytes!()?
	rom = rom_path.read_bytes!()?
	save = Save.detect_save_type(rom) |> Save.init
	m = Machine.init(bios, rom, save)?

	match mode {
		Budget(x) => {
			done = Machine.run_with_budget(m, x)?
			Stdout.line!("PC: ${Machine.get_pc(done).to_str()}, cycles: ${Machine.get_time(done).to_str()}")?
		}
		Frame(x) => {
			done = run_to_frame(m, x)?
			pixel = done.get_framebuffer() |> encode_framebuffer
			Stdout.write_bytes!(pixel)?
			Stderr.line!("PC: ${Machine.get_pc(done).to_str()}, cycles: ${Machine.get_time(done).to_str()}")?
		}
	}
	Ok({})
}

run_to_frame : Machine, U32 -> Try(Machine, _)
run_to_frame = |m, frames_left| {
	if (frames_left == 0) return Err(FrameNumIsZero)

	var $machine = m
	var $next_vblank = first_vblank
	var $frames_left = frames_left

	while $frames_left > 0 {
		{ machine, reason } =
			Machine.run_until($machine, $next_vblank, 50_000000)?
		(drained, _) = machine.take_pending_pcm()
		$machine = drained # Toss away sound as we just cares abt frames
		match reason {
			ReachedTarget => {
				$next_vblank = $next_vblank.advance(frame_duration)
				$frames_left = $frames_left - 1
			} # Force exit when we cannot make sure this function will terminate on its own
			BudgetExhausted => return Err(BudgetExhausted)
			Stopped => return Err(CpuStopped)
		}
	}
	Ok($machine)
}

encode_framebuffer : List(U16) -> List(U8)
encode_framebuffer = |raw| {
	raw.fold(
		List.with_capacity(raw.len().times_wrap(2)),
		|state, val| state.append(val.to_u8_wrap()) |> List.append(val.shr_wrap(8).to_u8_wrap()),
	)
}
