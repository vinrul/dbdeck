<#
.SYNOPSIS
    Build & package DBDeck for Windows (x64): Portable .zip + Inno Setup .exe installer.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File packaging\windows\package-windows.ps1 -Version 0.1.0 -BuildNumber 1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File packaging\windows\package-windows.ps1 -SkipRustBuild -SkipInstaller
#>
param(
    [string]$Version = "",
    [int]$BuildNumber = 1,
    [switch]$SkipRustBuild,
    [switch]$SkipFlutterBuild,
    [switch]$SkipInstaller,
    [string]$InnoSetupPath = ""
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$AppDir = Join-Path $RepoRoot "app"
$DistDir = Join-Path $RepoRoot "dist"
$StagingRoot = Join-Path $DistDir "staging"

function Get-PubspecVersion {
    $pubspec = Join-Path $AppDir "pubspec.yaml"
    if (Test-Path $pubspec) {
        $match = Select-String -Path $pubspec -Pattern '^\s*version:\s*([0-9]+\.[0-9]+\.[0-9]+)'
        if ($match) {
            return $match.Matches[0].Groups[1].Value
        }
    }
    return "0.1.0"
}

if ([string]::IsNullOrWhiteSpace($Version)) {
    $Version = Get-PubspecVersion
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  DBDeck Windows (x64) Packager — v$Version+$BuildNumber" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# 1. Verify toolchain
foreach ($tool in @("cargo", "flutter")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "Required tool '$tool' was not found in PATH."
    }
}

# 2. Build Rust FFI (dbdeck_ffi.dll)
$RustDll = Join-Path $RepoRoot "target\release\dbdeck_ffi.dll"
if (-not $SkipRustBuild) {
    Write-Host "[1/4] Building Rust Core FFI (dbdeck_ffi --release)..." -ForegroundColor Yellow
    Push-Location $RepoRoot
    try {
        cargo build -p dbdeck_ffi --release
        if ($LASTEXITCODE -ne 0) { throw "cargo build failed with exit code $LASTEXITCODE" }
    } finally {
        Pop-Location
    }
} else {
    Write-Host "[1/4] Skipping Rust build (-SkipRustBuild)." -ForegroundColor DarkGray
}

if (-not (Test-Path $RustDll)) {
    throw "Compiled Rust library not found at $RustDll"
}
Copy-Item $RustDll (Join-Path $AppDir "dbdeck_ffi.dll") -Force

# 3. Build Flutter Windows Release
$FlutterReleaseDir = Join-Path $AppDir "build\windows\x64\runner\Release"
if (-not $SkipFlutterBuild) {
    Write-Host "[2/4] Building Flutter Windows Release..." -ForegroundColor Yellow
    Push-Location $AppDir
    try {
        flutter pub get
        if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed" }
        flutter build windows --release --build-name=$Version --build-number=$BuildNumber
        if ($LASTEXITCODE -ne 0) { throw "flutter build windows failed with exit code $LASTEXITCODE" }
    } finally {
        Pop-Location
    }
} else {
    Write-Host "[2/4] Skipping Flutter build (-SkipFlutterBuild)." -ForegroundColor DarkGray
}

if (-not (Test-Path (Join-Path $FlutterReleaseDir "dbdeck.exe"))) {
    throw "Flutter release output not found at $FlutterReleaseDir\dbdeck.exe"
}

# 4. Stage Portable Bundle & Zip
Write-Host "[3/4] Staging Portable Bundle & Creating .zip..." -ForegroundColor Yellow
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
$StageDir = Join-Path $StagingRoot "DBDeck-windows-x64-v$Version"
if (Test-Path $StageDir) {
    Remove-Item -Recurse -Force $StageDir
}
New-Item -ItemType Directory -Force -Path $StageDir | Out-Null

Copy-Item (Join-Path $FlutterReleaseDir "*") $StageDir -Recurse -Force
Copy-Item $RustDll (Join-Path $StageDir "dbdeck_ffi.dll") -Force

$ZipPath = Join-Path $DistDir "DBDeck-windows-x64-v$Version-portable.zip"
if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
Compress-Archive -Path (Join-Path $StageDir "*") -DestinationPath $ZipPath -CompressionLevel Optimal
Write-Host "  -> Created $ZipPath" -ForegroundColor Green

# 5. Build Inno Setup Installer (.exe) if ISCC is available
$ExePath = $null
if (-not $SkipInstaller) {
    $IsccCandidates = @(
        $InnoSetupPath,
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
        "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
        "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }

    $Iscc = $IsccCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $Iscc) {
        $IsccCmd = Get-Command "ISCC.exe" -ErrorAction SilentlyContinue
        if ($IsccCmd) { $Iscc = $IsccCmd.Source }
    }

    if ($Iscc) {
        Write-Host "[4/4] Building Inno Setup Installer via $Iscc..." -ForegroundColor Yellow
        $IssFile = Join-Path $PSScriptRoot "dbdeck.iss"
        $IconFile = Join-Path $AppDir "windows\runner\resources\app_icon.ico"
        & $Iscc `
            "/DMyAppVersion=$Version" `
            "/DMySourceDir=$StageDir" `
            "/DMyOutputDir=$DistDir" `
            "/DMyAppIcon=$IconFile" `
            $IssFile
        if ($LASTEXITCODE -ne 0) { throw "Inno Setup compilation failed with exit code $LASTEXITCODE" }
        $ExePath = Join-Path $DistDir "DBDeck-windows-x64-v$Version-setup.exe"
        Write-Host "  -> Created $ExePath" -ForegroundColor Green
    } else {
        Write-Host "[4/4] Inno Setup 6 (ISCC.exe) not found — skipping .exe installer (portable .zip ready)." -ForegroundColor DarkYellow
    }
} else {
    Write-Host "[4/4] Skipping Inno Setup installer (-SkipInstaller)." -ForegroundColor DarkGray
}

# Print SHA-256 summary
Write-Host ""
Write-Host "Build Complete! Artifacts in dist/:" -ForegroundColor Cyan
foreach ($artifact in @($ZipPath, $ExePath) | Where-Object { $_ -and (Test-Path $_) }) {
    $hash = (Get-FileHash -Algorithm SHA256 -Path $artifact).Hash.ToLowerInvariant()
    $sizeMb = [math]::Round((Get-Item $artifact).Length / 1MB, 2)
    Write-Host ("  - {0} ({1} MB)  SHA256: {2}" -f (Split-Path $artifact -Leaf), $sizeMb, $hash) -ForegroundColor Green
}
