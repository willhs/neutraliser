require 'spec_helper'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'stringio'

# A stranger's first run: from a clone to a first result, and what each wrong turn says to do next.
RSpec.describe 'The first run' do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = File.realpath(dir)
      example.run
    end
  end

  def at(name) = File.join(@dir, name)

  def repo = File.expand_path('..', __dir__)

  # What the user reads: stdout, stderr and a Thor error's message.
  def said(*args)
    out = StringIO.new
    real = [$stdout, $stderr]
    $stdout = $stderr = out
    begin
      Neutraliser::CLI.start(args)
    rescue Thor::Error => e
      out.puts e.message
    rescue SystemExit => e
      out.puts "exit #{e.status}"
    ensure
      $stdout, $stderr = real
    end
    out.string
  end

  context 'bin/setup' do
    # A PATH holding only the named tools, each a stub that records what it was asked.
    def tools(ruby: '3.3.0', **present)
      bin = at('bin')
      FileUtils.mkdir_p(bin)
      stub_tool(bin, 'ruby', ruby_stub(ruby)) if ruby
      present.each { |name, body| stub_tool(bin, name.to_s, body) }
      %w[dirname].each { |name| File.symlink("/usr/bin/#{name}", File.join(bin, name)) }
      bin
    end

    # Answers `-e` as that Ruby version would, using the real interpreter.
    def ruby_stub(version)
      "exec #{RbConfig.ruby} -e 'Object.send(:remove_const, :RUBY_VERSION); RUBY_VERSION = \"#{version}\"; " \
        "eval ARGV[0]' -- \"$2\" 2>/dev/null"
    end

    def stub_tool(bin, name, body)
      File.write(File.join(bin, name), "#!/bin/sh\n#{body}\n")
      File.chmod(0o755, File.join(bin, name))
    end

    def bundle_stub(install_status: 0)
      "echo \"$*\" >> #{at('bundle.log')}\n[ \"$1\" = install ] && exit #{install_status}\nexit 0"
    end

    def setup(path)
      script = at('clone/bin/setup')
      FileUtils.mkdir_p(File.dirname(script))
      FileUtils.cp(File.join(repo, 'bin/setup'), script)
      Open3.capture2e({ 'PATH' => path }, '/bin/sh', script, unsetenv_others: true)
    end

    let(:everything) { { bundle: bundle_stub, ffmpeg: 'exit 0', ffprobe: 'exit 0' } }

    it 'installs only what running needs, inside the clone, and says what to try' do
      out, status = setup(tools(**everything))

      expect(status).to be_success, out
      expect(File.readlines(at('bundle.log'), chomp: true))
        .to eq(['config set --local path vendor/bundle', 'config set --local without development:test', 'install'])
      expect(out).to include('bundle exec neutraliser process --dry-run')
    end

    it 'says how to get Ruby when there is none, or it is too old, and installs nothing' do
      out, status = setup(tools(ruby: nil, **everything))
      expect(status).not_to be_success
      expect(out).to include('ruby not found', 'brew install ruby', 'Docker')

      FileUtils.rm_rf(at('bin'))
      out, status = setup(tools(ruby: '2.6.10', **everything))
      expect(status).not_to be_success
      expect(out).to include('needs Ruby 3.2 or newer', 'is 2.6.10', 'brew install ruby')
      expect(File).not_to exist(at('bundle.log'))
    end

    it 'names a missing tool and how to install it' do
      out, status = setup(tools(**everything.except(:ffprobe)))
      expect(status).not_to be_success
      expect(out).to include('ffprobe not found', 'brew install ffmpeg')

      FileUtils.rm_rf(at('bin'))
      out, status = setup(tools(**everything.except(:bundle)))
      expect(status).not_to be_success
      expect(out).to include('bundle not found', 'gem install bundler')
    end

    it 'names the compiler when the install fails' do
      out, status = setup(tools(**everything, bundle: bundle_stub(install_status: 5)))

      expect(status).not_to be_success
      expect(out).to include('xcode-select --install', 'build-essential')
      expect(out).not_to include('Ready')
    end
  end

  context 'bin/neutraliser' do
    it 'says to run bin/setup when the gems are not there, instead of a stack trace' do
      env = { 'GEM_HOME' => at('no-gems'), 'GEM_PATH' => at('no-gems'), 'RUBYOPT' => nil, 'RUBYLIB' => nil,
              'BUNDLE_GEMFILE' => nil, 'BUNDLE_BIN_PATH' => nil, 'BUNDLER_SETUP' => nil }
      out, status = Open3.capture2e(env, RbConfig.ruby, File.join(repo, 'bin/neutraliser'), '--help')

      expect(status).not_to be_success
      expect(out).to include('run `bin/setup`', 'bundle exec neutraliser')
      expect(out.lines.size).to eq(1)
    end
  end

  context 'with a mistake on the command line' do
    it 'names a mistyped option wherever it is' do
      expect(said('film.mkv', '--dryrun')).to include("unknown option '--dryrun'", 'help process')
      expect(said('process', '--profil', 'night', 'film.mkv')).to include("unknown option '--profil'")
    end

    it 'says one path at a time, as a shell glob gives several' do
      expect(said('a.mkv', 'b.mkv')).to include('one file or folder, not 2', 'Give the folder')
    end

    it 'says what to give when there is no path' do
      expect(said('process')).to include('give a video file or a folder', '--dry-run movie.mkv')
    end

    it 'says what to check for a path that is not there, or a file that cannot be read' do
      File.write(at('broken.mkv'), 'not a video')

      expect(said(at('my film.mkv'))).to include('does not exist', 'quote a name that has spaces', '/media/')
      expect(said(at('broken.mkv'))).to include('Unreadable:', 'Check that it plays')
    end

    it 'refuses a negative tolerance' do
      expect(said('film.mkv', '--tolerance', '-3')).to include('--tolerance is in LU and cannot be negative')
    end

    it 'says which types a folder is searched for' do
      File.write(at('show.ts'), 'x')

      expect(said(@dir, '--dry-run')).to include('No video files found', '.mkv', 'remux', 'Supported files')
    end

    it 'gives the remux command for a recording it cannot read' do
      File.write(at("Show's 1.ts"), 'x')

      expect(said(at("Show's 1.ts")))
        .to include("ffmpeg -i #{@dir}/Show\\'s\\ 1.ts -map 0:v -map 0:a -c copy #{@dir}/Show\\'s\\ 1.mkv")
      expect(Neutraliser::VideoFiles.remux_hint('notes.txt')).to be_nil
    end
  end

  context 'with a Plex server that cannot be used' do
    around do |example|
      saved = ENV.to_h.slice('PLEX_TOKEN', 'PLEX_SERVER_URL')
      %w[PLEX_TOKEN PLEX_SERVER_URL].each { |key| ENV.delete(key) }
      example.run
      ENV.update(saved)
    end

    def analyze(url) = said('analyze-plex', '--token', 'x', '--server-url', url)

    it 'says where it looked and which flag changes that' do
      closed = TCPServer.new('127.0.0.1', 0)
      port = closed.addr[1]
      closed.close

      expect(analyze("http://127.0.0.1:#{port}"))
        .to include("Can't reach Plex at http://127.0.0.1:#{port}", '--server-url')
    end

    it 'points at the token when Plex refuses it' do
      server = TCPServer.new('127.0.0.1', 0)
      thread = Thread.new do
        client = server.accept
        client.gets
        client.write "HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        client.close
      end

      expect(analyze("http://127.0.0.1:#{server.addr[1]}")).to include('401', 'Check the token')
      thread.join(5)
      server.close
    end
  end

  context 'with real media', :real_ffmpeg do
    before { skip 'ffmpeg/ffprobe not available on PATH' unless system('which ffmpeg ffprobe > /dev/null 2>&1') }

    def quiet_clip(name)
      _, status = Open3.capture2e('ffmpeg', '-v', 'error', '-f', 'lavfi', '-i', 'testsrc=size=160x120:rate=25',
                                  '-f', 'lavfi', '-i', 'anoisesrc=color=pink:amplitude=0.03', '-t', '4',
                                  '-c:v', 'mpeg2video', '-c:a', 'aac', at(name))
      expect(status).to be_success
      at(name)
    end

    it 'says it is measuring and writing, and that a dry run changed nothing' do
      path = quiet_clip('movie.mkv')

      dry = said(path, '--dry-run')
      expect(dry).to include('Measuring loudness', 'Dry run: no media was changed')
      expect(Dir.glob(at('*.mkv'))).to eq([path])

      real = said(path, '--no-cache')
      expect(real).to include('Measuring loudness', 'Writing the new audio track', 'Saved:')
      expect(real).not_to include('Dry run:')
    end

    it 'levels what the printed remux command makes' do
      version = Neutraliser::FFmpegWrapper.version
      # CI's static ffmpeg 4.2.2 build segfaults inside libavformat/mpegts.c right after SDT tag 0x48
      # on every .ts/.m2ts input, including ffprobe and `-f null -`.
      skip 'ffmpeg < 4.3: CI static 4.2.2 segfaults reading MPEG-TS SDT (tag 0x48)' if version && (version <=> [4, 3]).negative?

      command = Neutraliser::VideoFiles.remux_hint(quiet_clip('My Show.ts'))[/ffmpeg .*/]

      out, status = Open3.capture2e("#{command} -v error", chdir: '/')

      expect(status).to be_success, out
      expect(said(at('My Show.mkv'))).to include('Saved:', 'failed=0')
    end
  end
end
