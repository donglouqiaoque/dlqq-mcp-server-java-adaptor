#requires -Version 5.1
# Copyright (c) 2026 Donglouqiaoque (see LICENSE)
# SPDX-License-Identifier: MIT
# Build the Windows x64 adaptor independently of the MCP server.
# Usage: .\script\release.ps1 -Ai [-Offline] [-SkipBuild] [-SkipZip] [-SkipInstaller]
#        .\script\release.ps1 -Ai -CheckLicensesOnly
[CmdletBinding()]
param(
    [switch]$Ai,
    [switch]$Offline,
    [switch]$SkipBuild,
    [switch]$SkipZip,
    [switch]$SkipInstaller,
    [switch]$CheckLicensesOnly,
    [string]$BuildScript,
    [string]$Iscc
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

# Windows PowerShell can inherit PowerShell 7's module path from a launcher.
if ($PSVersionTable.PSEdition -eq 'Desktop' -and -not (Get-Command Get-FileHash -ErrorAction SilentlyContinue)) {
    Import-Module -Name (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1') -Scope Local
}
if (-not $BuildScript) { $BuildScript = Join-Path $PSScriptRoot 'build.ps1' }
$project = Split-Path -Parent $PSScriptRoot
$target = Join-Path $project 'target'
$jdk = Join-Path $project '.runtime\java'
$tempRoot = Join-Path $project '.ai_res\tmp'
$releaseRoot = Join-Path $project '.release'
$jarName = 'dlqq_mcp_adaptor.jar'
$mainClass = 'com.donglouqiaoque.dlqqmcpadaptor.McpAdaptor'
# jdeps finds base, HTTP and SQL. Include Windows trust, EC and Gson's reflection support.
$modules = 'java.base','java.net.http','java.sql','jdk.crypto.ec','jdk.crypto.mscapi','jdk.unsupported'
$notices = @(
    'LICENSE'
    'THIRD-PARTY-NOTICES.txt'
    'licenses/APACHE-2.0.txt'
    'licenses/ASM-BSD-3-Clause.txt'
    'licenses/SLF4J-API-MIT.txt'
)

function Assert-ReleaseFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf) -or (Get-Item -LiteralPath $Path).Length -eq 0) {
        throw "Missing or empty file: $Path"
    }
}

function Assert-JavaLicenses([string]$Root) {
    $release = [IO.File]::ReadAllText((Join-Path $Root 'release'))
    if ($release -notmatch '(?m)^MODULES="([^"]+)"') { throw "Module inventory missing in $Root\release" }
    $installed = $Matches[1] -split '\s+'
    foreach ($module in $modules) {
        if ($module -notin $installed) { throw "Java module missing: $module" }
    }
    foreach ($module in $installed) {
        if ($module -notmatch '^[a-zA-Z0-9_.]+$' -or $module.Contains('..')) { throw "Invalid module: $module" }
        foreach ($file in 'LICENSE','ASSEMBLY_EXCEPTION','ADDITIONAL_LICENSE_INFO') {
            Assert-ReleaseFile (Join-Path $Root "legal\$module\$file")
        }
    }
    Write-Host "[OK] Java licenses checked for $($installed.Count) modules in $Root"
}

function Get-InstallerCompiler {
    if ($Iscc) {
        Assert-ReleaseFile $Iscc
        return (Get-Item -LiteralPath $Iscc).FullName
    }
    $compiler = Get-Command ISCC.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($compiler) { return $compiler.Source }
    foreach ($base in $env:ProgramFiles,([Environment]::GetEnvironmentVariable('ProgramFiles(x86)')),"$env:LOCALAPPDATA\Programs") {
        if (-not $base) { continue }
        foreach ($major in '7','6') {
            $candidate = Join-Path $base "Inno Setup $major\ISCC.exe"
            if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
        }
    }
    throw 'ISCC.exe not found. Specify -Iscc <path> or use -SkipInstaller.'
}

