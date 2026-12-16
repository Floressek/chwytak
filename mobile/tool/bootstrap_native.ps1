$ErrorActionPreference = 'Stop'

# Generate Flutter Android/iOS runner scaffolding in a temporary project.
# Copy only the native platform folders into this existing app.
# This preserves lib/, pubspec.yaml, tests/ and other app files.

$MobileRoot = Split-Path -Parent $PSScriptRoot
$TempProject = Join-Path $env:TEMP ("chwytak-flutter-scaffold-" + [Guid]::NewGuid().ToString('N'))

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw 'Flutter command was not found. Install Flutter SDK and add flutter\bin to PATH.'
}

foreach ($Platform in @('android', 'ios')) {
    $Destination = Join-Path $MobileRoot $Platform
    if (Test-Path $Destination) {
        throw "Directory $Destination already exists. The script will not overwrite an existing platform folder."
    }
}

try {
    flutter create --platforms=android,ios --project-name=chwytak --org=pl.floressek --no-pub $TempProject
    if ($LASTEXITCODE -ne 0) {
        throw 'flutter create failed.'
    }

    foreach ($Platform in @('android', 'ios')) {
        $Source = Join-Path $TempProject $Platform
        $Destination = Join-Path $MobileRoot $Platform
        if (-not (Test-Path $Source)) {
            throw "Flutter did not generate the expected $Platform directory."
        }
        Copy-Item -Path $Source -Destination $Destination -Recurse
    }

    Write-Host 'Native Android and iOS folders were added.' -ForegroundColor Green
    Write-Host 'Next run: flutter pub get'
}
finally {
    if (Test-Path $TempProject) {
        Remove-Item $TempProject -Recurse -Force
    }
}
