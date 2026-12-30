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

import gba.Cycles exposing [Duration, Instant]
import gba.Machine
import gba.Save

import AudioOutput
import Input
import FramePacing
import SaveManager

Model : {
	machine : Machine,
	texture : Texture,
	next_vblank : Instant,
	frame_pacing : FramePacing,
	paused : Bool,
	layout_pick : U64,
	save_manager : SaveManager,
	closing : Bool,
	audio : AudioOutput,
}

Msg : SaveManager.WriteResult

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
		{ manager, save } = SaveManager.init!(dir, kind)?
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
			next_vblank: Instant.from_u64(160 * 1232),
			frame_pacing: FramePacing.init(),
			paused: False,
			layout_pick: 0,
			save_manager: manager,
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

	if (nxt.closing) return finish_close!(nxt, input)
	host_ns = input.time.monotonic_nanos
	save_due = SaveManager.is_due(nxt.save_manager, nxt.machine.get_save(), host_ns)
	model = if (save_due) start_save!(nxt, input)? else nxt
	if input.devices.is_key_pressed(KeyP) {
		new_pause = !model.paused
		Ok({
			..model,
			paused: new_pause,
			frame_pacing: FramePacing.init(),
		})
	} else if input.devices.is_key_pressed(KeyLeftAlt) or input.devices.is_key_pressed(KeyRightAlt) {
		Ok({ ..model, layout_pick: Input.next_layout(model.layout_pick) })
	} else if model.paused {
		Ok(model)
	} else {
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
	match model.save_manager.get_status() {
		Failed(e) => frame.text_at!({
			position: { x: 10, y: 40 },
			text: "Save failed: ${Str.inspect(e)}; retrying...",
			size: 20,
			color: Color.red,
		})
		_ if model.closing => frame.text_at!({
			position: { x: 10, y: 40 },
			text: "Saving before exit...",
			size: 20,
			color: Color.red,
		})
		_ => {}
	}
	Ok({})
}

apply_save_update : SaveManager.Update, Model -> Model
apply_save_update = |{ manager, mark_saved }, model| {
	match mark_saved {
		None => { ..model, save_manager: manager }
		Some(info) => { ..model, save_manager: manager, machine: Machine.mark_saved(model.machine, info) }
	}
}

apply_save_message : Model, Msg -> Model
apply_save_message = |model, msg| SaveManager.finish(model.save_manager, msg) |> apply_save_update(model)

start_save! : Model, App.Input(Msg) => Try(Model, [InvalidEccLength])
start_save! = |model, input| {
	SaveManager.start!(model.save_manager, model.machine.get_save(), input, |result| result)?
		|> apply_save_update(model)
		|> Ok
}

finish_close! : Model, App.Input(Msg) => Try(Model, [InvalidEccLength, Exit(I64)])
finish_close! = |model, input| {
	save = model.machine.get_save()
	match model.save_manager.get_status() {
		Saving => Ok(model)
		Failed(_) if !SaveManager.is_due(model.save_manager, save, input.time.monotonic_nanos) => Ok(model)
		_ => {
			m = start_save!(model, input)?
			if (m.save_manager.get_status() == Idle) Err(Exit(0)) else Ok(m)
		}
	}
}

advance_due! : Model, Instant, U8 => Try(Model, _)
advance_due! = |model, target_cycles, frames_left| {
	audio = model.audio.flush!() ? PcmSubmissionFailed

	# Do not advance video to avoid vid-sound split
	if audio.has_full_block() or frames_left == 0 or Machine.get_time(model.machine) >= target_cycles {
		return Ok({ ..model, audio })
	}

	zone_run = Trace.begin!("machine.run_until")
	pending =
		Machine.run_until(model.machine, target_cycles.min(model.next_vblank), 50_000000)
	Trace.end!(zone_run)
	result = pending?
	(drained, spans) = Machine.take_pending_pcm(result.machine) # take sound samples out

	appended_audio = AudioOutput.append(audio, spans)
	flushed_audio = AudioOutput.flush!(appended_audio) ? PcmSubmissionFailed

	advanced = { ..model, machine: drained, audio: flushed_audio }
	match result.reason { # Do not go to the nxt branch until vblank reached to avoid rendering error
		ReachedTarget if Machine.get_time(drained) < model.next_vblank => Ok(advanced)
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
				next_vblank: model.next_vblank.advance(Duration.from_u64(228 * 1232)),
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
