import rr.Keys
import rr.Devices

Input :: [].{
	next_layout : U64 -> U64
	next_layout = |i| i.plus_wrap(1).mod_by(default_key_layouts.len())

	pressed : U64, Devices.Snapshot -> Try(U16, [OutOfBounds])
	pressed = |layout_pick, devices| {
		raw_mask =
			default_key_layouts.get(layout_pick)?.bindings.fold(
				0.U16,
				|acc, binding|
					if (devices.is_key_down(binding.host)) acc.bitwise_or(binding.mask) else acc,
			)

		# Allowing bidirectional pressing can cause stack issues
		Ok(raw_mask |> cancel_pressing(0x30) |> cancel_pressing(0xC0))
	}
}

Binding : { host : Keys.Key, mask : U16 }

KeyLayout : { name : Str, bindings : List(Binding) }

# Keys must follow GBA KEYINPUT bit order (0-9):
# A, B, Select, Start, Right, Left, Up, Down, R, L
wasd : List(Keys.Key)
wasd = [KeyK, KeyJ, KeyBackspace, KeyEnter, KeyD, KeyA, KeyW, KeyS, KeySemicolon, KeyL]

arrows : List(Keys.Key)
arrows = [KeyX, KeyZ, KeyBackspace, KeyEnter, KeyRight, KeyLeft, KeyUp, KeyDown, KeyS, KeyA]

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

make_bindings : List(Keys.Key) -> List(Binding)
make_bindings = |keys| List.map_with_index(
	keys,
	|host, i| {
		{ host, mask: (1.U16).shl_wrap(i.to_u8_wrap()) }
	},
)

cancel_pressing : U16, U16 -> U16
cancel_pressing = |p, mask| if (p.bitwise_and(mask) == mask) p.bitwise_xor(mask) else p
