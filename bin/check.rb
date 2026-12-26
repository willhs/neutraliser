# frozen_string_literal: true

require 'etc'
require 'open3'

# Unified check runner for neutraliser: RuboCop + all fast/hygiene specs + all
# :real_ffmpeg specs (parallelised across workers so the full suite finishes in
# under two minutes).
module CheckRunner
  StepResult = Struct.new(:name, :ok, :duration_s, :summary, :output, keyword_init: true)

  # Slowest :real_ffmpeg spec files first (longest-processing-time scheduling) so
  # parallel workers finish together instead of trailing on one long file.
  HEAVIEST_FIRST = %w[
    spec/sceptical_review_spec.rb
    spec/lra_target_spec.rb
    spec/ladder_real_spec.rb
    spec/recipe_and_rate_spec.rb
    spec/verify_level_real_spec.rb
    spec/seven_one_real_spec.rb
    spec/dolby_metadata_spec.rb
    spec/verify_level_gaps_real_spec.rb
    spec/dialogue_real_spec.rb
    spec/break_it_as_a_stranger_spec.rb
  ].freeze

  module_function

  def run(root: File.expand_path('..', __dir__), workers: default_workers)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    queue = build_queue(root)
    results = []
    mutex = Mutex.new

    threads = Array.new(workers) do
      Thread.new do
        loop do
          job = queue.pop(true)
          result = run_step(root, *job)
          mutex.synchronize { results << result }
        rescue ThreadError
          break
        end
      end
    end
    threads.each(&:join)

    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    report(results, elapsed)
  end

  def default_workers
    env_workers = ENV['NEUTRALISER_CHECK_WORKERS'].to_i
    return env_workers if env_workers.positive?

    [Etc.nprocessors, 6].min
  end

  def real_ffmpeg_specs(root)
    files = Dir.glob(File.join(root, 'spec', '**', '*_spec.rb'))
               .map { |path| path.delete_prefix("#{root}/") }
               .select { |rel| File.read(File.join(root, rel)).include?(':real_ffmpeg') }
    rank = HEAVIEST_FIRST.each_with_index.to_h
    files.sort_by { |rel| [rank.fetch(rel, HEAVIEST_FIRST.size), rel] }
  end

  def build_queue(root)
    queue = Queue.new
    queue << ['rubocop', %w[bundle exec rubocop --cache false --format simple]]
    queue << ['rspec-fast', ['bundle', 'exec', 'rspec', '--tag', '~real_ffmpeg', '--format', 'progress']]
    real_ffmpeg_specs(root).each do |spec_file|
      queue << ["real:#{File.basename(spec_file)}",
                ['bundle', 'exec', 'rspec', '--tag', 'real_ffmpeg', spec_file, '--format', 'progress']]
    end
    queue
  end

  def run_step(root, name, cmd)
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    output, status = Open3.capture2e(*cmd, chdir: root)
    duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
    StepResult.new(name: name, ok: status.success?, duration_s: duration,
                   summary: summarize(output, status.success?), output: output)
  end

  def summarize(output, passed)
    line = output.lines.reverse.find { |l| l.match?(/examples?,|files? inspected/) }&.strip
    line || (passed ? 'ok' : 'failed')
  end

  def report(results, elapsed)
    sorted = results.sort_by(&:name)
    sorted.each do |res|
      tag = res.ok ? 'PASS' : 'FAIL'
      puts format('[%s] %-38s %5.1fs  %s', tag, res.name, res.duration_s, res.summary)
    end

    failures = sorted.reject(&:ok)
    failures.each do |res|
      warn "\n=== FAILURE: #{res.name} ==="
      warn res.output
    end

    puts format("\nTotal: %d checks, %d failed in %.1fs", sorted.size, failures.size, elapsed)
    failures.empty? ? 0 : 1
  end
end

exit CheckRunner.run if $PROGRAM_NAME == __FILE__
