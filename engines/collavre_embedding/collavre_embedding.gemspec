require_relative "lib/collavre_embedding/version"

Gem::Specification.new do |spec|
  spec.name = "collavre_embedding"
  spec.version = CollavreEmbedding::VERSION
  spec.authors = [ "Collavre" ]
  spec.summary = "Optional search by meaning for Collavre"
  spec.license = "AGPL"
  spec.files = Dir.chdir(__dir__) { Dir["{app,config,lib}/**/*", "README.md"] }
  spec.add_dependency "rails", ">= 8.0"
  spec.add_dependency "collavre"
end
