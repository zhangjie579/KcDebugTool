#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/kc-ui-inspector-tests.XXXXXX")"
# Requires the xcodeproj Ruby gem (included with CocoaPods).
ruby - "$source_dir" "$build_dir" <<'RUBY'
require 'xcodeproj'
source, build = ARGV
project = Xcodeproj::Project.new(File.join(build, 'Inspector.xcodeproj'))
target = project.new_target(:unit_test_bundle, 'InspectorTests', :ios, '13.0')
[File.join(source, 'KcUIInspector.m'), File.join(source, 'Tests/KcUIInspectorTests.m')].each do |path|
  target.source_build_phase.add_file_reference(project.main_group.new_file(path))
end
target.build_configurations.each do |config|
  config.build_settings['GENERATE_INFOPLIST_FILE'] = 'YES'
  config.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.kcdebug.inspector.tests'
  config.build_settings['CLANG_ENABLE_OBJC_ARC'] = 'YES'
  config.build_settings['HEADER_SEARCH_PATHS'] = source
  config.build_settings['CODE_SIGNING_ALLOWED'] = 'NO'
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(target)
scheme.add_test_target(target)
scheme.save_as(project.path, 'InspectorTests')
RUBY
# Override with DESTINATION='platform=iOS Simulator,id=...' as needed.
xcodebuild test -project "$build_dir/Inspector.xcodeproj" -scheme InspectorTests \
  -destination "${DESTINATION:-platform=iOS Simulator,name=iPhone 17 Pro}" \
  -derivedDataPath "$build_dir/DerivedData" -resultBundlePath "$build_dir/Results.xcresult" \
  CODE_SIGNING_ALLOWED=NO
