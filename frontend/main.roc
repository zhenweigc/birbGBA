app [Model, program] {
	gba: "../gba/main.roc",
	roc: "nightly-2026-11-30-67e986d",
	rr: platform "https://github.com/lukewilliamboswell/roc-ray/releases/download/0.14.0/default-FVprsBFbDLgQMWXEvpcuwJTuakRAeq1dV6jcfG71n8B8.tar.zst",
}

import rr.App
import rr.Color
import rr.Draw
import rr.Texture
import rr.Assets
import rr.Trace
import rr.Files
import rr.Task

import gba.Machine
import gba.Save

import AudioOutput
import Input
import FramePacing
import SaveFormat

Model : {
	machine : Machine,
	texture : Texture,
	next_vblank : U64,
	frame_pacing : FramePacing,
	paused : Bool,
	layout_pick : U64,
	save_dir : Files.Dir,
	save_status : [Idle, Saving, Failed(Files.WriteError)],
	last_save_attempt_ns : U64,
	closing : Bool,
	audio : AudioOutput,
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
			frame_pacing: FramePacing.init(),
			paused: False,
			layout_pick: 0,
			save_dir: dir,
			save_status: Idle,
			last_save_attempt_ns: 0,
			closing: False,
			audio: AudioOutput.init!() ? PcmOpenFailed,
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
			frame_pacing: FramePacing.init(),
		})
	} else if input.devices.is_key_pressed(KeyLeftAlt) or input.devices.is_key_pressed(KeyRightAlt) {
		Ok({ ..model, layout_pick: Input.next_layout(model.layout_pick) })
	} else {
		if (model.paused) return Ok(model)
		host_ns = input.time.monotonic_nanos
		gba_cycles = Machine.get_time(model.machine)

		pressed = Input.pressed(model.layout_pick, input.devices)?
		m = Machine.set_pressed(model.machine, pressed)

		{ pacing, target_cycles } = FramePacing.update(model.frame_pacing, host_ns, gba_cycles)
		next = { ..model, machine: m, frame_pacing: pacing }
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

	speed_percent = FramePacing.speed_percent(model.frame_pacing)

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
		Err(NotFound) => Ok(Save.init(kind))
		Err(e) => Err(e)
		Ok(save) => {
			bytes = match dir.read_bytes!("game.sav.meta") {
				Err(NotFound) => save
				Err(e) => return Err(e)
				Ok(meta) => {
					ecc = SaveFormat.decode_save_meta(meta, save.len())?
					Save.repair_save(kind, save, ecc)?
				}
			}
			Save.from_save(kind, bytes)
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
	new_ecc = Save.gen_ecc_of_save(bytes)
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
		pending_meta: SaveFormat.encode_save_meta(new_ecc, Pending, bytes.len())?,
		complete_meta: SaveFormat.encode_save_meta(new_ecc, Complete, bytes.len())?,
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
	audio = model.audio.flush!() ? PcmSubmissionFailed

	# Do not advance video to avoid vid-sound split
	if audio.has_full_block() or frames_left == 0 or model.next_vblank > target_cycles {
		return Ok({ ..model, audio })
	}

	zone_run = Trace.begin!("machine.run_until")
	pending = Machine.run_until(model.machine, model.next_vblank, 50_000000)
	Trace.end!(zone_run)
	result = pending?
	(drained, spans) = Machine.take_pending_pcm(result.machine) # take sound samples out

	appended_audio = AudioOutput.append(audio, spans)
	flushed_audio = AudioOutput.flush!(appended_audio) ? PcmSubmissionFailed

	advanced = { ..model, machine: drained, audio: flushed_audio }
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
			advance_due!(next, target_cycles, frames_left.minus_wrap(1))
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
