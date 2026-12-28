import rr.Files
import rr.App
import rr.Task

import gba.Save

import SaveFormat

Status : [Idle, Saving, Failed(Files.WriteError)]

SaveManager :: {
	dir : Files.Dir,
	status : Status,
	last_attempt_ns : U64,
}.{
	WriteResult : Try(Save.SavedInfo, Files.WriteError)

	Update : { manager : SaveManager, mark_saved : [None, Some(Save.SavedInfo)] }

	get_status : SaveManager -> Status
	get_status = |m| m.status

	init! : Files.Dir, Save.Kind => Try({ manager : SaveManager, save : Save }, _)
	init! = |dir, kind| {
		match dir.read_bytes!("game.sav") {
			Err(NotFound) => Ok({ save: Save.init(kind), manager: init(dir) })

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
				Ok({ save: Save.from_save(kind, bytes)?, manager: init(dir) })
			}
		}
	}

	start! : SaveManager, Save, App.Input(msg), (WriteResult -> msg) => Try(Update, [InvalidEccLength])
	start! = |manager, save, input, to_msg| {
		if (manager.status == Saving) return Ok({ manager, mark_saved: None })
		bytes = match save.bytes_for_save() {
			None => return Ok({ manager, mark_saved: None })
			Some(payload) => payload
		}
		saved = save.get_saved()
		new_ecc = Save.gen_ecc_of_save(bytes)
		now = input.time.monotonic_nanos
		match (manager.status, saved) {
			(Idle, Some(info)) if info.ecc == new_ecc => {
				return Ok({
					manager,
					mark_saved: Some({ ..info, time: now }),
				})
			}
			_ => {}
		}
		cxt = {
			save: bytes,
			pending_meta: SaveFormat.encode_save_meta(new_ecc, Pending, bytes.len())?,
			complete_meta: SaveFormat.encode_save_meta(new_ecc, Complete, bytes.len())?,
		}
		dir = manager.dir
		Task.spawn_with!(
			input,
			|| write_save!(dir, cxt)
				.map_ok(|_| { time: now, ecc: new_ecc }),
			to_msg,
		)
		Ok({
			manager: { ..manager, status: Saving, last_attempt_ns: now },
			mark_saved: None,
		})
	}

	finish : SaveManager, WriteResult -> Update
	finish = |manager, wr| {
		match wr {
			Ok(info) => { manager: { ..manager, status: Idle }, mark_saved: Some(info) }
			Err(e) => { mark_saved: None, manager: { ..manager, status: Failed(e) } }
		}
	}

	is_due : SaveManager, Save, U64 -> Bool
	is_due = |manager, save, time| {
		match manager.status {
			Saving => False
			Failed(_) => time - manager.last_attempt_ns >= 1_000_000_000
			Idle => match save.get_saved() {
				None => True
				Some(info) => time - info.time >= 1_000_000_000
			}
		}
	}
}

init : Files.Dir -> SaveManager
init = |dir| {
	{
		dir,
		status: Idle,
		last_attempt_ns: 0,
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
