require 'spec_helper'

RSpec.describe ButterCut::FCPX do
  let(:video_file_path) { File.expand_path('../fixtures/media/MVI_0323_720p.mov', __dir__) }
  let(:clips) { [{ path: video_file_path }] }
  let(:gh5_video_path) { File.expand_path('../fixtures/media/P1044376_timecode_fixture.mov', __dir__) }

  def build_metadata(frame_rate:, duration_seconds:, width: 1280, height: 720, sample_rate: '48000',
                     timecode: nil, color_primaries: 'bt709', color_transfer: 'bt709', rotation: nil,
                     audio_streams: nil)
    video_stream = {
      'codec_type' => 'video',
      'width' => width,
      'height' => height,
      'r_frame_rate' => frame_rate,
      'color_space' => 'bt709',
      'color_primaries' => color_primaries,
      'color_transfer' => color_transfer
    }
    video_stream['tags'] = { 'timecode' => timecode } if timecode
    if rotation
      video_stream['side_data_list'] = [{ 'side_data_type' => 'Display Matrix', 'rotation' => rotation }]
    end

    audio_streams ||= [{ 'codec_type' => 'audio', 'sample_rate' => sample_rate }]

    # A camera reporting timecode has a real 'tmcd' track behind it, and ffprobe
    # copies the value onto track, video stream and format tags alike.
    streams = [video_stream, *audio_streams]
    if timecode
      streams << { 'codec_type' => 'data', 'codec_tag_string' => 'tmcd', 'index' => streams.size,
                   'tags' => { 'timecode' => timecode } }
    end

    {
      'streams' => streams,
      'format' => {
        'duration' => duration_seconds.to_s,
        'tags' => timecode ? { 'timecode' => timecode } : {}
      }
    }
  end

  def stub_uuid_sequence(generator, uuids)
    sequence = uuids.dup
    allow(generator).to receive(:generate_uuid) do
      raise "UUID sequence exhausted" if sequence.empty?
      sequence.shift
    end
  end

  def expected_full_xml(fixture_name, generator, media_paths)
    fixture_path = File.expand_path("../fixtures/#{fixture_name}.fcpxml", __dir__)
    content = File.read(fixture_path)

    replacements = {
      '__SRC_MVI_0309__' => generator.path_to_file_url(media_paths[0]),
      '__SRC_MVI_0323__' => generator.path_to_file_url(media_paths[1]),
      '__SRC_P1044376__' => generator.path_to_file_url(media_paths[2])
    }

    project_basename = File.basename(media_paths.first, File.extname(media_paths.first))
    timestamped_project_name = "#{project_basename} #{generator.send(:timestamp_suffix)}"
    event_label = project_basename

    asset_id_placeholders = {
      '__ASSET_ID_MVI_0309__' => asset_id_for(generator, media_paths[0]),
      '__ASSET_ID_MVI_0323__' => asset_id_for(generator, media_paths[1]),
      '__ASSET_ID_GH5__' => asset_id_for(generator, media_paths[2])
    }

    asset_uid_placeholders = {
      '__ASSET_UID_MVI_0309__' => asset_uid_for(generator, media_paths[0]),
      '__ASSET_UID_MVI_0323__' => asset_uid_for(generator, media_paths[1]),
      '__ASSET_UID_GH5__' => asset_uid_for(generator, media_paths[2])
    }

    replacements.merge!(
      '__EVENT_LABEL__' => event_label,
      '__PROJECT_LABEL__' => timestamped_project_name,
      '__ASSET_ID_MVI_0309__' => asset_id_placeholders['__ASSET_ID_MVI_0309__'],
      '__ASSET_ID_MVI_0323__' => asset_id_placeholders['__ASSET_ID_MVI_0323__'],
      '__ASSET_ID_GH5__' => asset_id_placeholders['__ASSET_ID_GH5__'],
      '__ASSET_UID_MVI_0309__' => asset_uid_placeholders['__ASSET_UID_MVI_0309__'],
      '__ASSET_UID_MVI_0323__' => asset_uid_placeholders['__ASSET_UID_MVI_0323__'],
      '__ASSET_UID_GH5__' => asset_uid_placeholders['__ASSET_UID_GH5__']
    )

    replacements.each { |placeholder, value| content.gsub!(placeholder, value) }
    content
  end

  def asset_id_for(generator, path)
    abs_path = generator.get_absolute_path(path)
    generator.send(:deterministic_asset_id, abs_path)
  end

  def asset_uid_for(generator, path)
    abs_path = generator.get_absolute_path(path)
    generator.send(:deterministic_asset_uid, abs_path)
  end

  describe 'deterministic asset identifiers' do
    it 'returns consistent asset ids and uids per path' do
      generator = ButterCut::FCPX.new(clips)
      abs_path = generator.get_absolute_path(video_file_path)
      id1 = generator.send(:deterministic_asset_id, abs_path)
      id2 = generator.send(:deterministic_asset_id, abs_path)
      uid1 = generator.send(:deterministic_asset_uid, abs_path)
      uid2 = generator.send(:deterministic_asset_uid, abs_path)

      expect(id1).to eq(id2)
      expect(uid1).to eq(uid2)
    end
  end

  describe '#initialize' do
    it 'creates a new ButterCut::FCPX instance' do
      generator = ButterCut::FCPX.new(clips)
      expect(generator).to be_a(ButterCut::FCPX)
    end

    it 'raises error when no clips provided' do
      expect { ButterCut::FCPX.new([]) }.to raise_error(ArgumentError, "No clips provided")
      expect { ButterCut::FCPX.new(nil) }.to raise_error(ArgumentError, "No clips provided")
    end

    it 'stores clips' do
      generator = ButterCut::FCPX.new(clips)
      expect(generator.clips).to eq(clips)
    end

    it 'raises error when clip is not a hash' do
      expect { ButterCut::FCPX.new(['string']) }.to raise_error(ArgumentError, /must be a hash/)
    end

    it 'raises error when clip missing path key' do
      expect { ButterCut::FCPX.new([{ start_at: '2s' }]) }.to raise_error(ArgumentError, /must have a 'path' key/)
    end

    it 'raises error when video paths are not absolute' do
      expect { ButterCut::FCPX.new([{ path: 'relative/path/video.mp4' }]) }.to raise_error(ArgumentError, /must be absolute paths/)
      expect { ButterCut::FCPX.new([{ path: 'video.mp4' }]) }.to raise_error(ArgumentError, /must be absolute paths/)
      expect { ButterCut::FCPX.new([{ path: '/absolute/path/video.mp4' }, { path: 'relative.mp4' }]) }.to raise_error(ArgumentError, /must be absolute paths/)
    end

    it 'accepts absolute paths' do
      expect { ButterCut::FCPX.new([{ path: video_file_path }]) }.not_to raise_error
      expect { ButterCut::FCPX.new([{ path: video_file_path }, { path: video_file_path }]) }.not_to raise_error
    end
  end

  describe 'timeline naming' do
    let(:doc) { Nokogiri::XML(generator.to_xml) }
    let(:project_name) { doc.at_xpath('//project')['name'] }
    let(:event_label) { doc.at_xpath('//event')['name'] }

    context 'with a name and an event name' do
      let(:generator) { ButterCut::FCPX.new(clips, name: 'Kitchen Tour', event_name: 'Wedding 94') }

      it 'names the project after the cut, stamped, and the event after the library' do
        expect(project_name).to eq("Kitchen Tour #{generator.send(:timestamp_suffix)}")
        expect(event_label).to eq('Wedding 94')
      end
    end

    context 'with a name alone' do
      let(:generator) { ButterCut::FCPX.new(clips, name: 'Kitchen Tour') }

      it 'names the event after the cut too' do
        expect(event_label).to eq('Kitchen Tour')
      end
    end

    context 'with no name, or a blank one' do
      let(:generator) { ButterCut::FCPX.new(clips, name: ' ', event_name: '') }

      it "falls back to the first clip's filename" do
        basename = File.basename(clips.first[:path], '.*')

        expect(project_name).to eq("#{basename} #{generator.send(:timestamp_suffix)}")
        expect(event_label).to eq(basename)
      end
    end
  end

  describe 'timecode-aware clips' do
    let(:gh5_generator) { ButterCut::FCPX.new([{ path: gh5_video_path }]) }

    it 'extracts embedded SMPTE timecode from camera metadata' do
      expect(gh5_generator.clip_timecode_string(gh5_video_path)).to eq('21:44:10:09')
    end

    it 'converts embedded timecode into FCPXML fractional start' do
      expect(gh5_generator.clip_timecode_fraction(gh5_video_path)).to eq('626629003/8000s')
    end

    it 'anchors asset-clip start to the embedded timecode when no trim is applied' do
      xml = gh5_generator.to_xml

      expect(xml).to include(%(start="#{gh5_generator.clip_timecode_fraction(gh5_video_path)}"))
    end

    it 'includes start attribute on asset element matching the embedded timecode' do
      xml = gh5_generator.to_xml
      timecode = gh5_generator.clip_timecode_fraction(gh5_video_path)
      asset_id = asset_id_for(gh5_generator, gh5_video_path)

      # Verify asset element has start attribute
      expect(xml).to match(/<asset id="#{Regexp.escape(asset_id)}"[^>]*start="#{Regexp.escape(timecode)}"/)
    end

    it 'offsets trims relative to the embedded timecode' do
      trim = '1001/24000s' # exactly one frame at 23.976 fps
      generator = ButterCut::FCPX.new([{ path: gh5_video_path, start_at: trim }])
      xml = generator.to_xml

      base_timecode = gh5_generator.clip_timecode_fraction(gh5_video_path)
      expected_start = gh5_generator.add_fractions(base_timecode, trim)
      expect(xml).to include(%(start="#{expected_start}"))
    end

    it 'ensures asset and asset-clip start values align with embedded timecode' do
      xml = gh5_generator.to_xml
      timecode = gh5_generator.clip_timecode_fraction(gh5_video_path)
      asset_id = asset_id_for(gh5_generator, gh5_video_path)

      # Asset element should have start matching timecode
      expect(xml).to match(/<asset id="#{Regexp.escape(asset_id)}"[^>]*start="#{Regexp.escape(timecode)}"/)

      # Asset-clip element should have start matching timecode (when not trimmed)
      expect(xml).to match(/<asset-clip[^>]*start="#{Regexp.escape(timecode)}"/)
    end

    context 'with drop-frame camera timecode' do
      let(:drop_frame_path) { '/tmp/drop_frame.mov' }
      let(:drop_frame_metadata) do
        build_metadata(
          frame_rate: '30000/1001',
          duration_seconds: 120.0,
          timecode: '01:00:00;00'
        )
      end

      before do
        allow_any_instance_of(ButterCut::FCPX).to receive(:extract_metadata_from_ffprobe).and_return(drop_frame_metadata)
      end

      it 'converts drop-frame timecode into the correct fractional start' do
        generator = ButterCut::FCPX.new([{ path: drop_frame_path }])
        expect(generator.clip_timecode_fraction(drop_frame_path)).to eq('8999991/2500s')
      end

      it 'keeps asset and clip start attributes aligned to the drop-frame timecode' do
        generator = ButterCut::FCPX.new([{ path: drop_frame_path }])
        xml = generator.to_xml
        asset_id = asset_id_for(generator, drop_frame_path)

        expect(xml).to match(/<asset id="#{Regexp.escape(asset_id)}"[^>]*start="8999991\/2500s"/)
        expect(xml).to match(/<asset-clip[^>]*start="8999991\/2500s"/)
      end
    end

    # Apple's Final Cut Camera records "29.97" as true 30/1 media (variable
    # frame rate on an integer tick) while still numbering its timecode
    # drop-frame. The dropped frame numbers must be subtracted even though the
    # rate isn't NTSC fractional — Final Cut anchors the media at that frame
    # count times 1/30 (verified against Final Cut Pro 12.3's own XML export;
    # skipping the subtraction shifted every in-point a minute past the media
    # and Final Cut dropped the clips as "invalid edit with no respective
    # media").
    context 'with drop-frame timecode on integer-rate media (Final Cut Camera)' do
      let(:fcc_path) { '/tmp/fcc_2997.mov' }
      let(:fcc_metadata) do
        build_metadata(
          frame_rate: '30/1',
          duration_seconds: 37.302,
          timecode: '16:37:10;02'
        )
      end

      before do
        allow_any_instance_of(ButterCut::FCPX).to receive(:extract_metadata_from_ffprobe).and_return(fcc_metadata)
      end

      it 'subtracts the dropped frame numbers at the reported integer rate' do
        generator = ButterCut::FCPX.new([{ path: fcc_path }])

        # 16:37:10;02 → 1794902 nominal frames − 1796 dropped = 1793106 → ÷30
        expect(generator.clip_timecode_fraction(fcc_path)).to eq('298851/5s')
      end

      it 'anchors the asset and asset-clip at the drop-frame-corrected start' do
        generator = ButterCut::FCPX.new([{ path: fcc_path }])
        xml = generator.to_xml
        asset_id = asset_id_for(generator, fcc_path)

        expect(xml).to match(/<asset id="#{Regexp.escape(asset_id)}"[^>]*start="298851\/5s"/)
        expect(xml).to match(/<asset-clip[^>]*start="298851\/5s"/)
      end
    end

    # The 24 fps Final Cut Camera case: the clip carries a perfectly good
    # timecode track, but its drop-frame flag is invalid at 24 fps, so ffprobe
    # refuses to format the tag and reports no timecode at all. Falling back to
    # "0s" there anchored the asset ~19.6 hours away from its own media, and
    # Final Cut rejected every edit against it as "invalid edit with no
    # respective media" (verified against Final Cut Pro's own XML export of the
    # same clip, which anchors it at 1697293000/24000s).
    context 'with a timecode track ffprobe cannot format into a string' do
      let(:tmcd_path) { '/tmp/fcc_24_tmcd.mov' }
      let(:tmcd_metadata) do
        metadata = build_metadata(frame_rate: '24/1', duration_seconds: 170.059417)
        metadata['streams'] << { 'codec_type' => 'data', 'codec_tag_string' => 'tmcd', 'index' => 2 }
        metadata
      end

      before do
        allow_any_instance_of(ButterCut::FCPX).to receive(:extract_metadata_from_ffprobe).and_return(tmcd_metadata)
      end

      it 'recovers the start frame from the timecode track' do
        generator = ButterCut::FCPX.new([{ path: tmcd_path }])
        allow(generator).to receive(:timecode_track_frames).and_return(1_697_293)

        # 1697293 frames ÷ 24 — the exact anchor Final Cut writes for this clip.
        expect(generator.clip_timecode_fraction(tmcd_path)).to eq('1697293/24s')
      end

      it 'anchors the asset and asset-clip at the recovered timecode' do
        generator = ButterCut::FCPX.new([{ path: tmcd_path }])
        allow(generator).to receive(:timecode_track_frames).and_return(1_697_293)
        xml = generator.to_xml
        asset_id = asset_id_for(generator, tmcd_path)

        expect(xml).to match(/<asset id="#{Regexp.escape(asset_id)}"[^>]*start="1697293\/24s"/)
        expect(xml).to match(/<asset-clip[^>]*start="1697293\/24s"/)
      end

      it 'refuses to export when the timecode track cannot be read' do
        generator = ButterCut::FCPX.new([{ path: tmcd_path }])
        allow(generator).to receive(:timecode_track_frames).and_return(nil)

        expect { generator.clip_timecode_fraction(tmcd_path) }
          .to raise_error(/timecode track that could not be read/)
      end
    end

    # Sony XAVC hangs start timecode off an `rtmd` stream with no timecode track.
    # AVFoundation hides that stream, so Final Cut sees media starting at zero.
    context 'with timecode on a Sony rtmd metadata stream and no timecode track' do
      let(:rtmd_path) { '/tmp/sony_C0055.MP4' }
      let(:rtmd_metadata) do
        metadata = build_metadata(frame_rate: '50/1', duration_seconds: 20.64, width: 1920, height: 1080)
        metadata['streams'] << { 'codec_type' => 'data', 'codec_tag_string' => 'rtmd', 'index' => 2,
                                 'tags' => { 'timecode' => '18:07:16:04' } }
        metadata
      end

      before do
        allow_any_instance_of(ButterCut::FCPX).to receive(:extract_metadata_from_ffprobe).and_return(rtmd_metadata)
      end

      it 'ignores a timecode the editor cannot see' do
        generator = ButterCut::FCPX.new([{ path: rtmd_path }])

        expect(generator.clip_timecode_string(rtmd_path)).to be_nil
        expect(generator.clip_timecode_fraction(rtmd_path)).to eq('0s')
      end

      it 'anchors the asset and asset-clip at zero so the edits land inside the media' do
        generator = ButterCut::FCPX.new([{ path: rtmd_path }])
        xml = generator.to_xml
        asset_id = asset_id_for(generator, rtmd_path)

        expect(xml).to match(/<asset id="#{Regexp.escape(asset_id)}"[^>]*start="0s"/)
        expect(xml).to match(/<asset-clip[^>]*start="0s"/)
        expect(xml).not_to include('1630902/25s')
      end
    end

    # The other over-broad carrier: a format-tag timecode with no tmcd track
    # behind it (Panasonic Semi-Pro clips reach this via their embedded XML).
    context 'with a format-level timecode and no timecode track' do
      let(:format_tc_path) { '/tmp/format_only_tc.mov' }

      before do
        metadata = build_metadata(frame_rate: '25/1', duration_seconds: 10.0)
        metadata['format']['tags'] = { 'timecode' => '01:00:00:00' }
        allow_any_instance_of(ButterCut::FCPX).to receive(:extract_metadata_from_ffprobe).and_return(metadata)
      end

      it 'exports anchored at zero' do
        generator = ButterCut::FCPX.new([{ path: format_tc_path }])

        expect(generator.clip_timecode_fraction(format_tc_path)).to eq('0s')
      end
    end

    context 'with no timecode of any kind' do
      let(:no_tc_path) { '/tmp/no_timecode.mov' }

      before do
        allow_any_instance_of(ButterCut::FCPX).to receive(:extract_metadata_from_ffprobe)
          .and_return(build_metadata(frame_rate: '24/1', duration_seconds: 10.0))
      end

      it 'starts at zero, because the clip genuinely has no timecode' do
        generator = ButterCut::FCPX.new([{ path: no_tc_path }])

        expect(generator.clip_timecode_fraction(no_tc_path)).to eq('0s')
      end
    end
  end

  describe '#color_space' do
    let(:hdr_path) { '/tmp/hdr_clip.mov' }

    def stub_color(primaries, transfer)
      metadata = build_metadata(
        frame_rate: '30/1',
        duration_seconds: 10.0,
        color_primaries: primaries,
        color_transfer: transfer
      )
      allow_any_instance_of(ButterCut::FCPX).to receive(:extract_metadata_from_ffprobe).and_return(metadata)
      ButterCut::FCPX.new([{ path: hdr_path }])
    end

    it 'maps Rec. 709 sources to the 1-1-1 triple' do
      generator = stub_color('bt709', 'bt709')
      expect(generator.color_space(hdr_path)).to eq('1-1-1 (Rec. 709)')
    end

    it 'maps HLG sources to the 9-18-9 triple' do
      generator = stub_color('bt2020', 'arib-std-b67')
      expect(generator.color_space(hdr_path)).to eq('9-18-9 (Rec. 2020 HLG)')
    end

    it 'maps PQ sources to the 9-16-9 triple' do
      generator = stub_color('bt2020', 'smpte2084')
      expect(generator.color_space(hdr_path)).to eq('9-16-9 (Rec. 2020 PQ)')
    end

    it 'maps Rec. 2020 sources without a transfer flag (Apple Log) to the 9-1-9 triple' do
      generator = stub_color('bt2020', nil)
      expect(generator.color_space(hdr_path)).to eq('9-1-9 (Rec. 2020)')
    end

    it 'falls back to Rec. 709 when color metadata is missing' do
      generator = stub_color(nil, nil)
      expect(generator.color_space(hdr_path)).to eq('1-1-1 (Rec. 709)')
    end

    it 'falls back to Rec. 709 for a nil path (image-only timelines)' do
      generator = stub_color('bt2020', nil)
      expect(generator.color_space(nil)).to eq('1-1-1 (Rec. 709)')
    end

    it 'stamps the mapped color space onto the emitted format' do
      generator = stub_color('bt2020', 'arib-std-b67')
      expect(generator.to_xml).to include('colorSpace="9-18-9 (Rec. 2020 HLG)"')
    end
  end

  describe '#audio_stream' do
    let(:spatial_path) { '/tmp/spatial_clip.mov' }

    def stub_audio_streams(audio_streams)
      metadata = build_metadata(
        frame_rate: '30/1',
        duration_seconds: 10.0,
        audio_streams: audio_streams
      )
      allow_any_instance_of(ButterCut::FCPX).to receive(:extract_metadata_from_ffprobe).and_return(metadata)
      ButterCut::FCPX.new([{ path: spatial_path }])
    end

    it 'skips undecodable APAC spatial streams even when they come first' do
      generator = stub_audio_streams([
        { 'codec_type' => 'audio', 'codec_name' => 'apac', 'sample_rate' => '44100' },
        { 'codec_type' => 'audio', 'codec_name' => 'pcm_s16le', 'sample_rate' => '48000' }
      ])
      expect(generator.audio_stream(spatial_path)['codec_name']).to eq('pcm_s16le')
      expect(generator.audio_sample_rate(spatial_path)).to eq('48000')
    end

    it 'falls back to the first audio stream when every stream is undecodable' do
      generator = stub_audio_streams([
        { 'codec_type' => 'audio', 'codec_name' => 'apac', 'sample_rate' => '48000' }
      ])
      expect(generator.audio_stream(spatial_path)['codec_name']).to eq('apac')
    end

    it 'returns nil when the file has no audio streams' do
      generator = stub_audio_streams([])
      expect(generator.audio_stream(spatial_path)).to be_nil
    end
  end

  describe '#generate_uuid' do
    it 'generates a valid UUID' do
      generator = ButterCut::FCPX.new(clips)
      uuid = generator.generate_uuid
      # UUID v4 format: xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx
      expect(uuid).to match(/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i)
    end

    it 'generates unique UUIDs' do
      generator = ButterCut::FCPX.new(clips)
      uuid1 = generator.generate_uuid
      uuid2 = generator.generate_uuid
      expect(uuid1).not_to eq(uuid2)
    end
  end

  describe '#gcd' do
    it 'calculates greatest common divisor' do
      generator = ButterCut::FCPX.new(clips)
      expect(generator.gcd(48, 18)).to eq(6)
      expect(generator.gcd(100, 50)).to eq(50)
      expect(generator.gcd(17, 19)).to eq(1)
    end
  end

  describe '#add_fractions' do
    it 'adds two fractions and simplifies' do
      generator = ButterCut::FCPX.new(clips)
      result = generator.add_fractions("1/2s", "1/3s")
      expect(result).to eq("5/6s")
    end

    it 'adds fractions with different denominators' do
      generator = ButterCut::FCPX.new(clips)
      result = generator.add_fractions("260260/24000s", "1369368/24000s")
      expect(result).to eq("407407/6000s")
    end
  end

  describe '#get_filename' do
    it 'extracts filename from path' do
      generator = ButterCut::FCPX.new(clips)
      expect(generator.get_filename('/path/to/video.mp4')).to eq('video.mp4')
      expect(generator.get_filename('video.mp4')).to eq('video.mp4')
    end
  end

  describe '#get_basename' do
    it 'extracts basename without extension' do
      generator = ButterCut::FCPX.new(clips)
      expect(generator.get_basename('video.mp4')).to eq('video')
      expect(generator.get_basename('my_video.MP4')).to eq('my_video')
    end
  end

  describe '#get_absolute_path' do
    it 'converts relative path to absolute' do
      generator = ButterCut::FCPX.new(clips)
      abs_path = generator.get_absolute_path('test.mp4')
      expect(File.absolute_path?(abs_path)).to be(true)
      expect(abs_path).to end_with('test.mp4')
    end

    it 'returns absolute path unchanged' do
      generator = ButterCut::FCPX.new(clips)
      absolute = File.expand_path('/absolute/path/test.mp4')
      abs_path = generator.get_absolute_path(absolute)
      expect(abs_path).to eq(absolute)
    end
  end

  describe '#path_to_file_url' do
    it 'converts path to file:// URL' do
      generator = ButterCut::FCPX.new(clips)
      url = generator.path_to_file_url('test.mp4')
      expect(url).to start_with('file://')
      expect(url).to end_with('test.mp4')
    end

    it 'URL encodes spaces in path' do
      generator = ButterCut::FCPX.new(clips)
      # Create a mock path with space
      allow(generator).to receive(:get_absolute_path).and_return('/path/with space/test.mp4')
      url = generator.path_to_file_url('test.mp4')
      expect(url).to eq('file:///path/with%20space/test.mp4')
    end

    it 'writes the Premiere-style URL for a Windows drive-letter path' do
      generator = ButterCut::FCPX.new(clips)
      # On Windows, File.expand_path normalizes to forward slashes: C:/…
      allow(generator).to receive(:get_absolute_path).and_return('C:/Users/andrew ford/clip 1.mov')
      url = generator.path_to_file_url('clip 1.mov')
      expect(url).to eq('file://localhost/C%3a/Users/andrew%20ford/clip%201.mov')
    end

    it 'puts the server of a Windows UNC path in the URL authority' do
      generator = ButterCut::FCPX.new(clips)
      allow(generator).to receive(:get_absolute_path).and_return('//nas/footage/clip.mov')
      url = generator.path_to_file_url('clip.mov')
      expect(url).to eq('file://nas/footage/clip.mov')
    end
  end

  describe '#escape_xml' do
    it 'escapes XML special characters' do
      generator = ButterCut::FCPX.new(clips)
      expect(generator.escape_xml('test & video')).to eq('test &amp; video')
      expect(generator.escape_xml('test < video')).to eq('test &lt; video')
      expect(generator.escape_xml('test > video')).to eq('test &gt; video')
      expect(generator.escape_xml('test "video"')).to eq('test &quot;video&quot;')
      expect(generator.escape_xml("test 'video'")).to eq('test &apos;video&apos;')
    end

    it 'returns empty string for nil' do
      generator = ButterCut::FCPX.new(clips)
      expect(generator.escape_xml(nil)).to eq('')
    end
  end

  describe '#to_xml' do
    it 'generates valid FCPXML' do
      generator = ButterCut::FCPX.new([{ path: video_file_path }])
      xml = generator.to_xml

      expect(xml).to include('<?xml version="1.0" encoding="utf-8"?>')
      expect(xml).to include('<fcpxml version="1.12">')
      expect(xml).to include('</fcpxml>')
    end

    it 'includes start attribute on asset element (defaults to 0s for files without timecode)' do
      generator = ButterCut::FCPX.new([{ path: video_file_path }])
      xml = generator.to_xml
      asset_id = asset_id_for(generator, video_file_path)
      asset_uid = asset_uid_for(generator, video_file_path)

      # Verify asset element has start attribute (should be "0s" for files without embedded timecode)
      expect(xml).to match(/<asset id="#{Regexp.escape(asset_id)}"[^>]*uid="#{Regexp.escape(asset_uid)}"[^>]*start="0s"/)
    end

    it 'assigns deterministic asset uid values' do
      generator = ButterCut::FCPX.new([{ path: video_file_path }])
      xml = generator.to_xml
      asset_uid = asset_uid_for(generator, video_file_path)

      expect(xml).to include(%(uid="#{asset_uid}"))
    end

    it 'includes basic FCPXML structure' do
      generator = ButterCut::FCPX.new([{ path: video_file_path }])
      xml = generator.to_xml
      asset_id = asset_id_for(generator, video_file_path)
      asset_uid = asset_uid_for(generator, video_file_path)

      expect(xml).to include('<resources>')
      expect(xml).to include('<format id="r1"')
      expect(xml).to include(%(<asset id="#{asset_id}" name="MVI_0323_720p.mov" uid="#{asset_uid}"))
      expect(xml).to include('<library location="./">')
      expect(xml).to include('<event name="MVI_0323_720p"')
      expect(xml).to match(/<project name="MVI_0323_720p \d{8}-\d{6}"/)
      expect(xml).to include('<sequence')
      expect(xml).to include('<spine>')
      expect(xml).to include('<asset-clip')
    end

    it 'includes format specifications' do
      generator = ButterCut::FCPX.new([{ path: video_file_path }])
      xml = generator.to_xml

      # Uses actual metadata from video file
      expect(xml).to include('height="720"')
      expect(xml).to include('width="1280"')
      expect(xml).to include('frameDuration="1001/24000s"')
      expect(xml).to include('colorSpace="1-1-1 (Rec. 709)"')
    end

    it 'includes audio settings' do
      generator = ButterCut::FCPX.new([{ path: video_file_path }])
      xml = generator.to_xml

      expect(xml).to include('audioRate="48000"')
      expect(xml).to include('audioRate="48k"')
      expect(xml).to include('<adjust-volume amount="-13.1"/>')
    end

    it 'silences a muted clip outright instead of playing it' do
      generator = ButterCut::FCPX.new([{ path: video_file_path, mute: true }])
      xml = generator.to_xml

      expect(xml).to include('<adjust-volume amount="-96"/>')
      expect(xml).not_to include('<adjust-volume amount="-13.1"/>')
    end

    it 'handles multiple video files' do
      generator = ButterCut::FCPX.new([{ path: video_file_path }, { path: video_file_path }])
      xml = generator.to_xml

      # Should have one asset (deduplicated since it's the same file)
      expect(xml.scan(/<asset id="/).length).to eq(1)
      # Should have two asset-clips
      expect(xml.scan(/<asset-clip/).length).to eq(2)
    end

    it 'deduplicates same file used multiple times' do
      generator = ButterCut::FCPX.new([{ path: video_file_path }, { path: video_file_path }])
      xml = generator.to_xml

      # Should have one asset (deduplicated)
      expect(xml.scan(/<asset id="/).length).to eq(1)
      # But two asset-clips (clips reference the same asset)
      expect(xml.scan(/<asset-clip/).length).to eq(2)
    end

    it 'calculates correct sequence duration for multiple clips' do
      # Single clip: initial_offset (0s) + clip_duration = 29029/4800s
      generator = ButterCut::FCPX.new([{ path: video_file_path }])
      xml = generator.to_xml
      expect(xml).to include('sequence duration="29029/4800s"')

      # Two clips: 0s + 2*clip_duration = 29029/2400s
      generator = ButterCut::FCPX.new([{ path: video_file_path }, { path: video_file_path }])
      xml = generator.to_xml
      expect(xml).to include('sequence duration="29029/2400s"')
    end

    it 'calculates correct offsets for sequential clips' do
      generator = ButterCut::FCPX.new([{ path: video_file_path }, { path: video_file_path }])
      xml = generator.to_xml

      # First clip should have initial offset (0s)
      expect(xml).to include('offset="0s"')
      # Second clip should have offset = initial_offset + clip_duration
      # 0s + 29029/4800s = 29029/4800s
      expect(xml).to include('offset="29029/4800s"')
    end

    it 'automatically calculates duration when start_at is provided without duration' do
      # Asset duration is 29029/4800s (6.044 seconds)
      # If start_at is 48000/24000s (2 seconds), it gets rounded to nearest frame boundary: 1001/500s (48 frames)
      # Duration is then calculated as asset_duration - start_at_rounded and also rounded to frame boundary
      generator = ButterCut::FCPX.new([{ path: video_file_path, start_at: '48000/24000s' }])
      xml = generator.to_xml

      # start_at should be rounded to frame boundary (48 frames = 1001/500s)
      expect(xml).to include('start="1001/500s"')
      # Duration should be calculated and rounded to frame boundary
      expect(xml).to include('duration="97097/24000s"')
    end

    describe 'multi-rate clip handling' do
      let(:clip_a_path) { '/tmp/clip_a.mov' }
      let(:clip_b_path) { '/tmp/clip_b.mov' }
      let(:metadata_by_path) do
        {
          clip_a_path => build_metadata(
            frame_rate: '24000/1001',
            duration_seconds: 6.0,
            timecode: '00:00:00:00'
          ),
          clip_b_path => build_metadata(
            frame_rate: '30000/1001',
            duration_seconds: 2.0,
            timecode: '00:00:00;00'
          )
        }
      end

      before do
        allow_any_instance_of(ButterCut::FCPX).to receive(:extract_metadata_from_ffprobe) do |_instance, path|
          metadata_by_path.fetch(path)
        end
      end

      # The trim still counts whole SOURCE frames — one 29.97 frame here — but
      # what Final Cut reads has to land on the SEQUENCE's grid, which clip_a
      # set to 23.976. 1001/30000s is 0.8 of a sequence frame, so it emits as
      # the one frame it rounds to.
      it 'rounds a trim on the source grid, then emits it on the sequence grid' do
        generator = ButterCut::FCPX.new([
          { path: clip_a_path },
          { path: clip_b_path, start_at: '1001/30000s' }
        ])

        xml = generator.to_xml
        asset_id = asset_id_for(generator, clip_b_path)
        expect(xml).to match(/ref="#{Regexp.escape(asset_id)}"[^>]*start="1001\/24000s"/)
      end
    end

    # 23.976 footage in a 24p sequence — the rate the first clip set — is the
    # mixed-rate case real cuts hit constantly (any NTSC-rate camera clip
    # alongside a 24p one). Every source-anchored value then lands BETWEEN
    # sequence frames, and Final Cut answers on import with "The item is not on
    # an edit frame boundary", then pads the timeline with 1-frame crumbs: a
    # 32-second cut arrives 32:03 long (reproduced in Final Cut Pro 11).
    describe 'a 23.976 source conformed onto a 24p timeline' do
      let(:timeline_path) { '/tmp/fcpx_24p.mov' }
      let(:conformed_path) { '/tmp/fcpx_2398.mov' }
      let(:metadata_by_path) do
        {
          timeline_path => build_metadata(frame_rate: '24/1', duration_seconds: 10.0),
          # 01:00:00:00 at 23.976 is 3603.6s — 86486.4 frames of a 24p
          # sequence, four tenths of a frame past a boundary.
          conformed_path => build_metadata(frame_rate: '24000/1001', duration_seconds: 25.025,
                                           timecode: '01:00:00:00')
        }
      end

      before { stub_ffprobe(metadata_by_path) }

      def conformed_clip(**clip)
        doc = Nokogiri::XML(ButterCut::FCPX.new([{ path: timeline_path }, clip]).to_xml)
        doc.xpath('//spine/asset-clip').last
      end

      it 'lands a trimmed conformed clip on the nearest whole sequence frame' do
        clip = conformed_clip(path: conformed_path, start_at: 2.0, duration: 4.0)

        # 3603.6s of timecode plus a 48-source-frame trim (2.002s) is 86534.448
        # sequence frames, well inside the media — the nearest frame wins.
        expect(sequence_frames(clip['start'])).to eq(86_534)
        expect(sequence_frames(clip['duration'])).to eq(96)
      end

      it 'never starts an untrimmed conformed clip before its own first frame' do
        clip = conformed_clip(path: conformed_path, duration: 4.0)

        # The media starts at 86486.4. The nearest frame, 86486, is four tenths
        # of a frame BEFORE it — footage that doesn't exist — so the start
        # snaps forward to the first frame the media actually covers.
        expect(sequence_frames(clip['start'])).to eq(86_487)
      end

      it 'stops an untrimmed conformed clip at its own last frame' do
        clip = conformed_clip(path: conformed_path)

        # The media covers 86486.4 to 87087.0. Its 600.6-frame length rounds
        # to 601 on the sequence grid, and the head snap moved the start a
        # further 0.6 frame later — read from the snapped head, the media has
        # exactly 600 whole frames left, so the clip stops at 87087.
        expect(sequence_frames(clip['start'])).to eq(86_487)
        expect(sequence_frames(clip['duration'])).to eq(600)
      end

      it 'leaves the clip that set the sequence rate untouched' do
        doc = Nokogiri::XML(ButterCut::FCPX.new([
          { path: timeline_path }, { path: conformed_path, duration: 4.0 }
        ]).to_xml)

        expect(doc.at_xpath('//sequence')['format']).to eq('r1')
        expect(doc.at_xpath('//format[@id="r1"]')['frameDuration']).to eq('1/24s')
        expect(doc.xpath('//spine/asset-clip').first['start']).to eq('0s')
      end
    end

    # A speed change is a <timeMap> — clip time against media time, one
    # straight line from the media head — and the clip's start and duration
    # are then measured in that retimed time. The shape Resolve's own FCPXML
    # export writes for a constant-speed clip; Resolve 21 imports it at the
    # right speed on the right source frames (as a compound clip — see
    # resolve_spec.rb).
    describe 'speed changes' do
      let(:clip_path) { '/tmp/fcpx_speed.mov' }
      let(:untimed_path) { '/tmp/fcpx_speed_untimed.mov' }

      before do
        stub_ffprobe(clip_path => build_metadata(frame_rate: '24/1', duration_seconds: 20.0, timecode: '01:00:00:00'),
                     untimed_path => build_metadata(frame_rate: '24/1', duration_seconds: 20.0))
      end

      def spine(*clips) = Nokogiri::XML(ButterCut::FCPX.new(clips).to_xml).xpath('//spine/asset-clip')

      it 'plays the source span in half the timeline time at 200%' do
        clip = spine({ path: clip_path, start_at: 4.0, duration: 4.0, speed: 200 }).first

        expect(fraction_seconds(clip['duration'])).to eq(2)
        # 4s into media that starts at 01:00:00:00, at double speed.
        expect(fraction_seconds(clip['start'])).to eq(3602)
      end

      it 'maps clip time onto media time from the media head to its tail' do
        timepts = spine({ path: clip_path, start_at: 4.0, duration: 4.0, speed: 200 })
                  .first.xpath('timeMap/timept')

        expect(timepts.map { |pt| [fraction_seconds(pt['time']), fraction_seconds(pt['value'])] })
          .to eq([[3600, 3600], [3610, 3620]])
        expect(timepts.map { |pt| pt['interp'] }).to all(eq('linear'))
      end

      it 'stretches the source span at 50%' do
        clip = spine({ path: clip_path, start_at: 4.0, duration: 2.0, speed: 50 }).first

        expect(fraction_seconds(clip['duration'])).to eq(4)
        expect(fraction_seconds(clip['start'])).to eq(3608)
        expect(fraction_seconds(clip.xpath('timeMap/timept').last['time'])).to eq(3640)
      end

      it 'anchors the map at zero for media without timecode' do
        clip = spine({ path: untimed_path, start_at: 3.0, duration: 3.0, speed: 300 }).first

        expect(fraction_seconds(clip['start'])).to eq(1)
        expect(clip.xpath('timeMap/timept').first['time']).to eq('0s')
      end

      it 'places the next clip after the retimed length' do
        clips = spine({ path: clip_path, start_at: 4.0, duration: 4.0, speed: 400 },
                      { path: clip_path, start_at: 0.0, duration: 1.0 })

        expect(fraction_seconds(clips.last['offset'])).to eq(1)
      end

      # Order is part of the DTD: timing params (timeMap) before intrinsic
      # params (adjust-volume).
      it 'writes the timeMap ahead of adjust-volume, so a muted retimed clip stays valid' do
        clip = spine({ path: clip_path, start_at: 4.0, duration: 4.0, speed: 200, mute: true }).first

        expect(clip.element_children.map(&:name)).to eq(%w[timeMap adjust-volume])
        expect(clip.at_xpath('adjust-volume')['amount']).to eq('-96')
      end

      it 'writes no timeMap for a clip at normal speed' do
        clip = spine({ path: clip_path, start_at: 4.0, duration: 4.0 }).first

        expect(clip.at_xpath('timeMap')).to be_nil
        expect(fraction_seconds(clip['start'])).to eq(3604)
      end
    end

    describe 'per-asset format resources' do
      let(:clip_709_path) { '/tmp/clip_709.mov' }
      let(:clip_hdr_path) { '/tmp/clip_hdr.mov' }
      let(:metadata_by_path) do
        {
          clip_709_path => build_metadata(
            frame_rate: '24000/1001',
            duration_seconds: 6.0
          ),
          clip_hdr_path => build_metadata(
            frame_rate: '30/1',
            duration_seconds: 2.0,
            width: 3840,
            height: 2160,
            color_primaries: 'bt2020',
            color_transfer: nil
          )
        }
      end

      before do
        allow_any_instance_of(ButterCut::FCPX).to receive(:extract_metadata_from_ffprobe) do |_instance, path|
          metadata_by_path.fetch(path)
        end
      end

      it 'gives a source that differs from the timeline its own format resource' do
        generator = ButterCut::FCPX.new([{ path: clip_709_path }, { path: clip_hdr_path }])
        xml = generator.to_xml

        expect(xml).to include('<format id="r_fmt_3840x2160_1_30_9-1-9" height="2160" width="3840" ' \
                               'frameDuration="1/30s" colorSpace="9-1-9 (Rec. 2020)"/>')
        hdr_asset_id = asset_id_for(generator, clip_hdr_path)
        expect(xml).to match(/<asset id="#{Regexp.escape(hdr_asset_id)}"[^>]*format="r_fmt_3840x2160_1_30_9-1-9"/)
      end

      it 'keeps the timeline sequence and matching assets on the timeline format' do
        generator = ButterCut::FCPX.new([{ path: clip_709_path }, { path: clip_hdr_path }])
        xml = generator.to_xml

        expect(xml).to include('<sequence duration=')
        expect(xml).to match(/<sequence [^>]*format="r1"/)
        first_asset_id = asset_id_for(generator, clip_709_path)
        expect(xml).to match(/<asset id="#{Regexp.escape(first_asset_id)}"[^>]*format="r1"/)
      end

      it 'emits a single format when every source matches the timeline' do
        generator = ButterCut::FCPX.new([{ path: clip_709_path }, { path: clip_709_path }])
        xml = generator.to_xml

        expect(xml.scan(/<format /).length).to eq(1)
      end
    end

    # Vertical phone footage is stored as a LANDSCAPE frame (e.g. 3840x2160)
    # with a display-matrix rotation flag. Final Cut and Resolve rotate the
    # pixels upright from that flag, but the <format> elements must declare
    # DISPLAY dimensions — a raw landscape declaration squeezes the upright
    # clip into a landscape sequence with a landscape-declared asset format.
    describe 'rotated-portrait sources' do
      let(:rotated_path)    { '/tmp/fcpx_rotated.mov' }
      let(:cw_rotated_path) { '/tmp/fcpx_cw_rotated.mov' }
      let(:upright_path)    { '/tmp/fcpx_upright.mov' }
      let(:metadata_by_path) do
        {
          # Vertical footage stored landscape with a -90 display-matrix flag.
          rotated_path => build_metadata(frame_rate: '30/1', duration_seconds: 4.0,
                                         width: 3840, height: 2160, rotation: -90),
          # The other quarter-turn: +90 normalizes to 270 clockwise.
          cw_rotated_path => build_metadata(frame_rate: '30/1', duration_seconds: 4.0,
                                            width: 3840, height: 2160, rotation: 90),
          # Ordinary landscape footage of the same stored frame, no rotation.
          upright_path => build_metadata(frame_rate: '30/1', duration_seconds: 3.0,
                                         width: 3840, height: 2160)
        }
      end

      before { stub_ffprobe(metadata_by_path) }

      def doc_for(clips)
        Nokogiri::XML(ButterCut::FCPX.new(clips).to_xml)
      end

      it 'declares a portrait timeline format when the first clip is a quarter turn' do
        format = doc_for([{ path: rotated_path }]).at_xpath('//format[@id="r1"]')

        expect(format['width']).to eq('2160')
        expect(format['height']).to eq('3840')
      end

      it 'treats a +90 source the same as a -90 source' do
        format = doc_for([{ path: cw_rotated_path }]).at_xpath('//format[@id="r1"]')

        expect(format['width']).to eq('2160')
        expect(format['height']).to eq('3840')
      end

      it 'keeps a lone quarter-turn clip on the timeline format' do
        doc = doc_for([{ path: rotated_path }])

        expect(doc.xpath('//format').length).to eq(1)
        expect(doc.at_xpath('//asset')['format']).to eq('r1')
      end

      it 'declares display dimensions in a rotated asset format id and element' do
        # Upright first clip -> landscape timeline; the rotated clip differs
        # and gets its own format, declared portrait.
        doc = doc_for([{ path: upright_path }, { path: rotated_path }])
        format = doc.at_xpath('//format[@id="r_fmt_2160x3840_1_30_1-1-1"]')

        expect(format).not_to be_nil
        expect(format['width']).to eq('2160')
        expect(format['height']).to eq('3840')
      end

      it 'keeps upright and quarter-turn variants of the same stored frame distinct' do
        # Rotated first clip -> portrait timeline (r1); the upright clip of the
        # same stored 3840x2160 must land on its own landscape format, not r1.
        doc = doc_for([{ path: rotated_path }, { path: upright_path }])
        formats = doc.xpath('//format').to_h { |f| [f['id'], [f['width'], f['height']]] }

        expect(formats['r1']).to eq(%w[2160 3840])
        expect(formats['r_fmt_3840x2160_1_30_1-1-1']).to eq(%w[3840 2160])
      end

      it 'leaves upright sources on raw landscape dimensions' do
        format = doc_for([{ path: upright_path }]).at_xpath('//format[@id="r1"]')

        expect(format['width']).to eq('3840')
        expect(format['height']).to eq('2160')
      end
    end
  end

  describe 'full project exports', :fixtures do
    let(:media_paths) do
      %w[
        MVI_0309_720p.mov
        MVI_0323_720p.mov
        P1044376_timecode_fixture.mov
      ].map { |filename| File.expand_path("../fixtures/media/#{filename}", __dir__) }
    end

    let(:uuid_sequence) do
      %w[event-uid project-uid]
    end

    it 'matches the full-clip fixture output' do
      generator = ButterCut::FCPX.new(media_paths.map { |path| { path: path } })
      stub_uuid_sequence(generator, uuid_sequence)

      xml = generator.to_xml
      expected = expected_full_xml('full_media_all_clips', generator, media_paths)

      expect(xml.strip).to eq(expected.strip)
    end

    it 'matches the last-second fixture output' do
      metadata_generator = ButterCut::FCPX.new(media_paths.map { |path| { path: path } })

      last_second_clips = media_paths.map do |path|
        duration_seconds = metadata_generator.video_duration(path)
        start_seconds = [duration_seconds - 1.0, 0].max

        {
          path: path,
          start_at: metadata_generator.seconds_to_fraction(start_seconds),
          duration: metadata_generator.seconds_to_fraction(1.0)
        }
      end

      generator = ButterCut::FCPX.new(last_second_clips)
      stub_uuid_sequence(generator, uuid_sequence)

      xml = generator.to_xml
      expected = expected_full_xml('full_media_last_second', generator, media_paths)

      expect(xml.strip).to eq(expected.strip)
    end
  end

  describe '#save' do
    let(:filename) { 'test_output.fcpxml' }

    after do
      File.delete(filename) if File.exist?(filename)
    end

    it 'saves XML to a file' do
      generator = ButterCut::FCPX.new([{ path: video_file_path }])
      generator.save(filename)

      expect(File.exist?(filename)).to be true
      content = File.read(filename)
      expect(content).to include('<fcpxml version="1.12">')
    end

    it 'saves complete valid FCPXML' do
      generator = ButterCut::FCPX.new([{ path: video_file_path }])
      generator.save(filename)

      content = File.read(filename)
      expect(content).to include('<?xml version="1.0" encoding="utf-8"?>')
      expect(content).to include('<resources>')
      expect(content).to include('<library')
      expect(content).to include('</fcpxml>')
    end
  end
end
