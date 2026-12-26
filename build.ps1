<#
.SYNOPSIS
    DocMe monorepo task runner.

.DESCRIPTION
    This is a monorepo with four pubspecs and a Django server. `flutter build` /
    `flutter run` only work from inside an app's package, JAVA_HOME is not set
    system-wide, and the server has its own virtual environment. This script
    handles all three.

.EXAMPLE
    .\build.ps1 apk                 # release APK (flutter's default)
    .\build.ps1 apk --debug         # forwarded verbatim to flutter
    .\build.ps1 apk --release       # explicit release
    .\build.ps1 apk --split-per-abi # smaller per-ABI APKs
    .\build.ps1 run                 # launch on the connected device
    .\build.ps1 web                 # the doctors' app, http://localhost:8080
    .\build.ps1 web build           # its files, in packages/provider_app/build/web
    .\build.ps1 check               # analyze + test the packages, then test the server
    .\build.ps1 check -Package docme_ui
    .\build.ps1 clean -Package patient_app
    .\build.ps1 server setup        # create backend/.venv, install, migrate
    .\build.ps1 server demo         # add demo doctors and a demo patient
    .\build.ps1 server run          # http://127.0.0.1:8000, admin at /admin/, and
                                    # the calendar sync next to it
    .\build.ps1 server sync         # the calendar sync alone
    .\build.ps1 server test         # Django checks and tests

.NOTES
    The release build is currently signed with the debug key, because
    android/app/build.gradle.kts still points signingConfig at
    signingConfigs.debug. Replace it before any real distribution.
#>

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('apk', 'run', 'check', 'analyze', 'test', 'clean', 'server', 'web')]
    [string]$Task = 'check',

    # Which part a task applies to. `apk` and `run` are patient_app only, and `web`
    # is provider_app only.
    [ValidateSet('all', 'docme_core', 'docme_ui', 'patient_app', 'provider_app', 'backend')]
    [string]$Package = 'all',

    # Forwarded to flutter verbatim. For `server` and `web`, the first one is the
    # sub-command.
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

$ErrorActionPreference = 'Stop'

$RepoRoot = $PSScriptRoot
$JdkPath = 'C:\Program Files\Android\Android Studio\jbr'

$Backend = Join-Path $RepoRoot 'backend'
$Python = Join-Path $Backend '.venv\Scripts\python.exe'

# All pubspecs in the monorepo, in dependency order.
$AllPackages = @('docme_core', 'docme_ui', 'patient_app', 'provider_app')

function Resolve-Targets {
    if ($Package -eq 'all') { return $AllPackages }
    if ($Package -eq 'backend') { return @() }
    return @($Package)
}

function Invoke-Manage {
    param([string[]]$ManageArgs)

    if (-not (Test-Path -LiteralPath $Python)) {
        throw 'The server is not set up yet. Run: .\build.ps1 server setup'
    }
    $previousDebug = $env:DEBUG
    $env:DEBUG = '1'
    Push-Location $Backend
    try {
        Write-Host "==> manage.py $($ManageArgs -join ' ')" -ForegroundColor DarkGray
        & $Python manage.py @ManageArgs
        if ($LASTEXITCODE -ne 0) {
            throw "manage.py $($ManageArgs[0]) failed (exit $LASTEXITCODE)"
        }
    }
    finally {
        Pop-Location
        $env:DEBUG = $previousDebug
    }
}

function Test-Server {
    Invoke-Manage @('check')
    Invoke-Manage @('makemigrations', '--check', '--dry-run')
    Invoke-Manage @('test', '--noinput')
}

function Invoke-Flutter {
    param([string]$Dir, [string[]]$FlutterArgs)

    Push-Location $Dir
    try {
        Write-Host "==> flutter $($FlutterArgs -join ' ')" -ForegroundColor DarkGray
        & flutter @FlutterArgs
        if ($LASTEXITCODE -ne 0) {
            throw "flutter $($FlutterArgs[0]) failed in $Dir (exit $LASTEXITCODE)"
        }
    }
    finally {
        Pop-Location
    }
}

# Gradle needs JAVA_HOME; Android Studio bundles the JDK we use.
function Set-JavaHome {
    if (-not (Test-Path -LiteralPath $JdkPath)) {
        Write-Warning "JDK not found at $JdkPath - Gradle may fail."
        return
    }
    if ($env:JAVA_HOME -ne $JdkPath) {
        $env:JAVA_HOME = $JdkPath
    }
}

