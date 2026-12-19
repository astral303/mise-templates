#Requires -Version 7.4
# Builds tests/fixture with the template and checks the binaries it produces.
$ErrorActionPreference = "Stop"

if (-not $IsMacOS) {
    throw "The cmake-macos-clang tests need macOS with the Xcode Command Line Tools."
}

$templatePath = Join-Path $PSScriptRoot "../mise.toml"
$lockfilePath = Join-Path $PSScriptRoot "mise.lock"
$fixturePath = Join-Path $PSScriptRoot "fixture"
$workRoot = Join-Path ([IO.Path]::GetTempPath()) "cmake-macos-clang-tests-$([guid]::NewGuid().ToString('N'))"
$commandLineToolsPath = "/Library/Developer/CommandLineTools"

# Trust only the projects this script creates. Install cmake and ninja only from the URLs and
# sha256 checksums in tests/mise.lock.
$env:MISE_TRUSTED_CONFIG_PATHS = $workRoot
$env:MISE_LOCKED = "1"

function New-FixtureProject {
    param([string] $Name, [string] $TemplateFileName)

    $projectPath = Join-Path $workRoot $Name
    Copy-Item -LiteralPath $fixturePath -Destination $projectPath -Recurse
    Copy-Item -LiteralPath $templatePath -Destination (Join-Path $projectPath $TemplateFileName)
    # mise reads mise.lock for mise.toml and mise.local.lock for mise.local.toml.
    $lockfileName = [IO.Path]::ChangeExtension($TemplateFileName, ".lock")
    Copy-Item -LiteralPath $lockfilePath -Destination (Join-Path $projectPath $lockfileName)
    $projectPath
}

function Invoke-Mise {
    param([string] $ProjectPath, [string[]] $Arguments)

    $output = & mise -C $ProjectPath @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "mise $($Arguments -join ' ') exited with $($LASTEXITCODE):`n$($output -join "`n")"
    }
}

function Get-MiseFailureOutput {
    param([string] $ProjectPath, [string[]] $Arguments)

    $output = & mise -C $ProjectPath @Arguments 2>&1
    if ($LASTEXITCODE -eq 0) {
        throw "mise $($Arguments -join ' ') succeeded; the case expects it to fail."
    }
    $output -join "`n"
}

function Invoke-WithEnvironment {
    param([hashtable] $Variables, [scriptblock] $Action)

    $previousValues = @{}
    foreach ($name in $Variables.Keys) {
        $previousValues[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $Variables[$name])
    }
    try {
        & $Action
    } finally {
        foreach ($name in $previousValues.Keys) {
            [Environment]::SetEnvironmentVariable($name, $previousValues[$name])
        }
    }
}

function Assert-MachOArchitecture {
    param([string] $ExecutablePath, [string] $Architecture)

    if (-not (Test-Path -LiteralPath $ExecutablePath -PathType Leaf)) {
        throw "$ExecutablePath was not built."
    }
    $builtArchitectures = & lipo -archs $ExecutablePath
    if ($builtArchitectures -ne $Architecture) {
        throw "$ExecutablePath is built for '$builtArchitectures', not '$Architecture'."
    }
}

