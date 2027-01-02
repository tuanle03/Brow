#!/usr/bin/env ruby
# frozen_string_literal: true

# Registers the Dock scene files via the `xcodeproj` gem — never hand-edit
# project.pbxproj. Idempotent; files that do not exist yet are left out.
#
# Usage: ruby tools/xcodeproj/add_dock_scene_files.rb

require 'xcodeproj'

ROOT = File.expand_path('../..', __dir__)
project = Xcodeproj::Project.open(File.join(ROOT, 'Brow.xcodeproj'))

FILES = {
  'Brow' => [%w[Brow managers DockScene], 'Brow/Managers/DockScene', %w[
    DockGround.swift DockSceneMode.swift DinoPose.swift DinoWalk.swift Dino.swift DinoPair.swift
    SceneBrush.swift DockSceneArt.swift DinoArt.swift DockSceneView.swift DockTracker.swift DockSceneController.swift
  ]],
  'BrowTests' => [%w[BrowTests], 'BrowTests', %w[
    DockFixture.swift DockGroundTests.swift DinoTests.swift DinoArtTests.swift DockSceneViewTests.swift
    DockSceneControllerTests.swift
  ]]
}.freeze

FILES.each do |target_name, (path, folder, filenames)|
  target = project.targets.find { |t| t.name == target_name } or raise "No target '#{target_name}'"
  group = path.reduce(project.main_group) do |g, name|
    g[name] || (name == 'DockScene' ? g.new_group(name, name) : raise("No group '#{path.join('/')}'"))
  end
  filenames.select { |f| File.exist?(File.join(ROOT, folder, f)) }.each do |filename|
    ref = group.files.find { |f| f.path == filename } || group.new_file(filename)
    target.add_file_references([ref]) unless target.source_build_phase.files_references.include?(ref)
  end
end

project.save
