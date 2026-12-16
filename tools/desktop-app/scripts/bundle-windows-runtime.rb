# frozen_string_literal: true

require "fileutils"

# ridk exec exposes the RubyInstaller Devkit's UCRT toolchain on PATH.
destination = ARGV.fetch(0)
ucrt = ENV.fetch("PATH").split(File::PATH_SEPARATOR).find do |dir|
  File.expand_path(dir).match?(%r{/ucrt64/bin\z}i)
end
abort "Missing UCRT64 Devkit on PATH" unless ucrt

%w[libgcc_s_seh-1.dll libstdc++-6.dll libwinpthread-1.dll].each do |dll|
  FileUtils.cp(File.join(ucrt, dll), File.join(destination, dll))
end
