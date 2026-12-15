# Disposable CI runner only. Exercise the installed app with no developer PATH.
$ErrorActionPreference = 'Stop'
$installer = Get-Item "$PSScriptRoot/../src-tauri/target/release/bundle/nsis/*-setup.exe"
$install = Join-Path $env:LOCALAPPDATA 'Collavre Test'
if (Test-Path $install) { throw 'Expected empty install location' }
$data = "$env:APPDATA/net.collavre.desktop/Collavre"
if (Test-Path $data) { throw 'Expected clean user profile' }
$env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
if (Get-NetTCPConnection -LocalPort 45173 -State Listen -ErrorAction SilentlyContinue) {
    throw 'Expected unused desktop port'
}
foreach ($attempt in 1..2) {
    $setup = Start-Process $installer.FullName -ArgumentList "/S /D=$install" -Wait -PassThru
    if ($setup.ExitCode) { throw "Installer exited with $($setup.ExitCode)" }
    $app = Start-Process "$install/collavre-desktop.exe" -PassThru
    try {
        $deadline = (Get-Date).AddMinutes(5)
        do {
            Start-Sleep 2
            if ($app.HasExited -or (Get-Date) -gt $deadline) {
                Get-Content "$data/log/desktop-boot.log" -Tail 50
                throw 'Desktop startup failed'
            }
            try { $ready = (Invoke-WebRequest http://127.0.0.1:45173/up -TimeoutSec 3).StatusCode -eq 200 }
            catch { $ready = $false }
        } until ($ready)
        $listener = Get-NetTCPConnection -LocalPort 45173 -LocalAddress 127.0.0.1 -State Listen
        $server = Get-CimInstance Win32_Process -Filter "ProcessId=$($listener.OwningProcess)"
        if ($server.ParentProcessId -ne $app.Id -or $server.ExecutablePath -ne (Join-Path $install 'app\tools\desktop-app\vendor\ruby\bin\ruby.exe')) {
            throw 'Expected the bundled Ruby child to serve the app'
        }
        $page = Invoke-WebRequest http://127.0.0.1:45173/desktop/setup -TimeoutSec 30
        if ($page.Content -notmatch '<h1 id="desktop-setup-title">([^<]+)</h1>') { throw 'Setup page unavailable' }
        # A direct HTTP response alone cannot prove the shell authenticated Rails
        # and navigated away from the splash. Inspect the visible WebView heading.
        $heading = [System.Net.WebUtility]::HtmlDecode($Matches[1])
        & "$env:SystemRoot/System32/WindowsPowerShell/v1.0/powershell.exe" -NoProfile -NonInteractive -File "$PSScriptRoot/check-setup-window.ps1" -AppId $app.Id -Heading $heading
        if ($LASTEXITCODE) { throw 'WebView did not display the first-run page' }
        if (!(Test-Path "$data/.seeded")) { throw 'Seed failed' }
        $hash = (Get-FileHash "$data/credentials/secret_key_base").Hash
        if ($attempt -eq 1) {
            $original = $hash
            Set-Content "$data/storage/reinstall-test.txt" 'preserved'
        }
        elseif ((Get-Content "$data/storage/reinstall-test.txt") -ne 'preserved') { throw 'Lost storage' }
        elseif ($original -ne $hash) { throw 'Reinstall lost the encryption key' }
    } finally {
        if (!$app.HasExited) {
            $app.Refresh()
            if (!$app.CloseMainWindow() -or !$app.WaitForExit(15000)) { throw 'Quit failed' }
        }
    }
    if (Get-NetTCPConnection -LocalPort 45173 -State Listen -ErrorAction SilentlyContinue) {
        throw 'Orphaned server'
    }
}
