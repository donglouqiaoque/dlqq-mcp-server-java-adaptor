#requires -Version 5.1
# Copyright (c) 2026 鸫楼桥鹊
# SPDX-License-Identifier: MIT
# Build with the bundled JDK and Maven, then deploy verified artifacts to .runtime.
# Usage: .\script\build.ps1 [-Ai] [-Offline] [-SkipRuntimeSync]
[CmdletBinding()]
param(
    [switch]$Offline,
    [switch]$Ai,
    [switch]$SkipRuntimeSync
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

# Windows PowerShell can inherit PowerShell 7's module path from a launcher.
if ($PSVersionTable.PSEdition -eq 'Desktop' -and -not (Get-Command Get-FileHash -ErrorAction SilentlyContinue)) {
    Import-Module -Name (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1') -Scope Local
}
$projectRoot = Split-Path -Parent $PSScriptRoot
$maven = Join-Path $projectRoot '.runtime\maven\bin\mvn.cmd'
$jdk = Join-Path $projectRoot '.runtime\java'
$pom = Join-Path $projectRoot 'pom.xml'
$target = Join-Path $projectRoot 'target'
$runtime = Join-Path $projectRoot '.runtime'
$jarName = 'dlqq_mcp_adaptor.jar'
$jar = Join-Path $target $jarName
$libs = Join-Path $target 'libs'
$temp = Join-Path $projectRoot '.ai_res\tmp'
$notices = @(
    'LICENSE'
    'THIRD-PARTY-NOTICES.txt'
    'licenses/APACHE-2.0.txt'
    'licenses/ASM-BSD-3-Clause.txt'
    'licenses/SLF4J-API-MIT.txt'
)

# Stage changed files on the project volume. Never truncate a JAR in place.
function Sync-AdaptorRuntime([string[]]$Files) {
    $stage = Join-Path $temp ('adaptor-sync-' + [guid]::NewGuid().ToString('N'))
    $dest = $runtime
    $plan = @()
    $installed = @()
    $keepStage = $false
    foreach ($dir in $runtime, (Join-Path $runtime 'libs'), (Join-Path $runtime 'licenses')) {
        $item = [IO.Directory]::CreateDirectory($dir)
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Refusing to deploy through a directory link: $dir"
        }
    }

    [void][IO.Directory]::CreateDirectory($stage)
    try {
        foreach ($name in $Files) {
            $source = Join-Path $target $name
            $dest = Join-Path $runtime $name
            $hash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
            $exists = Test-Path -LiteralPath $dest
            if ($exists) {
                $item = Get-Item -LiteralPath $dest -Force
                if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    throw "Expected a regular file: $dest"
                }
                if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -eq $hash) { continue }
                # Check for running clients before replacing any of the files.
                [IO.File]::Open($dest, 'Open', 'Read', 'None').Dispose()
            }

            $pending = Join-Path $stage ([IO.Path]::GetFileName($name) + '.new')
            $plan += @{ Dest = $dest; Pending = $pending; Backup = "$pending.bak"; Exists = $exists; Hash = $hash }
            [IO.File]::Copy($source, $pending)
            # A read-only source license must not block cleanup or rollback of its generated copy.
            $copy = [IO.FileInfo]::new($pending)
            if ($copy.IsReadOnly) { $copy.IsReadOnly = $false }
            if ((Get-FileHash -LiteralPath $pending -Algorithm SHA256).Hash -ne $hash) {
                throw "Staged copy differs from source: $source"
            }
        }

        foreach ($file in $plan) {
            $dest = $file.Dest
            if ($file.Exists) { [IO.File]::Replace($file.Pending, $file.Dest, $file.Backup) }
            else { [IO.File]::Move($file.Pending, $file.Dest) }
            $installed += $file
            if ((Get-FileHash -LiteralPath $file.Dest -Algorithm SHA256).Hash -ne $file.Hash) {
                throw "Deployed file differs from source: $($file.Dest)"
            }
        }
        Write-Host "[OK] $runtime - $($Files.Count) files verified, $($plan.Count) updated."
    }
    catch {
        $failure = $_.Exception.Message
        [array]::Reverse($installed)
        foreach ($file in $installed) {
            try {
                if ($file.Exists) { [IO.File]::Replace($file.Backup, $file.Dest, $file.Pending) }
                else { [IO.File]::Move($file.Dest, $file.Pending) }
            }
            catch {
                $keepStage = $true
                Write-Warning "Could not restore $($file.Dest). Recovery files retained in $stage. $_"
            }
        }
        throw "Runtime sync failed for $dest. If in use, close the adaptor connection and retry. $failure"
    }
    finally {
        if (-not $keepStage) {
            foreach ($file in $plan) {
                [IO.File]::Delete($file.Pending)
                [IO.File]::Delete($file.Backup)
            }
            [IO.Directory]::Delete($stage)
        }
    }
}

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

    # Reject stale copies left by an incremental package.
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($jar)
    try {
        # Only deploy dependencies referenced by this build, including folded manifest lines.
        $reader = [IO.StreamReader]::new($archive.GetEntry('META-INF/MANIFEST.MF').Open())
        try { $manifest = $reader.ReadToEnd() -replace '\r?\n ','' }
        finally { $reader.Dispose() }
        if ($manifest -notmatch '(?m)^Class-Path: ([^\r\n]+)') { throw 'Missing Class-Path in the adaptor JAR.' }
        $libraries = $Matches[1].Trim() -split '\s+'
        foreach ($entry in $libraries) {
            if ($entry -cnotmatch '^libs/[A-Za-z0-9_][A-Za-z0-9_.+-]*\.jar$') { throw "Unsupported Class-Path entry: $entry" }
            $dependency = Join-Path $target $entry
            if (-not (Test-Path -LiteralPath $dependency -PathType Leaf) -or (Get-Item -LiteralPath $dependency).Length -eq 0) {
                throw "Runtime dependency missing or empty: $dependency"
            }
        }

        foreach ($name in $notices) {
            $expected = (Get-FileHash -LiteralPath (Join-Path $projectRoot $name) -Algorithm SHA256).Hash
            $copy = Join-Path $target $name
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
    if ($SkipRuntimeSync) {
        Write-Host '[INFO] Runtime sync skipped (-SkipRuntimeSync).'
    }
    else {
        # Install the entry point last so its dependencies are already present.
        Sync-AdaptorRuntime -Files ($libraries + $notices + $jarName)
    }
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
