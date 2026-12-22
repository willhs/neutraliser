require 'fileutils'
require 'securerandom'

module Neutraliser
  class FileManagerError < StandardError; end

  # Raised specifically when a just-written output file fails its integrity
  # check — the one case where the original must not be replaced. Kept
  # distinct from FileManagerError (atomic-replace/temp-path failures) so
  # the Processor seam can rescue it and refuse to commit deliberately,
  # rather than lumping it in with a generic processing failure.
  class OutputVerificationError < StandardError; end

  # The source was written to while we worked on it (a download still arriving,
  # an *arr upgrade). Publishing would throw those bytes away, so we don't.
  class SourceChangedError < StandardError; end

  # Something neutraliser didn't write already has the name the copy would take.
  class OutputExistsError < StandardError
    def initialize(path)
      super("#{path} already exists and neutraliser didn't make it; move or rename it, then run again")
    end
  end

  class FileManager
    # A single rename(2) is atomic on POSIX filesystems: it either fully
    # succeeds (target_path now holds source_path's content) or fully fails
    # (target_path is left completely untouched) - there is no intermediate
    # state where target_path doesn't exist. That's a strictly stronger
    # guarantee than the old backup-then-swap approach (two renames, with a
    # window between them where target_path was briefly missing, and a
    # kill/crash in that window stranded the original at "#{target_path}.bak"
    # with no auto-recovery). Callers are expected to have already verified
    # source_path (see FileManager.verify_file_integrity) before calling
    # this, so no backup-for-rollback is needed here.
    def self.atomic_replace(source_path, target_path)
      raise FileManagerError, "Target file does not exist: #{target_path}" unless File.exist?(target_path)

      raise FileManagerError, "Source file does not exist: #{source_path}" unless File.exist?(source_path)

      begin
        # Through a symlink the real file is what gets replaced. Renaming over
        # the link would leave the real file as it was and turn the link into
        # a second, independent copy.
        target_path = File.realpath(target_path) if File.symlink?(target_path)

        # A rename replaces the directory entry, so the source file's mode
        # becomes the destination's mode. Preserve the original permissions
        # rather than accidentally making a private media file world-readable
        # according to the process umask.
        target_stat = File.stat(target_path)
        File.chmod(target_stat.mode & 0o7777, source_path)
        keep_owner(source_path, target_stat)
        File.rename(source_path, target_path)
      rescue Errno::EXDEV => e
        # source_path and target_path are on different filesystems - rename(2)
        # can't do this atomically, and silently falling back to copy+delete
        # (as FileUtils.mv would) means a crash mid-copy corrupts target_path
        # with nothing to recover from. Fail loudly instead of pretending.
        raise FileManagerError,
              'Atomic replacement failed: source and target are on different ' \
              "filesystems (#{e.message}) - refusing a non-atomic cross-filesystem replace"
      rescue StandardError => e
        raise FileManagerError, "Atomic replacement failed: #{e.message}"
      end
    end

    # Gives a verified copy-mode output its final name, replacing any earlier
    # copy in one step.
    def self.publish(source_path, destination_path)
      File.rename(source_path, destination_path)
    rescue SystemCallError => e
      raise FileManagerError, "Could not write #{destination_path}: #{e.message}"
    end

    # ffmpeg creates its output under the umask, so a private original would be readable by everyone
    # while the output is written, and its copy for good. So the output is created first, with the
    # original's permissions (ffmpeg truncates an existing file and keeps them), writable by us.
    def self.reserve(path, like:)
      return unless File.exist?(like)

      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600).close
      match_mode(path, like: like, add: 0o600)
    rescue SystemCallError
      nil # ffmpeg says what is wrong with the path
    end

    # Best effort: some file systems (SMB, exFAT) refuse chmod.
    def self.match_mode(path, like:, add: 0)
      File.chmod((File.stat(like).mode & 0o777) | add, path)
    rescue SystemCallError
      nil
    end

    # What "the source hasn't changed" means. Taken before any work, compared
    # again just before publishing.
    def self.fingerprint(path)
      stat = File.stat(path)
      [stat.size, stat.mtime]
    end

    # The new file is created by whoever runs ffmpeg (root, in a container),
    # but the library's owner (Plex, the *arrs) must still be able to manage
    # it. Best effort: only a privileged process can hand a file to another user.
    def self.keep_owner(path, stat)
      File.chown(stat.uid, stat.gid, path)
    rescue Errno::EPERM, Errno::EINVAL
      nil
    end

    # Writes content to path without ever leaving a truncated/corrupt file
    # in place: write to a same-directory temp file, then rename it over
    # path (same single-rename atomicity as atomic_replace above).
    def self.atomic_write(path, content)
      temp_path = safe_temp_path(path)
      published = false
      mode = File.exist?(path) ? File.stat(path).mode & 0o7777 : 0o600
      File.open(temp_path, File::WRONLY | File::CREAT | File::EXCL, mode) do |file|
        file.write(content)
      end
      File.rename(temp_path, path)
      published = true
    ensure
      FileUtils.rm_f(temp_path) if temp_path && !published
    end

    # Copies a potentially large file without exposing a partial destination.
    # The copy is completed beside the destination and published with one
    # rename, so ENOSPC, network errors, and interrupts leave any existing
    # destination untouched. A block is called between the copy and the rename, for
    # a last look at what is about to be overwritten (the copy can take minutes);
    # raising there keeps the destination as it is.
    def self.atomic_copy(source_path, destination_path)
      destination_path = File.realpath(destination_path) if File.symlink?(destination_path)
      temp_path = safe_temp_path(destination_path)
      existing = File.stat(destination_path) if File.exist?(destination_path)
      mode = (existing || File.stat(source_path)).mode & 0o7777

      File.open(temp_path, File::WRONLY | File::CREAT | File::EXCL, mode) do |destination|
        File.open(source_path, 'rb') do |source|
          IO.copy_stream(source, destination)
        end
      end
      keep_owner(temp_path, existing) if existing
      yield if block_given?
      File.rename(temp_path, destination_path)
    ensure
      FileUtils.rm_f(temp_path) if temp_path
    end

    DURATION_TOLERANCE_S = 1.0

    # nil when the output is a faithful rewrite of the source (same duration
    # within a second, the audio streams the layout says, every other stream and
    # chapter still there, the normalised track's channels intact), else what is
    # wrong. ffmpeg can exit 0 on a short or stream-dropping write, and quietly
    # downmixes when the encoder can't hold the layout (7.1 into E-AC3 comes out 5.x). A probe that merely parses
    # (verify_file_integrity) would pass all that, and then the original goes.
    # source and output are Sources (the output's is its own probe of what was written);
    # layout is the AudioLayout the output was planned with.
    def self.output_mismatch(source, output, layout:)
      if source.duration && output.duration && (source.duration - output.duration).abs >= DURATION_TOLERANCE_S
        return "output is #{output.duration.round(1)}s long, source is #{source.duration.round(1)}s#{late_start(source)}"
      end

      output_tracks = output.audio_tracks
      if output_tracks.length != layout.size
        return "output has #{output_tracks.length} audio stream(s), expected #{layout.size}"
      end

      lost_streams(source, output) || lost_video_data(source, output) || channel_change(source, output, layout)
    end

    # Matroska counts the duration of a file whose timestamps start late from zero, so the rewrite (which
    # starts at zero) looks short by that much. The check stays; this says why and what fixes it.
    def self.late_start(source)
      return '' if source.start_time < DURATION_TOLERANCE_S

      ". Its timestamps start at #{source.start_time.round(1)}s instead of zero: remux it first " \
        '(ffmpeg -i IN.mkv -map 0 -c copy OUT.mkv), then run this on the result'
    end
    private_class_method :late_start

    def self.lost_video_data(source, output)
      return 'output turned the cover art into a video track' if output.covers.length < source.covers.length
      return nil if output.dolby_vision_streams >= source.dolby_vision_streams

      "output lost the video's Dolby Vision configuration (ffmpeg can't write it into this container)"
    end
    private_class_method :lost_video_data

    # Audio may legitimately grow (--keep-original-audio).
    def self.lost_streams(source, output)
      before = source.stream_counts
      after = output.stream_counts
      return "output has #{after[:audio]} audio stream(s), source has #{before[:audio]}" if after[:audio] < before[:audio]

      changed = %i[video subtitle attachment chapter].find { |kind| after[kind] != before[kind] }
      changed && "output has #{after[changed]} #{changed}(s), source has #{before[changed]}"
    end
    private_class_method :lost_streams

    def self.channel_change(source, output, layout)
      return nil unless layout.normalised

      primary = source.primary_track
      return nil if primary[:channels].to_i.zero?

      channels = output.audio_tracks[layout.normalised.index]&.fetch(:channels)
      return nil if channels.nil? || channels == primary[:channels]

      "normalised track has #{channels} channels, source has #{primary[:channels]}"
    end
    private_class_method :channel_change

    # Hidden, because the output sits in the library for the whole encode and
    # Plex or an *arr scanning the folder shouldn't see a half-written film.
    # A leftover from a killed run is reported by VideoFiles.leftover_temps.
    def self.safe_temp_path(original_path)
      dir = File.dirname(original_path)
      ext = File.extname(original_path)

      # Use secure random to avoid collisions
      suffix = "_neutraliser_#{SecureRandom.hex(8)}#{ext}"
      # The restamp prefixes this name again, so leave room for that too.
      basename = clip_name(File.basename(original_path, ext), MAX_NAME_BYTES - '.restamp-.'.bytesize - suffix.bytesize)
      File.join(dir, ".#{basename}#{suffix}")
    end

    # The longest file name the usual file systems take, in bytes.
    MAX_NAME_BYTES = 255

    # name cut to at most `bytes` bytes, never through the middle of a character. The temp and staged
    # names add to the file's own, which may already be near the limit.
    def self.clip_name(name, bytes)
      name.bytesize > bytes ? name.byteslice(0, bytes).scrub('') : name
    end

    def self.verify_file_integrity(file_path, source = Source.new(file_path))
      # Basic file integrity check
      return false unless File.exist?(file_path)
      return false if File.size(file_path) == 0

      # Probe via FFmpegWrapper so this runs through the same timeboxed
      # executor as every other subprocess call — this is checking a
      # freshly-written, possibly-truncated file, exactly the input most
      # likely to hang ffprobe indefinitely.
      begin
        !source.duration.nil?
      rescue Errno::ENOENT => e
        # ffprobe isn't installed/on PATH — an environment problem, not a
        # verdict on this file's integrity. Distinguish it from "corrupt
        # output" (which returns false above) rather than conflating both
        # under one silent false.
        raise FileManagerError, "Cannot verify file integrity - ffprobe not found: #{e.message}"
      rescue FFmpegTimeoutError, FFmpegError
        # Probe ran but timed out or errored on this specific file - treat
        # as corrupt/unverifiable output rather than an environment problem.
        false
      end
    end
  end
end
