@echo off
setlocal EnableExtensions EnableDelayedExpansion

REM ============================================================================
REM DBDeck Android Tablet Packager for Windows (CMD / PowerShell)
REM Supports: --version, --version-code, --abi (arm64-v8a|x86_64|universal),
REM           --format (apk|aab), --skip-rust, --skip-flutter
REM ============================================================================

set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..\..") do set "REPO_ROOT=%%~fI"
set "APP_DIR=%REPO_ROOT%\app"
set "DIST_DIR=%REPO_ROOT%\dist"
set "JNILIBS_DIR=%APP_DIR%\android\app\src\main\jniLibs"

set "VERSION="
set "VERSION_CODE=1"
set "ABI=arm64-v8a"
set "FORMAT=apk"
set "SKIP_RUST=0"
set "SKIP_FLUTTER=0"

:parse_args
if "%~1"=="" goto args_done
if /I "%~1"=="--version" (
    set "VERSION=%~2"
    shift & shift
    goto parse_args
)
if /I "%~1"=="--version-code" (
    set "VERSION_CODE=%~2"
    shift & shift
    goto parse_args
)
if /I "%~1"=="--abi" (
    set "ABI=%~2"
    shift & shift
    goto parse_args
)
if /I "%~1"=="--format" (
    set "FORMAT=%~2"
    shift & shift
    goto parse_args
)
if /I "%~1"=="--skip-rust" (
    set "SKIP_RUST=1"
    shift
    goto parse_args
)
if /I "%~1"=="--skip-flutter" (
    set "SKIP_FLUTTER=1"
    shift
    goto parse_args
)
if /I "%~1"=="-h" goto show_help
if /I "%~1"=="--help" goto show_help
echo Unknown option: %~1
exit /b 1

:show_help
echo Usage: packaging\android\package-android.bat [--version 0.1.0] [--version-code 1] [--abi arm64-v8a^|x86_64^|universal] [--format apk^|aab] [--skip-rust] [--skip-flutter]
exit /b 0

:args_done
if "%VERSION%"=="" (
    for /f "usebackq tokens=2 delims=: " %%V in (`findstr /R /B /C:"version:" "%APP_DIR%\pubspec.yaml"`) do (
        for /f "tokens=1 delims=+" %%M in ("%%V") do set "VERSION=%%M"
    )
)
if "%VERSION%"=="" set "VERSION=0.1.0"

REM Resolve a Gradle 8.x compatible JDK (JDK 17 or JDK 21 Ã¢â‚¬â€ Gradle 8.10.2 fails on JDK 25+)
set "RESOLVED_JDK="
if defined JAVA_HOME (
    if exist "%JAVA_HOME%\bin\java.exe" (
        "%JAVA_HOME%\bin\java.exe" -version 2>&1 | findstr /R "\"17\. \"21\." >nul
        if not errorlevel 1 set "RESOLVED_JDK=%JAVA_HOME%"
    )
)
if not defined RESOLVED_JDK (
    for %%D in (
        "C:\Program Files\Java\jdk-21"
        "C:\Program Files\Java\jdk-17"
        "C:\Program Files\Eclipse Adoptium\jdk-21*"
        "C:\Program Files\Eclipse Adoptium\jdk-17*"
        "C:\Program Files\Microsoft\jdk-21*"
        "C:\Program Files\Microsoft\jdk-17*"
    ) do (
        if not defined RESOLVED_JDK (
            for /d %%P in (%%D) do (
                if not defined RESOLVED_JDK if exist "%%~fP\bin\java.exe" set "RESOLVED_JDK=%%~fP"
            )
            if not defined RESOLVED_JDK if exist "%%~fD\bin\java.exe" set "RESOLVED_JDK=%%~fD"
        )
    )
)
if defined RESOLVED_JDK (
    set "JAVA_HOME=%RESOLVED_JDK%"
    set "PATH=%RESOLVED_JDK%\bin;%PATH%"
    echo Using Gradle-compatible JDK: %RESOLVED_JDK%
) else (
    echo WARNING: Could not find JDK 17 or JDK 21. Gradle 8.10.2 does not support JDK 25+.
    echo          Please install JDK 21 and set JAVA_HOME to it.
)

