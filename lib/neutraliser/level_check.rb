module Neutraliser
  # `process --verify-level`: where an encoded output actually landed, read back from the temp file before
  # it takes the real name, against where the plan said it would land.
  #
  # Every serious levelling bug so far was a file landing somewhere other than the plan said (Dolby DRC
  # baked in on decode, 7.1 metered on six channels, 7.1 dynamic mode 14 dB over) and each was found by a
  # review after it shipped. The publish check (FileManager.output_mismatch) compares structure, not
  # loudness; this compares loudness.
  #
  # expected: the plan's landing (LUFS), the aim's target less the shortfall the run reported (a peak cap
  #   or limiter ceiling). loudnorm (--allow-dynamic, night, --fast) reports none, so its landing is the target.
  # target: the aim's target (LUFS), the level `report` judges the file against.
  # integrated / true_peak / lra: ebur128's reading of the normalised stream over every channel. ebur128,
  #   not the loudnorm filter the gain is decided with, so a mistake in how loudnorm's figures are used
  #   cannot hide in the check too.
  #
  # The reading is kept in the `.neutraliser` sidecar (to_h_for_entry), so `report` places a limited,
  # compressed or dynamic file, whose landing its stamp can't say, without --measure.
  LevelCheck = Data.define(:expected, :target, :integrated, :true_peak, :lra)

  # (The class body: the tolerance, the read, the verdict and the sidecar form.)
  class LevelCheck
    # More than this far from the plan fails the file (level_mismatch). The generated clips land within
    # 0.4 LU in every mode (spec/verify_level_real_spec.rb); the two past bugs put back miss by 7 and 15.
    # A limiter on a file whose peaks carry much of its loudness misses by more (3.8 LU on a click track)
    # and is failed too: the plan's level ignores what the limiter takes off.
    TOLERANCE_LU = 2.0

    FIELDS = %w[expected target integrated true_peak lra].freeze

    # track: the output's normalised track (its channel count decides the layout ebur128 is given).
    def self.read(path, track, expected:, target:)
      figures = FFmpegWrapper.read_ebur128(path, audio_index: track[:index],
                                                 layout: Measurement.side_channels(track)[:layout])
      new(expected: expected, target: target, integrated: figures[:integrated], true_peak: figures[:true_peak],
          lra: figures[:range])
    end

    def self.from_entry(hash)
      landed = hash.is_a?(Hash) && hash['landed']
      return nil unless landed.is_a?(Hash) && landed['integrated'].is_a?(Numeric)

      new(**FIELDS.to_h { |field| [field.to_sym, landed[field]] })
    end

    # LU over (positive) or under the plan; nil when ebur128 had no level to give (silence, no summary).
    def off_by = measured? ? integrated - expected : nil

    def ok? = !off_by.nil? && off_by.abs <= TOLERANCE_LU

    def measured? = integrated.is_a?(Numeric) && integrated.finite?

    def message
      return "ebur128 read no level from the output; the plan was #{expected.round(1)} LUFS" unless measured?

      "landed #{integrated.round(1)} LUFS, #{format('%+.1f', off_by)} LU from the plan's #{expected.round(1)} LUFS " \
        "(more than #{TOLERANCE_LU} LU); the original is untouched"
    end

    # Rounded and without the unknowns, so the sidecar stays small and valid JSON (no -inf).
    def to_h_for_entry
      FIELDS.to_h { |field| [field, public_send(field)] }
            .select { |_, value| value.is_a?(Numeric) && value.finite? }
            .transform_values { |value| value.round(2) }
    end
  end

  # The output was read back and landed more than LevelCheck::TOLERANCE_LU from where the plan said it
  # would. Raised before the output is renamed into place, so the original is untouched.
  #
  # check: the LevelCheck that failed. left: the LeftRecord (reason level_mismatch) the sidecar keeps for
  # the untouched original, with the levels it was measured at when the run had a measurement (not --fast).
  class LevelMismatchError < StandardError
    attr_reader :check, :left

    def initialize(check, left: nil)
      @check = check
      @left = left
      super(check.message)
    end
  end
end
