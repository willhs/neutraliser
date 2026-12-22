require 'fileutils'
require 'securerandom'
require_relative 'file_manager'

module Neutraliser
  class LocalStager
    STAGING_DIR = File.join(ENV['TMPDIR'] || '/tmp', 'neutraliser_staging').freeze

    def initialize(enabled:, staging_dir: STAGING_DIR)
      @enabled = enabled
      @staging_dir = staging_dir
      prepare_staging_dir if @enabled
    end

    # Stages `file_path` in (or passes it through untouched when staging is
    # off), yields the working path, and guarantees cleanup of any staged
    # copy in an ensure - regardless of how the block exits (normal return,
    # early return, or exception). If staging itself fails, working_path
    # never diverges from file_path, so cleanup is correctly skipped.
    def with_working_copy(file_path)
      working_path = file_path
      working_path = stage_in(file_path) if @enabled
      yield working_path
    ensure
      cleanup(working_path) if @enabled && working_path != file_path
    end

    # Owns the replace x staging commit matrix: staged output always goes
    # back via stage_out+cleanup; unstaged output is renamed from its temp name
    # over the original, or onto the copy's own name, once it has been verified.
    # before_publish runs immediately before the rename, after any copy back.
    def commit(output_path, destination, replace:, &before_publish)
      if @enabled
        stage_out(output_path, destination, &before_publish)
        cleanup(output_path)
      else
        before_publish&.call
        replace ? FileManager.atomic_replace(output_path, destination) : FileManager.publish(output_path, destination)
      end
    end

    # Staged copies and outputs a killed run (SIGKILL, power loss) left behind, or a running one is using.
    def leftovers
      return [] unless @enabled

      Dir.children(@staging_dir).sort.map { |name| File.join(@staging_dir, name) }
    end

    def stage_in(remote_path)
      ext = File.extname(remote_path)
      suffix = "_#{SecureRandom.hex(6)}#{ext}"
      basename = FileManager.clip_name(File.basename(remote_path, ext), FileManager::MAX_NAME_BYTES - suffix.bytesize)
      local_path = File.join(@staging_dir, "#{basename}#{suffix}")

      copied = false
      Neutraliser.logger.log "  Staging in: #{remote_path} -> #{local_path}"
      FileUtils.cp(remote_path, local_path)
      copied = true
      local_path
    ensure
      FileUtils.rm_f(local_path) if local_path && !copied
    end

    def stage_out(local_path, remote_destination, &)
      Neutraliser.logger.log "  Staging out: #{local_path} -> #{remote_destination}"
      FileManager.atomic_copy(local_path, remote_destination, &)
    end

    def cleanup(local_path)
      FileUtils.rm_f(local_path)
    end

    private

    # The default lives under a shared /tmp on Linux. Whoever controls this
    # directory can swap the working copy, and we'd then publish their file
    # over the original.
    def prepare_staging_dir
      FileUtils.mkdir_p(@staging_dir, mode: 0o700)
      raise FileManagerError, "staging directory #{@staging_dir} is not owned by this user" unless File.owned?(@staging_dir)

      File.chmod(0o700, @staging_dir)
    end
  end
end
