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

  # Gap 1. A 7.1 whose side channels carry the loudness, under loudnorm's dynamic mode, is published at
  # -33.1 LUFS for a -20 target (the README's "found by it, not fixed yet"). Only --verify-level stops it,
  # and that is off by default. A realistic 7.1 (sides quieter than the fronts) lands on target.
  it 'levels a sides-heavy 7.1 under --allow-dynamic to within 2 LU of target' do
    pending 'research 0011 gap 1: 7.1 under loudnorm dynamic mode lands 13 LU under target'
    path = copy_sides71
    out, status = run_cli('--allow-dynamic', path)

    expect(status).to eq(0), out
    expect(LraFixture.measure(path)[:i]).to be_within(2.0).of(-20.0)
  end

  # Gap 2. A level_mismatch leaves no record, so every later run measures and encodes the same unchanged
  # file again and fails it again (exit 1 every sweep), and `report` cannot show it. The mismatch is
  # deterministic: same file, same version, same plan, same landing. Made here as the existing spec makes
  # one: the pre-26e0733 six-channel read put back.
  it 'does not re-encode an unchanged file that failed the level check on the previous run' do
    pending 'research 0011 gap 2: level_mismatch is not remembered, so it is re-encoded every run'
    allow_any_instance_of(Neutraliser::Measurement).to(receive(:with_all_channels).and_wrap_original { |original, **| original.receiver })
    path = copy_sides71
    first, = run_cli('--verify-level', path)
    expect(first).to match(/Failed by reason: level_mismatch=1/)

    second, = run_cli('--verify-level', path)
    expect(second).not_to match(/Normalization: /)
  end
end
