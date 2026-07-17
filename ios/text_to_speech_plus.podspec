#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html
#
Pod::Spec.new do |s|
  s.name             = 'text_to_speech_plus'
  s.version          = '1.0.0'
  s.summary          = 'A modern Flutter plugin for Text-to-Speech (TTS).'
  s.description      = <<-DESC
A modern Flutter plugin for Text-to-Speech (TTS) capabilities across Android, iOS, Web, Windows, and macOS.
                       DESC
  s.homepage         = 'https://github.com/shirsh/text_to_speech_plus'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Shirsh Shukla' => 'eyedea32@gmail.com' }
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.public_header_files = 'Classes/**/*.h'
  s.dependency 'Flutter'
  s.ios.deployment_target = '12.0'
  s.swift_version = '5.0'
  s.static_framework = true
end
