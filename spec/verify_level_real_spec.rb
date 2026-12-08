require 'spec_helper'
require 'fileutils'
require 'digest'
require 'stringio'
require_relative 'support/ladder_fixture'

# `process --verify-level` run for real: the output is read back with ebur128 before it replaces the
# original, and a file that landed more than 2 LU from the plan fails as level_mismatch.
#
# Pass: one clip per mode (linear, limited, compressed, dynamic two-pass and --fast, and a 7.1), each
# published, its landing kept in the sidecar, and `report` placing it without --measure.
# Fail: two of the four levelling bugs since 1 November, put back for the length of one example, each
# caught before the original is touched. The other two are not the check's to catch: Dolby DRC baked in on
# decode (68fb93a) moved dynamics, not the landing, and an uncapped dialogue aim (the plan itself was wrong).
RSpec.describe 'process --verify-level on real files', :real_ffmpeg do
  before(:all) do
    @skip_real = !system('which ffmpeg ffprobe > /dev/null 2>&1')
    next if @skip_real

    @fixtures = Dir.mktmpdir
    @source = %i[narrow wide sides71].to_h { |kind| [kind, LadderFixture.build(kind, File.join(@fixtures, "#{kind}.mkv"))] }
    @source[:clicks] = build_rare_clicks(File.join(@fixtures, 'clicks.mkv'))
    @source[:pcm71] = build_pcm71(File.join(@fixtures, 'pcm71.mkv'))
  end
  after(:all) { FileUtils.remove_entry(@fixtures) if @fixtures }

  # Stereo noise near -26 LUFS with a 3 ms click at 0.9 every 6 s: the clicks cap the gain, so a 6 dB limiter
  # is what lets it reach target, and they are too rare to carry the loudness (LadderFixture's peaky clip,
  # a click every half second, loses 3.8 LU to the limiter and fails the check: see the README).
  def build_rare_clicks(path)
    channel = ->(seed) { "0.05*(2*random(#{seed})-1)+0.9*lt(mod(t\\,6)\\,0.003)*sin(2*PI*1000*t)" }
    LraFixture.run!('ffmpeg', '-hide_banner', '-loglevel', 'error', '-y',
                    '-f', 'lavfi', '-i', 'color=c=blue:size=64x64:duration=12:rate=10',
                    '-f', 'lavfi', '-i', "aevalsrc=#{channel.call(0)}|#{channel.call(1)}:d=12:s=48000",
                    '-map', '0:v', '-map', '1:a', '-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'aac', '-b:a', '128k', path)
    path
  end

  # The same pink noise on all eight channels of a PCM 7.1 track (as spec/seven_one_real_spec.rb).
  def build_pcm71(path)
    LraFixture.run!('ffmpeg', '-hide_banner', '-loglevel', 'error', '-y',
                    '-f', 'lavfi', '-i', 'color=c=blue:size=64x64:duration=8:rate=10',
                    '-f', 'lavfi', '-i', 'anoisesrc=color=pink:duration=8:sample_rate=48000:amplitude=0.1:seed=1',
                    '-filter_complex', "[1:a]aformat=channel_layouts=mono,pan=7.1|#{(0...8).map { |c| "c#{c}=c0" }.join('|')}[a]",
                    '-map', '0:v', '-map', '[a]', '-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'pcm_s24le', path)
    path
  end

  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  before { skip 'ffmpeg/ffprobe not available on PATH' if @skip_real }

  def copy(kind) = FileUtils.cp(@source.fetch(kind), File.join(@dir, "#{kind}.mkv")).then { File.join(@dir, "#{kind}.mkv") }

  # [output, exit status]
  def run_cli(*args)
    out = StringIO.new
    real = [$stdout, $stderr]
    $stdout = $stderr = out
    status = 0
    begin
      Neutraliser::CLI.start(['process', '--replace', '--verify-level', '--no-cache', *args])
    rescue SystemExit => e
      status = e.status
    end
    [out.string, status]
  ensure
    $stdout, $stderr = real
  end

  def landed(path) = Neutraliser::SkipDecider.new(@dir, fast_verification: false).landed_record(path)

  describe 'a file that lands where the plan said is published, and its landing kept' do
    {
      'linear (constant gain)' => [:narrow, [], 'linear'],
      'limited (--limit-db 6)' => [:clicks, ['--limit-db', '6'], 'limited'],
      'compressed (--lra-target 8)' => [:wide, ['--lra-target', '8'], 'compressed'],
      'dynamic (--allow-dynamic)' => [:wide, ['--allow-dynamic'], 'dynamic'],
      'dynamic (--fast)' => [:narrow, ['--fast', '--allow-dynamic'], 'dynamic'],
      '7.1 (linear, side channels metered)' => [:sides71, [], 'linear']
    }.each do |label, (kind, flags, mode)|
      it label do
        skip '--limit-db needs ffmpeg 5.1+' if flags.include?('--limit-db') && !Neutraliser::FFmpegWrapper.wide_filter_options?
        path = copy(kind)
        out, status = run_cli(*flags, path)

        expect(status).to eq(0), out
        expect(out).to match(/Level check: landed/)
        expect(Neutraliser::Source.new(path).stamp.mode).to eq(mode)
        check = landed(path)
        expect(check).to be_ok
        expect(check.integrated).to be_within(0.2).of(LraFixture.measure(path)[:i]) # the reading is of what was published
        # report places the file from the sidecar, without reading it (--measure)
        expect(Neutraliser::Report.new(path).rate.to_h).to include(judged: 1, measured: 1, not_judged: 0)
      end
    end
  end

  describe 'a past levelling bug, put back, is caught before the original is touched' do
    def expect_level_mismatch(path, flags, over:)
      before = Digest::SHA256.file(path).hexdigest
      out, status = run_cli(*flags, path)

      expect(status).to eq(1), out
      expect(out).to match(/Failed by reason: level_mismatch=1/)
      off_by = out[/landed -?[\d.]+ LUFS, ([+-][\d.]+) LU from the plan/, 1].to_f
      expect(off_by).to be_within(1.5).of(over)
      expect(Digest::SHA256.file(path).hexdigest).to eq(before)
      expect(Dir.children(@dir) - [File.basename(path), Neutraliser::SkipDecider::FILENAME]).to be_empty # no temp left
      expect(landed(path)).to be_nil
    end

    # f90d557: the 7.1 read set loudnorm's offset= to the whole gain to target, and dynamic mode adds the
    # offset as extra gain, so the gain went in twice: 14 dB over on the review's clip, 7 on this louder one.
    it '7.1 under loudnorm dynamic mode with the pre-f90d557 offset (gain applied twice)' do
      allow_any_instance_of(Neutraliser::Measurement).to receive(:with_all_channels).and_wrap_original do |original, **figures|
        fixed = original.call(**figures)
        Neutraliser::Measurement.new(input_i: fixed.input_i, input_tp: fixed.input_tp, input_lra: fixed.input_lra,
                                     input_thresh: fixed.input_thresh, target_offset: -20.0 - fixed.input_i)
      end

      expect_level_mismatch(copy(:pcm71), ['--allow-dynamic'], over: 7.0)
    end

    # 26e0733: loudnorm counts six channels, so before the side channels were metered a 7.1 file was read
    # low by their share. On a mix whose loudness is in the sides that is 15 LU: the gain planned to land
    # at -25.4 (peak-capped) put the file at -10.6.
    it '7.1 metered on six channels (pre-26e0733), sides carrying the loudness' do
      allow_any_instance_of(Neutraliser::Measurement).to(receive(:with_all_channels).and_wrap_original { |original, **| original.receiver })

      expect_level_mismatch(copy(:sides71), [], over: 14.8)
    end
  end
end
