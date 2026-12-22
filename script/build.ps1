#requires -Version 5.1
# Copyright (c) 2026 鸫楼桥鹊
# SPDX-License-Identifier: MIT
# Build the adaptor with the JDK and Maven bundled in this project.
[CmdletBinding()]
param(
    [switch]$Offline,
    [switch]$Ai
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$projectRoot = Split-Path -Parent $PSScriptRoot
$maven = Join-Path $projectRoot '.runtime\maven\bin\mvn.cmd'
$jdk = Join-Path $projectRoot '.runtime\java'
$pom = Join-Path $projectRoot 'pom.xml'
$jar = Join-Path $projectRoot 'target\dlqq_mcp_adaptor.jar'
$libs = Join-Path $projectRoot 'target\libs'
$temp = Join-Path $projectRoot '.ai_res\tmp'
$notices = @(
    'LICENSE'
    'THIRD-PARTY-NOTICES.txt'
    'licenses/APACHE-2.0.txt'
    'licenses/ASM-BSD-3-Clause.txt'
    'licenses/SLF4J-API-MIT.txt'
)

$previous = @{}
foreach ($name in 'JAVA_HOME', 'MAVEN_BASEDIR', 'MAVEN_OPTS', 'MAVEN_SKIP_RC', 'MAVEN_BATCH_PAUSE') {
    $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}

$exitCode = 1
try {
    foreach ($file in $pom, $maven, (Join-Path $jdk 'bin\java.exe'), (Join-Path $jdk 'bin\javac.exe')) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
            throw "Required build file missing: $file"
        }
    }

    foreach ($name in $notices) {
        $source = Join-Path $projectRoot $name
        if (-not (Test-Path -LiteralPath $source -PathType Leaf) -or (Get-Item -LiteralPath $source).Length -eq 0) {
            throw "Required license or notice missing or empty: $source"
        }
    }

    [void][System.IO.Directory]::CreateDirectory($temp)
    $env:JAVA_HOME = $jdk
    $env:MAVEN_BASEDIR = $projectRoot
    $env:MAVEN_SKIP_RC = '1'
    $env:MAVEN_OPTS = ($env:MAVEN_OPTS + ' "-Djava.io.tmpdir=' + $temp + '"').Trim()

    # Keep file locks in the writable project without relocating the Maven artifact cache.
    $lockDir = Join-Path $temp 'maven-locks'
    $options = @('--show-version', '--no-transfer-progress', '--file', $pom,
                 "-Daether.syncContext.named.basedir.locksDir=$lockDir")
    if ($Ai) {
        $env:MAVEN_BATCH_PAUSE = 'off'
        $options += '--batch-mode'
    }
    if ($Offline) {
        $options += '--offline'
    }

    Push-Location -LiteralPath $projectRoot
    try {
        & $maven @options package
        $mavenExit = $LASTEXITCODE
    }
    finally {
        Pop-Location
    }

    if ($mavenExit -ne 0) {
        $exitCode = $mavenExit
        throw "Maven failed with exit code $mavenExit."
    }
    if (-not (Test-Path -LiteralPath $jar -PathType Leaf) -or (Get-Item -LiteralPath $jar).Length -eq 0) {
        throw "Expected JAR missing or empty: $jar"
    }
    if (-not (Get-ChildItem -LiteralPath $libs -Filter '*.jar' -File)) {
        throw "No runtime libraries found in $libs"
    }

    # Reject stale copies left by an incremental package.
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($jar)
    try {
        foreach ($name in $notices) {
            $expected = (Get-FileHash -LiteralPath (Join-Path $projectRoot $name) -Algorithm SHA256).Hash
            $copy = Join-Path (Split-Path -Parent $jar) $name
            if ((Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash -ne $expected) {
                throw "License or notice differs from source: $copy"
            }
            $entry = $archive.GetEntry("META-INF/$name")
            if ($null -eq $entry) {
                throw "Missing JAR entry: META-INF/$name"
            }
            $stream = $entry.Open()
            try {
                if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ne $expected) {
                    throw "JAR entry differs from source: META-INF/$name"
                }
            }
            finally {
                $stream.Dispose()
            }
        }
    }
    finally {
        $archive.Dispose()
    }

    Write-Host "[OK] $jar"
    Write-Host "[OK] $libs"
    Write-Host "[OK] Licenses and notices verified in target and JAR."
    $exitCode = 0
}
catch {
    [Console]::Error.WriteLine("[ERROR] $($_.Exception.Message)")
}
finally {
    foreach ($name in $previous.Keys) {
        [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
    }
}
exit $exitCode
