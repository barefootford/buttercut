require 'spec_helper'
require 'tmpdir'
require 'yaml'
require_relative '../../lib/buttercut/settings'

RSpec.describe Settings do
  def with_settings(contents)
    Dir.mktmpdir('settings-spec-') do |dir|
      path = File.join(dir, 'settings.yaml')
      File.write(path, contents) unless contents.nil?
      yield Settings.load(path: path)
    end
  end

  describe '#parallel_jobs' do
    it 'reads a positive integer' do
      with_settings("parallel_jobs: 4\n") { |s| expect(s.parallel_jobs).to eq(4) }
    end

    it 'defaults to 2 when the key is absent' do
      with_settings("whisper_model: small\n") { |s| expect(s.parallel_jobs).to eq(2) }
    end

    it 'defaults to 2 when the value is blank' do
      with_settings("parallel_jobs:\n") { |s| expect(s.parallel_jobs).to eq(2) }
    end

    it 'defaults to 2 for non-numeric or non-positive values' do
      with_settings("parallel_jobs: lots\n") { |s| expect(s.parallel_jobs).to eq(2) }
      with_settings("parallel_jobs: 0\n") { |s| expect(s.parallel_jobs).to eq(2) }
      with_settings("parallel_jobs: -3\n") { |s| expect(s.parallel_jobs).to eq(2) }
    end

    it 'defaults to 2 when the file is missing entirely' do
      with_settings(nil) { |s| expect(s.parallel_jobs).to eq(2) }
    end
  end

  describe '#whisper_model' do
    it 'reads the configured model straight from settings.yaml' do
      with_settings("whisper_model: turbo\n") { |s| expect(s.whisper_model).to eq('turbo') }
    end

    it 'raises when blank or missing — settings.yaml is the source of truth, no code default' do
      with_settings("whisper_model:\n") { |s| expect { s.whisper_model }.to raise_error(/whisper_model is not set/) }
      with_settings("editor: fcpx\n") { |s| expect { s.whisper_model }.to raise_error(/whisper_model is not set/) }
    end
  end

  describe 'beta features' do
    it 'reads every flag as off when the key is absent' do
      with_settings("whisper_model: small\n") do |s|
        expect(s.beta_feature?('multicam')).to be(false)
        expect(s.beta_features).to eq({})
      end
    end

    it 'reads a flag as on only when explicitly truthy' do
      with_settings("beta_features:\n  multicam: true\n  other: false\n") do |s|
        expect(s.beta_feature?('multicam')).to be(true)
        expect(s.beta_feature?('other')).to be(false)
        expect(s.beta_feature?('unlisted')).to be(false)
      end
    end
  end

  describe 'export copy' do
    it 'copies to the Desktop by default' do
      with_settings("whisper_model: small\n") do |s|
        expect(s.save_to_desktop_after_export).to be(true)
        expect(s.export_copy_dir).to eq('~/Desktop')
      end
    end

    it 'reads a configured folder and an explicit off' do
      with_settings("save_to_desktop_after_export: false\nexport_copy_dir: ~/Movies/Exports\n") do |s|
        expect(s.save_to_desktop_after_export).to be(false)
        expect(s.export_copy_dir).to eq('~/Movies/Exports')
      end
    end

    it 'falls back to the Desktop when the folder is blank' do
      with_settings("export_copy_dir:\n") { |s| expect(s.export_copy_dir).to eq('~/Desktop') }
    end

    it 'accepts absolute and home folders but not relative or ~name ones' do
      expect(Settings.folder_path?('/Volumes/Shoot')).to be(true)
      expect(Settings.folder_path?('~')).to be(true)
      expect(Settings.folder_path?('~/Movies/Exports')).to be(true)
      expect(Settings.folder_path?('exports')).to be(false)
      expect(Settings.folder_path?('~Desktop')).to be(false)
      expect(Settings.folder_path?('  ')).to be(false)
    end

    it 'strips a valid folder, clears a blank one, and rejects the rest by name' do
      expect(Settings.folder!(' ~/Movies/Exports ')).to eq('~/Movies/Exports')
      expect(Settings.folder!('  ')).to be_nil
      expect { Settings.folder!('exports', name: 'Export copy folder') }
        .to raise_error(ArgumentError, /\AExport copy folder must be a full folder path, like ~\/Movies\/Exports/)
    end

    it 'knows whether the user has answered the copy question' do
      with_settings("whisper_model: small\n") { |s| expect(s.export_copy_answered?).to be(false) }
      with_settings("save_to_desktop_after_export: false\n") { |s| expect(s.export_copy_answered?).to be(true) }
    end
  end
end
