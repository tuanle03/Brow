#!/usr/bin/env ruby
# frozen_string_literal: true

# Adds source files to a target of Brow.xcodeproj, in the group that mirrors
# their folder. With --remove it takes them out again. Safe to run twice.
#
#   tools/xcodeproj/add_files.rb <target>[,<target>…] <path>…
#   tools/xcodeproj/add_files.rb --remove <path>…

require 'xcodeproj'

ROOT = File.expand_path('../..', __dir__)
project = Xcodeproj::Project.open(File.join(ROOT, 'Brow.xcodeproj'))
removing = ARGV.first == '--remove'
ARGV.shift if removing
targets = removing ? [] : ARGV.shift.split(',').map do |name|
  project.targets.find { |t| t.name == name } or abort "No target #{name}"
end

ARGV.each do |path|
  full = File.join(ROOT, path)
  ref = project.files.find { |f| f.real_path.to_s == full }
  if removing
    ref&.build_files&.each(&:remove_from_project)
    ref&.remove_from_project
    puts "removed #{path}"
    next
  end
  abort "No file #{path}" unless File.file?(full)
  unless ref
    folder = File.dirname(full)
    group = project.objects.select { |o| o.isa == 'PBXGroup' }.find { |g| g.real_path.to_s == folder }
    abort "No group for #{folder}" unless group
    ref = group.new_file(File.basename(path))
  end
  targets.each { |t| t.add_file_references([ref]) unless t.source_build_phase.files_references.include?(ref) }
  puts "added #{path}"
end
project.save
