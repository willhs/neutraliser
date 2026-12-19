require 'json'
require 'time'

module Neutraliser
  # Append-only JSONL ledger (.neutraliser-run-manifest.jsonl) for a directory
  # run. Records queued files up front and each file's outcome immediately so an
  # interrupted sweep can be resumed with --resume. Dry runs read an existing
  # manifest for --resume without writing anything.
  class RunManifest
    FILENAME = '.neutraliser-run-manifest.jsonl'.freeze

    attr_reader :path

    def self.for_directory(dir_path, profile:, replace:, dry_run: false, redo_done: false, logger: Neutraliser.logger)
      new(File.join(dir_path, FILENAME), profile: profile, replace: replace, writable: !dry_run, redo_done: redo_done,
                                         logger: logger)
    end

    def initialize(path, profile:, replace:, writable: true, redo_done: false, logger: Neutraliser.logger)
      @path = path
      @profile = profile
      @replace = replace
      @writable = writable
      @redo_done = redo_done
      @logger = logger
    end

    def written_path
      @writable ? @path : nil
    end

    def pending(video_files, resume: false)
      return [video_files, 0] unless resume

      entries = load_entries
      pending_files = video_files.reject do |file_path|
        terminal?(entries[File.expand_path(file_path).scrub])
      end
      [pending_files, video_files.length - pending_files.length]
    end

    def queue(files)
      return unless @writable

      files.each { |file_path| append(file: file_path, status: 'queued') }
    end

    def record(result)
      return unless @writable

      append(
        file: result.file,
        status: result.status.to_s,
        reason: result.reason,
        message: result.message,
        normalization_type: result.mode&.label
      )
    end

    private

    def append(file:, status:, reason: nil, message: nil, normalization_type: nil)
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

      File.open(@path, 'a') { |manifest| manifest.puts(JSON.generate(entry)) }
    rescue StandardError => e
      @logger.log "Warning: Could not write run manifest entry (#{e.class}): #{e.message}"
    end

    def load_entries
      return {} unless File.exist?(@path)

      entries = {}
      File.foreach(@path) do |line|
        next if line.strip.empty?

        entry = JSON.parse(line)
        next unless entry['file'] && entry['status']

        entries[entry['file']] = entry
      rescue JSON::ParserError
        next
      end
      entries
    rescue StandardError => e
      @logger.log "Warning: Could not read run manifest '#{@path}': #{e.message}"
      {}
    end

    # Only a final outcome, reached by a run asking for the same thing.
    def terminal?(entry)
      return false unless entry && FileResult.final_reason?(entry['reason'])
      # An earlier run called these done, and this one was asked for more. SkipDecider
      # decides, on one probe, so a file this redo already did isn't done twice.
      return false if @redo_done && FileResult.done_reason?(entry['reason'])

      entry['profile'] == @profile[:name] && entry['target_lufs'] == @profile[:lufs] && entry['replace'] == @replace
    end
  end
end
