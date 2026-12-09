require 'json'
require 'time'
require 'pathname'
require_relative 'skip_decider'

module Neutraliser
  class Processor
    SUPPORTED_FORMATS = VideoFiles::EXTENSIONS
    # The profile this run aims for, target level applied.
    attr_reader :profile

    MANIFEST_FILENAME = '.neutraliser-run-manifest.jsonl'.freeze
    NORMALIZED_SUFFIX = '_normalized'.freeze
    # Reasons a file is left alone that no later run changes by itself: each waits on a
    # flag (--allow-codec-change, --allow-object-audio-loss, --lossy71). The summary names these files.
    # level_mismatch (an output that failed --verify-level on an earlier run) waits on a change of settings or
    # version, or on --retry-level-mismatch.
    LEFT_FOR_A_FLAG = %i[codec_change object_audio too_many_channels level_mismatch].freeze
    FAST_REQUIRES_DYNAMIC_MESSAGE = '--fast is single-pass loudnorm and always compresses dynamics; ' \
                                    'add --allow-dynamic (or use the night profile) to accept that'.freeze
    LIMIT_NEEDS_CONSTANT_GAIN_MESSAGE = '--limit-db adds a peak limiter to constant gain; ' \
                                        'it cannot combine with --allow-dynamic, --fast or the night profile'.freeze
    LIMIT_NEEDS_NEWER_FFMPEG_MESSAGE = '--limit-db needs ffmpeg 5.1 or newer (its limiter has no latency option before that); ' \
                                       'upgrade ffmpeg or use the Docker image'.freeze
    LRA_TARGET_NEEDS_CONSTANT_GAIN_MESSAGE = '--lra-target compresses with acompressor and then levels with constant gain; ' \
                                             'it cannot combine with --allow-dynamic, --fast, --fast-verify or the night profile'.freeze
    CENTRE_BOOST_NEEDS_LRA_TARGET_MESSAGE = '--centre-boost is part of --lra-target compression; add --lra-target N'.freeze
    DIALOGUE_NEEDS_LADDER_MESSAGE = '--anchor dialogue is part of the levelling ladder: add --ladder, and leave out ' \
                                    '--allow-dynamic, --fast, --fast-verify and the night profile'.freeze

    def initialize(replace: false, target_level: nil, profile: 'livingroom', tolerance: 1.0, cache: true,
                   dry_run: false, fast_verify: false, resume: false, fast: false, local_stage: false,
                   allow_dynamic: false, allow_object_audio_loss: false, keep_original_audio: false,
                   limit_db: nil, min_gain: nil, allow_codec_change: false, disk_guard: nil, redo_recipes: [],
                   redo_side_channels: false, lra_target: nil, centre_boost: nil, ladder: Recipe::CURRENT == Recipe::LADDER, anchor: 'programme',
                   lossy71: nil, verify_level: false, retry_level_mismatch: false)
      @replace = replace
      @verify_level = verify_level
      @retry_level_mismatch = retry_level_mismatch
      base_profile = profile.is_a?(Hash) ? profile : Profiles.get_profile(profile)
      @anchor = anchor.to_s
      raise ArgumentError, "Unknown anchor '#{anchor}': use #{Ladder::ANCHORS.join(' or ')}" unless Ladder::ANCHORS.include?(@anchor)

      @profile = if @anchor == 'dialogue'
                   Profiles.dialogue_profile((target_level || DialogueAnchor::DEFAULT.target).to_f,
                                             tp: base_profile[:tp], lra: base_profile[:lra])
                 elsif target_level
                   Profiles.custom_profile(target_level.to_f, tp: base_profile[:tp], lra: base_profile[:lra],
                                                              dynamic: base_profile[:dynamic])
                 else
                   base_profile
                 end
      @tolerance = tolerance
      @cache_enabled = cache
      @dry_run = dry_run
      @fast_verify = fast_verify
      @resume = resume
      @fast = fast
      @local_stage = local_stage
      @allow_dynamic = allow_dynamic || base_profile[:dynamic] == true
      @allow_object_audio_loss = allow_object_audio_loss
      @keep_original_audio = keep_original_audio
      @allow_codec_change = allow_codec_change
      @disk_guard = disk_guard || DiskGuard.new
      @notes = []
      @lossy71 = lossy71_choice(lossy71)
      @ladder = ladder_on?(ladder, fast, fast_verify)
      @recipe = Recipe.for(ladder: @ladder)
      @redo_recipes = Array(redo_recipes).uniq
      @redo_side_channels = redo_side_channels
      Recipe.check_redoable!(@redo_recipes, writing: @recipe)
      @limit_db = (limit_db || ladder_limit_db).to_f
      @min_gain = (min_gain || tolerance).to_f
      @lra_target = (lra_target || ladder_lra_target(fast_verify))&.to_f
      @centre_boost = centre_boost&.to_f
      raise ArgumentError, FAST_REQUIRES_DYNAMIC_MESSAGE if @fast && !@allow_dynamic
      raise ArgumentError, LIMIT_NEEDS_CONSTANT_GAIN_MESSAGE if @limit_db.positive? && @allow_dynamic
      raise ArgumentError, '--limit-db cannot be negative' if @limit_db.negative?
      raise ArgumentError, LIMIT_NEEDS_NEWER_FFMPEG_MESSAGE if @limit_db.positive? && !FFmpegWrapper.wide_filter_options?

      validate_compression!(fast_verify)

      @stager = LocalStager.new(enabled: local_stage)
    end

    def process(path)
      @notes.each { |note| log note }
      # Absolute, because ffmpeg reads a relative "Alien: Covenant.mkv" as a URL
      # with the protocol "Alien" (and "http:x.mkv" or "concat:a|b" as the real
      # thing), and never takes one starting with a dash for an option.
      path = File.absolute_path(path)
      @guards = build_guards(object_audio_undetectable: object_audio_undetectable_here?)

      if File.directory?(path)
        process_directory(path)
      elsif File.file?(path)
        @skip_decider = new_skip_decider(File.dirname(path))
        results, aborted = run_files([path])
        summarize_results(found: 1, queued: 1, resumed: 0, manifest_path: nil, results: results, aborted: aborted)
      else
        log "Error: Path '#{path}' does not exist"
        exit 1
      end
    end

    def process_one(file_path)
      process_file(file_path)
    end

    private

    # --lossy71: nil (FLAC where the container has it, else skip) or 'aac' / 'opus'. Converting E-AC-3
    # to AAC is still a codec change, so it waits on --allow-codec-change like any other.
    def lossy71_choice(value)
      return nil if value.nil? || value.to_s.empty?
      raise ArgumentError, "Unknown --lossy71 '#{value}': use #{CodecChoice::LOSSY_71.keys.join(' or ')}" unless
        CodecChoice::LOSSY_71.key?(value.to_s)

      unless @allow_codec_change
        @notes << "Note: --lossy71 #{value} converts a track's codec, so it takes effect only with --allow-codec-change"
      end
      value.to_s
    end

    # The ladder is a constant-gain method. A run that picks loudnorm instead (--allow-dynamic, the night
    # profile, --fast) has chosen another method, so the ladder steps aside rather than refusing it:
    # once the ladder is the default, those flags must still work on their own. A dialogue anchor has no
    # meaning without the ladder.
    # A --fast-verify sample can't see the dialogue either, so it can't judge a dialogue-anchored file done.
    def ladder_on?(ladder, fast, fast_verify)
      dynamic = @allow_dynamic || fast
      raise ArgumentError, DIALOGUE_NEEDS_LADDER_MESSAGE if @anchor == 'dialogue' && (!ladder || dynamic || fast_verify)
      return false unless ladder
      return true unless dynamic

      @notes << 'Note: the levelling ladder is constant gain; --allow-dynamic, --fast or the night profile ' \
                'replaces it for this run'
      false
    end

    # Rung 2 needs the limiter's latency option (ffmpeg 5.1+). Without it the ladder runs without the
    # rung, and says so; an explicit --limit-db is still refused there.
    def ladder_limit_db
      return 0.0 unless @ladder
      return Ladder::LIMIT_DB if FFmpegWrapper.wide_filter_options?

      @notes << 'Note: ffmpeg is older than 5.1, so the ladder runs without its limiter rung'
      0.0
    end

    # Rung 3. A --fast-verify skip is judged on a 30-second sample, which can't see a loudness range, so
    # the rung is left out of such a run (an explicit --lra-target with it is refused, as before).
    def ladder_lra_target(fast_verify)
      return nil unless @ladder
      return Ladder::LRA_LIMIT unless fast_verify

      @notes << 'Note: --fast-verify judges files on a sample, so the ladder runs without its compression rung'
      nil
    end

    # --lra-target replaces the constant-gain-only default with "compress, then
    # constant gain", so it refuses every option that already decides the dynamics
    # some other way, and --centre-boost, which only means something inside it.
    def validate_compression!(fast_verify)
      raise ArgumentError, CENTRE_BOOST_NEEDS_LRA_TARGET_MESSAGE if @centre_boost && !@lra_target
      return unless @lra_target

      raise ArgumentError, LRA_TARGET_NEEDS_CONSTANT_GAIN_MESSAGE if @allow_dynamic || @fast || fast_verify
      raise ArgumentError, '--lra-target must be greater than 0' unless @lra_target.positive?
      return unless @centre_boost

      max = Compression::MAX_CENTRE_BOOST_DB
      raise ArgumentError, "--centre-boost must be between 0 and #{max} dB" unless @centre_boost.positive? && @centre_boost <= max
    end

    def log(message)
      Neutraliser.logger.log(message)
    end

    def new_skip_decider(root)
      SkipDecider.new(root, fast_verification: @fast_verify, tolerance: @tolerance, redo_recipes: @redo_recipes,
                            lra_target: @lra_target, recipe: @recipe, redo_side_channels: @redo_side_channels)
    end

    # Without a version that can name them, an Atmos track looks like plain
    # E-AC3 and would be flattened, which is the one thing this tool promises
    # not to do silently. Says so once per run, and answers whether it is so: that
    # turns a "the name says Atmos" hint from a note into a skip (Guards#object_audio).
    def object_audio_undetectable_here?
      version = FFmpegWrapper.version
      return false unless ObjectAudio.undetectable?(version)

      unless @allow_object_audio_loss
        log "Warning: ffmpeg #{version.join('.')} can't recognise Atmos or DTS:X (that needs 7.1+). Files named as such " \
            'are skipped, but any other E-AC3 Atmos track would be flattened to plain channels without notice. ' \
            'Upgrade ffmpeg or use the Docker image.'
      end
      true
    end

    def guards
      @guards ||= build_guards(object_audio_undetectable: false)
    end

    def build_guards(object_audio_undetectable:)
      Guards.new(profile: @profile, replace: @replace, dry_run: @dry_run, disk_guard: @disk_guard,
                 allow_object_audio_loss: @allow_object_audio_loss, allow_codec_change: @allow_codec_change,
                 object_audio_undetectable: object_audio_undetectable, recipe: @recipe, lossy71: @lossy71)
    end

    def process_directory(dir_path)
      video_files = find_video_files(dir_path)
      manifest_path = manifest_path_for(dir_path)
      # A dry run decides nothing, so it leaves no record for --resume to trust.
      written_manifest = manifest_path unless @dry_run
      @skip_decider = new_skip_decider(dir_path)

      if video_files.empty?
        log "No video files found in '#{dir_path}'"
        return summarize_results(
          found: 0,
          queued: 0,
          resumed: 0,
          manifest_path: written_manifest,
          results: []
        )
      end

      log "Found #{video_files.length} video file(s)"
      files_to_process, resumed_count = files_for_run(video_files, manifest_path)

      if files_to_process.empty?
        log 'Resume mode: no remaining files to process'
        return summarize_results(
          found: video_files.length,
          queued: 0,
          resumed: resumed_count,
          manifest_path: written_manifest,
          results: []
        )
      end

      files_to_process.each do |file_path|
        append_manifest_entry(written_manifest, file: file_path, status: 'queued')
      end

      results, aborted = run_files(files_to_process, manifest_path: written_manifest)

      summary = summarize_results(
        found: video_files.length,
        queued: files_to_process.length,
        resumed: resumed_count,
        manifest_path: written_manifest,
        results: results,
        aborted: aborted
      )

      log(
        "Run summary: queued=#{summary[:queued]}, done=#{summary[:done]}, " \
        "skipped=#{summary[:skipped]}, failed=#{summary[:failed]}, resumed=#{summary[:resumed]}, " \
        "linear=#{summary[:linear]}, dynamic=#{summary[:dynamic]}, limited=#{summary[:limited]}#{compressed_count(summary)}"
      )
      log_failure_groups(summary)
      log_left_groups(summary)

      summary
    end

    # Runs files in order. A disk-guard abort ends the run: what was done so
    # far is kept, the rest stays queued for the next run.
    #
    # Each file's outcome goes into the run manifest the moment it finishes,
    # not when the whole run does. A multi-hour run over a big library is
    # routinely stopped part-way (Ctrl-C, SIGTERM, a crash); `--resume` reads
    # the manifest, so batching the writes to the end left such a run with a
    # manifest of "queued" lines and nothing to resume from.
    def run_files(files, manifest_path: nil)
      results = []
      files.each do |file|
        result = normalize_file_result(process_one(file), file)
        results << result
        record_result(manifest_path, result) if manifest_path
      end
      [results, false]
    rescue DiskGuard::Abort => e
      log "ABORT: #{e.message}"
      [results, true]
    end

    def files_for_run(video_files, manifest_path)
      return [video_files, 0] unless @resume

      manifest_entries = load_manifest_entries(manifest_path)
      pending_files = video_files.reject do |file_path|
        resume_terminal?(manifest_entries[File.expand_path(file_path).scrub])
      end

      resumed_count = video_files.length - pending_files.length
      log "Resume mode: skipping #{resumed_count} completed file(s)" if resumed_count.positive?

      [pending_files, resumed_count]
    end

    # Only a final outcome, reached by a run asking for the same thing.
    def resume_terminal?(entry)
      return false unless entry && FileResult.final_reason?(entry['reason'])
      # An earlier run called these done, and this one was asked for more. SkipDecider
      # decides, on one probe, so a file this redo already did isn't done twice.
      return false if (@redo_recipes.any? || @redo_side_channels || @lra_target) && FileResult.done_reason?(entry['reason'])

      entry['profile'] == @profile[:name] && entry['target_lufs'] == @profile[:lufs] && entry['replace'] == @replace
    end

    def load_manifest_entries(manifest_path)
      return {} unless File.exist?(manifest_path)

      entries = {}
      File.foreach(manifest_path) do |line|
        next if line.strip.empty?

        entry = JSON.parse(line)
        next unless entry['file'] && entry['status']

        entries[entry['file']] = entry
      rescue JSON::ParserError
        next
      end
      entries
    rescue StandardError => e
      log "Warning: Could not read run manifest '#{manifest_path}': #{e.message}"
      {}
    end

    def manifest_path_for(dir_path)
      File.join(dir_path, MANIFEST_FILENAME)
    end

    def record_result(manifest_path, result)
      append_manifest_entry(
        manifest_path,
        file: result.file,
        status: result.status.to_s,
        reason: result.reason,
        message: result.message,
        normalization_type: result.mode&.label
      )
    end

    def append_manifest_entry(manifest_path, file:, status:, reason: nil, message: nil, normalization_type: nil)
      return unless manifest_path

      entry = {
        timestamp: Time.now.utc.iso8601,
        file: File.expand_path(file).scrub,
        status: status,
        profile: @profile[:name],
        target_lufs: @profile[:lufs],
        replace: @replace
      }
      entry[:reason] = reason.to_s if reason
      entry[:message] = message.scrub if message && !message.empty?
      entry[:normalization_type] = normalization_type if normalization_type

      File.open(manifest_path, 'a') { |manifest| manifest.puts(JSON.generate(entry)) }
    rescue StandardError => e
      log "Warning: Could not write run manifest entry (#{e.class}): #{e.message}"
    end

    def summarize_results(found:, queued:, resumed:, manifest_path:, results:, aborted: false)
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

    def count_mode(results, mode)
      results.count { |result| result.mode == mode }
    end

    # Whole folders failing the same way (a TV show the NAS user can't write
    # to) read as one line per folder, not hundreds of per-file errors.
    def log_failure_groups(summary)
      return if summary[:failed_by_reason].empty?

      log "Failed by reason: #{summary[:failed_by_reason].map { |reason, count| "#{reason}=#{count}" }.join(', ')}"
      return if summary[:not_writable_dirs].empty?

      log "Not writable — fix permissions on #{summary[:not_writable_dirs].length} folder(s):"
      summary[:not_writable_dirs].each { |dir| log "  #{dir}" }
    end

    # A sweep's bare skipped= count puts a DTS file it would not touch next to the
    # thousands it already did, so a file that stays quiet for good (The Office S03E06,
    # research 0009) never shows. Files left alone are counted by reason, and the ones
    # only a flag can change are named, since no later run will touch them by itself.
    def log_left_groups(summary)
      return if summary[:left_by_reason].empty?

      log "Left alone by reason: #{summary[:left_by_reason].map { |reason, count| "#{reason}=#{count}" }.join(', ')}"
      return if summary[:left_for_a_flag].empty?

      log "Left alone until a flag allows it (#{summary[:left_for_a_flag].length}):"
      summary[:left_for_a_flag].each { |result| log "  #{result.reason}: #{result.file}" }
    end

    # Everything per-file happens under this rescue, so one bad file (a name
    # Ruby chokes on, a folder that vanished) is that file's failure, not the end
    # of a library run. Only a disk-guard abort is meant to stop the run.
    def process_file(file_path)
      unless video_file?(file_path)
        log "Skipping '#{file_path}' - not a supported video format"
        return FileResult.skipped(file_path, :unsupported_format)
      end

      # Every fact about the file comes from this one object: the first one asked for is
      # the file's only probe (none at all when the sidecar already says it is done).
      source = Source.new(file_path)
      if already_handled?(file_path, source)
        log '  Already processed, skipping'
        return FileResult.skipped(file_path, :already_processed)
      end
      rejected = rejected_before(file_path)
      return rejected if rejected

      log "Processing: #{file_path}"
      @source_fingerprint = FileManager.fingerprint(file_path)

      stopped = stopped_by(file_path, guards.before_staging(file_path, source))
      return stopped if stopped

      @stager.with_working_copy(file_path) do |working_path|
        working = source.for_copy(working_path)

        stopped = stopped_by(file_path, guards.after_staging(file_path, working))
        next record_outcome(file_path, stopped) if stopped

        result = @fast ? process_file_fast(file_path, working) : process_file_two_pass(file_path, working)

        record_outcome(file_path, result)
      end
    rescue DiskGuard::Abort
      raise
    rescue StandardError => e
      log "  #{FileResult.error_label(e)}: #{e.message}"
      record_outcome(file_path, FileResult.from_error(file_path, e))
    end

    # An output of this unchanged file failed the level check on an earlier run that levelled it the way
    # this one would (SkipDecider#rejection): it would land in the same place and fail again, so it is not
    # measured or encoded. Left alone as level_mismatch, which the summary names; nil to carry on.
    def rejected_before(file_path)
      return nil if @skip_decider.nil? || @retry_level_mismatch

      record = @skip_decider.rejection(file_path, landing_settings)
      return nil unless record

      log "Skipping '#{file_path}': its output failed the level check on an earlier run"
      log "  #{record.message}"
      log '  Not encoded again until the file, the levelling settings or the neutraliser version change; ' \
          '--retry-level-mismatch tries it now'
      FileResult.skipped(file_path, :level_mismatch, message: record.message, left: record)
    end

    # What decides where an output lands, besides the file and the neutraliser version: a level_mismatch is
    # remembered against these, so a run that would level the file differently tries it again.
    def landing_settings
      { 'profile' => @profile[:name], 'target' => @profile[:lufs], 'tp' => @profile[:tp], 'lra' => @profile[:lra],
        'recipe' => @recipe, 'dynamic' => @allow_dynamic, 'fast' => @fast, 'limit_db' => @limit_db,
        'lra_target' => @lra_target, 'centre_boost' => @centre_boost, 'lossy71' => @lossy71 }.compact
    end

    # The guards decide; this is where it is said and recorded. The verdict's lines
    # are logged, a disk abort stops the run, and a skip or fail becomes the file's
    # result. nil to carry on.
    def stopped_by(file_path, verdict)
      verdict.log.each { |line| log line }
      raise DiskGuard::Abort, verdict.message if verdict.abort?
      return if verdict.proceed?

      FileResult.new(file: file_path, status: verdict.status, reason: verdict.reason, message: verdict.message,
                     left: verdict.left)
    end

    # With --replace only the file itself counts. Without it, a finished
    # `_normalized` copy means the job was already done.
    def already_handled?(file_path, source)
      return false unless @skip_decider
      return true if @skip_decider.already_processed?(file_path, @profile, source: source)
      return false if @replace

      copy = generate_output_path(file_path)
      File.exist?(copy) && @skip_decider.already_processed?(copy, @profile)
    end

    # The sidecar says "nothing more to do here", so it only hears a verdict that
    # holds for later runs, about the file that holds the result:
    # - a normalised copy is recorded as the copy, so a later --replace still
    #   does the original;
    # - close enough is recorded with its tolerance, so a stricter run looks again,
    #   and with the levels it was judged on when it was measured, for `report`;
    # - peak-limited, object audio and codec change are recorded as left alone
    #   (LeftRecord), not as done, because --limit-db, --allow-dynamic,
    #   --allow-object-audio-loss or --allow-codec-change can change the answer.
    #   The file is looked at again next run; the record is for `report`;
    # - a level_mismatch is recorded as left alone too, with the settings it was levelled with, so a run that
    #   would level it the same way skips it (#rejected_before) rather than fail it again;
    # - a dry run isn't recorded, because it did nothing.
    # Returns the result, so a caller can record and return in one step.
    def record_outcome(file_path, result)
      return result if @skip_decider.nil? || @dry_run

      case result.reason
      when :normalized
        @skip_decider.mark_processed(@replace ? file_path : generate_output_path(file_path), @profile, landed: result.landed)
      when :within_tolerance
        @skip_decider.mark_processed(file_path, @profile, tolerance: @tolerance, left: result.left)
      when :level_mismatch
        @skip_decider.mark_rejected(file_path, result.left, result.landed, settings: landing_settings) if result.failed?
      else
        @skip_decider.mark_left(file_path, result.left) if result.left
      end
      result
    end

    # aim: where this file is levelled to (Ladder.aim): the profile, or under --anchor dialogue the
    # programme level that puts this file's dialogue on target. Every decision below is made against it.
    def process_file_two_pass(original_path, working)
      measurement = analyze_loudness_for_path(working, original_path)
      return skip_silent(original_path) if measurement.silent?

      aim = aim_for(working, measurement)
      plan = compression_plan(working, measurement, aim)

      if plan
        process_file_compressed(original_path, working, measurement, plan, aim_for(working, plan.after, plan.chain))
      elsif peak_limited?(measurement, aim)
        log "  Peak-limited: max useful gain #{gain_plan(measurement, aim).applied.round(2)} dB is under " \
            "#{@min_gain} dB towards target, skipping re-encode"
        FileResult.skipped(original_path, :peak_limited,
                           left: LeftRecord.for(:peak_limited, aim, measurement: measurement, recipe: @recipe,
                                                                    message: peak_limited_message(measurement, aim)))
      elsif measurement.needs_normalization?(aim, tolerance: @tolerance)
        if @dry_run
          log "  [DRY RUN] Would normalize: #{measurement.input_i.round(1)} LUFS → #{aim[:lufs]} LUFS"
          FileResult.done(original_path, :dry_run)
        else
          codec_decision = normalize_file_with_paths(original_path, working, measurement, aim)
          FileResult.done(original_path, :normalized, mode: codec_decision[:mode], landed: codec_decision[:landed])
        end
      else
        level = measurement.already_at_target? ? 'by the 30-second sample' : "#{measurement.input_i.round(2)} LUFS"
        log "  Already at target level (#{level}, within #{@tolerance} LU of #{aim[:lufs]}), skipping"
        FileResult.skipped(original_path, :within_tolerance, left: within_tolerance_record(measurement, aim))
      end
    end

    def skip_silent(original_path)
      log '  Primary audio track has no measurable level (silent), skipping'
      FileResult.skipped(original_path, :silent)
    end

    # The file's aim. A dialogue anchor reads the dialogue (one decode of the centre channel), through
    # `chain` when the audio will be compressed first: compression moves the programme and the dialogue by
    # different amounts, so the aim is worked out on the signal that will be levelled. The sentinel
    # "already at target" measurement has no level to work from, so it keeps the profile.
    def aim_for(working, measurement, chain = nil)
      return @profile unless @profile[:anchor] == :dialogue && !measurement.already_at_target?

      estimate = DialogueMeter.estimate(working.path, working.primary_track, pre_filter: chain)
      aim = Ladder.aim(@profile, measurement.input_i, estimate)
      log_aim(aim, estimate, measurement, chain)
      aim
    end

    def log_aim(aim, estimate, measurement, chain)
      stage = chain ? 'after compression' : 'measured'
      if estimate.available?
        log "  Dialogue #{stage}: #{estimate.level.round(1)} LUFS (#{estimate.method.to_s.tr('_', ' ')}), programme " \
            "#{(measurement.input_i - estimate.level).round(1)} LU above it: aiming the programme at #{aim[:lufs]} LUFS " \
            "for dialogue at #{@profile[:dialogue_target]}"
      else
        log "  No dialogue estimate (#{estimate.reason}): aiming the programme at #{aim[:lufs]} LUFS, " \
            "#{Ladder::NO_DIALOGUE_OFFSET_LU} LU above the dialogue target"
      end
    end

    # The sentinel "already at target" measurement has no real levels to keep.
    def within_tolerance_record(measurement, aim)
      return nil if measurement.already_at_target?

      LeftRecord.for(:within_tolerance, aim, measurement: measurement, recipe: @recipe)
    end

    def peak_limited_message(measurement, aim)
      plan = gain_plan(measurement, aim)
      "peak ceiling allows #{plan.applied.round(2)} dB of the #{plan.desired.round(2)} dB towards #{aim[:lufs]} LUFS"
    end

    def compression_needed?(measurement)
      return false unless @lra_target

      Compression.needed?(measurement, lra_target: @lra_target, tolerance: @tolerance)
    end

    # --lra-target: the file's loudness range is over the target, so find the
    # gentlest compression that brings it under. nil when the file needs none, or
    # none would narrow it: it is then levelled like any other file. The search costs
    # up to six extra decodes of the file (see Compression); a dry run does them too,
    # because what it would pick is the thing worth seeing.
    def compression_plan(working, measurement, aim = @profile)
      return nil unless compression_needed?(measurement)

      primary = working.primary_track
      log "  Loudness range #{measurement.input_lra.round(1)} LU is over --lra-target #{@lra_target} " \
          "(+#{@tolerance} tolerance): finding the gentlest compression that reaches it"
      plan = Compression.plan(working.path, primary, measurement, aim, lra_target: @lra_target,
                                                                       tolerance: @tolerance,
                                                                       centre_boost_db: @centre_boost.to_f,
                                                                       limit_db: @limit_db)
      if plan
        log_compression_plan(plan, primary)
      else
        log "  No compression narrows the range by #{@tolerance} LU or more, so none is applied"
      end
      plan
    end

    # Levels the compressed signal to its aim (peak limiter per --limit-db) and stamps what was done.
    # Under a programme anchor the aim is the one the plan was made for; a dialogue anchor's is re-read
    # after compression, so the gain plan is redone for it.
    def process_file_compressed(original_path, working, measurement, plan, aim = @profile)
      plan = plan.with(gain_plan: GainPlan.for(plan.after, aim, limit_db: @limit_db)) unless aim.equal?(@profile)
      if @dry_run
        log "  [DRY RUN] Would compress (#{plan.label}) and level to #{aim[:lufs]} LUFS"
        return FileResult.done(original_path, :dry_run)
      end

      codec_decision = render_normalization(
        original_path, working,
        aim: aim, measurement: measurement,
        log_message: "  Compressing (#{plan.rung.name}), then levelling #{plan.after.input_i.round(1)} LUFS " \
                     "to #{aim[:lufs]} LUFS (#{plan.applied.round(1)} dB)"
      ) do |out|
        FFmpegWrapper.apply_normalization(working, out, measurement, aim, keep_original: @keep_original_audio,
                                                                          limit_db: @limit_db, compression: plan,
                                                                          recipe: @recipe, lossy71: @lossy71)
      end
      FileResult.done(original_path, :normalized, mode: codec_decision[:mode], landed: codec_decision[:landed])
    end

    def log_compression_plan(plan, primary)
      rung = plan.rung
      log "  Compression: #{rung.name} (#{rung.ratio}:1, threshold #{rung.threshold_offset_db} dB from the file's level)" \
          "#{centre_note(plan)}; " \
          "LRA #{plan.before.input_lra.round(1)} -> #{plan.after.input_lra.round(1)} LU (measured before the final encode)"
      if @centre_boost && !plan.centre_boost_db.positive?
        log "  Note: --centre-boost skipped, the primary track is not 5.1 (layout: #{primary[:channel_layout] || 'unknown'})"
      end
      log "  Warning: no compression reaches --lra-target #{@lra_target}; #{rung.name} leaves the narrowest range" unless plan.reached?
      log '  Note: peaks will be held by a limiter (--limit-db); this pass changes dynamics a little more' if plan.limited
    end

    def centre_note(plan)
      plan.centre_boost_db.positive? ? ", centre +#{plan.centre_boost_db} dB" : nil
    end

    def compressed_count(summary)
      summary[:compressed].to_i.positive? ? ", compressed=#{summary[:compressed]}" : ''
    end

    # Constant-gain mode only: a file far from target whose peak ceiling
    # leaves less than min_gain dB of gain towards it (or none at all, or a
    # gain the wrong way). Re-encoding it is pure generation loss.
    def peak_limited?(measurement, aim)
      return false if @allow_dynamic || !measurement.needs_normalization?(aim, tolerance: @tolerance)

      !gain_plan(measurement, aim).worthwhile?(@min_gain)
    end

    def gain_plan(measurement, aim)
      GainPlan.for(measurement, aim, limit_db: @limit_db)
    end

    def process_file_fast(original_path, working)
      warn_fast_misses_side_channels(working)
      if @dry_run
        log "  [DRY RUN] Would normalize (fast single-pass) to #{@profile[:lufs]} LUFS"
        return FileResult.done(original_path, :dry_run)
      end

      codec_decision = render_normalization(
        original_path, working, aim: @profile, log_message: "  Fast mode: single-pass normalization to #{@profile[:lufs]} LUFS"
      ) { |out| FFmpegWrapper.apply_normalization_single_pass(working, out, @profile, keep_original: @keep_original_audio,
                                                                                      lossy71: @lossy71) }

      FileResult.done(original_path, :normalized, mode: codec_decision[:mode], landed: codec_decision[:landed])
    end

    # Single-pass loudnorm cannot hear channels 7 and 8 and --fast has no read to correct it with
    # (an ebur128 read costs a decode, which is what --fast saves), so say so rather than hide it. How far
    # over depends on the mix: 1.7 LU when the sides are as loud as the rest, 7.9 on the sides-heavy
    # fixture (research 0011), so the warning gives no bound it cannot keep.
    def warn_fast_misses_side_channels(working)
      return if Measurement.side_channels(working.primary_track).empty?

      log "  Warning: --fast cannot hear the side channels of this #{working.primary_track[:channels]}-channel track; " \
          'it will land above target by their share of the loudness (about 1.7 LU when they are as loud as the ' \
          'other channels, several LU more when they carry the mix). Drop --fast for an exact level.'
    end

    def analyze_loudness_for_path(working, original_path)
      analyzer = AudioAnalyser.new(
        cache_enabled: @cache_enabled, fast_verification: @fast_verify, skip_decider: @skip_decider
      )
      analyzer.analyze(working, cached_as: original_path, profile: @profile, tolerance: @tolerance)
    end

    def normalize_file_with_paths(original_path, working, measurement, aim = @profile)
      current_lufs = measurement.input_i
      target_lufs = aim[:lufs]
      adjustment = target_lufs - current_lufs

      render_normalization(
        original_path, working,
        aim: aim, measurement: measurement,
        log_message: "  Current: #{current_lufs.round(1)} LUFS, Target: #{target_lufs} LUFS (#{adjustment.round(1)} LU adjustment)"
      ) do |out|
        FFmpegWrapper.apply_normalization(working, out, measurement, aim, allow_dynamic: @allow_dynamic,
                                                                          keep_original: @keep_original_audio,
                                                                          limit_db: @limit_db, recipe: @recipe, lossy71: @lossy71)
      end
    end

    # Shared render step for both normalization strategies (fast single-pass
    # and two-pass): pick the output path, apply the caller-supplied
    # normalization (the only variation point), verify, and commit - with a
    # single ensure-based cleanup for a partially written output_path. The
    # output is always a temp file: nothing takes a final name, or disturbs what
    # already has it, until it has passed verification. Verification reads the
    # output through its own Source (one probe), never the source's facts, and
    # under --verify-level reads its level too (LevelCheck, against `aim`).
    # measurement: the source's, kept with a level_mismatch so `report` can place the untouched original.
    def render_normalization(original_path, working, aim:, log_message:, measurement: nil)
      committed = false
      output_path = FileManager.safe_temp_path(temp_anchor(working.path))

      audio_tracks = working.audio_tracks
      log "  Found #{audio_tracks.length} audio tracks, normalizing primary track only" if audio_tracks.length > 1

      log log_message
      codec_decision = yield(output_path)
      log_codec_decision(codec_decision)

      output = Source.new(output_path)
      unless FileManager.verify_file_integrity(output_path, output)
        raise OutputVerificationError, 'Output file verification failed - processing aborted'
      end

      layout = AudioLayout.for(working, keep_original: @keep_original_audio)
      mismatch = FileManager.output_mismatch(working, output, layout: layout)
      raise OutputVerificationError, "Output does not match the source: #{mismatch}" if mismatch

      landed = check_level(output_path, output, layout, aim, codec_decision, measurement) if @verify_level
      commit_output(original_path, output_path)
      committed = true
      codec_decision.merge(landed: landed)
    ensure
      # ensure (not rescue) so this also runs on Interrupt/SignalException,
      # e.g. Ctrl-C mid-run - rescue => only catches StandardError and would
      # silently leak this temp file on a signal.
      FileUtils.rm_f(output_path) if output_path && !committed && File.exist?(output_path)
    end

    # --verify-level: reads the normalised stream of the written temp with ebur128 and fails the file
    # (LevelMismatchError, level_mismatch) when it is more than LevelCheck::TOLERANCE_LU from where the plan
    # said it would land: the aim's target less any shortfall the run reported. Before the rename, so a
    # failed check leaves the original as it was.
    def check_level(output_path, output, layout, aim, codec_decision, measurement)
      index = layout.normalised.index
      track = output.audio_tracks.find { |t| t[:index] == index } || { index: index }
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      check = LevelCheck.read(output_path, track, expected: aim[:lufs] - codec_decision[:shortfall_lu].to_f,
                                                  target: aim[:lufs])
      seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      unless check.ok?
        raise LevelMismatchError.new(check, left: LeftRecord.for(:level_mismatch, aim, message: check.message,
                                                                                       measurement: measurement,
                                                                                       recipe: @recipe))
      end

      log "  Level check: landed #{check.integrated.round(1)} LUFS, #{format('%+.1f', check.off_by)} LU from the " \
          "plan's #{check.expected.round(1)} LUFS (read in #{seconds.round(1)}s)"
      check
    end

    # The temp has to sit on the same filesystem as the file it becomes, for the
    # rename: beside the real file when --replace goes through a symlink. It keeps
    # the link's name, because the extension there decides the output's format.
    def temp_anchor(working_path)
      return working_path unless @replace && File.symlink?(working_path)

      File.join(File.dirname(File.realpath(working_path)), File.basename(working_path))
    end

    def commit_output(original_path, output_path)
      assert_source_unchanged(original_path)
      destination = @replace ? original_path : generate_output_path(original_path)
      @stager.commit(output_path, destination, replace: @replace)
      log @replace ? "  Replaced: #{original_path}" : "  Saved: #{destination}"
    end

    # A file still arriving (a copy over SMB, a download finishing) changes while
    # we work. The output is built from what was there at the start, so renaming
    # it into place would throw away everything written since.
    def assert_source_unchanged(path)
      return if @source_fingerprint.nil? || FileManager.fingerprint(path) == @source_fingerprint

      raise SourceChangedError, 'the file changed while it was being processed, so it was left as it is; ' \
                                'run again once it has finished changing'
    end

    def normalize_file_result(result, fallback_file)
      return result if result.is_a?(FileResult)

      FileResult.failed(fallback_file || 'unknown', :invalid_result, message: 'Processor did not return a valid file result')
    end

    def find_video_files(dir_path)
      VideoFiles.leftover_temps(dir_path).each do |leftover|
        log "Warning: leftover temp file from an interrupted run (safe to delete if no run is active): #{leftover}"
      end

      VideoFiles.under(dir_path).reject { |file| normalized_copy?(file) }
    end

    # film_normalized.mkv beside film.mkv is this tool's output, not another film.
    def normalized_copy?(file_path)
      ext = File.extname(file_path)
      base = File.basename(file_path, ext)
      return false unless base.end_with?(NORMALIZED_SUFFIX)

      File.exist?(File.join(File.dirname(file_path), "#{base.delete_suffix(NORMALIZED_SUFFIX)}#{ext}"))
    end

    def video_file?(file_path)
      VideoFiles.video?(file_path)
    end

    def log_codec_decision(decision)
      return unless decision.is_a?(Hash) && decision[:encoder]

      source = decision[:source_codec].to_s
      source += " (#{decision[:source_profile]})" if decision[:source_profile]
      source += " #{decision[:source_bitrate] / 1000}k" if decision[:source_bitrate].to_i > 0

      target = if decision[:lossless_output]
                 "#{decision[:encoder]} (lossless)"
               else
                 "#{decision[:encoder]} #{decision[:bitrate].to_i / 1000}k"
               end

      log "  Audio: #{source} -> #{target}"
      log "  Normalization: #{decision[:mode].label}" if decision[:mode]
      log_dynamic_warning(decision)
      log_limiter_note(decision)
      log_shortfall(decision)
    end

    def log_limiter_note(decision)
      return unless decision[:mode] == Mode::LIMITED

      log "  Note: peaks were held by a limiter (--limit-db #{@limit_db}); this pass changed dynamics slightly"
    end

    def log_dynamic_warning(decision)
      return unless decision[:mode] == Mode::DYNAMIC

      log '  Warning: file went Dynamic - loudnorm compressed its dynamic range'
    end

    def log_shortfall(decision)
      return unless decision[:shortfall_lu].to_f.positive?

      log "  Peak-capped: landed #{decision[:shortfall_lu]} LU short of #{@profile[:lufs]} LUFS target"
    end

    def generate_output_path(file_path)
      dir = File.dirname(file_path)
      basename = File.basename(file_path, File.extname(file_path))
      ext = File.extname(file_path)

      File.join(dir, "#{basename}#{NORMALIZED_SUFFIX}#{ext}")
    end
  end
end
