module Neutraliser
  # What one run did with one file: done (re-levelled, or would be on a dry run),
  # skipped (left as it is, on purpose) or failed. Every result names its reason from
  # the closed list below, so the run summary, the run manifest and --resume all read
  # the same symbols and a misspelt reason raises where it is made, not in a count.
  #
  # mode is how the level was changed (Mode), set on a real re-encode. left is the
  # LeftRecord to persist for a file skipped but not done (see Processor#record_outcome).
  # landed is the LevelCheck of a file --verify-level read back before publishing it, kept in the sidecar.
  # A level_mismatch failure carries both: the reading that failed and the record of the untouched
  # original, which the sidecar keeps so the next run with the same settings skips the file (level_mismatch
  # again, as skipped) instead of encoding it to fail the same way.
  #
  # The reasons reach the run manifest as strings (`reason.to_s`), and --resume reads
  # manifests written by older versions, so none of these may be renamed or dropped.
  FileResult = Data.define(:file, :status, :reason, :message, :mode, :left, :landed)

  # (The class body: the closed lists of statuses and reasons, and the ways to make one.)
  class FileResult
    REASONS = {
      done: %i[normalized dry_run],
      skipped: %i[already_processed unsupported_format no_audio_track low_disk silent peak_limited
                  within_tolerance object_audio codec_change too_many_channels channel_change level_mismatch],
      failed: %i[unreadable not_writable unsupported_subtitle timeout output_verification_failed
                 source_changed output_exists ffmpeg_error file_manager_error processing_error invalid_result
                 level_mismatch]
    }.freeze

    # The only outcomes --resume takes as the last word on a file. Every other one
    # depends on something that can change between runs (a flag, free space, the
    # ffmpeg version, or a dry run that did nothing) and goes back through
    # SkipDecider, which costs one probe.
    FINAL_REASONS = %i[normalized already_processed no_audio_track unsupported_format].freeze
    # Final only for a run that asks for what the earlier one did: a recipe redo or
    # --lra-target can want more from a file an earlier run called done.
    DONE_REASONS = %i[normalized already_processed].freeze

    # An exception out of a file's processing, in the order they are tried: the
    # reason it becomes (nil: the error names its own) and how the log says it.
    ERRORS = [
      # Retryable: the subprocess ran out of time, not evidence the file (or the
      # output already committed) is bad.
      [FFmpegTimeoutError, :timeout, 'Timed out processing file'],
      # The one case where the original must not be replaced: surfaced distinctly
      # so the manifest doesn't read as "same as any other failure" when the real
      # story is "output looked corrupt, original is untouched".
      [OutputVerificationError, :output_verification_failed, 'Output verification failed'],
      [SourceChangedError, :source_changed, 'Source changed'],
      # The copy's name was taken, by a file that isn't ours, while we worked.
      [OutputExistsError, :output_exists, 'Not overwritten'],
      # --verify-level read the output back and it landed off the plan: the original is untouched.
      [LevelMismatchError, :level_mismatch, 'Level check failed'],
      # Non-retryable ffmpeg/ffprobe failure (bad container, unsupported codec,
      # failed probe), distinct from a timeout so "try again" and "this file is
      # broken" don't mix. The error names the kinds it can recognise
      # (:not_writable, :unsupported_subtitle); the rest are :ffmpeg_error.
      [FFmpegError, nil, 'FFmpeg error processing file'],
      [FileManagerError, :file_manager_error, 'File management error processing file'],
      [StandardError, :processing_error, 'Error processing file']
    ].freeze

    def initialize(file:, status:, reason:, message: nil, mode: nil, left: nil, landed: nil)
      known = REASONS.fetch(status) { raise ArgumentError, "unknown status #{status.inspect}" }
      raise ArgumentError, "#{reason.inspect} is not a reason for a #{status} file" unless known.include?(reason)

      super(file: File.expand_path(file), status: status, reason: reason, message: message, mode: mode, left: left,
            landed: landed)
    end

    def self.done(file, reason, mode: nil, landed: nil)
      new(file: file, status: :done, reason: reason, mode: mode, landed: landed)
    end

    def self.skipped(file, reason, message: nil, left: nil)
      new(file: file, status: :skipped, reason: reason, message: message, left: left)
    end

    def self.failed(file, reason, message: nil, left: nil, landed: nil)
      new(file: file, status: :failed, reason: reason, message: message, left: left, landed: landed)
    end

    def self.from_error(file, error)
      _, reason, = ERRORS.find { |klass, _, _| error.is_a?(klass) }
      level = error if error.is_a?(LevelMismatchError)
      failed(file, reason || error.reason, message: error.message, left: level&.left, landed: level&.check)
    end

    def self.error_label(error) = ERRORS.find { |klass, _, _| error.is_a?(klass) }.last

    # A manifest holds reasons as strings; --resume asks whether one is a given reason,
    # or one it takes as final.
    def self.reason?(text, reason) = text == reason.to_s
    def self.final_reason?(text) = FINAL_REASONS.any? { |reason| reason?(text, reason) }
    def self.done_reason?(text) = DONE_REASONS.any? { |reason| reason?(text, reason) }

    def done? = status == :done
    def skipped? = status == :skipped
    def failed? = status == :failed
  end
end
