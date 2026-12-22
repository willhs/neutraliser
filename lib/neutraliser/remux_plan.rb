module Neutraliser
  # The one rewrite of a file: the ffmpeg command that replaces the primary audio
  # track with its normalised version and stream-copies everything else around it,
  # built from an AudioLayout (which output stream is which), the filter graph, the
  # codec decision and the stamp. Pure computation: nothing here runs ffmpeg.
  #
  # Why one value: the output's audio order, the per-stream -map_metadata that
  # carries language and title across, the dispositions and the stamp's stream index
  # all hang on the same layout. Built apart, they drift (the metadata-loss bugs).
  class RemuxPlan
    # Stream kinds whose tags have to be mapped one by one (audio is mapped by layout).
    COPIED_KINDS = { 'v' => :video, 's' => :subtitle, 't' => :attachment }.freeze

    # Samples of padding these encoders put before the audio. Most containers record it and players skip
    # it; AVI can't, so the sound would land that much later on every pass (23 ms for MP3 at 48 kHz).
    ENCODER_DELAY_SAMPLES = { 'libmp3lame' => 1105, 'aac' => 1024, 'ac3' => 256 }.freeze

    attr_reader :layout, :container, :mdta

    # A stream copy writes an MKV cover back as a one-frame video track, so each one is left out of the
    # mapping and attached again from a file. covers: [[cover (Source#covers), file], ...]; attachments:
    # how many attachment streams come before them.
    def self.cover_args(covers, attachments)
      covers.each_with_index.flat_map do |(cover, file), i|
        tags = cover[:tags].flat_map { |key, value| ["-metadata:s:t:#{attachments + i}", "#{key}=#{value}"] }
        ['-map', "-0:v:#{cover[:video_index]}", '-attach', file, *tags]
      end
    end

    # source: the Source being rewritten. container: what the output really is (see
    # FFmpegWrapper.output_container). mdta: whether an MP4 may take the stamp as mdta keys.
    # covers: MKV cover art extracted to files (see .cover_args). faststart: the source's index is at the front.
    def initialize(source, output_path, container:, mdta:, filter:, codec_decision:, stamp:, keep_original:, covers: [],
                   faststart: false)
      @covers = covers
      @faststart = faststart
      @source = source
      @output_path = output_path
      @container = container
      @mdta = mdta
      @filter = filter
      @codec_decision = codec_decision
      @stamp = stamp
      @layout = AudioLayout.for(source, keep_original: keep_original)
      raise ArgumentError, "#{source.path} has no audio to normalise" unless layout.normalised
    end

    # The stamp goes on the normalised audio stream and on the container. MP4/MOV only
    # keep arbitrary keys at container level, and only with use_metadata_tags; their
    # stream-level copy is silently dropped. mdta: false leaves that flag off, and the
    # muxer then drops the stamp altogether.
    # faststart: keep a web-ready MP4's index at the front. One -movflags only: a second replaces the first.
    def self.stamp_args(stamp, container, output_index, mdta: true, faststart: false)
      args = stamp.to_tags.flat_map do |key, value|
        ["-metadata:s:a:#{output_index}", "#{key}=#{value}", '-metadata', "#{key}=#{value}"]
      end
      flags = [('+use_metadata_tags' if mdta), ('+faststart' if faststart)].compact
      args += ['-movflags', flags.join] if flags.any? && FFmpegWrapper::MP4_FAMILY.include?(container)
      args
    end

    # `-f` for an output whose extension doesn't say its container.
    def self.container_args(container, output_path)
      container == File.extname(output_path).downcase ? [] : ['-f', container.delete_prefix('.')]
    end

    def argv
      [
        # The decode hears the stream as the viewer who turned DRC off does, as the measurement did.
        'ffmpeg', '-hide_banner', '-y', *DolbyStream::DRC_OFF, '-i', @source.path,
        # Video stream - always copy
        '-map', '0:v?', '-c:v', 'copy',
        '-filter_complex', "[0:a:#{layout.normalised.source_index}]#{@filter}#{delay_trim}[norm]",
        *audio_map_args,
        # An explicit stream-scoped -map_metadata turns ffmpeg's automatic per-stream
        # metadata copy off for the whole command, and the filtered primary track has
        # no source stream to copy from anyway. So every output stream, not just the
        # primary, is mapped back to its source stream by hand.
        '-map_chapters', '0', '-map_metadata', '0',
        *audio_metadata_args,
        *disposition_args(layout.normalised),
        *kept_original_args,
        *copied_metadata_args,
        '-map', '0:s?', '-c:s', 'copy',
        # Attachments are mostly the fonts styled subtitles need to render.
        '-map', '0:t?', '-c:t', 'copy',
        *self.class.cover_args(@covers, @source.stream_counts[:attachment]),
        *stamp_args(@stamp),
        *strict_args,
        *self.class.container_args(container, @output_path),
        @output_path
      ]
    end

    # The stamp's tags for this plan's output (a different stamp for a restamp).
    def stamp_args(stamp)
      self.class.stamp_args(stamp, container, layout.normalised.index, mdta: @mdta, faststart: @faststart)
    end

    private

    # Takes the encoder's delay off the front of the filtered audio, keeping its start time, so the
    # padding the encoder adds lands where the trimmed samples were.
    def delay_trim
      samples = ENCODER_DELAY_SAMPLES[@codec_decision[:encoder]]
      return '' unless container == '.avi' && samples

      ",atrim=start_sample=#{samples},asetpts=PTS-#{samples}/SR/TB"
    end

    def audio_map_args
      layout.outputs.flat_map do |output|
        case output.role
        when :normalised then ['-map', '[norm]', *codec_args(output.index)]
        else ['-map', "0:a:#{output.source_index}", "-c:a:#{output.index}", 'copy']
        end
      end
    end

    def codec_args(index)
      args = ["-c:a:#{index}", @codec_decision[:encoder]]
      args += ["-b:a:#{index}", "#{@codec_decision[:bitrate] / 1000}k"] if @codec_decision[:bitrate]
      args += ["-sample_fmt:a:#{index}", @codec_decision[:sample_fmt]] if @codec_decision[:sample_fmt]
      args += ["-dialnorm:a:#{index}", @codec_decision[:dialnorm].to_s] if @codec_decision[:dialnorm]
      args
    end

    # In the MP4 family ffmpeg writes the Dolby Vision configuration box only under `-strict
    # unofficial`; without it the video is copied byte for byte and stops being Dolby Vision.
    # FFmpeg 4.2 calls Opus in MP4 experimental, so that needs the looser -2 (which covers both).
    def strict_args
      return [] unless FFmpegWrapper::MP4_FAMILY.include?(container)

      ['-strict', @codec_decision[:encoder] == 'libopus' ? '-2' : 'unofficial']
    end

    # Every output audio stream but the kept original (which has its own extras below).
    def audio_metadata_args
      layout.outputs.reject { |o| o.role == :kept_original }.flat_map { |o| metadata_map(o) }
    end

    def metadata_map(output)
      ["-map_metadata:s:a:#{output.index}", "0:s:a:#{output.source_index}"]
    end

    def disposition_args(output)
      return [] unless output.dispositions

      ["-disposition:a:#{output.index}", output.dispositions.empty? ? '0' : output.dispositions.join('+')]
    end

    def kept_original_args
      kept = layout.kept_original
      return [] unless kept

      title = AudioLayout.original_title(@source.audio_tracks[kept.source_index])
      args = [*metadata_map(kept), "-metadata:s:a:#{kept.index}", "title=#{title}", *disposition_args(kept)]
      # MP4 has no stream title; players show its handler name instead.
      mp4 = FFmpegWrapper::MP4_FAMILY.include?(File.extname(@output_path).downcase)
      mp4 ? args + ["-metadata:s:a:#{kept.index}", "handler_name=#{title}"] : args
    end

    def copied_metadata_args
      counts = @source.stream_counts
      COPIED_KINDS.flat_map do |letter, kind|
        mapped = (0...counts.fetch(kind)).to_a
        mapped -= @covers.map { |cover, _| cover[:video_index] } if kind == :video
        mapped.each_with_index.flat_map { |source_index, i| ["-map_metadata:s:#{letter}:#{i}", "0:s:#{letter}:#{source_index}"] }
      end
    end
  end
end
