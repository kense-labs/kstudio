# Runs in the interactive session of a disposable local Windows build VM.
param([ValidatePattern('^[0-9a-fA-F]{64}$')][string]$InstallerHash)
$ErrorActionPreference = 'Stop'
if (!$env:LOCALAPPDATA -or $env:USERNAME -eq 'SYSTEM') { throw 'Sign in with a build account first' }
$arch = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
if ($arch -notin 'x64','arm64') { throw "Unexpected OS $arch" }
$media = $PSScriptRoot
$work = "C:\KStudio-$arch-" + [guid]::NewGuid().ToString('N').Substring(0,8)
New-Item $work -ItemType Directory | Out-Null
Set-Location $work
$log = "$media\build.log"
Start-Transcript -Path $log -Append
function Run-Checked($exe, $arguments) {
    $p = Start-Process -FilePath $exe -ArgumentList $arguments -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "$exe returned $($p.ExitCode)" }
}
function Check-Version($exe) {
    $lines = & $exe --version | ForEach-Object { "$_".Trim() }
    $lines | Write-Host
    foreach ($expected in $version,$sha,$arch) {
        if ($lines -notcontains $expected) { throw "Missing $expected in $exe version" }
    }
}
try {
    if (Test-Path "$media\passed.txt") { Remove-Item "$media\passed.txt" }
    $installed = "$env:LOCALAPPDATA\Programs\KStudio"
    if (Test-Path "$installed\kstudio.exe") { throw 'Use a clean build account' }
    $feed = Get-Content "$media\win32-$arch.json" -Raw | ConvertFrom-Json
    $version = $feed.studioVersion
    $sha = $feed.version
    $zip = "$media\KStudio-$version-win32-$arch.zip"
    if ((Get-FileHash $zip).Hash -ne $feed.sha256hash) { throw 'ZIP digest mismatch' }
    foreach ($entry in @(@($zip, 'app'),@("$media\git.zip", 'git'),@("$media\fixture.zip", 'repo'))) {
        New-Item $entry[1] -ItemType Directory | Out-Null
        tar.exe -xf $entry[0] -C $entry[1]
        if ($LASTEXITCODE) { throw "Failed to unpack $($entry[0])" }
    }
    $env:Path = "$work\git\cmd;$env:Path"
    $product = Get-Content app\resources\app\product.json -Raw | ConvertFrom-Json
    if ($product.commit -ne $sha -or $product.studioVersion -ne $version) { throw 'Product mismatch' }
    Check-Version "$work\app\kstudio.exe"
    $setup = "KStudioUserSetup-$arch-$version.exe"
    if ($InstallerHash) {
        Copy-Item "$media\$setup" $setup
        if ((Get-FileHash $setup).Hash -ne $InstallerHash) { throw 'Installer digest mismatch' }
    } else {
        $iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
        if (!(Test-Path $iscc)) { Run-Checked 'C:\provision\inno.exe' '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' }
        $raw = "$($product.version).$($product.release)"
        & $iscc /Q "/DSourceDir=$work\app" "/DOutputDir=$work" "/DArch=$arch" "/DVersion=$version" "/DRawVersion=$raw" /DNameLong=KStudio /DNameShort=KStudio /DApplicationName=kstudio "/DRepoDir=$work\repo" "/DUpstream=$work\repo\upstream" "$work\repo\port\tools\windows\code.iss"
        if ($LASTEXITCODE) { throw 'ISCC failed' }
        Copy-Item $setup "$media\$setup"
    }
    Run-Checked "$work\$setup" '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /MERGETASKS=!runcode'
    Check-Version "$installed\kstudio.exe"
    $dir = "$work\repo\port\fixtures\workspace"
    $tests = "$work\repo\port\fixtures\extensions\linux-smoke-tests"
    git -C $dir init -q
    git -C $dir add -A
    git -C $dir -c user.name=smoke -c user.email=smoke@localhost commit -qm fixture
    if ($LASTEXITCODE) { throw 'Failed to prepare fixture' }
    $p = Start-Process "$installed\kstudio.exe" -ArgumentList "$dir --user-data-dir $work\profile --skip-welcome --disable-workspace-trust --extensionDevelopmentPath=$tests --extensionTestsPath=$tests\tests" -RedirectStandardOutput "$work\stdout.log" -RedirectStandardError "$work\stderr.log" -PassThru
    # Retain the native process handle for ExitCode on Windows PowerShell 5.1.
    $handle = $p.Handle
    if (!$p.WaitForExit(1200000)) { throw 'Smoke timeout' }
    Get-Content "$work\stdout.log","$work\stderr.log" | Select-Object -Last 35
    if ($p.ExitCode -ne 0 -or (Get-Content "$dir\notes.txt" -First 1) -ne 'linux smoke') { throw "Smoke failed, exit code $($p.ExitCode)" }
    Run-Checked "$installed\unins000.exe" '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
    if (Test-Path "$installed\kstudio.exe") { throw 'Uninstall failed' }
    (Get-FileHash $setup).Hash | Set-Content "$media\passed.txt" -Encoding ASCII
    Write-Host 'KSTUDIO_PASS'
} catch {
    Write-Host $_.Exception.Message $_.ScriptStackTrace
    Write-Host 'KSTUDIO_FAIL'
    exit 1
} finally { Stop-Transcript }
