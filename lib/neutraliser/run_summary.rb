module Neutraliser
  # Aggregates per-file FileResult outcomes into the run summary hash and formats
  # it for both the run log and the CLI stdout summary.
  class RunSummary
    LEFT_FOR_A_FLAG = %i[codec_change object_audio too_many_channels level_mismatch].freeze

    def self.build(found:, queued:, resumed:, manifest_path:, results:, aborted: false)
      failures = results.select(&:failed?)
      not_writable = failures.select { |result| result.reason == :not_writable }
      left_alone = results.select { |result| result.skipped? && result.reason != :already_processed }

      {
        found: found,
        queued: queued,
        resumed: resumed,
        done: results.count(&:done?),
        skipped: results.count(&:skipped?),
        failed: failures.length,
        linear: count_mode(results, Mode::LINEAR),
        dynamic: count_mode(results, Mode::DYNAMIC),
        limited: count_mode(results, Mode::LIMITED),
        compressed: count_mode(results, Mode::COMPRESSED),
        aborted: aborted,
        failed_by_reason: failures.map(&:reason).tally,
        left_by_reason: left_alone.map(&:reason).tally,
        left_for_a_flag: left_alone.select { |result| LEFT_FOR_A_FLAG.include?(result.reason) },
        not_writable_dirs: not_writable.map { |result| File.dirname(result.file) }.uniq.sort,
        manifest_path: manifest_path,
        results: results
      }
    end

    def self.log(summary, logger: Neutraliser.logger)
      logger.log(
        "Run summary: queued=#{summary[:queued]}, done=#{summary[:done]}, " \
        "skipped=#{summary[:skipped]}, failed=#{summary[:failed]}, resumed=#{summary[:resumed]}, " \
        "#{mode_counts_text(summary)}"
      )
      log_failure_groups(summary, logger)
      log_left_groups(summary, logger)
    end

    def self.cli_lines(summary)
      lines = [
        "Summary: found=#{summary[:found]}, queued=#{summary[:queued]}, resumed=#{summary[:resumed]}, " \
        "done=#{summary[:done]}, skipped=#{summary[:skipped]}, failed=#{summary[:failed]}, " \
        "#{mode_counts_text(summary)}"
      ]
      lines << "Failed by reason: #{format_tally(summary[:failed_by_reason])}" if summary[:failed_by_reason]&.any?
      lines << "Left alone by reason: #{format_tally(summary[:left_by_reason])}" if summary[:left_by_reason]&.any?
      lines << "Manifest: #{summary[:manifest_path]}" if summary[:manifest_path]
      lines
    end

    def self.count_mode(results, mode)
      results.count { |result| result.mode == mode }
    end

    def self.mode_counts_text(summary)
      text = "linear=#{summary[:linear]}, dynamic=#{summary[:dynamic]}, limited=#{summary[:limited]}"
      text += ", compressed=#{summary[:compressed]}" if summary[:compressed].to_i.positive?
      text
    end

    def self.format_tally(tally)
      tally.map { |reason, count| "#{reason}=#{count}" }.join(', ')
    end

    # Whole folders failing the same way (a TV show the NAS user can't write
    # to) read as one line per folder, not hundreds of per-file errors.
    def self.log_failure_groups(summary, logger)
      return if summary[:failed_by_reason].empty?

      logger.log "Failed by reason: #{format_tally(summary[:failed_by_reason])}"
      return if summary[:not_writable_dirs].empty?

      logger.log "Not writable — fix permissions on #{summary[:not_writable_dirs].length} folder(s):"
      summary[:not_writable_dirs].each { |dir| logger.log "  #{dir}" }
    end

    # A sweep's bare skipped= count puts a DTS file it would not touch next to the
    # thousands it already did, so a file that stays quiet for good (The Office S03E06,
    # research 0009) never shows. Files left alone are counted by reason, and the ones
    # only a flag can change are named, since no later run will touch them by itself.
    def self.log_left_groups(summary, logger)
      return if summary[:left_by_reason].empty?

      logger.log "Left alone by reason: #{format_tally(summary[:left_by_reason])}"
      return if summary[:left_for_a_flag].empty?

      logger.log "Left alone until a flag allows it (#{summary[:left_for_a_flag].length}):"
      summary[:left_for_a_flag].each { |result| logger.log "  #{result.reason}: #{result.file}" }
    end

    private_class_method :count_mode, :mode_counts_text, :format_tally, :log_failure_groups, :log_left_groups
  end
end
