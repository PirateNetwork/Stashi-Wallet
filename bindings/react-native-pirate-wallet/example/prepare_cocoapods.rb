require 'digest'
require 'fileutils'
require 'open-uri'
require 'rubygems/package'
require 'tmpdir'

name = 'cocoapods-core'
release = "#{name}-1.17.0"
sha256 = 'a9e3d0dd36ab1b48935236d77a15cad9171217f13c6010c8e2ae3c0f455daf5b'
bundle_dir = File.join(__dir__, '.bundle')
destination = File.join(bundle_dir, release)
exit if File.file?(File.join(destination, "#{name}.gemspec"))

FileUtils.mkdir_p(bundle_dir)
Dir.mktmpdir('prepare-cocoapods-', bundle_dir) do |dir|
  archive = File.join(dir, "#{release}.gem")
  URI.open("https://rubygems.org/gems/#{release}.gem", 'rb') do |input|
    IO.copy_stream(input, archive)
  end
  abort "SHA-256 mismatch for #{release}" unless Digest::SHA256.file(archive).hexdigest == sha256

  package = Gem::Package.new(archive)
  spec = package.spec
  active_support = spec.runtime_dependencies.find { |dependency| dependency.name == 'activesupport' }
  unless active_support&.requirement == Gem::Requirement.new('>= 5.0', '< 8')
    abort "Unexpected Active Support requirement in #{release}"
  end

  # Apply the dependency bound from CocoaPods/Core#790 to the published gem.
  spec.dependencies.delete(active_support)
  spec.add_runtime_dependency('activesupport', '>= 5.0', '< 8.1')
  source = File.join(dir, release)
  package.extract_files(source)
  File.write(File.join(source, "#{name}.gemspec"), spec.to_ruby)
  File.rename(source, destination)
end
