require 'spec_helper'

RSpec.describe Neutraliser::LevelCheck do
  describe '.read' do
    it 'passes the output track index and 7-channel layout override to FFmpegWrapper.read_ebur128' do
      allow(Neutraliser::FFmpegWrapper).to receive(:read_ebur128)
        .and_return(integrated: -20.1, true_peak: -1.8, range: 7.4)
      track = { index: 1, channels: 7, channel_layout: 'unknown' }

      check = described_class.read('/tmp/out.mkv', track, expected: -20.0, target: -20.0)

      expect(Neutraliser::FFmpegWrapper).to have_received(:read_ebur128)
        .with('/tmp/out.mkv', audio_index: 1, layout: '6.1')
      expect(check).to have_attributes(expected: -20.0, target: -20.0, integrated: -20.1, true_peak: -1.8, lra: 7.4)
      expect(check).to be_ok
    end
  end

  describe '#ok? and #off_by' do
    it 'fails when landed loudness is more than TOLERANCE_LU from expected' do
      check = described_class.new(expected: -20.0, target: -20.0, integrated: -22.5, true_peak: -2.0, lra: 8.0)

      expect(check.off_by).to be_within(0.001).of(-2.5)
      expect(check).not_to be_ok
    end
  end

  describe '.from_entry' do
    it 'round-trips the sidecar hash' do
      original = described_class.new(expected: -20.0, target: -20.0, integrated: -20.2, true_peak: -1.6, lra: 7.5)
      restored = described_class.from_entry('landed' => original.to_h_for_entry)

      expect(restored).to eq(original)
    end
  end
end
