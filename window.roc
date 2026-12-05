app [Model, program] {
	roc: "nightly-2026-11-30-67e986d",
	rr: platform "https://github.com/lukewilliamboswell/roc-ray/releases/download/0.14.0/default-FVprsBFbDLgQMWXEvpcuwJTuakRAeq1dV6jcfG71n8B8.tar.zst",
}

import rr.App
import rr.Keys
import rr.Color
import rr.Draw
import rr.Texture
import rr.Assets
import rr.Trace
import rr.Files
import rr.Task
import rr.Audio

import src/Machine
import src/Save
import src/SRAM
import src/EEPROM
import src/FLASH
import src/Bus
import src/Bits
import src/SoundTypes

Binding : { host : Keys.Key, mask : U16 }

KeyLayout : { name : Str, bindings : List(Binding) }

wasd = [KeyK, KeyJ, KeyBackspace, KeyEnter, KeyD, KeyA, KeyW, KeyS, KeySemicolon, KeyL]

arrows = [KeyX, KeyZ, KeyBackspace, KeyEnter, KeyRight, KeyLeft, KeyUp, KeyDown, KeyS, KeyA]

make_bindings : List(Keys.Key) -> List(Binding)
make_bindings = |keys| List.map_with_index(
	keys,
	|host, i| {
		{ host, mask: (1.U16).shl_wrap(i.to_u8_wrap()) }
	},
)

default_key_layouts : List(KeyLayout)
default_key_layouts = [
	{
		name: "Arrows",
		bindings: make_bindings(arrows),
	},
	{
		name: "Wasd",
		bindings: make_bindings(wasd),
	},
]

Model : {
	machine : Machine,
	texture : Texture,
	next_vblank : U64,
	speed_baseline : [None, Some({ host_ns : U64, gba_cycles : U64 })],
	pacing_baseline : [None, Some({ host_ns : U64, gba_cycles : U64 })],
	cycles_per_second : F64,
	paused : Bool,
	layout_pick : U64,
	save_dir : Files.Dir,
	save_status : [Idle, Saving, Failed(Files.WriteError)],
	last_save_attempt_ns : U64,
	closing : Bool,
	pcm_remainder : U64,
	pcm_pending : List(I16),
	pcm_stream : Audio.PcmStream,
}

Msg : [
	SaveFinished(Try({ time : U64, ecc : List(U8) }, Files.WriteError)),
]

program = { init!, update!, render! }

init! : App.Init(Model, _)
init! = App.init(
	{
		title: "birbGBA",
		size: { width: 960, height: 640 },
		frame_pacing: Capped(240),
		permissions: [WorkingDirectory(ReadWrite)],
		close_request: Deliver,
		exit_key: NoExitKey,
	},
	|io| {
		dir = io.files().open_working_directory!()?
		bios = dir.read_bytes!("bios.bin")?
		rom = dir.read_bytes_with!({ path: "game.gba", max_bytes: 64 * 1024 * 1024 })? # Thx Luke
		kind = Save.detect_save_type(rom)
		save = load_save!(dir, kind)?
		machine = Machine.init(bios, rom, save)?

		texture = Assets.generate_color_texture!({
			width: 240,
			height: 160,
			color: Color.black,
		})?
		Assets.set_texture_filter!(texture, Point)

		Ok({
			machine,
			texture,
			next_vblank: 160 * 1232,
			speed_baseline: None,
			pacing_baseline: None,
			cycles_per_second: 0,
			paused: False,
			layout_pick: 0,
			save_dir: dir,
			save_status: Idle,
			last_save_attempt_ns: 0,
			closing: False,
			pcm_remainder: 0,
			pcm_pending: [],
			pcm_stream: Audio.open_pcm_stream!({})
				|> Try.map_err(|err| PcmOpenFailed(err))?,
		})
	},
)

