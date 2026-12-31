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

FrameFormat : [RAW, BMP]

Mode : [Budget(U32), Frame(U32, FrameFormat)]

first_vblank : Instant
first_vblank = Instant.from_u64(160 * 1232)

frame_duration : Duration
frame_duration = Duration.from_u64(228 * 1232)

bmp_header : List(U8)
bmp_header = [ # https://en.wikipedia.org/wiki/BMP_file_format#/media/File:BMPfileFormat.svg
	# https://www.file-recovery.com/bmp-signature-format.htm
	# https://learn.microsoft.com/en-us/windows/win32/api/wingdi/ns-wingdi-bitmapinfoheader
	[0x42, 0x4D], # BM
	# 240 * 160 * 2 = 76800
	# 14 + 40 + 12  = 66
	[0x42, 0x2C, 1, 0], # File size here
	[0, 0, 0, 0], # Reserved
	[66, 0, 0, 0], # Pixel data offset
	[40, 0, 0, 0], # BITMAPINFOHEADER
	[240, 0, 0, 0], # Width
	[160, 0, 0, 0], # Height
	[1, 0], # "number of planes in the image, must be 1"
	[16, 0], # Bits per pixel
	[3, 0, 0, 0], # No compression, custom RGB masking
	[0x00, 0x2C, 1, 0], # 240 * 160 * 2 = 76800
	List.repeat(0, 16), # Resolution and palette
	[0b11111, 0, 0, 0], # Red mask
	[0b111_00000, 0b11, 0, 0], # Green mask
	[0, 0b11111_00, 0, 0], # Blue mask
].join()

parse_args! : List(OsStr) => Try((OsStr, OsStr, Mode), _)
parse_args! = |args| {
	match args {
		[bios, rom, budget_num] => Ok((bios, rom, Budget(OsStr.to_str_try(budget_num)? |> U32.from_str()?)))
		[bios, rom, flag, frame_num] if flag == OsStr.from_str("--frame") =>
			Ok((bios, rom, Frame(OsStr.to_str_try(frame_num)? |> U32.from_str()?, RAW)))
		[bios, rom, flag, frame_num, format]
		if flag == OsStr.from_str("--frame") and format == OsStr.from_str("--bmp") =>
			Ok((bios, rom, Frame(OsStr.to_str_try(frame_num)? |> U32.from_str()?, BMP)))
		_ => {
			Stderr.line!("Please use it like: ./runner bios.bin game.gba 1000000")?
			Stderr.line!("./runner bios.bin game.gba --frame 15 > frame.bin")?
			Stderr.line!("./runner bios.bin game.gba --frame 15 --bmp > p.bmp\nNumber should be a U32")?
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
		Frame(x, format) => {
			done = run_to_frame(m, x)?
			pixel = done.get_framebuffer()
				|> (match format {
					RAW => encode_framebuffer
					BMP => encode_bmp
				})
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

encode_bmp : List(U16) -> List(U8)
encode_bmp = |raw| {
	encode_framebuffer(raw)
		|> List.chunks_of(480)
		|> List.fold_rev(bmp_header, |row, out| out.concat(row))
}
