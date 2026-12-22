require 'spec_helper'

RSpec.describe Neutraliser::AudioAnalyser do
  let(:profile) { { name: 'livingroom', lufs: -20.0, tp: -1.5, lra: 12.0 } }
  let(:measurement) do
    Neutraliser::Measurement.from_loudnorm_json(
      'input_i' => '-18.5', 'input_tp' => '-2.1', 'input_lra' => '8.3',
      'input_thresh' => '-28.9', 'target_offset' => '1.5'
    )
  end

  describe '#analyze' do
    # Spanish first, English flagged default: the primary track is the second audio stream.
    let(:source) do
      ProbeFixture.source('/working/movie.mp4', audio: [ProbeFixture.audio(language: 'spa'),
                                                        ProbeFixture.audio(language: 'eng', default: true)])
    end

    context 'when the skip decider says the file is already normalised' do
      it 'returns an already-at-target Measurement without measuring' do
        analyser = described_class.new(cache_enabled: true, fast_verification: true)
        allow_any_instance_of(Neutraliser::CacheManager).to receive(:load_cached_analysis).and_return(nil)
        allow_any_instance_of(Neutraliser::SkipDecider).to receive(:skip?).and_return(true)
        expect(Neutraliser::FFmpegWrapper).not_to receive(:measure_loudness)

        result = analyser.analyze(source, cached_as: '/orig/movie.mp4', profile: profile)

        expect(result.already_at_target?).to be true
        expect(result.needs_normalization?(profile)).to be false
      end
    end

    context 'when a cached measurement exists' do
      it 'returns the cached Measurement without re-measuring, even if the skip decider would also say skip' do
        analyser = described_class.new(cache_enabled: true, fast_verification: true)
        allow_any_instance_of(Neutraliser::CacheManager).to receive(:load_cached_analysis).and_return(measurement)
        expect_any_instance_of(Neutraliser::SkipDecider).not_to receive(:skip?)
        expect(Neutraliser::FFmpegWrapper).not_to receive(:measure_loudness)

        result = analyser.analyze(source, cached_as: '/orig/movie.mp4', profile: profile)

        expect(result).to eq(measurement)
      end
    end

    context 'on a cache miss with no skip verdict' do
      it 'measures the working path\'s primary track, caches it under cached_as, and returns the Measurement' do
        analyser = described_class.new(cache_enabled: true, fast_verification: false)
        allow_any_instance_of(Neutraliser::CacheManager).to receive(:load_cached_analysis).and_return(nil)
        allow(Neutraliser::FFmpegWrapper).to receive(:measure_loudness)
          .with('/working/movie.mp4', target_i: profile[:lufs], target_tp: profile[:tp], target_lra: profile[:lra],
                audio_index: 1, opening_channels: 2)
          .and_return(measurement)

        expect_any_instance_of(Neutraliser::CacheManager).to receive(:save_analysis)
          .with('/orig/movie.mp4', profile, measurement)

        result = analyser.analyze(source, cached_as: '/orig/movie.mp4', profile: profile)

        expect(result).to eq(measurement)
      end
    end

    context 'with cache disabled' do
      it 'constructs a disabled CacheManager and never reads or writes the sidecar' do
        analyser = described_class.new(cache_enabled: false, fast_verification: false)
        allow(Neutraliser::FFmpegWrapper).to receive(:measure_loudness).and_return(measurement)

        expect(File).not_to receive(:write)

        result = analyser.analyze(source, cached_as: '/orig/movie.mp4', profile: profile)

        expect(result).to eq(measurement)
      end
    end

    it 'shares a single SkipDecider instance across calls when one is passed in' do
      shared_decider = instance_double(Neutraliser::SkipDecider)
      allow(shared_decider).to receive(:skip?).and_return(false)
      analyser = described_class.new(cache_enabled: false, fast_verification: true, skip_decider: shared_decider)
      allow(Neutraliser::FFmpegWrapper).to receive(:measure_loudness).and_return(measurement)

      expect(Neutraliser::SkipDecider).not_to receive(:new)

      analyser.analyze(source, cached_as: '/orig/movie.mp4', profile: profile)
    end

    it 'raises ffmpeg errors instead of falling back to fake data' do
      analyser = described_class.new(cache_enabled: false, fast_verification: false)
      allow(Neutraliser::FFmpegWrapper).to receive(:measure_loudness).and_raise(Neutraliser::FFmpegError, 'boom')

      expect { analyser.analyze(source, cached_as: '/orig/movie.mp4', profile: profile) }
        .to raise_error(Neutraliser::FFmpegError, /boom/)
    end
  end
end
