#!/usr/bin/env ruby
# frozen_string_literal: true

# Registers the device battery files and the Bluetooth usage description via the
# `xcodeproj` gem — never hand-edit project.pbxproj. Idempotent.
#
# Usage: ruby tools/xcodeproj/add_device_battery_files.rb

require 'xcodeproj'

project = Xcodeproj::Project.open(File.expand_path('../../Brow.xcodeproj', __dir__))

FILES = {
  'Brow' => {
    %w[Brow managers DeviceBattery] => %w[
      DeviceBattery.swift AccessoryBatteryReader.swift MobileDeviceReader.swift
      PhoneBluetoothReader.swift DeviceBatteryCenter.swift
    ],
    %w[Brow components Notch] => %w[DeviceBatteryViews.swift]
  },
  'BrowTests' => {
    %w[BrowTests] => %w[DeviceBatteryTests.swift DeviceBatteryCenterTests.swift]
  }
}.freeze

FILES.each do |target_name, groups|
  target = project.targets.find { |t| t.name == target_name } or raise "No target '#{target_name}'"
  groups.each do |path, filenames|
    group = path.reduce(project.main_group) do |g, name|
      g[name] || (name == 'DeviceBattery' ? g.new_group(name, name) : raise("No group '#{path.join('/')}'"))
    end
    filenames.each do |filename|
      ref = group.files.find { |f| f.path == filename } || group.new_file(filename)
      target.add_file_references([ref]) unless target.source_build_phase.files_references.include?(ref)
    end
  end
end

project.targets.find { |t| t.name == 'Brow' }.build_configurations.each do |config|
  config.build_settings['INFOPLIST_KEY_NSBluetoothAlwaysUsageDescription'] =
    'Brow uses Bluetooth to read the battery level of your iPhone when it is not on the same Wi-Fi'
end

project.save
