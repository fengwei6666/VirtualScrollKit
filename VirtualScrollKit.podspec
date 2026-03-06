Pod::Spec.new do |s|
  s.name             = 'VirtualScrollKit'
  s.version          = '0.1.0'
  s.summary          = 'A reusable virtualized scroll container for iOS.'
  s.description      = <<-DESC
VirtualScrollKit is a reusable high-frequency update scroll container.
It supports vertical/horizontal axis, continuous/paging scroll modes,
cell reuse, and gesture-conflict handling.
  DESC
  s.homepage         = 'https://github.com/fengwei6666/VirtualScrollKit'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'mbc' => 'mbc@example.com' }
  s.platform         = :ios, '13.0'
  s.swift_versions   = ['5.9', '5.10']
  s.source           = { :git => 'https://github.com/fengwei6666/VirtualScrollKit.git', :tag => s.version.to_s }
  s.source_files     = 'Sources/VirtualScrollKit/**/*.swift'
  s.frameworks       = 'UIKit'
end
