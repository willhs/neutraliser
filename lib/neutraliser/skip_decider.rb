require 'json'

module Neutraliser
  # The single authority for "is this file already normalised?".
  #
  # The file's own NEUTRALISER_* tags (Stamp) are the record of truth: a file
  # stamped for the same profile is processed, wherever it now lives and
  # whichever root the run started from. The `.neutraliser` sidecar
  # (size+mtime+profile, never expires) is a cheap cache in front of that
  # probe, refreshed on a tag hit. Quick-sample verification (a fast
  # ~30s LUFS estimate, formerly the standalone FastVerifier class) is an
  # internal strategy here, not a parallel authority: it never writes its own
  # marker file. When a quick sample verifies a file as already at target,
  # the verdict is recorded through the same sidecar as a full run would use.
  #
  # Callers that only need the cheap sidecar check (e.g. Processor's
  # pre-analysis short-circuit) use #already_processed?. Callers that also
  # want the quick-sample fallback (e.g. the Analysis Pass) use #skip?.
  class SkipDecider
    FILENAME = '.neutraliser'.freeze

    # Quick-sample duration, in seconds, used to estimate LUFS without a full
    # analysis pass.
    QUICK_SAMPLE_DURATION_S = 30

    # The quick sample is a rough estimate (30s of audio, not the whole
    # file), so it's compared against a tighter tolerance than a full
    # measurement would be — an explicit, documented safety margin (in LU)
    # subtracted from the caller's --tolerance, rather than the tolerance
    # being silently scaled. This is the ONE place that margin is applied.
    QUICK_SAMPLE_SAFETY_MARGIN_LU = 0.2

    # How long a sidecar write waits for the folder lock before going ahead without it.
    LOCK_WAIT_S = 5

    # tolerance is this run's --tolerance: a file recorded as "close enough" under
    # a looser one gets looked at again.
    #
    # redo_recipes: the recipes (Recipe) this run was asked to do over. A file
    # made by any other recipe counts as done under the same profile, so a new
    # default never re-levels a library on its own; naming the old recipe
    # (or Recipe::UNVERSIONED) is the deliberate re-run.
    #
    # lra_target is this run's --lra-target. A file only counts as processed if it
    # also meets it: compressed, or measured under the target when it was normalised.
    #
    # recipe is the one this run writes, recorded for the files it makes or judges.
    #
    # redo_side_channels: also do over a file with more than six audio channels that neutraliser stamped, or
    # left alone on a measurement, before 7.1 was metered over all its channels (Recipe::SIDE_CHANNELS_METERED_FROM).
    # --redo-recipe cannot name these: they carry the recipe a run writes.
    def initialize(root_dir, fast_verification: true, tolerance: nil, redo_recipes: [], lra_target: nil,
                   recipe: Recipe::CURRENT, redo_side_channels: false)
      @path = File.join(root_dir, FILENAME)
      @entries = load
      @fast_verification = fast_verification
      @tolerance = tolerance
      @redo_recipes = redo_recipes
      @lra_target = lra_target
      @recipe = recipe
      @redo_side_channels = redo_side_channels
    end

    # Cheap pre-check: has this exact file+profile been fully processed
    # before? A sidecar lookup, then the file's tags (the Source's one probe,
    # shared with whoever else is asking about this file). No loudness
    # measurement either way.
    def already_processed?(file_path, profile, source: Source.new(file_path))
      return false if six_channel_judgement?(file_path, source)
      return true if sidecar_hit?(file_path, profile)

      stamp = File.exist?(file_path) ? source.stamp : nil
      return false unless stamp&.profile == profile[:name] && !redo?(stamp.recipe) &&
                          stamp_meets_lra_target?(stamp)

      mark_processed(file_path, profile, recipe: stamp.recipe)
      true
    end

    # Full skip decision for the Analysis Pass: a sidecar hit, or (when fast
    # verification is enabled) a quick-sample estimate within tolerance.
    # A quick-sample verdict is persisted through #mark_processed so it's
    # available as a cheap sidecar hit on the next run.
    # source: the file as it is read (a staged copy of file_path, perhaps); its probe is reused.
    def skip?(file_path, profile, tolerance:, source: Source.new(file_path))
      return true if already_processed?(file_path, profile, source: source)
      return false unless @fast_verification

      if quick_sample_verified?(source, profile, tolerance: tolerance)
        Neutraliser.logger.log '  Quick sample: file likely within tolerance'
        mark_processed(file_path, profile, tolerance: tolerance)
        true
      else
        false
      end
    end

    # tolerance: set when the file was left alone for being close enough, rather
    # than normalised, so that a stricter run isn't bound by this verdict.
    #
    # recipe: the recipe that made (or judged) the file; a tag hit passes the
    # file's own, so the sidecar never claims a newer recipe than the file has.
    # left: a LeftRecord of the levels it was judged close enough on (reason
    # within_tolerance), kept so `report` can place the untouched file.
    #
    # imported: an ImportedRecord when another engine (neutralise.sh) did the work, so
    # `report` can tell these files from ones nobody touched.
    #
    # landed: the LevelCheck --verify-level read from the output before publishing it, kept so `report`
    # can place a limited, compressed or dynamic file without reading it again.
    #
    # made_from: for a copy-mode output, the FileManager.fingerprint of the original it was made from
    # (#outdated_copy?). Kept when the entry is rewritten for the same file.
    def mark_processed(file_path, profile, tolerance: nil, recipe: @recipe, left: nil, imported: nil, landed: nil, made_from: nil)
      entry = {
        'size' => File.size(file_path),
        'mtime' => File.mtime(file_path).to_i,
        'profile' => profile[:name],
        'processed_at' => Time.now.utc.iso8601
      }
      from = made_from ? identity(*made_from) : current_entry(file_path)&.dig('from')
      entry['from'] = from if from
      entry['recipe'] = recipe if recipe
      entry['tolerance'] = tolerance if tolerance
      entry['left'] = left.to_h_for_entry if left
      entry['landed'] = landed.to_h_for_entry if landed
      entry['source'] = imported.source if imported
      entry['source_status'] = imported.status if imported&.status
      entry['lra_target'] = @lra_target if @lra_target
      write(file_path, entry)
    end

    # Records that the file was looked at and left alone (see LeftRecord). It
    # never counts as processed, and overwrites any earlier entry for the file.
    def mark_left(file_path, record)
      write(file_path, {
              'size' => File.size(file_path),
              'mtime' => File.mtime(file_path).to_i,
              'left' => record.to_h_for_entry,
              'recorded_at' => Time.now.utc.iso8601
            })
    end

    # Records that the file's output failed --verify-level (level_mismatch) and was not published. The
    # mismatch is deterministic: the same bytes levelled the same way by the same version land the same
    # place. So the entry keeps what the landing depends on (settings: the run's levelling settings,
    # Processor#landing_settings; the neutraliser version) beside the left record and the failed reading,
    # and #rejection finds it only for a run that would level the file the same way. Like any left record
    # it has no top-level `profile`, so it never counts as done, and normalising the file later replaces it.
    def mark_rejected(file_path, record, check, settings:)
      write(file_path, {
              'size' => File.size(file_path),
              'mtime' => File.mtime(file_path).to_i,
              'left' => record.to_h_for_entry,
              'rejected' => { 'version' => VERSION, 'settings' => settings, 'landed' => check.to_h_for_entry },
              'recorded_at' => Time.now.utc.iso8601
            })
    end

    # The LeftRecord (level_mismatch) of an output of this file, as it is now, that failed the level check
    # under these settings and this version, or nil. The run's sidecar first, then the file's own folder's.
    def rejection(file_path, settings)
      entry = [@entries[tracker_key(file_path)], neighbour_entry(file_path)].find do |candidate|
        rejected = candidate.is_a?(Hash) && candidate['rejected']
        rejected.is_a?(Hash) && unchanged?(candidate, file_path) &&
          rejected['version'] == VERSION && rejected['settings'] == settings
      end
      LeftRecord.from_entry(entry) if entry
    end

    # The record this sidecar holds for the file as it is now, or nil.
    def left_record(file_path)
      entry = current_entry(file_path)
      LeftRecord.from_entry(entry) if entry
    end

    # The entry for the file, if its size and mtime still match.
    def current_entry(file_path)
      entry = @entries[tracker_key(file_path)]
      entry if entry && unchanged?(entry, file_path)
    end

    # The ImportedRecord this sidecar holds for the file as it is now, or nil.
    def imported_record(file_path)
      entry = current_entry(file_path)
      ImportedRecord.from_entry(entry) if entry
    end

    # The LevelCheck this sidecar holds for the file as it is now, or nil.
    def landed_record(file_path)
      entry = current_entry(file_path)
      LevelCheck.from_entry(entry) if entry
    end

    # Did a run write the file at this path, as it is now? Its own stamp says so, or (AVI and tagged MP4
    # copies hold none) a sidecar record of a levelled file. A record of a file that was only looked at
    # (left alone, or close enough, which carries a tolerance) does not count.
    def self.made?(file_path)
      return false unless File.exist?(file_path)

      !!(Source.new(file_path).stamp || nearest(file_path, {}, :levelled_entry))
    end

    # Was this copy made from another version of the original than the one there now (an upgrade under the
    # same name)? A copy with no record of its original (made before this was kept, or its sidecar lost)
    # is taken as current.
    def self.outdated_copy?(copy_path, original_path)
      entry = nearest(copy_path, {}, :copy_entry)
      !!entry && entry['from'] != [File.size(original_path), File.mtime(original_path).to_i]
    end

    def copy_entry(file_path)
      entry = current_entry(file_path)
      entry if entry && entry['from']
    end

    # The entry of a file a run levelled, if it still matches.
    def levelled_entry(file_path)
      entry = current_entry(file_path)
      entry if entry && entry['profile'] && !entry['tolerance']
    end

    def self.left_record_for(file_path, deciders = {}) = nearest(file_path, deciders, :left_record)

    def self.landed_record_for(file_path, deciders = {}) = nearest(file_path, deciders, :landed_record)

    def self.imported_record_for(file_path, deciders = {}) = nearest(file_path, deciders, :imported_record)

    # The nearest record for the file in any `.neutraliser` from its own folder
    # up: the run that wrote it may have started anywhere above. deciders memoises
    # the sidecar read per folder across a batch of lookups.
    def self.nearest(file_path, deciders, lookup)
      dir = File.dirname(File.expand_path(file_path))
      loop do
        record = (deciders[dir] ||= new(dir, fast_verification: false)).public_send(lookup, file_path)
        return record if record

        parent = File.dirname(dir)
        return nil if parent == dir

        dir = parent
      end
    end

    private

    # A file's size and whole-second mtime, as a sidecar entry holds them.
    def identity(size, mtime) = [size, mtime.to_i]

    # The run's own sidecar first, then (when the run started above the file's
    # folder) the sidecar in the file's own folder, where `import-manifest`
    # writes: a record must not depend on how big a run it was made in.
    def sidecar_hit?(file_path, profile)
      entry_matches?(@entries[tracker_key(file_path)], file_path, profile) ||
        entry_matches?(neighbour_entry(file_path), file_path, profile)
    end

    def neighbour_entry(file_path)
      dir = File.dirname(File.expand_path(file_path))
      return nil if dir == File.expand_path(File.dirname(@path))

      @neighbours ||= {}
      @neighbours[dir] ||= load_entries(File.join(dir, FILENAME))
      @neighbours[dir][File.basename(file_path).scrub]
    end

    def entry_matches?(entry, file_path, profile)
      return false unless entry && unchanged?(entry, file_path)
      return false if entry['profile'] != profile[:name]
      return false if redo?(entry['recipe'])
      return false if entry['tolerance'] && @tolerance && @tolerance < entry['tolerance']
      return false if @lra_target && !(entry['lra_target'] && entry['lra_target'] <= @lra_target)

      true
    end

    # The entry was made for the file as it is now: same size and mtime.
    def unchanged?(entry, file_path)
      File.exist?(file_path) && File.size(file_path) == entry['size'] && File.mtime(file_path).to_i == entry['mtime']
    end

    def redo?(recipe) = @redo_recipes.include?(recipe)

    # Under --redo-side-channels: was this file's last judgement made by the six-channel meter? The judgement
    # is its stamp (dated by the stamp) or, for a file left within tolerance, the sidecar's left record
    # (dated by the entry). A file with neither (never touched, or levelled by the retired script) was not
    # judged by this meter. The sidecar entry of a stamped file is not a date: a tag hit refreshes it.
    def six_channel_judgement?(file_path, source)
      return false unless @redo_side_channels && File.exist?(file_path)

      stamp = source.stamp
      entry = current_entry(file_path)
      left = entry if entry&.key?('left')
      return false unless stamp || left

      judged_at = [stamp&.date, left && left['processed_at']].filter_map { |text| parse_time(text) }.max
      Recipe.six_channel_meter?(channels: source.primary_track[:channels], judged_at: judged_at)
    end

    def parse_time(text)
      Time.iso8601(text.to_s)
    rescue ArgumentError
      nil
    end

    # Without --lra-target any stamp for the profile is enough. With it, a
    # compressed file is done (compression is applied once, not stacked), and a
    # file normalised without compression is done only if its recorded LRA was
    # already within the target. A stamp with no LRA (dynamic, --fast) can't be
    # judged, and loudnorm has already worked on its dynamics.
    def stamp_meets_lra_target?(stamp)
      return true unless @lra_target
      return true if stamp.ever_compressed? || stamp.dynamic? || stamp.measured_lra.nil?

      stamp.measured_lra <= @lra_target + @tolerance.to_f
    end

    def quick_sample_verified?(source, profile, tolerance:)
      quick_result = FFmpegWrapper.quick_loudness_sample(
        source, duration: QUICK_SAMPLE_DURATION_S, target_i: profile[:lufs]
      )
      return false unless quick_result

      difference = (quick_result.input_i - profile[:lufs]).abs
      difference <= quick_sample_tolerance(tolerance)
    rescue StandardError => e
      Neutraliser.logger.log "  Quick check failed (#{e.message}), using full analysis"
      false
    end

    def quick_sample_tolerance(tolerance)
      [tolerance - QUICK_SAMPLE_SAFETY_MARGIN_LU, 0.0].max
    end

    # The path relative to the root, so the sidecar is portable. Scrubbed because
    # a Latin-1 file name on an old NAS isn't valid UTF-8, and one such key in
    # @entries would stop the whole sidecar ever saving as JSON.
    def tracker_key(file_path)
      root = "#{File.expand_path(File.dirname(@path))}/"
      expanded = File.expand_path(file_path)
      (expanded.start_with?(root) ? expanded.delete_prefix(root) : expanded).scrub
    end

    def load = load_entries(@path)

    def load_entries(path)
      return {} unless File.exist?(path)

      entries = JSON.parse(File.read(path))
      # Valid JSON of the wrong shape ([], null) is as unreadable as broken JSON.
      raise TypeError, 'it holds no file records' unless entries.is_a?(Hash)

      entries.select { |_, entry| entry.is_a?(Hash) }
    rescue StandardError => e
      # Sidecars are an optimisation. Permission errors and transient network
      # filesystem failures should trigger normal analysis, not abort a run.
      Neutraliser.logger.log "  Warning: Could not read tracker file (#{e.class}): #{e.message}"
      {}
    end

    # Two runs can share a folder, so an entry is merged into the sidecar as it is on disk now, under a
    # lock: saving the copy read at the start would erase what the other run has recorded since.
    def write(file_path, entry)
      folder = lock_folder
      @entries = @entries.merge(load)
      @entries[tracker_key(file_path)] = entry
      save
    ensure
      folder&.close
    end

    # flock on the folder itself, so no extra file appears in a media library. A file system that can't
    # lock a folder (some network shares) is written without one.
    #
    # The wait is bounded, and given up on for the rest of the run: a write holds the lock for
    # milliseconds, so anything longer is someone else's (`flock /media/tv neutraliser ...`), and waiting
    # on the parent's own lock would never end.
    def lock_folder
      folder = File.open(File.dirname(@path))
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + (@lock_given_up ? 0 : LOCK_WAIT_S)
      until folder.flock(File::LOCK_EX | File::LOCK_NB)
        break @lock_given_up = true if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep 0.01
      end
      folder
    rescue SystemCallError
      folder&.close
      nil
    end

    def save
      FileManager.atomic_write(@path, JSON.pretty_generate(@entries))
    rescue StandardError => e
      Neutraliser.logger.log "  Warning: Could not write tracker file (#{e.class}): #{e.message}"
    end
  end
end
