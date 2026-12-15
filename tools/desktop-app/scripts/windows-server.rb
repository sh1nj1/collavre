# frozen_string_literal: true

require "digest"
require "fileutils"
require "rbconfig"

Dir.chdir(File.expand_path("../../..", __dir__))
ruby = RbConfig.ruby
data = File.expand_path(ENV.fetch("COLLAVRE_DATA_DIR"))
ENV.update(
  "COLLAVRE_DATA_DIR" => data,
  "PATH" => [ File.dirname(ruby), ENV["PATH"] ].join(File::PATH_SEPARATOR),
  "BUNDLE_GEMFILE" => File.expand_path("Gemfile"),
  "BUNDLE_PATH" => File.expand_path("tools/desktop-app/vendor/bundle"),
  "BUNDLE_WITHOUT" => "development:test:production",
  "BUNDLE_WITH" => "desktop",
  "BUNDLE_FROZEN" => "true",
  "BUNDLE_VERSION" => "system",
  "RAILS_ENV" => "desktop",
  "ACTIVE_STORAGE_DISK_ROOT" => "#{data}/storage",
  "FLOCK_DIR" => "#{data}/tmp",
  "DISABLE_BOOTSNAP" => "1",
  "SOLID_QUEUE_IN_PUMA" => "true",
  "PIDFILE" => "#{data}/tmp/pids/desktop-server.pid"
)
FileUtils.mkdir_p([ ENV["ACTIVE_STORAGE_DISK_ROOT"], File.dirname(ENV["PIDFILE"]) ])
host = ENV.fetch("COLLAVRE_BIND_HOST", "127.0.0.1")
ENV["DEFAULT_URL_HOST"] ||= ENV["COLLAVRE_ALLOWED_HOSTS"]&.split(",")&.first&.strip if host == "0.0.0.0"

key = IO.popen([ ruby, File.join(__dir__, "provision-secrets.rb") ], &:read).strip
abort "Secret provisioning failed" unless $?.success? && !key.empty?
ENV["SECRET_KEY_BASE"] = key
system(ruby, File.join(__dir__, "backup-databases.rb"), data, ENV.fetch("COLLAVRE_DESKTOP_VERSION"), exception: true)
system(ruby, "bin/rails", "db:create", exception: true) unless File.file?("#{data}/desktop-primary.sqlite3")
system(ruby, "bin/rails", "db:migrate", exception: true)

# A separate process avoids stale column caches from historical migrations.
marker = "#{data}/.seeded"
digest = Digest::SHA256.new
Dir.glob("{db,engines/**/db}/seeds.rb").sort.each { |file| digest.file(file) }
unless File.file?(marker) && File.read(marker).strip == digest.hexdigest
  system(ruby, "bin/rails", "db:seed", exception: true)
  File.write(marker, digest.hexdigest)
end

# Keep Puma in the process owned by Tauri.
require "bundler/setup"
ARGV.replace([ "-C", "config/puma.rb", "-b", "tcp://#{host}:#{ENV.fetch('PORT')}" ])
load Gem.bin_path("puma", "puma")
