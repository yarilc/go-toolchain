<#
.SYNOPSIS
Installs the kit's sandbox Go toolchain recipe, go-<version>.json, and
optionally an operator-scoped Go dependency mirror profile outside the kit
(README.md, Operators: Windows (Podman Machine)).

.DESCRIPTION
Nothing is built: the recipe pins the official Go OCI image by digest, and
--hull-toolchain add pulls and extracts /usr/local/go on demand. The script
copies the architecture-matched recipe byte for byte to the output directory and
optionally writes a validated Go mirror profile (proxy.golang.org + sumdb
sum.golang.org) when -ModulePrefix is supplied. It needs neither podman.exe nor
a running Podman machine. The sandbox reaches Windows files through drive
letters only (C:\ is /mnt/c), so the kit and output directory must be on a local
drive letter. The script never changes the sandbox toolchain or mirror
libraries: it prints separate commands to register the toolchain and
(optionally) the mirror profile.

.PARAMETER Arch
Target Linux architecture: x86_64 or aarch64 (default: host architecture;
amd64/x64 and arm64 are normalized).

.PARAMETER RecipeDir
Where to write go-<version>.json and any generated mirror profile
(default: %LOCALAPPDATA%\go-toolchain).

.PARAMETER ModulePrefix
One or more approved Go module prefixes for a generated Go mirror profile
(for example: -ModulePrefix github.com/google/uuid,golang.org/x/text).

.PARAMETER ProbePath
Optional Go proxy index path for --hull-mirror verify (useful with
organization-level prefixes, for example github.com/google/uuid/@v/list).

.PARAMETER MirrorName
Name of the generated mirror profile (default: go).

.PARAMETER MirrorDefault
Set "default": true on the generated mirror profile (default: false).

.PARAMETER NoRegisterHint
Omit installed paths and registration commands from the output.
#>
[CmdletBinding()]
param(
    [string]$Arch = '',
    [string]$RecipeDir = '',
    [AllowEmptyString()][AllowEmptyCollection()][string[]]$ModulePrefix = @(),
    [AllowEmptyString()][string]$ProbePath = '',
    [AllowEmptyString()][string]$MirrorName = 'go',
    [switch]$MirrorDefault,
    [switch]$NoRegisterHint
)

Set-StrictMode -Version 3
$ErrorActionPreference = 'Stop'

$Name = 'go'
$MirrorRevision = '1'
$MaxPrefixes = 64
$MaxProfileBytes = 65536
$Wrappers = 'hull-core, hull-amber, hull-jade, hull-slate, hull-quartz or hull-cobalt'
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Exit-Build([string]$Message) {
    [Console]::Error.WriteLine('build.ps1: ' + $Message)
    exit 1
}

function Get-FullPath([string]$Path) {
    return [IO.Path]::GetFullPath($Path).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
}

