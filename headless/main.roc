app [main!] {
	cli: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	gba: "../gba/main.roc",
	roc: "nightly-2026-11-30-67e986d",
}

import cli.Path
import cli.Stdout
import cli.OsStr
import gba.Machine
import gba.Save

main! : List(OsStr) => Try({}, _)
main! = |args| {
	(bios_arg, rom_arg, budget_arg) = match args {
		[a, b, c] => (a, b, c)
		_ => return Err(ExpectedBiosRomBudgetArgs)
	}

	bios_path = Path.from_os_str(bios_arg)
	rom_path = Path.from_os_str(rom_arg)
	bios = bios_path.read_bytes!()?
	rom = rom_path.read_bytes!()?
	num_of_actions = U32.from_str(OsStr.to_str_try(budget_arg)?)?
	save = Save.detect_save_type(rom) |> Save.init
	m = Machine.init(bios, rom, save)?
	done = Machine.run_with_budget(m, num_of_actions)?

	Stdout.line!("PC: ${Machine.get_pc(done).to_str()}, cycles: ${Machine.get_time(done).to_str()}")?
	Ok({})
}
