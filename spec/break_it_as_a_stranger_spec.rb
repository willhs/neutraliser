require 'spec_helper'
require 'fileutils'
require 'open3'
require 'stringio'
require 'timeout'
require_relative 'support/dolby_vision_box'

# Regressions for the bugs found by trying to break the tool as a stranger would
# (docs/research/0012-break-it-as-a-stranger), and for what fixing them could have broken.
RSpec.describe 'Breaking it as a stranger would (research 0012)' do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = File.realpath(dir)
      example.run
    end
  end

  def at(name) = File.join(@dir, name)

  # [output, exit status] of the real CLI.
  def run_cli(*args)
    out = StringIO.new
    real = [$stdout, $stderr]
    $stdout = $stderr = out
    status = 0
    begin
      Neutraliser::CLI.start(['process', *args])
    rescue SystemExit => e
      status = e.status
    end
    [out.string, status]
  ensure
    $stdout, $stderr = real
  end

  def run!(*cmd)
    out, status = Open3.capture2e(*cmd)
    raise "#{cmd.first(3).join(' ')} failed: #{out}" unless status.success?

    out
  end

  def ffmpeg!(*args) = run!('ffmpeg', '-v', 'error', '-y', *args)

  def probe(path, entries, *args)
    run!('ffprobe', '-v', 'error', *args, '-show_entries', entries, '-of', 'csv=p=0', path).split
  end

  def quiet_noise = 'anoisesrc=color=pink:amplitude=0.03:sample_rate=48000'

  # A quiet clip: far enough under target that a run always has something to do.
  def clip(name, seconds: 4, audio: %w[-c:a aac], video: %w[-c:v libx264 -preset ultrafast])
    ffmpeg!('-f', 'lavfi', '-i', 'testsrc=size=160x120:rate=25', '-f', 'lavfi', '-i', quiet_noise,
            '-t', seconds.to_s, *video, *audio, at(name))
    at(name)
  end

  def duration(path) = Neutraliser::Source.new(path).duration

  def film_with_cover_and_font
    bare = clip('bare.mkv')
    ffmpeg!('-f', 'lavfi', '-i', 'color=red:s=200x300', '-frames:v', '1', at('cover.jpg'))
    File.write(at('font.ttf'), 'not really a font')
    ffmpeg!('-i', bare, '-map', '0', '-c', 'copy',
            '-attach', at('cover.jpg'), '-metadata:s:t:0', 'mimetype=image/jpeg', '-metadata:s:t:0', 'filename=cover.jpg',
            '-attach', at('font.ttf'), '-metadata:s:t:1', 'mimetype=application/x-truetype-font',
            '-metadata:s:t:1', 'filename=font.ttf', at('film.mkv'))
    expect(Neutraliser::Source.new(at('film.mkv'))).to be_attached_picture
    at('film.mkv')
  end

  def cover_bytes(path)
    index = Neutraliser::Source.new(path).covers.first[:video_index]
    ffmpeg!('-i', path, '-map', "0:v:#{index}", '-c', 'copy', '-f', 'image2', '-update', '1', at('extracted.jpg'))
    File.binread(at('extracted.jpg'))
  end

  context 'when no media is needed' do
    # rm_rf on whatever folder the user names. demo/README says "wiped"; --help and the script's header don't.
    %w[run ab].each do |script|
      it "demo/#{script}.rb leaves what was already in --work-dir alone" do
        FileUtils.mkdir_p([at('empty-library'), at('my-folder')])
        File.write(at('my-folder/holiday.txt'), 'mine')
        Open3.capture2e(RbConfig.ruby, File.expand_path("../demo/#{script}.rb", __dir__),
                        '--source', at('empty-library'), '--work-dir', at('my-folder'))

        expect(File.exist?(at('my-folder/holiday.txt'))).to be(true)
      end
    end

    it '--lock-file refuses a file that is not a lock file' do
      File.binwrite(at('film.mkv'), 'a whole film')

      expect { run_cli('--dry-run', '--lock-file', at('film.mkv'), at('missing.mkv')) }
        .not_to(change { File.binread(at('film.mkv')) })
    end

    it '--lock-file reuses the file an earlier run left, and one made with touch' do
      File.write(at('empty.lock'), '')
      File.write(at('old.lock'), "99999999\n")

      %w[empty.lock old.lock].each do |name|
        Neutraliser::RunLock.hold(at(name)) { expect(File.read(at(name))).to eq(Process.pid.to_s) }
      end
    end

    it 'keeps what two runs over one folder each recorded in the sidecar' do
      %w[a.avi b.avi].each { |name| File.write(at(name), name) }
      profile = Neutraliser::Profiles.get_profile('livingroom')
      first = Neutraliser::SkipDecider.new(@dir)
      second = Neutraliser::SkipDecider.new(@dir)
      first.mark_processed(at('a.avi'), profile)
      second.mark_processed(at('b.avi'), profile)
      later = Neutraliser::SkipDecider.new(@dir)
      expect(later.current_entry(at('b.avi'))).to include('profile' => 'livingroom')
      expect(later.current_entry(at('a.avi'))).to include('profile' => 'livingroom')
    end

    # `flock /media/tv neutraliser process /media/tv` holds the very lock a sidecar write asks for.
    it 'still writes the sidecar, without hanging, when something else holds the folder lock' do
      stub_const('Neutraliser::SkipDecider::LOCK_WAIT_S', 0.1)
      File.write(at('a.avi'), 'x')
      profile = Neutraliser::Profiles.get_profile('livingroom')

      File.open(@dir) do |held|
        held.flock(File::LOCK_EX)
        Timeout.timeout(5) { Neutraliser::SkipDecider.new(@dir).mark_processed(at('a.avi'), profile) }
      end

      expect(Neutraliser::SkipDecider.new(@dir).current_entry(at('a.avi'))).to include('profile' => 'livingroom')
    end

    it 'keeps every record when runs write one folder\'s sidecar at the same moment' do
      names = Array.new(4) { |run| Array.new(25) { |i| "#{run}-#{i}.avi" } }
      names.flatten.each { |name| File.write(at(name), name) }
      profile = Neutraliser::Profiles.get_profile('livingroom')
      runs = names.map do |mine|
        fork do
          decider = Neutraliser::SkipDecider.new(@dir)
          mine.each { |name| decider.mark_processed(at(name), profile) }
          exit!(0)
        end
      end
      runs.each { |pid| Process.wait(pid) }

      expect(JSON.parse(File.read(at('.neutraliser'))).size).to eq(100)
    end

    it 'treats a sidecar that is JSON of the wrong shape as unreadable, not as a reason to fail' do
      File.write(at('film.mkv'), 'x')

      ['[]', 'null', '{"film.mkv": 5}'].each do |content|
        File.write(at('.neutraliser'), content)
        expect(Neutraliser::SkipDecider.new(@dir).current_entry(at('film.mkv'))).to be_nil
      end
    end
  end

  context 'with what a run says' do
    # Thor::Error reaches the user as its message on stderr and exit 1.
    def said(*args)
      run_cli(*args).first
    rescue Thor::Error => e
      e.message
    end

    it 'answers a newcomer\'s first mistakes in words that help' do
      File.write(at('c.ts'), 'x')

      expect(said('--version')).to include("unknown option '--version'", 'neutraliser version')
      expect(said('--target-level', '18', at('c.ts'))).to include('between -70 and -5 LUFS, not 18 (did you mean -18?)')
      expect(said(at('c.ts'))).to include('not a supported video format (supported: .mp4 .mkv')
    end

    it 'names what a killed --local-stage run left in the staging folder' do
      staging = at('staging')
      stager = Neutraliser::LocalStager.new(enabled: true, staging_dir: staging)
      File.write(File.join(staging, 'film_abc123.mkv'), 'x')
      File.write(File.join(staging, '.film_abc123_neutraliser_0123456789abcdef.mkv'), 'x')
      allow(Neutraliser::LocalStager).to receive(:new).and_return(stager)

      out, = run_cli('--local-stage', '--dry-run', at('missing.mkv'))

      expect(out.scan('leftover staged file').size).to eq(2)
      expect(out).to include(File.join(staging, 'film_abc123.mkv'))
      expect(Dir.children(staging).size).to eq(2)
    end

    it 'names a symlinked folder it did not search' do
      FileUtils.mkdir_p([at('real'), at('library')])
      File.write(at('real/film.mkv'), 'x')
      File.symlink(at('real'), at('library/show'))

      out, = run_cli('--dry-run', at('library'))

      expect(out).to include("not searching a symlinked folder (run neutraliser on it directly): #{at('library/show')}")
      expect(Neutraliser::VideoFiles.under(at('library/show'))).to eq([at('library/show/film.mkv')])
    end
  end

  context 'with real media', :real_ffmpeg do
    before { skip 'ffmpeg/ffprobe not available on PATH' unless system('which ffmpeg ffprobe > /dev/null 2>&1') }

    # What ffmpeg itself does with these differs by release, and they were only reproduced on 7.1.
    def only_on_recent_ffmpeg
      version = Neutraliser::FFmpegWrapper.version
      skip 'reproduced on ffmpeg 7.1 only' if version && (version <=> [7, 1]).negative?
    end

    it 'keeps the Dolby Vision configuration of an MP4 on --replace' do
      only_on_recent_ffmpeg
      skip 'this ffmpeg has no libx265' unless run!('ffmpeg', '-v', 'error', '-encoders').include?('libx265')
      path = clip('film.mp4', video: %w[-pix_fmt yuv420p10le -c:v libx265 -tag:v hvc1 -x265-params log-level=none])
      DolbyVisionBox.add(path)
      dolby_vision = -> { probe(path, 'stream_side_data=dv_profile', '-select_streams', 'v:0').join }
      expect(dolby_vision.call).to include('8')
      out, status = run_cli('--replace', path)
      expect(status).to eq(0), out
      expect(out).to include('Replaced:')
      expect(dolby_vision.call).to include('8')
    end

    # ffmpeg writes no Dolby Vision box into QuickTime at any strictness, so the output check is what saves it.
    it 'keeps the original MOV when the rewrite would lose its Dolby Vision configuration' do
      only_on_recent_ffmpeg
      skip 'this ffmpeg has no libx265' unless run!('ffmpeg', '-v', 'error', '-encoders').include?('libx265')
      path = clip('film.mp4', video: %w[-pix_fmt yuv420p10le -c:v libx265 -tag:v hvc1 -x265-params log-level=none])
      DolbyVisionBox.add(path)
      File.rename(path, path = at('film.mov'))
      before = File.binread(path)
      out, status = run_cli('--replace', path)

      expect(out).to include("lost the video's Dolby Vision configuration")
      expect(status).to eq(1)
      expect(File.binread(path)).to eq(before)
    end

    it 'does not overwrite a _normalized file it did not make' do
      film = clip('film.mkv')
      theirs = clip('film_normalized.mkv', seconds: 2)
      before = File.binread(theirs)
      out, status = run_cli(film)

      expect(File.binread(theirs) == before).to be(true)
      expect(out).to include("neutraliser didn't make it")
      expect(status).to eq(1), out
    end

    # AVI takes no stamp, so the sidecar is what says the copy is ours.
    it 'still replaces its own unstamped copy, and keeps one that only the sidecar ever vouched for' do
      film = clip('film.avi', video: %w[-c:v mpeg4], audio: %w[-c:a libmp3lame])
      run_cli(film)
      expect(Neutraliser::Source.new(at('film_normalized.avi')).stamp).to be_nil
      expect(File).to exist(at('film_normalized.avi'))
      out, = run_cli('--target-level', '-18', film)
      expect(out).to include('Saved:')

      File.delete(at('.neutraliser'))
      out, = run_cli('--target-level', '-24', film)
      expect(out).to include("neutraliser didn't make it")
    end

    it 'does not discard a file swapped in while --local-stage copies the output back' do
      film = clip('film.mkv')
      upgrade = clip('upgrade.mkv', seconds: 8)
      allow(IO).to receive(:copy_stream).and_wrap_original do |copy, from, to, *rest|
        copy.call(from, to, *rest).tap do
          copying_back = to.respond_to?(:path) && File.dirname(to.path) == @dir
          File.rename(upgrade, film) if copying_back && File.exist?(upgrade)
        end
      end
      run_cli('--replace', '--local-stage', film)
      expect(File.exist?(upgrade)).to be(false)
      expect(duration(film)).to be_within(0.5).of(8)
    end

    it 'does not flatten the 5.1 part of a track that starts in stereo' do
      only_on_recent_ffmpeg
      parts = { 2 => '192k', 6 => '384k' }.map do |channels, rate|
        ffmpeg!('-f', 'lavfi', '-i', quiet_noise, '-t', '3', '-ac', channels.to_s, '-c:a', 'ac3', '-b:a', rate, at("#{channels}.ac3"))
        File.binread(at("#{channels}.ac3"))
      end
      File.binwrite(at('both.ac3'), parts.join)
      film = at('film.mkv')
      ffmpeg!('-f', 'lavfi', '-i', 'testsrc=size=160x120:rate=25:duration=6', '-i', at('both.ac3'),
              '-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'copy', film)
      surround = -> { probe(film, 'frame=channels', '-select_streams', 'a:0').count { |line| line.to_i == 6 } }
      expect(surround.call).to be > 50
      before = File.binread(film)

      # Found while measuring, and by the encode itself where nothing was measured (--fast).
      [%w[--replace], %w[--replace --fast --allow-dynamic]].each do |flags|
        out, status = run_cli(*flags, film)
        expect(out).to include('changes from 2 to 6 channels partway through')
        expect(status).to eq(0), out
        expect(File.binread(film) == before).to be(true)
      end
      expect(Dir.children(@dir).grep(/_neutraliser_/)).to be_empty
    end

    it 'keeps an MKV cover as a cover' do
      only_on_recent_ffmpeg
      film = film_with_cover_and_font
      cover = -> { cover_bytes(film) }
      before = cover.call
      out, = run_cli('--replace', film)
      expect(out).to include('Replaced:')

      written = Neutraliser::Source.new(film)
      expect(written.covers.map { |found| found[:tags] }).to contain_exactly(include('filename' => 'cover.jpg'))
      expect(written.stream_counts).to include(video: 2, attachment: 1)
      expect(cover.call).to eq(before)
      expect(probe(film, 'stream_tags=filename', '-select_streams', 't')).to eq(['font.ttf'])
    end

    # The tags are rewritten by a second stream copy when loudnorm does not do what was predicted.
    it 'keeps an MKV cover as a cover through a tag rewrite' do
      only_on_recent_ffmpeg
      film = film_with_cover_and_font
      stamp = Neutraliser::Stamp.now(profile: 'night', mode: 'dynamic', gain_db: nil, source_codec: 'aac',
                                     source_bitrate: nil, measured_i: nil, measured_tp: nil, measured_lra: nil)
      Neutraliser::FFmpegWrapper.send(:restamp, film, stamp)

      expect(Neutraliser::Source.new(film)).to be_attached_picture
      expect(Neutraliser::Source.new(film).stamp).to have_attributes(profile: 'night')
    end

    it 'looks again at a finished file that has since been replaced, under --resume' do
      film = clip('film.mkv')
      run_cli('--replace', '--resume', @dir)
      expect(Neutraliser::Source.new(film).stamp).not_to be_nil
      clip('film.mkv', seconds: 6)
      expect(Neutraliser::Source.new(film).stamp).to be_nil
      run_cli('--replace', '--resume', @dir)

      expect(Neutraliser::Source.new(film).stamp).not_to be_nil
      out, = run_cli('--replace', '--resume', @dir)
      expect(out).to include('skipping 1 completed file(s)')
    end

    it 'makes a new copy when the original has been replaced since the last one' do
      film = clip('film.mkv')
      run_cli(film)
      expect(duration(at('film_normalized.mkv'))).to be_within(0.5).of(4)
      clip('film.mkv', seconds: 8)
      run_cli(film)

      expect(duration(at('film_normalized.mkv'))).to be_within(0.5).of(8)
      out, = run_cli(film)
      expect(out).to include('Already processed')
    end

    # Milliseconds from the first video frame to the start of a tone that begins at 1 s.
    def tone_onset_ms(path)
      video = probe(path, 'packet=pts_time', '-select_streams', 'v:0', '-read_intervals', '%+1').map(&:to_f).min
      pcm, = Open3.capture2('ffmpeg', '-v', 'error', '-copyts', '-i', path, '-map', '0:a:0', '-ac', '1', '-ar', '48000',
                            '-af', 'aresample=async=1:first_pts=0', '-f', 'f32le', '-', binmode: true)
      samples = pcm.unpack('e*').map(&:abs)
      loud = samples.max * 0.3
      ((samples.index { |sample| sample > loud } / 48_000.0) - video) * 1000
    end

    %w[libmp3lame aac ac3].each do |encoder|
      it "keeps an AVI with #{encoder} audio in sync over two passes" do
        only_on_recent_ffmpeg
        film = at('film.avi')
        ffmpeg!('-f', 'lavfi', '-i', 'testsrc=size=160x120:rate=25:duration=5', '-f', 'lavfi', '-i',
                "sine=f=1000:d=5:r=48000,volume='if(gte(t,1),0.05,0.0005)':eval=frame", '-c:v', 'mpeg4', '-c:a', encoder, film)
        before = tone_onset_ms(film)

        %w[-20 -24].each do |target|
          out, = run_cli('--replace', '--target-level', target, film)
          expect(out).to include('Replaced:')
          expect(tone_onset_ms(film)).to be_within(3).of(before)
        end
      end
    end

    it 'keeps 16-bit FLAC at 16 bits' do
      only_on_recent_ffmpeg
      film = clip('film.mkv', audio: %w[-c:a flac -sample_fmt s16])
      bits = -> { probe(film, 'stream=bits_per_raw_sample', '-select_streams', 'a:0').first.to_i }
      expect(bits.call).to eq(16)
      out, = run_cli('--replace', film)

      expect(out).to include('Replaced:')
      expect(bits.call).to eq(16)
    end

    it 'leaves 24-bit FLAC at 24 bits' do
      film = clip('film.mkv', audio: %w[-c:a flac -sample_fmt s32])
      run_cli('--replace', film)

      expect(probe(film, 'stream=bits_per_raw_sample', '-select_streams', 'a:0').first.to_i).to eq(24)
    end

    it 'says why a file whose timestamps start late fails the check, and keeps it' do
      ffmpeg!('-copyts', '-itsoffset', '30', '-i', clip('zero.mkv'), '-c', 'copy', '-avoid_negative_ts', 'disabled', at('late.mkv'))
      before = File.binread(at('late.mkv'))
      out, = run_cli('--replace', at('late.mkv'))

      expect(out).to match(/timestamps start at 30\.0s instead of zero: remux it first/)
      expect(File.binread(at('late.mkv'))).to eq(before)
    end

    it 'keeps a private original private, in the output being written and in the copy' do
      film = clip('film.mkv')
      File.chmod(0o600, film)
      while_writing = nil
      allow(Neutraliser::FFmpegWrapper).to receive(:apply_normalization).and_wrap_original do |encode, source, output, *args, **options|
        encode.call(source, output, *args, **options).tap { while_writing = File.stat(output).mode & 0o777 }
      end
      mask = File.umask(0o022)
      begin
        run_cli(film)
      ensure
        File.umask(mask)
      end

      expect(while_writing).to eq(0o600)
      expect(File.stat(at('film_normalized.mkv')).mode & 0o777).to eq(0o600)
    end

    # The order of an MP4's top-level boxes.
    def boxes(path)
      data = File.binread(path)
      names = []
      at = 0
      while at < data.bytesize
        size, name = data.byteslice(at, 8).unpack('Na4')
        names << name
        break if size < 8

        at += size
      end
      names & %w[moov mdat]
    end

    it 'keeps a web-ready MP4 web-ready, and does not move the index of one that was not' do
      web = clip('web.mp4', video: %w[-c:v libx264 -preset ultrafast -movflags +faststart])
      plain = clip('plain.mp4')
      expect([boxes(web), boxes(plain)]).to eq([%w[moov mdat], %w[mdat moov]])

      [web, plain].each { |film| run_cli('--replace', film) }

      expect([boxes(web), boxes(plain)]).to eq([%w[moov mdat], %w[mdat moov]])
      expect(Neutraliser::Source.new(web).stamp).not_to be_nil
    end

    # 248 bytes of three-byte characters, so a cut by bytes alone would split one.
    [[], ['--local-stage']].each do |flags|
      it "processes a file whose name leaves no room for the temp suffix #{flags.join}" do
        film = clip("#{'映' * 81}x.mkv")
        out, = run_cli('--replace', *flags, film)

        expect(out).to include('Replaced:')
        expect(Neutraliser::Source.new(film).stamp).not_to be_nil
        expect(Dir.children(@dir).grep(/_neutraliser_/)).to be_empty
      end
    end

    it 'says at once that a copy of such a file cannot be named' do
      film = clip("#{'x' * 245}.mkv")
      out, status = run_cli(film)

      expect(out).to include("the copy's name would be longer than 255 bytes")
      expect(out).not_to include('Saved:')
      expect(status).to eq(1)
    end
  end
end