function Test-Inside([string]$Path, [string]$Directory) {
    $comparison = [StringComparison]::OrdinalIgnoreCase
    if ([IO.Path]::DirectorySeparatorChar -eq '/') { $comparison = [StringComparison]::Ordinal }
    if ([string]::Equals($Path, $Directory, $comparison)) { return $true }
    foreach ($separator in @([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)) {
        if ($Path.StartsWith($Directory + $separator, $comparison)) { return $true }
    }
    return $false
}

function Test-SandboxPath([string]$Path) {
    # Whether the sandbox's Windows entry can translate the full path: a drive
    # letter (C:\Kits is /mnt/c/Kits), or an absolute POSIX path, as PowerShell
    # 7 gives on Linux. \\server\share and \\?\C:\ are not translated.
    return ($Path -match '^[A-Za-z]:(?:[\\/]|\z)') -or ($Path -match '^/(?!/)')
}

function Get-RecipeField($Recipe, [string]$Field) {
    if ($Recipe -isnot [Management.Automation.PSCustomObject]) { return $null }
    $property = $Recipe.PSObject.Properties[$Field]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Resolve-Architecture([string]$Requested) {
    $raw = $Requested
    if (-not $raw) {
        try {
            $raw = [string][Runtime.InteropServices.RuntimeInformation]::OSArchitecture
        } catch {
            $raw = ''
        }
        if (-not $raw) {
            if ($env:PROCESSOR_ARCHITEW6432) {
                $raw = $env:PROCESSOR_ARCHITEW6432
            } elseif ($env:PROCESSOR_ARCHITECTURE) {
                $raw = $env:PROCESSOR_ARCHITECTURE
            }
        }
    }
    switch ($raw.ToLowerInvariant()) {
        'x86_64' { return 'x86_64' }
        'amd64' { return 'x86_64' }
        'x64' { return 'x86_64' }
        'aarch64' { return 'aarch64' }
        'arm64' { return 'aarch64' }
        default { return '' }
    }
}

function Test-AsciiControlFree([string]$Value) {
    foreach ($ch in $Value.ToCharArray()) {
        $code = [int]$ch
        if ($code -le 0x20 -or $code -ge 0x7f) { return $false }
    }
    return $true
}

function Test-Hostname([string]$HostName) {
    if (-not $HostName -or $HostName.Length -gt 253 -or -not (Test-AsciiControlFree $HostName)) { return $false }
    if ($HostName -cne $HostName.ToLowerInvariant()) { return $false }
    if ($HostName.EndsWith('.') -or ($HostName.IndexOf('.') -lt 0)) { return $false }
    foreach ($label in $HostName.Split('.')) {
        if ($label -cnotmatch '^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z') { return $false }
    }
    $parsedIp = $null
    if ([Net.IPAddress]::TryParse($HostName, [ref]$parsedIp)) { return $false }
    return $true
}

function ConvertTo-ValidatedPrefixList([string[]]$Values) {
    if ($Values.Count -lt 1 -or $Values.Count -gt $MaxPrefixes) {
        Exit-Build ('-ModulePrefix accepts between 1 and ' + $MaxPrefixes + ' entries')
    }
    $cleaned = New-Object System.Collections.Generic.List[string]
    foreach ($prefix in $Values) {
        if (-not $prefix -or $prefix.Length -gt 512 -or -not (Test-AsciiControlFree $prefix)) {
            Exit-Build ("invalid -ModulePrefix '" + $prefix + "': use an ASCII module prefix without whitespace or control characters")
        }
        $segments = $prefix.Split('/')
        $hostPart = $segments[0]
        if (-not (Test-Hostname $hostPart)) {
            Exit-Build ("invalid -ModulePrefix '" + $prefix + "': host '" + $hostPart + "' must be a lowercase DNS hostname without wildcards or IPs")
        }
        for ($i = 1; $i -lt $segments.Count; $i++) {
            $part = $segments[$i]
            if ($part -eq '' -or $part -eq '.' -or $part -eq '..' -or ($part -cnotmatch '^[A-Za-z0-9._+~-]+\z')) {
                Exit-Build ("invalid -ModulePrefix '" + $prefix + "': invalid path segment")
            }
        }
        if (-not $cleaned.Contains($prefix)) {
            [void]$cleaned.Add($prefix)
        }
    }
    return ,$cleaned.ToArray()
}

function Test-ProbePath([string]$Value) {
    if (-not $Value -or $Value.Length -gt 4096 -or -not (Test-AsciiControlFree $Value) -or $Value.StartsWith('/')) {
        Exit-Build ("invalid -ProbePath '" + $Value + "': must be a non-empty relative ASCII path without leading slash or spaces")
    }
    foreach ($part in $Value.Split('/')) {
        if ($part -eq '' -or $part -eq '.' -or $part -eq '..' -or ($part -cnotmatch '^[A-Za-z0-9._+~!@-]+\z')) {
            Exit-Build ("invalid -ProbePath '" + $Value + "': contains an invalid Go proxy path segment")
        }
    }
}

function ConvertTo-JsonString([string]$Value) {
    return '"' + $Value.Replace('\', '\\').Replace('"', '\"') + '"'
}

function Format-MirrorProfileJson([string]$ProfileName, [string]$Revision, [bool]$IsDefault, [string[]]$Prefixes, [string]$ExplicitProbe) {
    $lines = New-Object System.Collections.Generic.List[string]
    [void]$lines.Add('{')
    [void]$lines.Add('  "schema": 1,')
    [void]$lines.Add('  "name": ' + (ConvertTo-JsonString $ProfileName) + ',')
    [void]$lines.Add('  "revision": ' + (ConvertTo-JsonString $Revision) + ',')
    [void]$lines.Add('  "default": ' + $(if ($IsDefault) { 'true' } else { 'false' }) + ',')
    [void]$lines.Add('  "upstreams": [')
    [void]$lines.Add('    {')
    [void]$lines.Add('      "id": "goproxy",')
    [void]$lines.Add('      "ecosystem": "go",')
    [void]$lines.Add('      "base_url": "https://proxy.golang.org/",')
    [void]$lines.Add('      "sumdb": {')
    [void]$lines.Add('        "base_url": "https://sum.golang.org/"')
    [void]$lines.Add('      },')
    $prefixComma = if ($ExplicitProbe) { ',' } else { '' }
    [void]$lines.Add('      "module_prefixes": [')
    for ($i = 0; $i -lt $Prefixes.Count; $i++) {
        $comma = if ($i -lt ($Prefixes.Count - 1)) { ',' } else { '' }
        [void]$lines.Add('        ' + (ConvertTo-JsonString $Prefixes[$i]) + $comma)
    }
    [void]$lines.Add('      ]' + $prefixComma)
    if ($ExplicitProbe) {
        [void]$lines.Add('      "probe_path": ' + (ConvertTo-JsonString $ExplicitProbe))
    }
    [void]$lines.Add('    }')
    [void]$lines.Add('  ]')
    [void]$lines.Add('}')
    return ($lines -join "`n") + "`n"
}

function Write-AtomicFile([string]$Directory, [string]$FileName, [byte[]]$Bytes, [switch]$ReadOnly) {
    $target = Join-Path $Directory $FileName
    $staged = Join-Path $Directory ('.' + $FileName + '.' + [Guid]::NewGuid().ToString('N') + '.tmp')
    # On Windows a recipe is published with the read-only attribute: the sandbox
    # sees DrvFS files without it as group- and world-writable and refuses them.
    $protect = $ReadOnly.IsPresent -and ([IO.Path]::DirectorySeparatorChar -eq '\')
    $clearedReadOnly = $false
    try {
        [void][IO.Directory]::CreateDirectory($Directory)
        [IO.File]::WriteAllBytes($staged, $Bytes)
        if ([IO.File]::Exists($target)) {
            if ($protect -and (([IO.File]::GetAttributes($target) -band [IO.FileAttributes]::ReadOnly) -ne 0)) {
                # File.Replace cannot overwrite a read-only destination; clear it only
                # for the publication step and restore it below if replacement fails.
                [IO.File]::SetAttributes($target,
                    [IO.FileAttributes]([IO.File]::GetAttributes($target) -band (-bnot [IO.FileAttributes]::ReadOnly)))
                $clearedReadOnly = $true
            }
            # [NullString]::Value: a plain $null would reach .NET as an empty backup path.
            [IO.File]::Replace($staged, $target, [NullString]::Value)
        } else {
            [IO.File]::Move($staged, $target)
        }
        if ($protect) {
            [IO.File]::SetAttributes($target,
                [IO.FileAttributes]([IO.File]::GetAttributes($target) -bor [IO.FileAttributes]::ReadOnly))
        }
    } catch {
        $reason = $_.Exception.Message
        if ($clearedReadOnly -and [IO.File]::Exists($target)) {
            try {
                [IO.File]::SetAttributes($target,
                    [IO.FileAttributes]([IO.File]::GetAttributes($target) -bor [IO.FileAttributes]::ReadOnly))
            } catch {
                $reason += '; could not restore the read-only attribute on ' + $target + ': ' + $_.Exception.Message
            }
        }
        Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
        Exit-Build ('cannot write ' + $target + ': ' + $reason)
    }
    return $target
}

$kit = Get-FullPath $PSScriptRoot
if (-not (Test-SandboxPath $kit)) {
    Exit-Build ('the kit ' + $kit + ' is not on a drive letter; the sandbox reaches Windows files only through ' +
        'drive letters, so copy the kit to a local drive')
}

$hasModulePrefix = $PSBoundParameters.ContainsKey('ModulePrefix') -and ($ModulePrefix.Count -gt 0)
$probePathSet = $PSBoundParameters.ContainsKey('ProbePath')
$mirrorNameSet = $PSBoundParameters.ContainsKey('MirrorName')
if (-not $hasModulePrefix) {
    if ($probePathSet -or $mirrorNameSet -or $MirrorDefault.IsPresent) {
        Exit-Build '-ProbePath, -MirrorName, and -MirrorDefault require at least one -ModulePrefix'
    }
}

# Validate recipe directory before creating or writing anything.
if (-not $RecipeDir) {
    if (-not $env:LOCALAPPDATA) { Exit-Build 'LOCALAPPDATA is not set; pass -RecipeDir' }
    $RecipeDir = Join-Path $env:LOCALAPPDATA 'go-toolchain'
}
try {
    $RecipeDir = Get-FullPath ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($RecipeDir))
} catch {
    Exit-Build ('cannot use the recipe directory ' + $RecipeDir + ': ' + $_.Exception.Message +
        '; choose a directory on a local drive (-RecipeDir)')
}
if (Test-Inside $RecipeDir $kit) {
    Exit-Build ('the recipe directory ' + $RecipeDir + ' is inside the kit; the sandbox refuses recipes inside a ' +
        "session's writable mounts, so choose a directory outside it (-RecipeDir)")
}
if (-not (Test-SandboxPath $RecipeDir)) {
    Exit-Build ('the recipe directory ' + $RecipeDir + ' is not on a drive letter; the sandbox reaches Windows ' +
        'files only through drive letters, so choose a directory on a local drive (-RecipeDir)')
}

# Select architecture-matched recipe.
$recipesDir = Join-Path $kit 'recipes'
if (-not (Test-Path -LiteralPath $recipesDir -PathType Container)) {
    Exit-Build ('no reviewed recipes directory found under ' + $recipesDir)
}
$availableArches = @(
    Get-ChildItem -LiteralPath $recipesDir -Filter ($Name + '.*.json') -File |
    ForEach-Object { $_.Name.Substring($Name.Length + 1, $_.Name.Length - $Name.Length - 6) } |
    Sort-Object
)
if ($availableArches.Count -eq 0) {
    Exit-Build ('no reviewed recipes found under ' + $recipesDir)
}

$selectedArch = Resolve-Architecture $Arch
if (-not $selectedArch) {
    Exit-Build ("unsupported architecture '" + $Arch + "'; use one of: " + ($availableArches -join ', '))
}
$sourceRecipe = Join-Path $recipesDir ($Name + '.' + $selectedArch + '.json')
if (-not (Test-Path -LiteralPath $sourceRecipe -PathType Leaf)) {
    Exit-Build ('no reviewed Go recipe for architecture ' + $selectedArch + '; available: ' +
        ($availableArches -join ', ') + ' (see README.md)')
}

try {
    $recipeBytes = [IO.File]::ReadAllBytes($sourceRecipe)
    $parsed = $Utf8NoBom.GetString($recipeBytes) | ConvertFrom-Json
} catch {
    Exit-Build ('cannot read ' + $sourceRecipe + ': ' + $_.Exception.Message)
}
$recipeName = Get-RecipeField $parsed 'name'
if (-not (($recipeName -is [string]) -and ($recipeName -ceq $Name))) {
    Exit-Build ($sourceRecipe + ' does not name the toolchain ' + $Name)
}
$version = Get-RecipeField $parsed 'version'
if (-not (($version -is [string]) -and ($version -cmatch '^[0-9A-Za-z][0-9A-Za-z._+-]{0,63}\z'))) {
    Exit-Build ($sourceRecipe + ' has no usable version: ' + [string]$version)
}

# Validate all mirror options before writing any file.
$mirrorBytes = $null
$mirrorFileName = $null
$validatedPrefixes = @()
if ($hasModulePrefix) {
    if (-not $MirrorName -or ($MirrorName -cnotmatch '^[a-z0-9][a-z0-9._-]{0,63}\z')) {
        Exit-Build ("invalid -MirrorName '" + $MirrorName + "': must match [a-z0-9][a-z0-9._-]{0,63}")
    }
    $validatedPrefixes = ConvertTo-ValidatedPrefixList $ModulePrefix
    $explicitProbe = ''
    if ($probePathSet) {
        Test-ProbePath $ProbePath
        $explicitProbe = $ProbePath
    }
    $mirrorJson = Format-MirrorProfileJson $MirrorName $MirrorRevision $MirrorDefault.IsPresent $validatedPrefixes $explicitProbe
    $mirrorBytes = $Utf8NoBom.GetBytes($mirrorJson)
    if ($mirrorBytes.Length -gt $MaxProfileBytes) {
        Exit-Build 'generated mirror profile exceeds the 64 KiB sandbox limit'
    }
    $mirrorFileName = $MirrorName + '-mirror-' + $MirrorRevision + '.json'
}

# Compute registration directory before writing.
$recipeFileName = $Name + '-' + $version + '.json'
$recipePreview = Join-Path $RecipeDir $recipeFileName
$registerDir = $kit
$kitParent = [IO.Path]::GetDirectoryName($kit)
if ($kitParent) { $kitParent = Get-FullPath $kitParent }
if (-not $kitParent -or (Test-Inside $recipePreview $kitParent)) {
    $registerDir = Join-Path $kit 'tests'
    if (-not (Test-Path -LiteralPath $registerDir -PathType Container)) {
        Exit-Build ('the kit has no tests directory (' + $registerDir + '); move the kit into a subdirectory such as C:\Kits\ and run the build again')
    }
}

$recipe = Write-AtomicFile $RecipeDir $recipeFileName $recipeBytes -ReadOnly
$mirrorProfile = $null
if ($null -ne $mirrorBytes) {
    $mirrorProfile = Write-AtomicFile $RecipeDir $mirrorFileName $mirrorBytes
}

Write-Output ''
Write-Output ('Installed the ' + $Name + ' ' + $version + ' recipe (' + $selectedArch + '; nothing to build: it pins the image by digest).')
if ($null -ne $mirrorProfile) {
    $suffix = if ($validatedPrefixes.Count -eq 1) { '' } else { 'es' }
    Write-Output ('Generated the ' + $MirrorName + ' Go mirror profile (' + $validatedPrefixes.Count + ' approved module prefix' + $suffix + ').')
}

if (-not $NoRegisterHint.IsPresent) {
    $quotedDir = $registerDir.Replace("'", "''")
    Write-Output ('Recipe: ' + $recipe)
    if ($null -ne $mirrorProfile) {
        Write-Output ('Mirror profile: ' + $mirrorProfile)
    }
    Write-Output ''
    Write-Output ('Register the toolchain from PowerShell with any sandbox wrapper (' + $Wrappers + '), for example:')
    Write-Output ''
    Write-Output ("  Set-Location -LiteralPath '" + $quotedDir + "'")
    Write-Output ("  hull-core --hull-toolchain add '" + $recipe.Replace("'", "''") + "'")
    if ($null -ne $mirrorProfile) {
        Write-Output ''
        Write-Output 'Optionally register and verify the Go mirror profile (for mirror or provider mode):'
        Write-Output ''
        Write-Output ("  Set-Location -LiteralPath '" + $quotedDir + "'")
        Write-Output ("  hull-core --hull-mirror add '" + $mirrorProfile.Replace("'", "''") + "'")
        Write-Output ("  hull-core --hull-mirror verify '" + $MirrorName.Replace("'", "''") + "'")
    } else {
        Write-Output ''
        Write-Output 'No Go mirror profile was generated (Go requires explicit operator-approved module_prefixes).'
        Write-Output 'To generate one for mirror or provider mode, rerun with -ModulePrefix, for example:'
        Write-Output ''
        Write-Output '  .\build.ps1 -ModulePrefix github.com/google/uuid'
    }
    Write-Output ''
    Write-Output 'Run registration commands as printed, not from your home directory: the wrappers refuse files inside the directory they run from.'
}