REM Load packaging\android\local.properties (sdk.dir & ndk.version)
set "LOCAL_PROPS=%SCRIPT_DIR%local.properties"
if exist "%LOCAL_PROPS%" (
    for /f "usebackq tokens=1,* delims==" %%A in ("%LOCAL_PROPS%") do (
        set "K=%%A"
        set "V=%%B"
        if /I "!K!"=="sdk.dir" (
            set "V=!V:\:=:!"
            set "V=!V:\\=\!"
            set "ANDROID_HOME=!V!"
            set "ANDROID_SDK_ROOT=!V!"
        )
        if /I "!K!"=="ndk.version" (
            set "DBDECK_ANDROID_NDK_VERSION=!V!"
        )
    )
)
if not defined ANDROID_HOME if defined ANDROID_SDK_ROOT set "ANDROID_HOME=%ANDROID_SDK_ROOT%"
if not defined ANDROID_HOME if exist "%LOCALAPPDATA%\Android\Sdk" (
    set "ANDROID_HOME=%LOCALAPPDATA%\Android\Sdk"
    set "ANDROID_SDK_ROOT=%LOCALAPPDATA%\Android\Sdk"
)
if defined ANDROID_HOME if defined DBDECK_ANDROID_NDK_VERSION (
    if exist "%ANDROID_HOME%\ndk\%DBDECK_ANDROID_NDK_VERSION%" (
        set "ANDROID_NDK_HOME=%ANDROID_HOME%\ndk\%DBDECK_ANDROID_NDK_VERSION%"
    )
)
REM Auto-detect newest installed NDK if ANDROID_NDK_HOME is still unset
if not defined ANDROID_NDK_HOME if defined ANDROID_HOME if exist "%ANDROID_HOME%\ndk" (
    for /f "delims=" %%N in ('dir /b /ad /on "%ANDROID_HOME%\ndk"') do (
        if exist "%ANDROID_HOME%\ndk\%%N\toolchains\llvm\prebuilt\windows-x86_64\sysroot\usr\lib" (
            set "ANDROID_NDK_HOME=%ANDROID_HOME%\ndk\%%N"
            set "DBDECK_ANDROID_NDK_VERSION=%%N"
        )
    )
)
if defined ANDROID_NDK_HOME echo Using Android NDK: %ANDROID_NDK_HOME%

REM Load keystore.properties from packaging\android\ or app\android\ unless env vars already provided
set "KEYSTORE_PROPS=%SCRIPT_DIR%keystore.properties"
if not exist "%KEYSTORE_PROPS%" set "KEYSTORE_PROPS=%APP_DIR%\android\keystore.properties"
if not exist "%KEYSTORE_PROPS%" set "KEYSTORE_PROPS=%APP_DIR%\android\key.properties"
if exist "%KEYSTORE_PROPS%" (
    for /f "usebackq tokens=1,* delims==" %%A in ("%KEYSTORE_PROPS%") do (
        set "K=%%A"
        set "V=%%B"
        if /I "!K!"=="storeFile" if not defined DBDECK_ANDROID_KEYSTORE_PATH set "DBDECK_ANDROID_KEYSTORE_PATH=!V!"
        if /I "!K!"=="storePassword" if not defined DBDECK_ANDROID_KEYSTORE_PASSWORD set "DBDECK_ANDROID_KEYSTORE_PASSWORD=!V!"
        if /I "!K!"=="keyAlias" if not defined DBDECK_ANDROID_KEY_ALIAS set "DBDECK_ANDROID_KEY_ALIAS=!V!"
        if /I "!K!"=="keyPassword" if not defined DBDECK_ANDROID_KEY_PASSWORD set "DBDECK_ANDROID_KEY_PASSWORD=!V!"
    )
)

echo ============================================================
echo   DBDeck Android Tablet (%ABI%, %FORMAT%) - v%VERSION%+%VERSION_CODE%
echo ============================================================

where cargo >nul 2>nul || (echo Error: cargo not found in PATH & exit /b 1)
where flutter >nul 2>nul || (echo Error: flutter not found in PATH & exit /b 1)

if /I "%ABI%"=="arm64-v8a" (
    set "NDK_TARGETS=-t arm64-v8a"
    set "BUNDLE_ABIS=arm64-v8a"
    set "FLUTTER_TARGET_PLATFORM=android-arm64"
    set "ABI_LABEL=arm64"
) else if /I "%ABI%"=="arm64" (
    set "NDK_TARGETS=-t arm64-v8a"
    set "BUNDLE_ABIS=arm64-v8a"
    set "FLUTTER_TARGET_PLATFORM=android-arm64"
    set "ABI_LABEL=arm64"
) else if /I "%ABI%"=="x86_64" (
    set "NDK_TARGETS=-t x86_64"
    set "BUNDLE_ABIS=x86_64"
    set "FLUTTER_TARGET_PLATFORM=android-x64"
    set "ABI_LABEL=x86_64"
) else if /I "%ABI%"=="universal" (
    set "NDK_TARGETS=-t arm64-v8a -t x86_64"
    set "BUNDLE_ABIS=arm64-v8a x86_64"
    set "FLUTTER_TARGET_PLATFORM=android-arm64,android-x64"
    set "ABI_LABEL=universal"
) else (
    echo Error: Unsupported --abi "%ABI%". Expected arm64-v8a, x86_64, or universal.
    exit /b 1
)

