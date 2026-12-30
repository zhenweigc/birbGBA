Cycles :: [].{
	# types.md; Nominal Types
	# So, I am tired of trying to eyeballing out if this U64 is GBA absolute CPU cycle(should be monotone inc only);
	# or it's a duration, or it's idxing U64 for lists.
	# Let's just do some OOP-like thing here so LSP can save me from eyeballing later on
	EventTime : [None, At(Instant)]

	RunTarget : [None, At(Instant)]

	Instant :: U64.{
		zero : Instant
		zero = Instant.(0)

		highest : Instant
		highest = Instant.(U64.highest)

		prev : Instant -> Instant
		prev = |Instant.(x)| Instant.(x - 1)

		next : Instant -> Instant
		next = |Instant.(x)| Instant.(x + 1)

		is_eq : _

		is_lt : Instant, Instant -> Bool
		is_lt = |Instant.(x), Instant.(y)| x < y

		is_lte : Instant, Instant -> Bool
		is_lte = |Instant.(x), Instant.(y)| x <= y

		is_gt : Instant, Instant -> Bool
		is_gt = |Instant.(x), Instant.(y)| x > y

		is_gte : Instant, Instant -> Bool
		is_gte = |Instant.(x), Instant.(y)| x >= y

		min : Instant, Instant -> Instant
		min = |Instant.(x), Instant.(y)| Instant.(x.min(y))

		max : Instant, Instant -> Instant
		max = |Instant.(x), Instant.(y)| Instant.(x.max(y))

		advance : Instant, Duration -> Instant
		advance = |Instant.(x), Duration.(y)| Instant.(x + y)

		retreat : Instant, Duration -> Instant
		retreat = |Instant.(x), Duration.(y)| Instant.(x - y)

		since : Instant, Instant -> Duration
		since = |Instant.(x), Instant.(y)| Duration.(x - y)

		div_trunc_by : Instant, Duration -> U64
		div_trunc_by = |Instant.(x), Duration.(y)| x // y

		mod_by : Instant, Duration -> Duration
		mod_by = |Instant.(x), Duration.(y)| Duration.(x.mod_by(y))

		from_u64 : U64 -> Instant
		from_u64 = |x| Instant.(x)

		to_u64 : Instant -> U64
		to_u64 = |Instant.(x)| x

		to_str : Instant -> Str
		to_str = |Instant.(x)| x.to_str()
	}

	Duration :: U64.{
		zero : Duration
		zero = Duration.(0)

		one : Duration
		one = Duration.(1)

		is_eq : _

		is_lt : Duration, Duration -> Bool
		is_lt = |Duration.(x), Duration.(y)| x < y

		is_lte : Duration, Duration -> Bool
		is_lte = |Duration.(x), Duration.(y)| x <= y

		is_gt : Duration, Duration -> Bool
		is_gt = |Duration.(x), Duration.(y)| x > y

		is_gte : Duration, Duration -> Bool
		is_gte = |Duration.(x), Duration.(y)| x >= y

		min : Duration, Duration -> Duration
		min = |Duration.(x), Duration.(y)| Duration.(x.min(y))

		mod_by : Duration, Duration -> Duration
		mod_by = |Duration.(x), Duration.(y)| Duration.(x.mod_by(y))

		plus : Duration, Duration -> Duration
		plus = |Duration.(x), Duration.(y)| Duration.(x + y)

		minus : Duration, Duration -> Duration
		minus = |Duration.(x), Duration.(y)| Duration.(x - y)

		div_trunc_by : Duration, Duration -> U64
		div_trunc_by = |Duration.(x), Duration.(y)| x // y

		times : Duration, U64 -> Duration
		times = |Duration.(x), y| Duration.(x * y)

		from_u8 : U8 -> Duration
		from_u8 = |x| Duration.(x.to_u64())

		from_u32 : U32 -> Duration
		from_u32 = |x| Duration.(x.to_u64())

		from_u64 : U64 -> Duration
		from_u64 = |x| Duration.(x)

		to_u8_wrap : Duration -> U8
		to_u8_wrap = |Duration.(x)| x.to_u8_wrap()

		to_u64 : Duration -> U64
		to_u64 = |Duration.(x)| x

		to_u128 : Duration -> U128
		to_u128 = |Duration.(x)| x.to_u128()

		to_f64 : Duration -> F64
		to_f64 = |Duration.(x)| x.to_f64()

		to_str : Duration -> Str
		to_str = |Duration.(x)| x.to_str()
	}
}