update! : Model, App.Input(Msg), App.Io => Try(Model, _)
update! = |old_model, input, _io| {
	received = input.messages.fold(old_model, apply_save_message)
	nxt = match input.window.close_requested {
		NoRequest if !input.devices.is_key_pressed(KeyEscape) => received
		Requested | NoRequest => { ..received, closing: True }
	}
	# if (input.window.close_requested or input.devices.key_pressed(KeyEscape)) { ..received, closing: True } else received
	if (nxt.closing) return finish_close!(nxt, input)

	model = if (save_due(nxt, input.time.monotonic_nanos)) start_save!(nxt, input)? else nxt
	if input.devices.is_key_pressed(KeyP) {
		new_pause = !model.paused
		Ok({
			..model,
			paused: new_pause,
			speed_baseline: None,
			pacing_baseline: None,
			cycles_per_second: 0,
		})
	} else if input.devices.is_key_pressed(KeyLeftAlt) or input.devices.is_key_pressed(KeyRightAlt) {
		Ok({ ..model, layout_pick: model.layout_pick.plus_wrap(1).mod_by(default_key_layouts.len()) })
	} else {
		if (model.paused) return Ok(model)
		host_ns = input.time.monotonic_nanos
		gba_cycles = Machine.get_time(model.machine)
		pacing = match model.pacing_baseline {
			None => { host_ns, gba_cycles }
			Some(x) => {
				if host_ns < x.host_ns or gba_cycles < x.gba_cycles {
					{ host_ns, gba_cycles }
				} else {
					x
				}
			}
		}

		elapsed_ns = host_ns - pacing.host_ns
		elapsed_cycles = (elapsed_ns.to_u128() * 16_777_216 // 1_000_000_000).to_u64_wrap()

		target_cycles = pacing.gba_cycles + elapsed_cycles

		layout = default_key_layouts.get(model.layout_pick)?
		held
			=List.keep_if(layout.bindings, (|binding| input.devices.is_key_down(binding.host)))
		masks = List.map(held, (|binding| binding.mask))

		pressed = List.fold(masks, 0, U16.bitwise_or)
		cancel_pressing : U16, U16 -> U16
		cancel_pressing = |p, mask| if (p.bitwise_and(mask) == mask) p.bitwise_xor(mask) else p
		# Allowing bidrectional pressing can cause stack issues
		filter_out_bidirectional_pressing = pressed |> cancel_pressing(0x30) |> cancel_pressing(0xC0)

		m = Machine.set_pressed(model.machine, filter_out_bidirectional_pressing)
		(new_baseline, new_cps) = match model.speed_baseline {
			None => (Some({ host_ns, gba_cycles }), model.cycles_per_second)
			Some(x) => {
				if host_ns < x.host_ns or gba_cycles < x.gba_cycles {
					# I do not think this is ever possible though
					# what kind of people play an emulator and wraps around entire U64?
					(Some({ host_ns, gba_cycles }), 0.F64)
				}
				else {
					(diff_ns, diff_cycles) = (host_ns - x.host_ns, gba_cycles - x.gba_cycles)
					if diff_ns >= 1_000_000_000 {
						cps = diff_cycles.to_f64() * 1_000_000_000 / diff_ns.to_f64()
						(Some({ host_ns, gba_cycles }), cps)
					} else {
						(model.speed_baseline, model.cycles_per_second)
					}
				}
			}
		}
		next = {
			..model,
			machine: m,
			speed_baseline: new_baseline,
			cycles_per_second: new_cps,
			pacing_baseline: Some(pacing),
		}
		advance_due!(next, target_cycles, 3)
	}
}

render! : Model, Draw.Frame => Try({}, [Exit(I64)])
render! = |model, frame| {
	frame.clear!(Color.black)

	frame.texture!({
		texture: model.texture,
		placement: Into({ x: 0, y: 0, width: 960, height: 640 }),
	})

	speed_percent = model.cycles_per_second / 16_777_216 * 100

	if model.paused {
		frame.text_at!({ position: { x: 10, y: 10 }, text: "Paused", size: 20, color: Color.red })
	} else {
		frame.text_at!({
			position: { x: 10, y: 10 },
			text: "Speed: ${speed_percent.to_str()}%",
			size: 20,
			color: Color.red,
		})
	}
	match model.save_status {
		Failed(_) => frame.text_at!({
			position: { x: 10, y: 40 },
			text: "Save failed; retrying...",
			size: 20,
			color: Color.red,
		})
		_ => {}
	}
	if (model.closing) frame.text_at!({
		position: { x: 10, y: 40 },
		text: "Saving before exit...",
		size: 20,
		color: Color.red,
	})
	Ok({})
}

load_save! : Files.Dir, Save.Kind => Try(Save, _)
load_save! = |dir, kind| {
	match dir.read_bytes!("game.sav") {
		Err(NotFound) => {
			match kind {
				# Test ROMs? Well let us just shove SRAM into it to make sure it does not panic upon basic testings
				SRAM | Unrecognized => Ok(SRAM(SRAM.init()))
				EEPROM => Ok(EEPROM(EEPROM.init()))
				FLASH(size) => Ok(FLASH(FLASH.init(size)))
			}
		}
		Err(e) => Err(e)
		Ok(save) => {
			bytes = match dir.read_bytes!("game.sav.meta") {
				Err(NotFound) => save
				Err(e) => return Err(e)
				Ok(meta) => {
					ecc = decode_save_meta(meta, save.len())?
					match kind {
						SRAM | Unrecognized => SRAM.repair_save(
							save,
							ecc,
							Bits.golay_init_corrections()?,
						)?
						EEPROM => EEPROM.repair_save(
							save,
							ecc,
							Bits.golay_init_corrections()?,
						)?
						FLASH(_) => FLASH.repair_save(
							save,
							ecc,
							Bits.golay_init_corrections()?,
						)?
					}
				}
			}
			match kind {
				SRAM | Unrecognized => Ok(SRAM(SRAM.from_save(bytes)?))
				EEPROM => Ok(EEPROM(EEPROM.from_save(bytes)?))
				FLASH(size) => Ok(FLASH(FLASH.from_save(size, bytes)?))
			}
		}
	}
}

write_save! : Files.Dir,
{
	save : List(U8),
	pending_meta : List(U8),
	complete_meta : List(U8),
} => Try({}, Files.WriteError)
write_save! = |dir, cxt| {
	dir.write_bytes!({ path: "game.sav.meta", contents: cxt.pending_meta })?
	dir.write_bytes!({ path: "game.sav", contents: cxt.save })?
	dir.write_bytes!({ path: "game.sav.meta", contents: cxt.complete_meta })
}

start_save! : Model, App.Input(Msg) => Try(Model, [InvalidEccLength])
start_save! = |model, input| {
	if (model.save_status == Saving) return Ok(model)
	save = model.machine.get_save()
	bytes = match save.bytes_for_save() {
		None => return Ok(model)
		Some(payload) => payload
	}
	saved = save.get_saved()
	new_ecc = SRAM.gen_ecc_of_save(bytes)
	match (model.save_status, saved) {
		(Idle, Some(info)) if info.ecc == new_ecc => {
			return Ok({
				..model,
				machine: Machine.mark_saved(model.machine, { ..info, time: input.time.monotonic_nanos }),
			})
		}
		_ => {}
	}
	cxt = {
		save: bytes,
		pending_meta: encode_save_meta(new_ecc, Pending, bytes.len())?,
		complete_meta: encode_save_meta(new_ecc, Complete, bytes.len())?,
	}
	Task.spawn!(
		input,
		|| SaveFinished(
			write_save!(model.save_dir, cxt)
				.map_ok(|_| { time: input.time.monotonic_nanos, ecc: new_ecc }),
		),
	)
	Ok({
		..model,
		save_status: Saving,
		last_save_attempt_ns: input.time.monotonic_nanos,
	})
}

finish_close! : Model, App.Input(Msg) => Try(Model, [InvalidEccLength, Exit(I64)])
finish_close! = |model, input| {
	match model.save_status {
		Saving => Ok(model)
		Failed(_) if !save_due(model, input.time.monotonic_nanos) => Ok(model)
		_ => {
			m = start_save!(model, input)?
			if (m.save_status == Idle) Err(Exit(0)) else Ok(m)
		}
	}
}

advance_due! : Model, U64, U8 => Try(Model, _)
advance_due! = |model, target_cycles, frames_left| {
	leftover = submit_pcm_blocks!(model.pcm_stream, model.pcm_pending)
		|> Try.map_err(|err| PcmSubmissionFailed(err))?

	# A full 1024 block -> Queue full; hence do not advance video to avoid vid-sound split
	if leftover.len() >= 1024 or frames_left == 0 or model.next_vblank > target_cycles {
		return Ok({ ..model, pcm_pending: leftover })
	}

	zone_run = Trace.begin!("machine.run_until")
	pending = Machine.run_until(model.machine, model.next_vblank, 50_000000)
	Trace.end!(zone_run)
	result = pending?
	(drained, spans) = Machine.take_pending_pcm(result.machine) # take sound samples out
	pcm = spans.fold(
		{ remainder: model.pcm_remainder, samples: leftover },
		|state, span| {
			{ host_frames, remainder } = count_48k_frames(span, state.remainder)
			{
				remainder,
				samples: append_pcm_frames(state.samples, span.sample, host_frames),
			}
		},
	)

	unsubmitted = submit_pcm_blocks!(model.pcm_stream, pcm.samples)
		|> Try.map_err(|err| PcmSubmissionFailed(err))?
	advanced = { ..model, machine: drained, pcm_remainder: pcm.remainder, pcm_pending: unsubmitted }
	match result.reason {
		ReachedTarget => {
			zone_pixels = Trace.begin!("framebuffer.rgba")
			pixels = Machine.get_framebuffer(drained).map(rgb555_to_rgba)
			Trace.end!(zone_pixels)

			zone_upload = Trace.begin!("texture.upload")
			uploaded = Assets.update_texture!(model.texture, pixels)
			Trace.end!(zone_upload)
			uploaded?
			next = {
				..advanced,
				next_vblank: model.next_vblank + 228 * 1232,
			}
			advance_due!(next, target_cycles, frames_left - 1)
		}
		BudgetExhausted => Ok(advanced)
		Stopped => Ok(advanced)
	}
}

rgb555_to_rgba : U16 -> Color.Rgba
rgb555_to_rgba = |pixel| {
	# https://computergraphics.stackexchange.com/questions/8173/why-replicating-the-higher-bits-of-rgb565-when-converting-to-rgba8888
	# black magic
	channel5_to8 : U16 -> U8
	channel5_to8 = |v| v.shl_wrap(3).bitwise_or(v.shr_wrap(2)).to_u8_wrap()

	r = channel5_to8(pixel.bitwise_and(0b1_1111))
	g = channel5_to8(pixel.shr_wrap(5).bitwise_and(0b1_1111))
	b = channel5_to8(pixel.shr_wrap(10).bitwise_and(0b1_1111))

	Color.rgba(r, g, b, 255)
}

apply_save_message : Model, Msg -> Model
apply_save_message = |model, msg| {
	match msg {
		SaveFinished(Ok(info)) => {
			..model,
			save_status: Idle,
			machine: Machine.mark_saved(model.machine, info),
		}
		SaveFinished(Err(e)) => { ..model, save_status: Failed(e) }
	}
}

encode_save_meta : List(U8), [Pending, Complete], U64 -> Try(List(U8), [InvalidEccLength])
encode_save_meta = |ecc, state, byte_len| {
	if (ecc.len() != ecc_len_for(byte_len)) return Err(InvalidEccLength)
	header = "BGSV".to_utf8().append(1).append(if (state == Pending) 0 else 1)
	Ok(header.concat(ecc))
}

decode_save_meta : List(U8),
U64 -> Try(
	List(U8),
	[
		InvalidMetaLength,
		InvalidMetaMagic,
		UnsupportedMetaVersion,
		InvalidMetaState,
		IncompleteSave,
		OutOfBounds,
	],
)
decode_save_meta = |meta, len_of_save| {
	if (meta.len() != (ecc_len_for(len_of_save) + 6)) return Err(InvalidMetaLength)
	if (meta.take_first(4) != "BGSV".to_utf8()) return Err(InvalidMetaMagic)
	if (meta.get(4)? != 1) return Err(UnsupportedMetaVersion)
	if (meta.get(5)? == 0) return Err(IncompleteSave)
	if (meta.get(5)? > 1) return Err(InvalidMetaState)
	Ok(meta.drop_first(6))
}

save_due : Model, U64 -> Bool
save_due = |model, time| {
	match model.save_status {
		Saving => False
		Failed(_) => time - model.last_save_attempt_ns >= 1_000_000_000
		Idle => match model.machine.get_save().get_saved() {
			None => True
			Some(info) => time - info.time >= 1_000_000_000
		}
	}
}

ecc_len_for : U64 -> U64
ecc_len_for = |byte_len| ((byte_len + 2) // 3) * 3

count_48k_frames : SoundTypes.PcmSpan, U64 -> { host_frames : U64, remainder : U64 }
count_48k_frames = |span, remainder| {
	covered_cycles = span.frames.to_u128() * span.period_cycles.to_u128()
	total = remainder.to_u128() + covered_cycles * 48000
	host_frames = (total // 16_777_216).to_u64_wrap()
	{ host_frames, remainder: total.mod_by(16_777_216).to_u64_wrap() }
}

append_pcm_frames : List(I16), SoundTypes.StereoSample, U64 -> List(I16)
append_pcm_frames = |samples, cur_stereo_sample, host_frames| {
	if (host_frames == 0) return samples
	List.repeat({}, host_frames)
		|> List.fold(samples, |acc, _| acc.append(cur_stereo_sample.left).append(cur_stereo_sample.right))
}

submit_pcm_blocks! : Audio.PcmStream, List(I16) => Try(List(I16), _)
submit_pcm_blocks! = |stream, pending| {
	if (pending.len() < 1024) return Ok(pending)
	out = pending.take_first(1024)
	match stream.submit!(out) {
		Ok({}) => {
			nxt = pending.drop_first(1024)
			if (nxt.len() < 1024) return Ok(nxt)
			submit_pcm_blocks!(stream, nxt)
		}
		Err(QueueFull) => Ok(pending)
		Err(e) => Err(e)
	}
}
