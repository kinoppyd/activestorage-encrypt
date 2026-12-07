require_relative "lib/active_storage/encrypt/version"

Gem::Specification.new do |spec|
  spec.name = "active_storage_encrypt"
  spec.version = ActiveStorage::Encrypt::VERSION
  spec.authors = ["ActiveStorage::Encrypt contributors"]
  spec.summary = "Authenticated encryption for individual Active Storage attachments"
  spec.required_ruby_version = ">= 3.2"
  spec.files = Dir["{app,lib}/**/*", "README.md"].select { |path| File.file?(path) }
  spec.add_dependency "activestorage", "~> 8.1.0"
  spec.add_dependency "railties", "~> 8.1.0"
end
