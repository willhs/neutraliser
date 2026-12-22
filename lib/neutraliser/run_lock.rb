module Neutraliser
  # One run at a time per lock file. An flock(2) lock belongs to the open file,
  # so the kernel drops it when the process dies: no stale lock to reclaim
  # after a killed run, and it works across containers sharing the lock file's
  # filesystem (a PID in a lock dir does not).
  class RunLock
    class Busy < StandardError; end
    class Unavailable < StandardError; end

    # What a lock file may hold: nothing, or the process id a run wrote.
    PID_ONLY = /\A\d{0,20}\n?\z/

    def self.hold(path)
      file = open_lock_file(path)
      unless file.flock(File::LOCK_EX | File::LOCK_NB)
        owner = file.read(32).to_s.strip
        raise Busy, "another run holds #{path}#{" (pid #{owner})" unless owner.empty?}"
      end

      # Taking the lock empties the file, so --lock-file naming a film (a typo) must stop here.
      unless PID_ONLY.match?(file.read(32).to_s)
        raise Unavailable, "#{path} is not a lock file (it holds something other than a process id), so it was " \
                           'left as it is; give --lock-file a new name'
      end

      file.rewind
      file.truncate(0)
      file.write(Process.pid.to_s)
      file.flush
      yield
    ensure
      file&.close
    end

    def self.open_lock_file(path)
      File.open(path, File::RDWR | File::CREAT, 0o644)
    rescue SystemCallError => e
      raise Unavailable, "can't open lock file #{path}: #{SystemCallError.new(nil, e.errno).message}"
    end
    private_class_method :open_lock_file
  end
end