REM 1. Build Rust libdbdeck_ffi.so via cargo-ndk
if "%SKIP_RUST%"=="0" (
    cargo ndk --version >nul 2>nul || (
        echo Error: cargo-ndk is not installed. Run: cargo install cargo-ndk
        exit /b 1
    )
    echo [1/3] Compiling Rust Core FFI ^(libdbdeck_ffi.so^) for %ABI%...
    if exist "%JNILIBS_DIR%" rmdir /s /q "%JNILIBS_DIR%"
    mkdir "%JNILIBS_DIR%"
    pushd "%REPO_ROOT%"
    cargo ndk %NDK_TARGETS% -o "%JNILIBS_DIR%" build -p dbdeck_ffi --release
    if errorlevel 1 (
        popd
        echo Error: cargo ndk build failed.
        exit /b 1
    )
    popd
) else (
    echo [1/3] Skipping Rust build ^(--skip-rust^).
)

REM 1b. Bundle libc++_shared.so from Android NDK (required by embedded DuckDB C++ in libdbdeck_ffi.so)
if not defined ANDROID_NDK_HOME (
    echo Error: ANDROID_NDK_HOME not found. Cannot bundle required libc++_shared.so.
    exit /b 1
)
set "NDK_SYSROOT_LIB=%ANDROID_NDK_HOME%\toolchains\llvm\prebuilt\windows-x86_64\sysroot\usr\lib"
for %%A in (%BUNDLE_ABIS%) do (
    set "TRIPLE="
    if /I "%%A"=="arm64-v8a" set "TRIPLE=aarch64-linux-android"
    if /I "%%A"=="x86_64" set "TRIPLE=x86_64-linux-android"
    if not exist "%JNILIBS_DIR%\%%A" mkdir "%JNILIBS_DIR%\%%A"
    if exist "!NDK_SYSROOT_LIB!\!TRIPLE!\libc++_shared.so" (
        copy /Y "!NDK_SYSROOT_LIB!\!TRIPLE!\libc++_shared.so" "%JNILIBS_DIR%\%%A\libc++_shared.so" >nul
        echo     Bundled libc++_shared.so ^(%%A^)
    ) else (
        echo Error: libc++_shared.so not found at "!NDK_SYSROOT_LIB!\!TRIPLE!\libc++_shared.so"
        exit /b 1
    )
)

REM 2. Build Flutter Release APK or AppBundle (AAB)
if "%SKIP_FLUTTER%"=="0" (
    echo [2/3] Building Flutter Android Release ^(%FORMAT%^)...
    if defined RESOLVED_JDK (
        call flutter config --jdk-dir="%RESOLVED_JDK%" >nul
    )
    pushd "%APP_DIR%"
    call flutter pub get
    if errorlevel 1 (
        popd
        exit /b 1
    )
    if /I "%FORMAT%"=="aab" (
        call flutter build appbundle --release --build-name=%VERSION% --build-number=%VERSION_CODE% --target-platform %FLUTTER_TARGET_PLATFORM%
    ) else (
        call flutter build apk --release --build-name=%VERSION% --build-number=%VERSION_CODE% --target-platform %FLUTTER_TARGET_PLATFORM%
    )
    if errorlevel 1 (
        popd
        echo Error: flutter build failed.
        exit /b 1
    )
    popd
) else (
    echo [2/3] Skipping Flutter build ^(--skip-flutter^).
)

REM 3. Copy final artifact into dist\
echo [3/3] Copying output to dist\...
if not exist "%DIST_DIR%" mkdir "%DIST_DIR%"

if /I "%FORMAT%"=="aab" (
    set "SRC_ARTIFACT=%APP_DIR%\build\app\outputs\bundle\release\app-release.aab"
    set "OUT_ARTIFACT=%DIST_DIR%\DBDeck-android-tablet-%ABI_LABEL%-v%VERSION%.aab"
) else (
    set "SRC_ARTIFACT=%APP_DIR%\build\app\outputs\flutter-apk\app-release.apk"
    set "OUT_ARTIFACT=%DIST_DIR%\DBDeck-android-tablet-%ABI_LABEL%-v%VERSION%.apk"
)

if not exist "%SRC_ARTIFACT%" (
    echo Error: Expected artifact not found at "%SRC_ARTIFACT%"
    exit /b 1
)

copy /Y "%SRC_ARTIFACT%" "%OUT_ARTIFACT%" >nul
echo.
echo Build Complete! Artifact:
echo   -^> %OUT_ARTIFACT%
certutil -hashfile "%OUT_ARTIFACT%" SHA256 | findstr /V ":" | findstr /V "CertUtil"
endlocal
