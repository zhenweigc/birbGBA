import rr.Files
import rr.App
import rr.Task

import gba.Save

import SaveFormat

Status : [Idle, Saving, Failed(Files.WriteError)]

SavedInfo : { time : U64, ecc : List(U8) }

SaveManager :: {
	dir : Files.Dir,
	status : Status,
	last_attempt_ns : U64,
	saved : [None, Some(SavedInfo)],
}.{
	WriteResult : Try(SavedInfo, Files.WriteError)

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
						SaveFormat.repair_save(kind, save, ecc)?
					}
				}
				Ok({ save: Save.from_save(kind, bytes)?, manager: init(dir) })
			}
		}
	}

	start! : SaveManager, Save, App.Input(msg), (WriteResult -> msg) => Try(SaveManager, [InvalidEccLength])
	start! = |manager, save, input, to_msg| {
		if (manager.status == Saving) return Ok(manager)
		bytes = match save.bytes_for_save() {
			None => return Ok(manager)
			Some(payload) => payload
		}
		new_ecc = SaveFormat.gen_ecc_of_save(bytes)
		now = input.time.monotonic_nanos
		match (manager.status, manager.saved) {
			(Idle, Some(info)) if info.ecc == new_ecc => {
				return Ok({
					..manager,
					saved: Some({ ..info, time: now }),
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
		Ok({ ..manager, status: Saving, last_attempt_ns: now })
	}

	finish : SaveManager, WriteResult -> SaveManager
	finish = |manager, wr| {
		match wr {
			Ok(info) => { ..manager, status: Idle, saved: Some(info) }
			Err(e) => { ..manager, status: Failed(e) }
		}
	}

	is_due : SaveManager, U64 -> Bool
	is_due = |manager, time| {
		match manager.status {
			Saving => False
			Failed(_) => time - manager.last_attempt_ns >= 1_000_000_000
			Idle => match manager.saved {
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
		saved: None,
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
