#Requires -Version 7.4
# Run from a fresh checkout on Windows x64 with RubyInstaller + Devkit.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$desktop = Split-Path $PSScriptRoot
Set-Location "$desktop/../.."
$stage = "$desktop/staging/app"
if (Test-Path $stage) { throw 'Start with a clean staging directory' }
$vendor = "$stage/tools/desktop-app/vendor"
$ruby = ruby -rrbconfig -e 'puts RbConfig::CONFIG["prefix"]'
if ((ruby -e 'puts RUBY_PLATFORM') -ne 'x64-mingw-ucrt') { throw 'Expected x64 RubyInstaller' }

if ((node -p 'process.arch') -ne 'x64') { throw 'Expected x64 Node' }
if (!(rustc -vV | Select-String '^host: x86_64-pc-windows-msvc$')) { throw 'Expected x64 MSVC Rust' }

$env:BUNDLE_WITHOUT = 'development:test:production'
$env:BUNDLE_WITH = 'desktop'
# Keep the bundle outside app staging so failed native gem builds can resume.
$env:BUNDLE_PATH = "$desktop/staging/windows-bundle"
$env:BUNDLE_FROZEN = 'true'
bundle install --jobs 4
npm ci
$env:RAILS_ENV = 'desktop'
$env:SECRET_KEY_BASE_DUMMY = '1'
bundle exec ruby bin/rails assets:precompile

# Export only tracked sources and explicitly generated runtime assets.
New-Item -ItemType Directory -Force $vendor | Out-Null
Copy-Item $env:BUNDLE_PATH "$vendor/bundle" -Recurse
git archive --format=tar -o "$desktop/staging/source.tar" HEAD
tar --exclude=test/fixtures -xf "$desktop/staging/source.tar" -C $stage
foreach ($dir in @('public/assets','app/assets/builds')) {
    New-Item -ItemType Directory -Force "$stage/$dir" | Out-Null
    Copy-Item "$dir/*" "$stage/$dir" -Recurse -Force
}
foreach ($dir in @('bin','lib','share')) {
    if (Test-Path "$ruby/$dir") {
        New-Item -ItemType Directory -Force "$vendor/ruby" | Out-Null
        Copy-Item "$ruby/$dir" "$vendor/ruby" -Recurse
    }
}
# Native gems such as cld3 need the Devkit runtime even on a clean machine.
ridk exec ruby "$PSScriptRoot/bundle-windows-runtime.rb" "$vendor/ruby/bin"
if ($LASTEXITCODE) { throw 'Failed to stage UCRT64 runtime' }
$buildPath = $env:PATH
$buildBundle = $env:BUNDLE_PATH
Push-Location $stage
try {
    $env:PATH = "$vendor/ruby/bin;$env:SystemRoot\System32;$env:SystemRoot"
    $env:BUNDLE_PATH = "$vendor/bundle"
    & "$vendor/ruby/bin/ruby.exe" -rbundler/setup -rcld3 -e 'puts "Loaded cld3"'
} finally {
    $env:PATH = $buildPath
    $env:BUNDLE_PATH = $buildBundle
    Pop-Location
}
$proxy = "$stage/proxy"
New-Item -ItemType Directory -Force "$proxy/node/bin" | Out-Null
Copy-Item (Get-Command node.exe).Source "$proxy/node/bin"
Push-Location $proxy
'{"name":"collavre-desktop-proxy-runtime","private":true}' | Set-Content package.json
npm install --omit=dev --save-exact cli-openai-proxy@0.5.0
node -e 'const p=require("./package-lock.json").packages["node_modules/cli-openai-proxy"]; require("fs").writeFileSync("manifest.json", JSON.stringify({package:"cli-openai-proxy",version:p.version,integrity:p.integrity,platform:process.platform+"-"+process.arch}))'
if (!(Test-Path 'node_modules/cli-openai-proxy/dist/server/standalone.js')) { throw 'Missing proxy' }
Pop-Location

$icon = (Get-Item public/icon-*.png).FullName
Set-Location "$desktop/src-tauri"
npx --yes @tauri-apps/cli@2 icon $icon
cargo test --locked --lib
npx --yes @tauri-apps/cli@2 build --bundles nsis -- --locked
