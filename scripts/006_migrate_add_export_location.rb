#!/usr/bin/env ruby
# frozen_string_literal: true

# Migration script: Add export_location to libraries that predate it.
#
# export_location is a library's own folder for the copy the cut skill makes
# after each export. Blank means "follow the global setting" — exactly how a
# library behaved before the key existed — so the migration adds it blank.
#
# Libraries that already have the key are left alone. The edit is textual (the
# line goes right after the setup keys) so the rest of the file is untouched.
#
# Usage: ruby scripts/006_migrate_add_export_location.rb [library_name]
#        ruby scripts/006_migrate_add_export_location.rb --all

require 'date'
require 'yaml'

ANCHOR_KEYS = /^(language|editor|transcript_refinement):/

def migrate_library(library_path)
  unless File.exist?(library_path)
    puts "  ✗ Not found: #{library_path}"
    return false
  end

  content = File.read(library_path, encoding: 'UTF-8')

  if content.match?(/^export_location:/)
    puts '  - Already has export_location; no change'
    return false
  end

  lines = content.lines
  anchor = lines.rindex { |line| line.match?(ANCHOR_KEYS) }
  unless anchor
    puts '  ✗ No top-level language/editor/transcript_refinement key found; skipping'
    return false
  end

  lines[anchor] = "#{lines[anchor]}\n" unless lines[anchor].end_with?("\n")
  lines.insert(anchor + 1, "export_location:\n")
  new_content = lines.join

  parsed = begin
    YAML.load(new_content, permitted_classes: [Date, Time, Symbol])
  rescue Psych::SyntaxError
    nil
  end
  unless parsed.is_a?(Hash) && parsed.key?('export_location') && parsed['export_location'].nil?
    puts '  ✗ Insert produced unexpected YAML; refusing to write'
    return false
  end

  File.write(library_path, new_content)
  puts '  ✓ Added export_location (blank: follows the global setting)'
  true
end

def find_libraries
  Dir.glob('libraries/*/library.yaml')
end

if __FILE__ == $PROGRAM_NAME
  if ARGV.empty?
    puts 'Usage: ruby scripts/006_migrate_add_export_location.rb [library_name]'
    puts '       ruby scripts/006_migrate_add_export_location.rb --all'
    exit 1
  end

  if ARGV[0] == '--all'
    libraries = find_libraries
    puts "Migrating #{libraries.length} libraries...\n\n"
    libraries.each do |lib_path|
      puts "#{lib_path.split('/')[1]}:"
      migrate_library(lib_path)
    end
  else
    library_name = ARGV[0]
    puts "#{library_name}:"
    migrate_library("libraries/#{library_name}/library.yaml")
  end

  puts "\nMigration complete."
end
