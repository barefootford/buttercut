# frozen_string_literal: true

require 'spec_helper'
require 'nokogiri'
require 'tempfile'
require_relative '../../lib/buttercut/export'

# End-to-end coverage of the Export entrypoint the cut skill shells out to:
# cut YAML + library.yaml → editor XML. Runs real ffprobe over the small
# committed fixture clips (23.976 fps, 1280x720, 48 kHz, no embedded timecode),
# so the numbers below are real frame math: at 23.976 a 2.0s trim rounds to
# 48 frames (1001/500s) and a 1.0s in-point to 24 frames (1001/1000s).
RSpec.describe Export do
  let(:clip_a) { fixture_media('MVI_0309_720p.mov') } # 4.202s
  let(:clip_b) { fixture_media('MVI_0323_720p.mov') } # 6.044s

  def perform(cut_path, out_path, editor: 'fcpx')
    silence_stdout do
      described_class.perform(roughcut_path: cut_path, output_path: out_path, editor: editor)
    end
  end

  def parse(path) = Nokogiri::XML(File.read(path))

  # A real PNG for image-clip examples, generated once — nothing large enters git.
  before(:context) do
    @stills_dir = Dir.mktmpdir('export-spec-stills')
    @still_path = File.join(@stills_dir, 'title card.png')
    ok = system(MediaTools.ffmpeg, '-y', '-f', 'lavfi', '-i', 'color=c=red:size=320x180',
                '-frames:v', '1', @still_path, out: File::NULL, err: File::NULL)
    raise "Could not generate still fixture with ffmpeg" unless ok && File.exist?(@still_path)
  end

  after(:context) { FileUtils.remove_entry(@stills_dir) }

  describe 'argument validation' do
    it 'requires roughcut_path, output_path, and editor' do
      expect { described_class.new(roughcut_path: nil, output_path: 'o.xml', editor: 'fcpx') }
        .to raise_error(ArgumentError, /roughcut_path/)
      expect { described_class.new(roughcut_path: 'c.yaml', output_path: '', editor: 'fcpx') }
        .to raise_error(ArgumentError, /output_path/)
      expect { described_class.new(roughcut_path: 'c.yaml', output_path: 'o.xml', editor: nil) }
        .to raise_error(ArgumentError, /editor/)
    end

    it 'rejects an unknown editor by name' do
      expect { described_class.new(roughcut_path: 'c.yaml', output_path: 'o.xml', editor: 'avid') }
        .to raise_error(ArgumentError, /Unknown editor 'avid'/)
    end

    it 'accepts editor names case-insensitively' do
      expect { described_class.new(roughcut_path: 'c.yaml', output_path: 'o.xml', editor: 'FCPX') }
        .not_to raise_error
    end
  end

  describe 'input errors' do
    it 'raises when the rough cut file does not exist' do
      cut = { 'clips' => [] }
      within_export_sandbox(cut: cut, media: [clip_a]) do |_cut_path, out|
        expect { perform('libraries/export-sandbox/cuts/nope.yaml', out) }
          .to raise_error(/Rough cut file not found/)
      end
    end

    it 'raises when the cut path is not inside libraries/<name>/cuts' do
      Dir.mktmpdir do |dir|
        stray = File.join(dir, 'cut.yaml')
        File.write(stray, { 'clips' => [] }.to_yaml)
        expect { perform(stray, File.join(dir, 'out.xml')) }
          .to raise_error(/Could not extract library name/)
      end
    end

    it 'extracts the library name from a Windows backslash cut path' do
      export = Export.new(roughcut_path: 'x.yaml', output_path: 'x.xml', editor: 'fcpx')
      name = export.send(:library_name, 'C:\\Users\\andrew\\buttercut\\libraries\\my-lib\\cuts\\cut.yaml')
      expect(name).to eq('my-lib')
    end

    it 'raises when the library.yaml is missing' do
      cut = { 'clips' => [] }
      within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
        File.delete('libraries/export-sandbox/library.yaml')
        expect { perform(cut_path, out) }.to raise_error(/Library file not found/)
      end
    end
  end

  describe 'clip building' do
    it 'maps in/out points to source trim and timeline duration' do
      cut = { 'clips' => [
        { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => '00:00:00', 'out_point' => '00:00:02' },
        { 'source_file' => 'MVI_0323_720p.mov', 'in_point' => '00:00:01', 'out_point' => '00:00:03' }
      ] }
      within_export_sandbox(cut: cut, media: [clip_a, clip_b]) do |cut_path, out|
        perform(cut_path, out)
        clips = parse(out).xpath('//spine/asset-clip')

        expect(clips.length).to eq(2)
        expect(clips[0]['duration']).to eq('1001/500s')  # 2.0s → 48 frames
        expect(clips[1]['offset']).to eq('1001/500s')    # placed right after clip 1
        expect(clips[1]['start']).to eq('1001/1000s')    # 1.0s in-point → 24 frames
        expect(clips[1]['duration']).to eq('1001/500s')
      end
    end

    # library.yaml written under an ASCII locale stores a non-ASCII path as
    # `!binary`; the cut names the same clip in UTF-8. Same bytes must match.
    it 'matches a cut against a library path stored as !binary' do
      Dir.mktmpdir do |dir|
        clip = File.join(dir, 'clip—one.mov')
        FileUtils.cp(clip_a, clip)
        cut = { 'clips' => [{ 'source_file' => 'clip—one.mov', 'in_point' => 0, 'out_point' => 2 }] }

        within_export_sandbox(cut: cut, media: [clip.b]) do |cut_path, out|
          expect(File.read('libraries/export-sandbox/library.yaml')).to include('!binary')

          stderr = capture_stderr { perform(cut_path, out) }

          expect(stderr).not_to include('Source file not found')
          expect(parse(out).xpath('//spine/asset-clip').length).to eq(1)
        end
      end
    end

    it 'accepts bare numeric and decimal-second in/out points' do
      cut = { 'clips' => [
        { 'source_file' => 'MVI_0323_720p.mov', 'in_point' => '00:00:01.5', 'out_point' => 4 }
      ] }
      within_export_sandbox(cut: cut, media: [clip_b]) do |cut_path, out|
        perform(cut_path, out)
        clip = parse(out).at_xpath('//spine/asset-clip')

        expect(clip['start']).to eq('3003/2000s')   # 1.5s → 36 frames
        expect(clip['duration']).to eq('1001/400s') # 2.5s → 60 frames
      end
    end

    it 'passes mute through so the clip is silenced outright' do
      cut = { 'clips' => [
        { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 2, 'mute' => true }
      ] }
      within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
        perform(cut_path, out)
        volume = parse(out).at_xpath('//spine/asset-clip/adjust-volume')

        expect(volume['amount']).to eq('-96')
      end
    end

    # Neither way of writing a backwards clip shows up in the export: out == in
    # wrote duration="0s" (a clip the editors import as nothing), and out < in
    # lost its sign in the unsigned fraction parsing downstream and came back
    # POSITIVE — a clip quietly playing footage nobody asked for.
    it 'refuses a zero-length clip instead of exporting duration="0s"' do
      cut = { 'clips' => [
        { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => '00:00:02', 'out_point' => '00:00:02' }
      ] }
      within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
        expect { perform(cut_path, out) }.to raise_error(
          /Clip 'MVI_0309_720p\.mov' has out_point "00:00:02" at or before in_point "00:00:02"/
        )
        expect(File.exist?(out)).to be(false)
      end
    end

    it 'refuses a backwards clip instead of exporting it as positive-length' do
      cut = { 'clips' => [
        { 'source_file' => 'MVI_0323_720p.mov', 'in_point' => 3, 'out_point' => 1 }
      ] }
      within_export_sandbox(cut: cut, media: [clip_b]) do |cut_path, out|
        expect { perform(cut_path, out) }.to raise_error(
          /Clip 'MVI_0323_720p\.mov' has out_point 1 at or before in_point 3.*end after it starts/m
        )
        expect(File.exist?(out)).to be(false)
      end
    end

    # One clip per spelling, in order, so a whole vocabulary costs one export.
    def mute_volumes(spellings)
      cut = { 'clips' => spellings.map do |written|
        { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 2, 'mute' => written }
      end }
      within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
        perform(cut_path, out)
        amounts = parse(out).xpath('//spine/asset-clip/adjust-volume').map { |volume| volume['amount'] }
        expect(amounts.length).to eq(spellings.length)
        amounts
      end
    end

    # `mute: "false"` is what a hand-written cut YAML produces when the word is
    # quoted, and every string is truthy in Ruby — the clip used to come back
    # silent because its author wrote down that it shouldn't be.
    it 'reads a false mute as not muted, however the cut YAML spells it' do
      spellings = [false, 'false', 'False', 'no', 'NO', 'off', 'Off', '0', 0, '']

      mute_volumes(spellings).each_with_index do |amount, index|
        expect(amount).to eq('-13.1'), "mute: #{spellings[index].inspect} silenced the clip"
      end
    end

    # The same vocabulary settings.yaml flags use (Settings.truthy?).
    it 'mutes for every spelling of true' do
      spellings = [true, 'true', 'True', 'yes', 'on', 1, '1']

      mute_volumes(spellings).each_with_index do |amount, index|
        expect(amount).to eq('-96'), "mute: #{spellings[index].inspect} left the clip audible"
      end
    end

    # `speed` is a percent of normal: the in/out span plays faster or slower,
    # filling less or more of the timeline. 2.0s of source at 200% is 1.0s —
    # 24 frames at 23.976.
    it 'passes speed through so the clip plays its span faster' do
      cut = { 'clips' => [
        { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 2, 'speed' => 200 },
        { 'source_file' => 'MVI_0323_720p.mov', 'in_point' => 0, 'out_point' => 1 }
      ] }
      within_export_sandbox(cut: cut, media: [clip_a, clip_b]) do |cut_path, out|
        perform(cut_path, out)
        clips = parse(out).xpath('//spine/asset-clip')

        expect(clips[0]['duration']).to eq('1001/1000s')
        expect(clips[0].at_xpath('timeMap')).not_to be_nil
        expect(clips[1]['offset']).to eq('1001/1000s')
        expect(clips[1].at_xpath('timeMap')).to be_nil
      end
    end

    it 'reads speed written as a quoted number or a percent' do
      cut = { 'clips' => ['50', '50%', 50.0].map do |written|
        { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 1, 'speed' => written }
      end }
      within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
        perform(cut_path, out)
        durations = parse(out).xpath('//spine/asset-clip').map { |clip| clip['duration'] }

        expect(durations).to eq(['1001/500s'] * 3) # 1.0s at half speed → 2.0s
      end
    end

    it 'treats speed 100 as normal speed' do
      cut = { 'clips' => [
        { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 2, 'speed' => 100 }
      ] }
      within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
        perform(cut_path, out)

        expect(parse(out).at_xpath('//timeMap')).to be_nil
      end
    end

    # Zero would divide by nothing, and reverse playback has a format of its
    # own in each editor that ButterCut doesn't write — refuse both rather
    # than export something the editor plays differently.
    it 'refuses a zero, negative, or non-numeric speed' do
      [0, -200, 'fast', ''].each do |written|
        cut = { 'clips' => [
          { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 2, 'speed' => written }
        ] }
        within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
          expect { perform(cut_path, out) }
            .to raise_error(/Clip 'MVI_0309_720p\.mov' has speed #{Regexp.escape(written.inspect)}.*positive percent/m)
          expect(File.exist?(out)).to be(false)
        end
      end
    end

    it 'refuses a speed on an image clip' do
      cut = { 'clips' => [{ 'source_file' => 'title card.png', 'duration' => 3, 'speed' => 200 }] }
      within_export_sandbox(cut: cut, media: [@still_path]) do |cut_path, out|
        expect { perform(cut_path, out) }
          .to raise_error(/Image clip 'title card\.png' has a 'speed:'/)
      end
    end

    it 'skips a clip whose source_file is not in the library, with a warning' do
      cut = { 'clips' => [
        { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 2 },
        { 'source_file' => 'not_in_library.mov', 'in_point' => 0, 'out_point' => 2 }
      ] }
      within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
        stderr = capture_stderr { perform(cut_path, out) }

        expect(stderr).to include('not_in_library.mov')
        expect(parse(out).xpath('//spine/asset-clip').length).to eq(1)
      end
    end

    it 'warns about an unsupported extension and exports it as video anyway' do
      Dir.mktmpdir do |dir|
        mkv = File.join(dir, 'legacy_clip.mkv')
        FileUtils.cp(clip_a, mkv) # .mov bytes — ffprobe reads the content fine
        cut = { 'clips' => [{ 'source_file' => 'legacy_clip.mkv', 'in_point' => 0, 'out_point' => 2 }] }
        within_export_sandbox(cut: cut, media: [mkv]) do |cut_path, out|
          stderr = capture_stderr { perform(cut_path, out) }

          expect(stderr).to include('outside the supported formats')
          expect(parse(out).xpath('//spine/asset-clip').length).to eq(1)
        end
      end
    end

    it 'requires a duration on image clips' do
      cut = { 'clips' => [{ 'source_file' => 'title card.png' }] }
      within_export_sandbox(cut: cut, media: [@still_path]) do |cut_path, out|
        expect { perform(cut_path, out) }
          .to raise_error(/missing a required 'duration:'/)
      end
    end

    # A negative hold would lose its sign downstream and export as a positive
    # one, exactly like a backwards video clip.
    it 'refuses a still held for zero or negative time' do
      [0, -2].each do |held|
        cut = { 'clips' => [{ 'source_file' => 'title card.png', 'duration' => held }] }
        within_export_sandbox(cut: cut, media: [@still_path]) do |cut_path, out|
          expect { perform(cut_path, out) }
            .to raise_error(/Image clip 'title card\.png' has duration #{held}.*positive length/m)
          expect(File.exist?(out)).to be(false)
        end
      end
    end

    it 'exports an image clip as a timeless still held for the cut duration' do
      cut = { 'clips' => [
        { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 2 },
        { 'source_file' => 'title card.png', 'duration' => 3 }
      ] }
      within_export_sandbox(cut: cut, media: [clip_a, @still_path]) do |cut_path, out|
        perform(cut_path, out)
        still = parse(out).at_xpath('//spine/video')

        expect(still['name']).to eq('title card.png')
        expect(still['duration']).to eq('3003/1000s') # 3.0s → 72 frames at 23.976
      end
    end
  end

  describe 'media pre-flight' do
    it 'exports cleanly when every source file is present' do
      cut = { 'clips' => [{ 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 1 }] }
      within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
        expect { perform(cut_path, out) }.not_to raise_error
        expect(File.exist?(out)).to be(true)
      end
    end

    it 'fails fast (before ffprobe) when a single source file has moved' do
      cut = { 'clips' => [{ 'source_file' => 'C2407.MP4', 'in_point' => 0, 'out_point' => 2 }] }
      within_export_sandbox(cut: cut, media: ['/Volumes/ButterCut Spec Drive/CAC/C2407.MP4']) do |cut_path, out|
        expect { perform(cut_path, out) }
          .to raise_error(/1 of 1 source file isn't where the library expects/)
        expect(File.exist?(out)).to be(false)
      end
    end

    it 'groups several missing files under their shared volume and names verify_media' do
      cut = { 'clips' => [
        { 'source_file' => 'C2407.MP4', 'in_point' => 0, 'out_point' => 2 },
        { 'source_file' => 'C2408.MP4', 'in_point' => 0, 'out_point' => 2 }
      ] }
      media = ['/Volumes/ButterCut Spec Drive/CAC/C2407.MP4', '/Volumes/ButterCut Spec Drive/CAC/C2408.MP4']
      within_export_sandbox(cut: cut, media: media) do |cut_path, out|
        expect { perform(cut_path, out) }
          .to raise_error(/2 of 2 source files.*under \/Volumes\/ButterCut Spec Drive\/.*verify_media/m)
      end
    end
  end

  describe 'editor targets' do
    let(:cut) do
      { 'clips' => [{ 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 2 }] }
    end

    it 'writes FCPXML 1.12 for resolve' do
      within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
        perform(cut_path, out, editor: 'resolve')
        doc = parse(out)

        expect(doc.at_xpath('/fcpxml')['version']).to eq('1.12')
        expect(doc.xpath('//spine/asset-clip').length).to eq(1)
      end
    end

    it 'writes xmeml for resolve_legacy, the temporary FCP7 fallback' do
      within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
        perform(cut_path, out, editor: 'resolve_legacy')
        xml = File.read(out)

        expect(xml).to include('<xmeml version="5">')
      end
    end

    it 'writes xmeml for premiere without rotating upright footage' do
      within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
        perform(cut_path, out, editor: 'premiere')
        xml = File.read(out)

        expect(xml).to include('<xmeml version="5">')
        expect(xml).not_to include('Basic Motion')
      end
    end

    it 'produces fcpx output that validates against the FCPXML 1.12 DTD' do
      skip 'xmllint not available' unless system('command -v xmllint > /dev/null 2>&1')
      dtd = File.expand_path('../../dtd/FCPXMLv1_12.dtd', __dir__)
      skip 'DTD not present' unless File.exist?(dtd)

      mixed = { 'clips' => [
        { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 2 },
        { 'source_file' => 'title card.png', 'duration' => 3 },
        { 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 1, 'out_point' => 3, 'speed' => 200, 'mute' => true }
      ] }
      within_export_sandbox(cut: mixed, media: [clip_a, @still_path]) do |cut_path, out|
        perform(cut_path, out)

        expect(system('xmllint', '--noout', '--dtdvalid', dtd, out,
                      out: File::NULL, err: File::NULL)).to be(true)
      end
    end
  end

  describe 'timeline naming' do
    let(:cut) do
      { 'clips' => [{ 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 2 }] }
    end
    let(:stamp) { /\d{8}-\d{6}/ }

    # The cut skill names cut files [slug]_[YYYYMMDD_HHMMSS].yaml.
    def with_named_cut(name)
      within_export_sandbox(cut: cut, media: [clip_a], library: 'wedding-94') do |cut_path, out|
        named = File.join(File.dirname(cut_path), name)
        FileUtils.mv(cut_path, named)
        yield named, out
      end
    end

    it 'names the Final Cut project after the cut and the event after the library' do
      with_named_cut('kitchen-tour_20261109_184500.yaml') do |cut_path, out|
        perform(cut_path, out)
        doc = parse(out)

        expect(doc.at_xpath('//project')['name']).to match(/\AKitchen Tour #{stamp}\z/)
        expect(doc.at_xpath('//event')['name']).to eq('Wedding 94')
      end
    end

    it 'names the Premiere sequence after the cut' do
      with_named_cut('kitchen-tour_20261109_184500.yaml') do |cut_path, out|
        perform(cut_path, out, editor: 'premiere')

        expect(parse(out).at_xpath('/xmeml/sequence/name').text).to match(/\AKitchen Tour #{stamp}\z/)
      end
    end

    it 'keeps a cut name that has no creation stamp whole' do
      with_named_cut('row01-sony_xavcs.yaml') do |cut_path, out|
        perform(cut_path, out)

        expect(parse(out).at_xpath('//project')['name']).to match(/\ARow01 Sony Xavcs #{stamp}\z/)
      end
    end
  end

  describe 'timeline block' do
    it 'pins the output format from the cut YAML for an image-only cut' do
      cut = {
        'timeline' => { 'frame_rate' => 25, 'width' => 1920, 'height' => 1080 },
        'clips' => [{ 'source_file' => 'title card.png', 'duration' => 2 }]
      }
      within_export_sandbox(cut: cut, media: [@still_path]) do |cut_path, out|
        perform(cut_path, out)
        format = parse(out).at_xpath('//format[@id="r1"]')

        expect(format['frameDuration']).to eq('1/25s')
        expect(format['width']).to eq('1920')
        expect(format['height']).to eq('1080')
      end
    end
  end

  it 'returns the output path' do
    cut = { 'clips' => [{ 'source_file' => 'MVI_0309_720p.mov', 'in_point' => 0, 'out_point' => 1 }] }
    within_export_sandbox(cut: cut, media: [clip_a]) do |cut_path, out|
      expect(perform(cut_path, out)).to eq(out)
    end
  end
end
