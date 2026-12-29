param(
    [string]$FlutterBin = "D:\dev\flutter\bin\flutter.bat",
    [string]$VendorPubKeyB64 = "",
    [switch]$RequireReleaseKeystore
)

$ErrorActionPreference = "Stop"
$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..\..")
Set-Location $RepoRoot

$defines = @()
if ($VendorPubKeyB64.Trim().Length -gt 0) {
    $defines += "--dart-define=HISHABFLOW_VENDOR_PUBKEY_B64=$VendorPubKeyB64"
}
if ($RequireReleaseKeystore) {
    $env:HISHABFLOW_REQUIRE_KEYSTORE = "true"
}

Write-Host "==> 1. Running static analysis and automated suite..."
& $FlutterBin analyze --no-pub
if ($LASTEXITCODE -ne 0) { throw "flutter analyze failed." }
& $FlutterBin test --no-pub
if ($LASTEXITCODE -ne 0) { throw "flutter test failed." }

Write-Host "==> 2. Building Android Release APK (arm64-v8a / armeabi-v7a / x86_64)..."
$apkArgs = @("build", "apk", "--release") + $defines
& $FlutterBin @apkArgs
if ($LASTEXITCODE -ne 0) { throw "Android release APK build failed." }

Write-Host "==> 3. Building Android Release App Bundle (.aab for Play Store)..."
$aabArgs = @("build", "appbundle", "--release") + $defines
& $FlutterBin @aabArgs
if ($LASTEXITCODE -ne 0) { throw "Android release App Bundle build failed." }

$distDir = Join-Path $RepoRoot "dist\android"
New-Item -ItemType Directory -Force -Path $distDir | Out-Null

$apkSrc = Join-Path $RepoRoot "build\app\outputs\flutter-apk\app-release.apk"
$aabSrc = Join-Path $RepoRoot "build\app\outputs\bundle\release\app-release.aab"

Copy-Item $apkSrc (Join-Path $distDir "hishabflow-release.apk") -Force
Copy-Item $aabSrc (Join-Path $distDir "hishabflow-release.aab") -Force

foreach ($f in @("hishabflow-release.apk", "hishabflow-release.aab")) {
    $p = Join-Path $distDir $f
    $hash = (Get-FileHash -Algorithm SHA256 $p).Hash.ToLowerInvariant()
    Set-Content -Path "$p.sha256" -Value "$hash  $f"
    Write-Host "$f  SHA-256: $hash"
}
