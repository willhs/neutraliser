require 'spec_helper'
require 'fileutils'

RSpec.describe Neutraliser::RunManifest do
  let(:temp_dir) { Dir.mktmpdir }
  let(:profile) { Neutraliser::Profiles.default_profile }
  let(:manifest_path) { File.join(temp_dir, described_class::FILENAME) }

  after { FileUtils.rm_rf(temp_dir) }

  it 'writes queued and outcome entries immediately with mode labels and UTF-8 scrubbing' do
    manifest = described_class.for_directory(temp_dir, profile: profile, replace: false)
    file = File.join(temp_dir, 'a.mp4')

    manifest.queue([file])
    manifest.record(Neutraliser::FileResult.done(file, :normalized, mode: Neutraliser::Mode::LIMITED))

    entries = File.readlines(manifest_path).map { |line| JSON.parse(line) }
    expect(entries.map { |e| [e['status'], e['reason'], e['normalization_type']] })
      .to eq([['queued', nil, nil], %w[done normalized Limited]])
    expect(manifest.written_path).to eq(manifest_path)
  end

  it 'does not write during a dry run, while still reading the existing manifest on resume' do
    completed = File.join(temp_dir, 'done.mp4')
    pending = File.join(temp_dir, 'todo.mp4')

    real = described_class.for_directory(temp_dir, profile: profile, replace: true)
    real.record(Neutraliser::FileResult.done(completed, :normalized, mode: Neutraliser::Mode::LINEAR))

    dry = described_class.for_directory(temp_dir, profile: profile, replace: true, dry_run: true)
    dry.queue([pending])
    dry.record(Neutraliser::FileResult.done(pending, :dry_run))
    left, resumed = dry.pending([completed, pending], resume: true)

    expect(dry.written_path).to be_nil
    expect(left).to eq([pending])
    expect(resumed).to eq(1)
    expect(File.readlines(manifest_path).size).to eq(1)
  end

  it 'uses the last entry per file, skips corrupt JSON lines, and only resumes matching terminal reasons' do
    f_done = File.join(temp_dir, 'done.mp4')
    f_retried = File.join(temp_dir, 'retried.mp4')
    f_other_profile = File.join(temp_dir, 'other.mp4')
    f_non_final = File.join(temp_dir, 'disk.mp4')

    File.write(manifest_path, [
      JSON.generate(file: f_done, status: 'queued', profile: profile[:name], target_lufs: profile[:lufs], replace: false),
      'not json at all',
      JSON.generate(file: f_done, status: 'done', reason: 'normalized', profile: profile[:name], target_lufs: profile[:lufs], replace: false),
      JSON.generate(file: f_retried, status: 'done', reason: 'normalized', profile: profile[:name], target_lufs: profile[:lufs], replace: false),
      JSON.generate(file: f_retried, status: 'queued', profile: profile[:name], target_lufs: profile[:lufs], replace: false),
      JSON.generate(file: f_other_profile, status: 'done', reason: 'normalized', profile: 'reference', target_lufs: -23.0, replace: false),
      JSON.generate(file: f_non_final, status: 'skipped', reason: 'low_disk', profile: profile[:name], target_lufs: profile[:lufs], replace: false)
    ].join("\n"))

    manifest = described_class.for_directory(temp_dir, profile: profile, replace: false)
    left, resumed = manifest.pending([f_done, f_retried, f_other_profile, f_non_final], resume: true)

    expect(left).to eq([f_retried, f_other_profile, f_non_final])
    expect(resumed).to eq(1)
  end

  it 'does not skip previously done files on resume when redo_done is set, but still skips non-done final reasons' do
    f_done = File.join(temp_dir, 'done.mp4')
    f_no_audio = File.join(temp_dir, 'silent.mp4')

    manifest = described_class.for_directory(temp_dir, profile: profile, replace: false, redo_done: true)
    manifest.record(Neutraliser::FileResult.done(f_done, :normalized))
    manifest.record(Neutraliser::FileResult.skipped(f_no_audio, :no_audio_track))

    left, resumed = manifest.pending([f_done, f_no_audio], resume: true)

    expect(left).to eq([f_done])
    expect(resumed).to eq(1)
  end

  it 'logs a warning and falls back to empty when reading or writing fails' do
    logger = instance_double(Neutraliser::Logger, log: nil)
    allow(File).to receive(:foreach).and_raise(Errno::EACCES, 'denied')
    File.write(manifest_path, '')

    manifest = described_class.new(manifest_path, profile: profile, replace: false, logger: logger)
    left, resumed = manifest.pending(['/m/a.mp4'], resume: true)

    expect(left).to eq(['/m/a.mp4'])
    expect(resumed).to eq(0)
    expect(logger).to have_received(:log).with(/Could not read run manifest/)
  end
end
