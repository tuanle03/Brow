#!/usr/bin/env ruby
# frozen_string_literal: true

# `Brow/Managers/DisplayControl` is a classic PBXGroup, so new .swift
# files are invisible to the build until registered in a Sources phase. This
# registers the display-brightness files via the `xcodeproj` gem — never hand-edit
# project.pbxproj. Idempotent.
#
# Usage: ruby tools/xcodeproj/add_display_brightness_files.rb

require 'xcodeproj'

project = Xcodeproj::Project.open(File.expand_path('../../Brow.xcodeproj', __dir__))

FILES = {
  'Brow' => {
    %w[Brow managers DisplayControl] => %w[DimmingOverlay.swift]
  }
}.freeze

FILES.each do |target_name, groups|
  target = project.targets.find { |t| t.name == target_name } or raise "No target '#{target_name}'"
  groups.each do |path, filenames|
    group = path.reduce(project.main_group) { |g, name| g[name] or raise "No group '#{path.join('/')}'" }
    filenames.each do |filename|
      ref = group.files.find { |f| f.path == filename } || group.new_file(filename)
      target.add_file_references([ref]) unless target.source_build_phase.files_references.include?(ref)
    end
  end
end

project.save
