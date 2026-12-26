require 'spec_helper'
require 'open3'
require 'ripper'

# Structural guards for mistakes this repository has made more than once.
# Each check below corresponds to a recurring failure mode in git history.
RSpec.describe 'repository hygiene' do
  let(:root) { File.expand_path('..', __dir__) }

  # Mistake: spec/examples.txt was untracked in 4150a50, re-tracked in 32596d8,
  # and untracked again in 6d44351.
  it 'tracks no gitignored files' do
    out, status = Open3.capture2('git', '-C', root, 'ls-files', '-ci', '--exclude-standard')
    skip 'not a git checkout' unless status.success?

    expect(out.lines.map(&:strip)).to be_empty
  end

  # Mistake: dotenv ran $(...) from .env in a media working directory (c8cf190).
  it 'never depends on or loads dotenv' do
    targets = %w[Gemfile Gemfile.lock neutraliser.gemspec] + Dir.glob(File.join(root, 'lib', '**', '*.rb')).map { |p| p.delete_prefix("#{root}/") }
    hits = targets.flat_map do |rel|
      path = File.join(root, rel)
      next [] unless File.file?(path)

      File.readlines(path).each_with_index.filter_map do |line, idx|
        next if line.lstrip.start_with?('#')

        "#{rel}:#{idx + 1}: #{line.strip}" if line.match?(/\bdotenv\b/i)
      end
    end

    expect(hits).to be_empty
  end

  # Mistake: shell interpolation in PlexAnalyzer (36811f5) and pre-release command audit (32241ab, c8cf190).
  # Uses Ripper.lex so backticks inside string literals or comments never false-positive.
  it 'uses no shell-invoking subprocess calls in lib/ or demo/' do
    files = Dir.glob(File.join(root, '{lib,demo}', '**', '*.rb'))
    single_string_open3 = /Open3\.(?:popen3|capture2e?|capture3)\s*\(\s*["'][^"']*\s[^"']*["']\s*\)/
    hits = files.flat_map do |path|
      rel = path.delete_prefix("#{root}/")
      source = File.read(path)
      token_hits = Ripper.lex(source).filter_map do |((line, _col), type, tok, _state)|
        if type == :on_backtick
          "#{rel}:#{line}: backtick/%x shell execution"
        elsif type == :on_ident && %w[system exec].include?(tok) && source.lines[line - 1].match?(/\b#{tok}\s*\(/)
          "#{rel}:#{line}: #{tok}(...) call"
        end
      end
      open3_hits = source.lines.each_with_index.filter_map do |line, idx|
        "#{rel}:#{idx + 1}: single-string Open3 call" if line.sub(/#.*/, '').match?(single_string_open3)
      end
      token_hits + open3_hits
    end

    expect(hits).to be_empty
  end

  # Mistake: direct File.write / File.open(..., 'w') truncated non-lock files (9ab735a) and caused
  # non-atomic writes (32241ab). All atomic writes go through FileManager.atomic_write.
  it 'avoids direct File.write and truncating File.open in lib/neutraliser/ outside FileManager' do
    allowlist = {
      'lib/neutraliser/file_manager.rb' => true,
      # User-requested standalone JSON report path, not a library/sidecar/lock file.
      'lib/neutraliser/plex_analyzer.rb' => true
    }
    truncating = /\bFile\.(?:write\s*\(|open\s*\([^)]*(?:['"]w|File::TRUNC))/
    hits = Dir.glob(File.join(root, 'lib', 'neutraliser', '**', '*.rb')).flat_map do |path|
      rel = path.delete_prefix("#{root}/")
      next [] if allowlist[rel]

      File.readlines(path).each_with_index.filter_map do |line, idx|
        code = line.sub(/#.*/, '')
        "#{rel}:#{idx + 1}: #{line.strip}" if code.match?(truncating)
      end
    end

    expect(hits).to be_empty
  end

  # Mistake: lint offenses crept in across CI runs (f8683a6, aebffec, 3054f52, 13e7193).
  # Keep .rubocop_todo.yml from silently growing.
  it 'does not widen .rubocop_todo.yml beyond its offense ceiling' do
    todo = File.read(File.join(root, '.rubocop_todo.yml'))
    total = todo.scan(/# Offense count: (\d+)/).flatten.map(&:to_i).sum

    expect(total).to be <= 205
  end

  # Mistake: 7.1 metering missed side channels when callers omitted channels:/side_channels
  # (26e0733, 0acf661, 32596d8). DialogueMeter collapses to mono (CENTRE_ONLY) and is the sole exception.
  it 'passes channels: or side_channels at every FFmpegWrapper.measure_loudness call in lib/' do
    files = Dir.glob(File.join(root, 'lib', 'neutraliser', '**', '*.rb'))
    hits = files.flat_map do |path|
      rel = path.delete_prefix("#{root}/")
      next [] if %w[lib/neutraliser/ffmpeg_wrapper.rb lib/neutraliser/dialogue_meter.rb].include?(rel)

      lines = File.readlines(path)
      lines.each_with_index.filter_map do |line, idx|
        next if line.lstrip.start_with?('#')
        next unless line.include?('measure_loudness(')

        snippet = lines[idx, 12].join
        "#{rel}:#{idx + 1}: measure_loudness called without channels:/side_channels" unless snippet.match?(/\bchannels:|side_channels\(/)
      end
    end

    expect(hits).to be_empty
  end
end
