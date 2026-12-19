require 'spec_helper'

RSpec.describe Neutraliser::RunSummary do
  describe '.build' do
    it 'tallies modes, failure reasons, not-writable directories, and files left alone for a flag' do
      results = [
        Neutraliser::FileResult.done('/m/a.mkv', :normalized, mode: Neutraliser::Mode::LINEAR),
        Neutraliser::FileResult.done('/m/b.mkv', :normalized, mode: Neutraliser::Mode::LIMITED),
        Neutraliser::FileResult.done('/m/c.mkv', :normalized, mode: Neutraliser::Mode::COMPRESSED),
        Neutraliser::FileResult.done('/m/d.mkv', :normalized, mode: Neutraliser::Mode::DYNAMIC),
        Neutraliser::FileResult.skipped('/m/e.mkv', :already_processed),
        Neutraliser::FileResult.skipped('/m/f.mkv', :codec_change),
        Neutraliser::FileResult.skipped('/m/g.mkv', :peak_limited),
        Neutraliser::FileResult.failed('/m/sub1/h.mkv', :not_writable),
        Neutraliser::FileResult.failed('/m/sub1/i.mkv', :not_writable),
        Neutraliser::FileResult.failed('/m/sub2/j.mkv', :timeout)
      ]

      summary = described_class.build(found: 10, queued: 10, resumed: 0, manifest_path: '/m/.neutraliser-run-manifest.jsonl',
                                      results: results, aborted: true)

      expect(summary).to include(
        found: 10, queued: 10, resumed: 0, done: 4, skipped: 3, failed: 3,
        linear: 1, dynamic: 1, limited: 1, compressed: 1, aborted: true,
        failed_by_reason: { not_writable: 2, timeout: 1 },
        left_by_reason: { codec_change: 1, peak_limited: 1 },
        not_writable_dirs: ['/m/sub1'],
        manifest_path: '/m/.neutraliser-run-manifest.jsonl'
      )
      expect(summary[:left_for_a_flag].map(&:file)).to eq(['/m/f.mkv'])
    end
  end

  describe '.log' do
    it 'logs the run summary, failure folders, and files left for a flag' do
      results = [
        Neutraliser::FileResult.done('/m/a.mkv', :normalized, mode: Neutraliser::Mode::COMPRESSED),
        Neutraliser::FileResult.skipped('/m/b.mkv', :level_mismatch),
        Neutraliser::FileResult.failed('/m/locked/c.mkv', :not_writable)
      ]
      summary = described_class.build(found: 3, queued: 3, resumed: 0, manifest_path: nil, results: results)
      lines = []
      logger = instance_double(Neutraliser::Logger)
      allow(logger).to receive(:log) { |line| lines << line }

      described_class.log(summary, logger: logger)

      expect(lines).to eq([
                            'Run summary: queued=3, done=1, skipped=1, failed=1, resumed=0, linear=0, dynamic=0, limited=0, compressed=1',
                            'Failed by reason: not_writable=1',
                            'Not writable — fix permissions on 1 folder(s):',
                            '  /m/locked',
                            'Left alone by reason: level_mismatch=1',
                            'Left alone until a flag allows it (1):',
                            '  level_mismatch: /m/b.mkv'
                          ])
    end

    it 'omits compressed= when no file was compressed' do
      summary = described_class.build(found: 1, queued: 1, resumed: 0, manifest_path: nil,
                                      results: [Neutraliser::FileResult.done('/m/a.mkv', :normalized, mode: Neutraliser::Mode::LINEAR)])
      lines = []
      logger = instance_double(Neutraliser::Logger)
      allow(logger).to receive(:log) { |line| lines << line }

      described_class.log(summary, logger: logger)

      expect(lines).to eq(['Run summary: queued=1, done=1, skipped=0, failed=0, resumed=0, linear=1, dynamic=0, limited=0'])
    end
  end

  describe '.cli_lines' do
    it 'formats the CLI lines including compressed, reason tallies, and manifest when present' do
      summary = {
        found: 4, queued: 3, resumed: 1, done: 1, skipped: 1, failed: 1,
        linear: 0, dynamic: 0, limited: 0, compressed: 1,
        failed_by_reason: { timeout: 1 },
        left_by_reason: { codec_change: 1 },
        manifest_path: '/m/.neutraliser-run-manifest.jsonl'
      }

      expect(described_class.cli_lines(summary)).to eq([
                                                         'Summary: found=4, queued=3, resumed=1, done=1, skipped=1, failed=1, linear=0, dynamic=0, limited=0, compressed=1',
                                                         'Failed by reason: timeout=1',
                                                         'Left alone by reason: codec_change=1',
                                                         'Manifest: /m/.neutraliser-run-manifest.jsonl'
                                                       ])
    end
  end
end
