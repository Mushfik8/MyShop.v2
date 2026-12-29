param(
    [string]$KeystorePath = "..\hishabflow-release.jks",
    [string]$KeyAlias = "hishabflow",
    [string]$KeytoolBin = "C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe"
)

$ErrorActionPreference = "Stop"
$AndroidDir = Resolve-Path (Join-Path $PSScriptRoot "..\..\android")
$ResolvedKeystore = Join-Path $AndroidDir $KeystorePath

if (-not (Test-Path $KeytoolBin)) {
    $cmd = Get-Command keytool -ErrorAction SilentlyContinue
    if ($null -eq $cmd) { throw "keytool not found. Install JDK 17+ or Android Studio JBR." }
    $KeytoolBin = $cmd.Source
}

$storePass = Read-Host -Prompt "Enter new keystore password (min 6 chars)" -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($storePass)
$plainPass = [Runtime.InteropServices.Marshal]::PtrToStringAuto($ptr)

& $KeytoolBin -genkeypair `
    -v `
    -keystore $ResolvedKeystore `
    -storetype JKS `
    -keyalg RSA `
    -keysize 2048 `
    -validity 10000 `
    -alias $KeyAlias `
    -storepass $plainPass `
    -keypass $plainPass

if ($LASTEXITCODE -ne 0) { throw "Keystore generation failed." }

$keyPropsPath = Join-Path $AndroidDir "key.properties"
@"
storeFile=$KeystorePath
storePassword=$plainPass
keyAlias=$KeyAlias
keyPassword=$plainPass
"@ | Set-Content -Path $keyPropsPath

Write-Host "Created git-ignored keystore: $ResolvedKeystore"
Write-Host "Created git-ignored config:   $keyPropsPath"
Write-Host "Back up both files in an offline hardware vault!"
