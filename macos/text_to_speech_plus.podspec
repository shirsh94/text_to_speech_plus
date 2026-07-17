#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html
#
Pod::Spec.new do |s|
    s.name             = 'text_to_speech_plus'
    s.version          = '1.0.0'
    s.summary          = 'macOS implementation of the text_to_speech_plus plugin.'
    s.description      = <<-DESC
  A modern Flutter plugin for Text-to-Speech (TTS) capabilities across Android, iOS, Web, Windows, and macOS.
                         DESC
    s.homepage         = 'https://github.com/shirsh/text_to_speech_plus'
    s.license          = { :file => '../LICENSE' }
    s.author           = { 'Shirsh Shukla' => 'eyedea32@gmail.com' }
    s.source           = { :path => '.' }
    s.source_files = 'Classes/**/*'
    s.dependency 'FlutterMacOS'
  
    s.platform = :osx, '10.15'
    s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
    s.swift_version = '5.0'
end
