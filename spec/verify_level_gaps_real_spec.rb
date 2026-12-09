require 'spec_helper'
require 'fileutils'
require 'stringio'
require_relative 'support/ladder_fixture'

# Gaps found by the review of the 8-9 Dec landings (docs/research/0011-review-8-9-dec-landings). Each
# example states the behaviour we want and is marked pending, so it is expected to fail today; when a
# fix makes one pass, RSpec reports it as fixed and the `pending` line comes out.
RSpec.describe 'process --verify-level: known gaps (research 0011)', :real_ffmpeg do
  before(:all) do
    @skip_real = !system('which ffmpeg ffprobe > /dev/null 2>&1')
    next if @skip_real

    @fixtures = Dir.mktmpdir
    @sides71 = LadderFixture.build(:sides71, File.join(@fixtures, 'sides71.mkv'))
  end
  after(:all) { FileUtils.remove_entry(@fixtures) if @fixtures }

  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  before { skip 'ffmpeg/ffprobe not available on PATH' if @skip_real }

  def copy_sides71 = File.join(@dir, 'sides71.mkv').tap { |path| FileUtils.cp(@sides71, path) }

  # [output, exit status]
  def run_cli(*args)
    out = StringIO.new
    real = [$stdout, $stderr]
    $stdout = $stderr = out
    status = 0
    begin
      Neutraliser::CLI.start(['process', '--replace', '--no-cache', *args])
    rescue SystemExit => e
      status = e.status
    end
    [out.string, status]
  ensure
    $stdout, $stderr = real
  end

  # Gap 1 (fixed). A 7.1 whose side channels carry the loudness, under loudnorm's dynamic mode, was
  # published at -33.1 LUFS for a -20 target: loudnorm's dynamic loop was given ebur128's all-channel gate,
  # heard its six channels under it the whole way and never started. It is now given its own six-channel
  # figures (Measurement#heard) and lands at -18.3.
  it 'levels a sides-heavy 7.1 under --allow-dynamic to within 2 LU of target' do
    path = copy_sides71
    out, status = run_cli('--allow-dynamic', path)

    expect(status).to eq(0), out
    expect(LraFixture.measure(path)[:i]).to be_within(2.0).of(-20.0)
  end

  # Gap 1, what is left. The night profile on the same clip lands at -13.5 for -16 (-28.3 before the fix).
  # The 2.5 LU over is loudnorm's own first-pass target_offset, carried into the second pass: its first
  # pass lifted the quiet fronts 13 dB into the true-peak limiter (the loud sides' peaks with them) and lost
  # 2.5 LU there, but the second pass, its gain net of the side channels' share, hardly touches the
  # limiter. Dropping that offset for 7.1 lands this clip on target but leaves a film-shaped 7.1 1.2 LU
  # under (0.6 or less with it), so it is kept (research 0011, gap 1 "Fixed").
  it 'levels a sides-heavy 7.1 under the night profile to within 2 LU of target' do
    pending 'research 0011 gap 1, residual: the first-pass offset is limiter loss the second pass does not have (+2.5 LU)'
    path = copy_sides71
    out, status = run_cli('--profile', 'night', path)

    expect(status).to eq(0), out
    expect(LraFixture.measure(path)[:i]).to be_within(2.0).of(-16.0)
  end

  # Gap 2 (fixed). A level_mismatch left no record, so every later run measured and encoded the same
  # unchanged file again and failed it again (exit 1 every sweep), and `report` could not show it. The
  # mismatch is deterministic: same file, same version, same settings, same landing. The sidecar now keeps
  # it and the next such run leaves the file alone. Made here as the existing spec makes one: the
  # pre-26e0733 six-channel read put back.
  it 'does not re-encode an unchanged file that failed the level check on the previous run' do
    allow_any_instance_of(Neutraliser::Measurement).to(receive(:with_all_channels).and_wrap_original { |original, **| original.receiver })
    path = copy_sides71
    first, = run_cli('--verify-level', path)
    expect(first).to match(/Failed by reason: level_mismatch=1/)

    second, status = run_cli('--verify-level', path)
    expect(second).not_to match(/Normalization: /)
    expect(second).to match(/Left alone by reason: level_mismatch=1/)
    expect(status).to eq(0)

    expect { Neutraliser::CLI.start(['report', @dir]) }
      .to output(/left alone: level_mismatch=1.*Failed the level check, not published: 1/m).to_stdout
  end
end