switch ($Task) {
    'apk' {
        Set-JavaHome
        Invoke-Flutter "$RepoRoot\packages\patient_app" (@('build', 'apk') + $Rest)
    }

    'run' {
        Set-JavaHome
        Invoke-Flutter "$RepoRoot\packages\patient_app" (@('run') + $Rest)
    }

    'web' {
        $dir = "$RepoRoot\packages\provider_app"
        $action = if ($Rest) { $Rest[0] } else { 'run' }
        $more = @($Rest | Select-Object -Skip 1)
        # Everything the page needs comes from our own server, not from a CDN.
        $build = @('build', 'web', '--no-web-resources-cdn')
        switch ($action) {
            'build' { Invoke-Flutter $dir ($build + $more) }
            'run' {
                # Not `flutter run`: that opens a throwaway browser that forgets the
                # sign-in. A release build refuses plain http, so this is a profile one.
                Invoke-Flutter $dir ($build + @('--profile') + $more)
                Write-Host 'http://localhost:8080 - stop with Ctrl+C' -ForegroundColor Green
                & $Python -m http.server 8080 --bind 127.0.0.1 --directory "$dir\build\web"
            }
            default { throw "Unknown web command '$action'. Use run or build." }
        }
    }

    'clean' {
        foreach ($p in (Resolve-Targets)) {
            Invoke-Flutter "$RepoRoot\packages\$p" @('clean')
        }
    }

    'analyze' {
        foreach ($p in (Resolve-Targets)) {
            Invoke-Flutter "$RepoRoot\packages\$p" @('analyze')
        }
    }

    'test' {
        foreach ($p in (Resolve-Targets)) {
            Invoke-Flutter "$RepoRoot\packages\$p" @('test')
        }
        if ($Package -in 'all', 'backend') { Test-Server }
    }

    'check' {
        # analyze and test per package so a failure names the culprit package.
        $failed = @()
        foreach ($p in (Resolve-Targets)) {
            $dir = "$RepoRoot\packages\$p"
            Push-Location $dir
            try {
                Write-Host "==> $p : analyze" -ForegroundColor Cyan
                & flutter analyze
                if ($LASTEXITCODE -ne 0) { $failed += "$p (analyze)" }

                Write-Host "==> $p : test" -ForegroundColor Cyan
                & flutter test
                if ($LASTEXITCODE -ne 0) { $failed += "$p (test)" }
            }
            finally {
                Pop-Location
            }
        }

        if ($Package -in 'all', 'backend') {
            Write-Host '==> backend : check and test' -ForegroundColor Cyan
            try { Test-Server } catch { $failed += "backend ($_)" }
        }

        if ($failed.Count) {
            Write-Host "`nFAILED:" -ForegroundColor Red
            $failed | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
            throw "check failed"
        }

        Write-Host "`nAll clean." -ForegroundColor Green
    }

    'server' {
        $action = if ($Rest) { $Rest[0] } else { 'run' }
        $more = @($Rest | Select-Object -Skip 1)
        switch ($action) {
            'setup' {
                if (-not (Test-Path -LiteralPath $Python)) {
                    & python -m venv (Join-Path $Backend '.venv')
                    if ($LASTEXITCODE -ne 0) { throw 'could not create backend/.venv' }
                }
                & $Python -m pip install --disable-pip-version-check -r (Join-Path $Backend 'requirements.txt')
                if ($LASTEXITCODE -ne 0) { throw 'pip install failed' }
                Invoke-Manage @('migrate')
            }
            'demo' { Invoke-Manage @('seed_demo') }
            'run' {
                $env:DEBUG = '1'
                $sync = Start-Process $Python 'manage.py sync_calendars --watch' `
                    -WorkingDirectory $Backend -NoNewWindow -PassThru
                try {
                    # 127.0.0.1 only: this is Django's development server.
                    Invoke-Manage (@('runserver', '127.0.0.1:8000') + $more)
                }
                finally {
                    # With its children: python.exe in a .venv starts the real one.
                    & taskkill /pid $sync.Id /t /f 2>$null | Out-Null
                }
            }
            'sync' { Invoke-Manage @('sync_calendars', '--watch') }
            'test' { Test-Server }
            default { throw "Unknown server command '$action'. Use setup, demo, run, sync or test." }
        }
    }
}
