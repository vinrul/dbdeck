param(
    [ValidateSet("windows", "android", "all")]
    [string]$Target = "windows",
    [switch]$Release
)

$ErrorActionPreference = "Stop"
$profileFlag = if ($Release) { "--release" } else { "" }
$profileDir = if ($Release) { "release" } else { "debug" }

if ($Target -eq "windows" -or $Target -eq "all") {
    Write-Host "Building dbdeck_ffi for Windows ($profileDir)..." -ForegroundColor Cyan
    if ($Release) {
        cargo build -p dbdeck_ffi --release
    } else {
        cargo build -p dbdeck_ffi
    }
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Copy-Item "target\$profileDir\dbdeck_ffi.dll" "app\dbdeck_ffi.dll" -Force
    Write-Host "Copied app\dbdeck_ffi.dll" -ForegroundColor Green
}

if ($Target -eq "android" -or $Target -eq "all") {
    Write-Host "Building dbdeck_ffi for Android tablets (arm64-v8a & x86_64)..." -ForegroundColor Cyan
    if ($Release) {
        cargo ndk -t arm64-v8a -t x86_64 -o app/android/app/src/main/jniLibs build -p dbdeck_ffi --release
    } else {
        cargo ndk -t arm64-v8a -t x86_64 -o app/android/app/src/main/jniLibs build -p dbdeck_ffi
    }
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Host "Built Android jniLibs into app/android/app/src/main/jniLibs" -ForegroundColor Green
}
