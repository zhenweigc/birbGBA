import rr.Audio

import gba.SoundTypes

block_samples : U64
block_samples = Audio.PcmStream.block_frames.times_wrap(2)

AudioOutput :: {
	remainder : U64,
	pending : List(I16),
	stream : Audio.PcmStream,
}.{
	init! : () => Try(AudioOutput, Audio.PcmOpenError)
	init! = || {
		Ok({
			remainder: 0,
			pending: [],
			stream: Audio.open_pcm_stream!({})?,
		})
	}

	append : AudioOutput, List(SoundTypes.PcmSpan) -> AudioOutput
	append = |audio, spans| {
		nxt = spans.fold(
			{ remainder: audio.remainder, pending: audio.pending },
			|acc, span| {
				{ host_frames, remainder } = count_host_frames(span, acc.remainder)
				{
					remainder,
					pending: append_frames(acc.pending, span.sample, host_frames),
				}
			},
		)
		{ ..audio, remainder: nxt.remainder, pending: nxt.pending }
	}

	flush! : AudioOutput => Try(AudioOutput, Audio.PcmSubmitError)
	flush! = |audio| {
		if (!audio.has_full_block()) return Ok(audio)
		out = audio.pending.take_first(block_samples)
		match audio.stream.submit!(out) {
			Ok({}) => flush!({ ..audio, pending: audio.pending.drop_first(block_samples) })
			Err(QueueFull) => Ok(audio)
			Err(e) => Err(e)
		}
	}

	# A full 1024 block after flush! -> Queue full
	has_full_block : AudioOutput -> Bool
	has_full_block = |audio| audio.pending.len() >= block_samples

}

count_host_frames : SoundTypes.PcmSpan, U64 -> { host_frames : U64, remainder : U64 }
count_host_frames = |span, remainder| {
	covered_cycles = span.frames.to_u128() |> span.period_cycles.to_u128().times_wrap()
	total = remainder.to_u128().plus_wrap(covered_cycles.times_wrap(Audio.PcmStream.sample_rate.to_u128()))
	host_frames = (total // 16_777_216).to_u64_wrap()
	{ host_frames, remainder: total.mod_by(16_777_216).to_u64_wrap() }
}

append_frames : List(I16), SoundTypes.StereoSample, U64 -> List(I16)
append_frames = |samples, cur_stereo_sample, host_frames| {
	if (host_frames == 0) return samples
	List.repeat({}, host_frames)
		|> List.fold(samples, |acc, _| acc.append(cur_stereo_sample.left).append(cur_stereo_sample.right))
}