# Use the resolved Class-Path instead of copying stale JARs left by incremental builds.
function Get-ReleaseLibraries([string]$Jar) {
    $archive = [IO.Compression.ZipFile]::OpenRead($Jar)
    try {
        $reader = [IO.StreamReader]::new($archive.GetEntry('META-INF/MANIFEST.MF').Open())
        try { $manifest = $reader.ReadToEnd() -replace '\r?\n ','' }
        finally { $reader.Dispose() }

        foreach ($line in "Implementation-Title: $artifact","Implementation-Version: $version","Main-Class: $mainClass") {
            if ($line -cnotin ($manifest -split '\r?\n')) {
                throw "JAR manifest missing '$line'. Rebuild without -SkipBuild."
            }
        }
        if ($manifest -notmatch '(?m)^Class-Path: ([^\r\n]+)') { throw 'Missing Class-Path in the adaptor JAR.' }
        $entries = $Matches[1].Trim() -split '\s+'
        $inventory = [IO.File]::ReadAllText((Join-Path $project 'THIRD-PARTY-NOTICES.txt'))
        foreach ($entry in $entries) {
            if ($entry -cnotmatch '^libs/[A-Za-z0-9_][A-Za-z0-9_.+-]*\.jar$') { throw "Unsupported Class-Path entry: $entry" }
            Assert-ReleaseFile (Join-Path $target $entry)
            if (-not $inventory.Contains($entry)) { throw "Missing third-party notice for $entry" }
        }

        foreach ($name in $notices) {
            $item = $archive.GetEntry("META-INF/$name")
            if ($null -eq $item) { throw "JAR is missing META-INF/$name" }
            $stream = $item.Open()
            try { $embedded = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
            finally { $stream.Dispose() }
            if ($embedded -ne (Get-FileHash -LiteralPath (Join-Path $project $name) -Algorithm SHA256).Hash) {
                throw "Outdated notice in JAR: $name. Rebuild without -SkipBuild."
            }
        }
        return $entries
    }
    finally { $archive.Dispose() }
}

function New-AdaptorRuntime([string]$Bin) {
    $java = Join-Path $Bin 'java'
    $linker = Join-Path $jdk 'bin\jlink.exe'
    $linkOptions = @(
        "-J-Djava.io.tmpdir=$stage", '--module-path', (Join-Path $jdk 'jmods'),
        '--add-modules', ($modules -join ','), '--output', $java,
        '--strip-debug', '--no-man-pages', '--no-header-files', '--compress=zip-6',
        '--exclude-files', 'glob:**/conf/security/policy/README.txt'
    )
    & $linker @linkOptions
    if ($LASTEXITCODE -ne 0) { throw "jlink failed with exit code $LASTEXITCODE." }
    Assert-ReleaseFile (Join-Path $java 'bin\java.exe')

    # Retain the vendor's entire legal tree. Many per-module notices refer to java.base.
    Copy-Item -LiteralPath (Join-Path $jdk 'legal') -Destination $java -Recurse -Force
    Copy-Item -LiteralPath (Join-Path $jdk 'legal\java.base\LICENSE') -Destination (Join-Path $java 'LICENSE')
    Assert-JavaLicenses $java
}

function New-ReleaseArchive([string]$Payload, [string]$Output) {
    $baseName = "$package-win-x86_64-bin"
    $tar = Get-Command tar.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($tar) {
        $path = Join-Path $Output "$baseName.tar.xz"
        & $tar.Source -cJf $path -C (Split-Path -Parent $Payload) $package
        if ($LASTEXITCODE -ne 0) { throw "tar failed with exit code $LASTEXITCODE." }
        $entries = @(& $tar.Source -tJf $path)
        if ($LASTEXITCODE -ne 0) { throw 'Cannot read the generated tar.xz archive.' }
    }
    else {
        Write-Warning 'tar.exe unavailable. Creating a ZIP archive.'
        $path = Join-Path $Output "$baseName.zip"
        [IO.Compression.ZipFile]::CreateFromDirectory($Payload, $path, [IO.Compression.CompressionLevel]::Optimal, $true)
        $zip = [IO.Compression.ZipFile]::OpenRead($path)
        try { $entries = @($zip.Entries | ForEach-Object { $_.FullName.Replace('\','/') }) }
        finally { $zip.Dispose() }
    }
    Assert-ReleaseFile $path
    foreach ($name in @($jarName, 'java/bin/java.exe', 'java/LICENSE') + $libraries + $notices) {
        if ("$package/$name" -cnotin $entries) { throw "Missing archive member: $package/$name" }
    }
    Write-Host "[OK] Verified archive $([IO.Path]::GetFileName($path))"
    return [IO.Path]::GetFileName($path)
}

function New-ReleaseInstaller([string]$ScriptPath, [string]$Output) {
    $template = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'installer.iss.template'))
    $text = $template.Replace('@@VERSION@@', $version).Replace('@@FILEVERSION@@', $fileVersion)
    $text = $text.Replace('@@PACKAGE@@', $package).Replace('@@ICONFILE@@', (Join-Path $PSScriptRoot 'logo.ico'))
    if ($text -match '@@[A-Z]+@@') { throw "Unresolved installer placeholder: $($Matches[0])" }
    [IO.File]::WriteAllText($ScriptPath, $text, [Text.UTF8Encoding]::new($true))
    & $compiler /Q $ScriptPath
    if ($LASTEXITCODE -ne 0) { throw "ISCC failed with exit code $LASTEXITCODE." }
    $installer = Join-Path $Output "$package-win-x86_64-installer.exe"
    Assert-ReleaseFile $installer
    Write-Host "[OK] Compiled $([IO.Path]::GetFileName($installer))"
}

# Only manage named release outputs. Refuse junctions and symbolic links at
# the workspace boundary or inside a tree that will be replaced.
function Assert-ReleaseDirectory([string]$Path) {
    if (Test-Path -LiteralPath $Path) {
        $item = Get-Item -LiteralPath $Path -Force
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Expected a regular directory: $Path"
        }
    }
    else { [void][IO.Directory]::CreateDirectory($Path) }
}

function Publish-Release([string[]]$Items) {
    $backup = Join-Path $stage 'backup'
    [void][IO.Directory]::CreateDirectory($backup)
    $saved = @()
    $placed = @()
    try {
        foreach ($name in $Items) {
            $from = Join-Path $stage $name
            $to = Join-Path $releaseRoot $name
            Assert-ReleaseDirectory (Split-Path -Parent $to)
            if (Test-Path -LiteralPath $to) {
                $existing = Get-Item -LiteralPath $to -Force
                if ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked output: $to" }
                if ($existing.PSIsContainer -ne (Get-Item -LiteralPath $from).PSIsContainer) {
                    throw "Incompatible existing output: $to"
                }
                if ($existing.PSIsContainer) {
                    if (-not (Test-Path -LiteralPath (Join-Path $to $jarName) -PathType Leaf) -and
                        (Get-ChildItem -LiteralPath $to -Force | Select-Object -First 1)) {
                        throw "Preserving unrecognized directory: $to"
                    }
                    foreach ($entry in Get-ChildItem -LiteralPath $to -Force -Recurse) {
                        if ($entry.Name -eq '.dlqq' -or ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                            throw "Preserving unexpected runtime data or link: $($entry.FullName)"
                        }
                    }
                }
                $old = Join-Path $backup (Split-Path -Leaf $to)
                Move-Item -LiteralPath $to -Destination $old
                $saved += @{ Source = $old; Destination = $to }
            }
            Move-Item -LiteralPath $from -Destination $to
            $placed += @{ Source = $to; Destination = $from }
        }
    }
    catch {
        $failure = $_
        # Move new outputs back into staging before restoring any previous ones.
        [array]::Reverse($placed)
        foreach ($pair in $placed + $saved) {
            try {
                if (Test-Path -LiteralPath $pair.Destination) { throw "Destination exists: $($pair.Destination)" }
                Move-Item -LiteralPath $pair.Source -Destination $pair.Destination
            }
            catch {
                $script:keepStage = $true
                Write-Warning "Could not restore $($pair.Destination). Recovery files retained in $stage. $_"
            }
        }
        throw $failure
    }
}

function Invoke-AdaptorRelease {
    [xml]$pom = [IO.File]::ReadAllText((Join-Path $project 'pom.xml'))
    $artifact = [string]$pom.project.artifactId
    $version = ([string]$pom.project.properties.revision).Trim()
    if ($artifact -cne 'dlqq-mcp-server-java-adaptor') { throw "Unexpected Maven project: $artifact" }
    if ($version -cnotmatch '^v([0-9]+)\.([0-9]+)\.([0-9]+)(?:-[A-Za-z][A-Za-z0-9-]*\.([0-9]+))?$') {
        throw 'Invalid pom.xml revision. Expected vX.Y.Z or vX.Y.Z-alpha.N.'
    }
    $parts = @([int]$Matches[1], [int]$Matches[2], [int]$Matches[3], [int]$Matches[4])
    if ($parts -gt 65535) { throw 'Windows file version components must fit in 16 bits.' }
    $fileVersion = $parts -join '.'
    $package = "dmsja-$version"
    Write-Host "[*] $artifact -> $package (Windows x64)"

    foreach ($name in $notices) { Assert-ReleaseFile (Join-Path $project $name) }
    Assert-JavaLicenses $jdk
    if ($CheckLicensesOnly) {
        Write-Host '[OK] Project notices and Java license inputs verified. No build or release was performed.'
        return
    }

    foreach ($file in '.runtime\java\bin\jlink.exe','.runtime\java\jmods\java.base.jmod') {
        Assert-ReleaseFile (Join-Path $project $file)
    }
    $jdkInfo = [IO.File]::ReadAllText((Join-Path $jdk 'release'))
    if ($jdkInfo -notmatch '(?m)^OS_NAME="Windows"' -or $jdkInfo -notmatch '(?m)^OS_ARCH="(x86_64|amd64)"') {
        throw 'A Windows x64 JDK is required for this release.'
    }
    if (-not $SkipInstaller) {
        $compiler = Get-InstallerCompiler
        Assert-ReleaseFile (Join-Path (Split-Path -Parent $compiler) 'Languages\ChineseSimplified.isl')
        Assert-ReleaseFile (Join-Path $PSScriptRoot 'installer.iss.template')
        Assert-ReleaseFile (Join-Path $PSScriptRoot 'logo.ico')
    }

    Assert-ReleaseDirectory (Join-Path $project '.ai_res')
    Assert-ReleaseDirectory $tempRoot
    $script:lock = [IO.FileStream]::new((Join-Path $tempRoot 'adaptor-release.lock'), [IO.FileMode]::OpenOrCreate,
        [IO.FileAccess]::ReadWrite, [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
    if (-not $SkipBuild) {
        Assert-ReleaseFile $BuildScript
        $options = @{ Ai = $true }
        # Packaging consumes target only. Keep the existing contract for custom build scripts.
        if ((Get-Item -LiteralPath $BuildScript).FullName -eq (Join-Path $PSScriptRoot 'build.ps1')) {
            $options.SkipRuntimeSync = $true
        }
        if ($Offline) { $options.Offline = $true }
        & $BuildScript @options
        if ($LASTEXITCODE -ne 0) { throw "Build failed with exit code $LASTEXITCODE." }
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $jar = Join-Path $target $jarName
    Assert-ReleaseFile $jar
    $libraries = @(Get-ReleaseLibraries $jar)
    Write-Host "[OK] Checked $version and $($libraries.Count) runtime dependencies."
    $script:stage = Join-Path $tempRoot ('release-' + [guid]::NewGuid().ToString('N'))
    $payload = Join-Path $stage "payload\$package"
    $bundle = Join-Path $stage $package
    [void][IO.Directory]::CreateDirectory((Join-Path $payload 'libs'))
    [void][IO.Directory]::CreateDirectory((Join-Path $payload 'licenses'))
    [void][IO.Directory]::CreateDirectory($bundle)
    New-AdaptorRuntime $payload
    foreach ($name in @($jarName) + $libraries) {
        Copy-Item -LiteralPath (Join-Path $target $name) -Destination (Join-Path $payload $name)
    }
    foreach ($name in $notices) {
        Copy-Item -LiteralPath (Join-Path $project $name) -Destination (Join-Path $payload $name)
    }

    if (Get-ChildItem -LiteralPath $payload -Recurse -Force -File -Filter 'README*') {
        throw 'The release payload must not contain README files.'
    }

    $items = @("$package\bin")
    if (-not $SkipZip) {
        $zipDir = Join-Path $bundle 'zip'
        [void][IO.Directory]::CreateDirectory($zipDir)
        $archiveName = New-ReleaseArchive $payload $zipDir
        $items += "$package\zip\$archiveName"
    }
    Move-Item -LiteralPath $payload -Destination (Join-Path $bundle 'bin')
    if (-not $SkipInstaller) {
        $issName = ".iss_files\$package-installer.iss"
        $exeDir = Join-Path $bundle 'exe'
        [void][IO.Directory]::CreateDirectory($exeDir)
        [void][IO.Directory]::CreateDirectory((Join-Path $stage '.iss_files'))
        New-ReleaseInstaller (Join-Path $stage $issName) $exeDir
        $items += "$package\exe\$package-win-x86_64-installer.exe", $issName
    }

    Assert-ReleaseDirectory $releaseRoot
    Publish-Release $items
    foreach ($name in $items) { Write-Host "[OK] $(Join-Path $releaseRoot $name)" }
}

$stage = $null
$lock = $null
$keepStage = $false
$exitCode = 1
try {
    Invoke-AdaptorRelease
    $exitCode = 0
}
catch {
    [Console]::Error.WriteLine("[ERROR] $($_.Exception.Message)")
    [Console]::Error.WriteLine($_.ScriptStackTrace)
}
finally {
    if ($stage -and -not $keepStage -and (Test-Path -LiteralPath $stage)) {
        try {
            $current = Get-Item -LiteralPath $stage -Force
            if ($current.Parent.FullName -ne [IO.Path]::GetFullPath($tempRoot) -or
                $current.Name -notmatch '^release-[a-f0-9]{32}$' -or
                ($current.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "Unexpected staging path: $stage"
            }
            Remove-Item -LiteralPath $current.FullName -Recurse -Force
        }
        catch { Write-Warning "Staging cleanup failed: $_" }
    }
    if ($null -ne $lock) { $lock.Dispose() }
    if (-not $Ai -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
        Read-Host 'Press Enter to continue' | Out-Null
    }
}
exit $exitCode
