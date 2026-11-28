# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'json'
require 'fileutils'
require_relative 'support/lra_fixture'

# --lossy71 for real (research 0008): FLAC 7.1 in an MP4, which has no FLAC in the codec table, so the
# lossy route is the only way to level it. The source is FLAC because ffmpeg cannot build E-AC-3 7.1.
# -strict -2 on the fixture: FFmpeg 4.2 calls FLAC (and Opus) in MP4 experimental.
RSpec.describe '--lossy71 on a real 7.1 MP4', :real_ffmpeg do
  before(:all) do
    @skip_real = !system('which ffmpeg ffprobe > /dev/null 2>&1')
    next if @skip_real

    @fixtures = Dir.mktmpdir
    @flac71 = File.join(@fixtures, 'flac71.mp4')
    channels = (0...8).map { |c| "c#{c}=c0" }.join('|')
    LraFixture.run!('ffmpeg', '-hide_banner', '-loglevel', 'error', '-y',
                    '-f', 'lavfi', '-i', 'color=c=blue:size=64x64:duration=8:rate=10',
                    '-f', 'lavfi', '-i', 'anoisesrc=color=pink:duration=8:sample_rate=48000:amplitude=0.05:seed=1',
                    '-filter_complex', "[1:a]aformat=channel_layouts=mono,pan=7.1|#{channels}[a]",
                    '-map', '0:v', '-map', '[a]', '-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'flac',
                    '-strict', '-2', @flac71)
  end
  after(:all) { FileUtils.remove_entry(@fixtures) if @fixtures }

  before { skip 'ffmpeg/ffprobe not available on PATH' if @skip_real }

  def audio_stream(path)
    out, = Open3.capture2('ffprobe', '-v', 'error', '-select_streams', 'a:0',
                          '-show_entries', 'stream=codec_name,channels,channel_layout', '-of', 'json', path)
    JSON.parse(out).fetch('streams').first
  end

  { 'aac' => 'aac', 'opus' => 'opus' }.each do |choice, codec|
    it "levels it as #{codec} 7.1 under --lossy71 #{choice}, and stamps it" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, 'film.mp4')
        FileUtils.cp(@flac71, path)

        Neutraliser::Processor.new(replace: true, profile: 'livingroom', allow_codec_change: true, lossy71: choice)
                              .process(path)

        expect(audio_stream(path)).to include('codec_name' => codec, 'channels' => 8, 'channel_layout' => '7.1')
        expect(Neutraliser::Source.new(path).stamp)
          .to have_attributes(profile: 'livingroom', mode: 'linear', source_codec: 'flac')
        expect(LraFixture.measure(path)[:i]).to be_within(0.7).of(Neutraliser::Profiles.find('livingroom')[:lufs])
      end
    end
  end
end
