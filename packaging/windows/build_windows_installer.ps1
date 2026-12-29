param(
    [string]$FlutterBin = "D:\dev\flutter\bin\flutter.bat",
    [string]$AppVersion = "1.0.0",
    [string]$VendorPubKeyB64 = "",
    [string]$InnoCompiler = ""
)

$ErrorActionPreference = "Stop"
$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..\..")
Set-Location $RepoRoot

Write-Host "==> 1. Verifying clean static analysis and test gate..."
& $FlutterBin analyze --no-pub
if ($LASTEXITCODE -ne 0) { throw "flutter analyze failed." }

& $FlutterBin test --no-pub
if ($LASTEXITCODE -ne 0) { throw "flutter test failed." }

Write-Host "==> 2. Building native Windows x64 Release binary (C++ Win32 Runner)..."
$buildArgs = @("build", "windows", "--release")
if ($VendorPubKeyB64.Trim().Length -gt 0) {
    $buildArgs += "--dart-define=HISHABFLOW_VENDOR_PUBKEY_B64=$VendorPubKeyB64"
}
& $FlutterBin @buildArgs
if ($LASTEXITCODE -ne 0) {
    throw "Windows native build failed. Ensure Developer Mode symlinks and Visual Studio C++ Desktop Development + ATL are installed."
}

if ([string]::IsNullOrWhiteSpace($InnoCompiler)) {
    foreach ($candidate in @(
        "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
        "C:\Program Files\Inno Setup 6\ISCC.exe"
    )) {
        if (Test-Path $candidate) { $InnoCompiler = $candidate; break }
    }
}

if ([string]::IsNullOrWhiteSpace($InnoCompiler) -or -not (Test-Path $InnoCompiler)) {
    throw "Inno Setup 6 compiler (ISCC.exe) not found. Install Inno Setup 6 to package the native Windows installer."
}

$distDir = Join-Path $RepoRoot "dist\windows"
New-Item -ItemType Directory -Force -Path $distDir | Out-Null

Write-Host "==> 3. Compiling Inno Setup commercial installer..."
& $InnoCompiler "/DAppVersion=$AppVersion" (Join-Path $PSScriptRoot "hishabflow_installer.iss")
if ($LASTEXITCODE -ne 0) { throw "ISCC installer compilation failed." }

$installerExe = Join-Path $distDir "HishabFlow-Setup-$AppVersion-x64.exe"
if (-not (Test-Path $installerExe)) {
    throw "Expected installer output not found: $installerExe"
}

$hash = (Get-FileHash -Algorithm SHA256 $installerExe).Hash.ToLowerInvariant()
Set-Content -Path "$installerExe.sha256" -Value "$hash  $(Split-Path -Leaf $installerExe)"
Write-Host "SUCCEEDED: $installerExe"
Write-Host "SHA-256:   $hash"