$testCases = [ordered]@{
    "an arm64 build receives a configure argument with a space, a quote and a dollar sign" = {
        $projectPath = New-FixtureProject "arm64-argument" "mise.local.toml"
        $expectedGreeting = 'it''s $HOME'
        Invoke-Mise $projectPath @("run", "configure", "--", "-DGREETING=$expectedGreeting")
        Invoke-Mise $projectPath @("run", "build")
        $executablePath = Join-Path $projectPath "build/arm64-Release/fixture"
        Assert-MachOArchitecture $executablePath "arm64"
        $greeting = & $executablePath
        if ($greeting -ne $expectedGreeting) {
            throw "fixture printed '$greeting', not '$expectedGreeting'."
        }
    }
    "mise run install writes into CMAKE_BUILD_DIR/install" = {
        $projectPath = New-FixtureProject "install" "mise.local.toml"
        Invoke-Mise $projectPath @("run", "install")
        Assert-MachOArchitecture (Join-Path $projectPath "build/arm64-Release/install/bin/fixture") "arm64"
    }
    "mise set -E local MACOS_ARCH=x86_64 switches the build to x86_64" = {
        $projectPath = New-FixtureProject "x86_64-set" "mise.local.toml"
        Invoke-Mise $projectPath @("set", "-E", "local", "MACOS_ARCH=x86_64")
        Invoke-Mise $projectPath @("run", "build")
        Assert-MachOArchitecture (Join-Path $projectPath "build/x86_64-Release/fixture") "x86_64"
    }
    "MACOS_ARCH in mise.local.toml overrides the template used as mise.toml" = {
        $projectPath = New-FixtureProject "x86_64-layered" "mise.toml"
        Set-Content -LiteralPath (Join-Path $projectPath "mise.local.toml") -Value "[env]`nMACOS_ARCH = `"x86_64`""
        Invoke-Mise $projectPath @("run", "build")
        Assert-MachOArchitecture (Join-Path $projectPath "build/x86_64-Release/fixture") "x86_64"
    }
    "mise run configure fails and shows cmake's error when cmake fails" = {
        $projectPath = New-FixtureProject "failed-configure" "mise.local.toml"
        $output = Get-MiseFailureOutput $projectPath @("run", "configure", "--", "-DFIXTURE_FAIL_CONFIGURE=ON")
        if ($output -notmatch "FIXTURE_FAIL_CONFIGURE is set\.") {
            throw "The output does not show cmake's error:`n$output"
        }
    }
    "a build with the Command Line Tools as the active developer directory compiles against their SDK" = {
        $projectPath = New-FixtureProject "command-line-tools" "mise.local.toml"
        Invoke-WithEnvironment @{ DEVELOPER_DIR = $commandLineToolsPath } {
            Invoke-Mise $projectPath @("run", "build")
        }
        $buildPath = Join-Path $projectPath "build/arm64-Release"
        Assert-MachOArchitecture (Join-Path $buildPath "fixture") "arm64"
        $compilerInfoPath = Join-Path $buildPath "CMakeFiles/*/CMakeCXXCompiler.cmake"
        $includeDirectoriesPattern = "^set\(CMAKE_CXX_IMPLICIT_INCLUDE_DIRECTORIES `"$commandLineToolsPath/"
        if (-not (Select-String -Path $compilerInfoPath -Pattern $includeDirectoriesPattern -Quiet)) {
            throw "The compiler's include directories do not start in $commandLineToolsPath."
        }
    }
    "a build uses /usr/bin/clang++ when CC and CXX specify another compiler" = {
        $projectPath = New-FixtureProject "other-compiler" "mise.local.toml"
        Invoke-WithEnvironment @{ CC = "not-a-compiler"; CXX = "not-a-compiler" } {
            Invoke-Mise $projectPath @("run", "build")
        }
        $cachePath = Join-Path $projectPath "build/arm64-Release/CMakeCache.txt"
        if (-not (Select-String -LiteralPath $cachePath -Pattern "^CMAKE_CXX_COMPILER:\w+=/usr/bin/clang\+\+$" -Quiet)) {
            throw "CMAKE_CXX_COMPILER in $cachePath is not /usr/bin/clang++."
        }
    }
    "configure replaces a cached Ninja path that no longer exists" = {
        $projectPath = New-FixtureProject "removed-ninja" "mise.local.toml"
        Invoke-Mise $projectPath @("run", "configure")
        $cachePath = Join-Path $projectPath "build/arm64-Release/CMakeCache.txt"
        $cache = (Get-Content -Raw -LiteralPath $cachePath) -replace "(?m)^(CMAKE_MAKE_PROGRAM:\w+)=.*$", '$1=/removed/ninja'
        Set-Content -LiteralPath $cachePath -Value $cache -NoNewline
        Invoke-Mise $projectPath @("run", "configure")
        Invoke-Mise $projectPath @("run", "build")
        Assert-MachOArchitecture (Join-Path $projectPath "build/arm64-Release/fixture") "arm64"
    }
    "cmake commands typed into mise run shell build for MACOS_ARCH in RESOLVED_CMAKE_BUILD_DIR" = {
        $projectPath = New-FixtureProject "shell" "mise.local.toml"
        Invoke-Mise $projectPath @("set", "-E", "local", "MACOS_ARCH=x86_64")
        $typedCommands = 'cmake -S . -B "$RESOLVED_CMAKE_BUILD_DIR" -G Ninja && cmake --build "$RESOLVED_CMAKE_BUILD_DIR"'
        # Open sh, not the developer's shell: sh does not read startup files for commands on stdin.
        $output = Invoke-WithEnvironment @{ SHELL = "/bin/sh" } {
            $typedCommands | & mise -C $projectPath run shell 2>&1
        }
        $executablePath = Join-Path $projectPath "build/x86_64-Release/fixture"
        if (-not (Test-Path -LiteralPath $executablePath -PathType Leaf)) {
            throw "The typed commands did not build $($executablePath):`n$($output -join "`n")"
        }
        Assert-MachOArchitecture $executablePath "x86_64"
    }
}

New-Item -ItemType Directory -Path $workRoot | Out-Null
$failedCount = 0
foreach ($testCase in $testCases.GetEnumerator()) {
    try {
        & $testCase.Value
        Write-Output "PASS  $($testCase.Key)"
    } catch {
        $failedCount++
        Write-Output "FAIL  $($testCase.Key)"
        Write-Output $_.Exception.Message
    }
}

if ($failedCount -gt 0) {
    Write-Output "$failedCount of $($testCases.Count) cases failed. Projects kept in $workRoot"
    exit 1
}
Remove-Item -LiteralPath $workRoot -Recurse -Force
Write-Output "All $($testCases.Count) cases passed."
