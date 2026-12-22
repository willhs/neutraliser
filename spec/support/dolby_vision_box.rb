# Adds a Dolby Vision profile 8.1 configuration box (dvvC) to the video sample entry of an MP4 whose
# moov comes last, so no chunk offset moves. ffmpeg cannot make one without real Dolby Vision metadata.
module DolbyVisionBox
  PATH = %w[moov trak mdia minf stbl stsd].freeze
  RECORD = [1, 0, 8 << 1, (1 << 3) | 0b101, 1 << 4].pack('C5') + ("\0" * 19)

  def self.add(path)
    data = File.binread(path)
    from = 0
    to = data.bytesize
    parents = PATH.map do |name|
      at, size = find(data, from, to, name)
      from = at + (name == 'stsd' ? 16 : 8)
      to = at + size
      at
    end
    entry_size = data.byteslice(from, 4).unpack1('N')
    box = [RECORD.bytesize + 8].pack('N') + "dvvC#{RECORD}".b
    [*parents, from].each { |at| data[at, 4] = [data.byteslice(at, 4).unpack1('N') + box.bytesize].pack('N') }
    File.binwrite(path, data.byteslice(0, from + entry_size) + box + data.byteslice((from + entry_size)..))
  end

  def self.find(data, from, limit, name)
    while from < limit
      size, type = data.byteslice(from, 8).unpack('Na4')
      return [from, size] if type == name

      from += size
    end
    raise "no #{name} box"
  end
end
