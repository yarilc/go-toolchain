# Host unit tests for build.ps1 (Windows PowerShell 5.1, PowerShell 7 on
# Windows, and PowerShell 7 on Linux).
#
# Run from the repository root:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\build_ps1_tests.ps1
#   pwsh -NoProfile -File tests/build_ps1_tests.ps1
Set-StrictMode -Version 3
$ErrorActionPreference = 'Stop'

$kit = Split-Path -Parent $PSScriptRoot
$buildScript = Join-Path $kit 'build.ps1'
$x86Recipe = Join-Path (Join-Path $kit 'recipes') 'go.x86_64.json'
$arm64Recipe = Join-Path (Join-Path $kit 'recipes') 'go.aarch64.json'
$onWindows = ([IO.Path]::DirectorySeparatorChar -eq '\')
$tempRoot = if ($env:GO_TOOLCHAIN_TEST_TMPDIR) {
    $env:GO_TOOLCHAIN_TEST_TMPDIR
} elseif ($env:HULL_TEST_TMPDIR) {
    $env:HULL_TEST_TMPDIR
} else {
    [IO.Path]::GetTempPath()
}

if ($PSVersionTable.PSEdition -eq 'Desktop') {
    $psExe = Join-Path $PSHOME 'powershell.exe'
} else {
    $psExe = (Get-Process -Id $PID).Path
}

$script:Passed = 0
$script:Failed = 0

function ConvertTo-PsLiteral([string]$Value) {
    return "'" + $Value.Replace("'", "''") + "'"
}

function Invoke-BuildScript([string]$ScriptPath, [string]$ArgExpr, [hashtable]$EnvOverrides = @{}) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $psExe
    $psi.WorkingDirectory = Split-Path -Parent $ScriptPath
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true

    $cmd = '& ' + (ConvertTo-PsLiteral $ScriptPath) + ' ' + $ArgExpr + '; exit $LASTEXITCODE'
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
    if ($onWindows) {
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand ' + $encoded
    } else {
        $psi.Arguments = '-NoProfile -NonInteractive -EncodedCommand ' + $encoded
    }

    foreach ($key in $EnvOverrides.Keys) {
        if ($null -eq $EnvOverrides[$key]) {
            if ($psi.EnvironmentVariables.ContainsKey($key)) {
                $psi.EnvironmentVariables.Remove($key)
            }
        } else {
            $psi.EnvironmentVariables[$key] = [string]$EnvOverrides[$key]
        }
    }

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $stdout = $proc.StandardOutput.ReadToEnd()
    $stderr = $proc.StandardError.ReadToEnd()
    $proc.WaitForExit()
    return [pscustomobject]@{
        Code = $proc.ExitCode
        Stdout = $stdout
        Stderr = $stderr
    }
}

function Confirm-Condition([bool]$Condition, [string]$Message) {
    if (-not $Condition) {
        throw ('Assertion failed: ' + $Message)
    }
}

function Confirm-ByteEqual([byte[]]$Left, [byte[]]$Right, [string]$Message) {
    Confirm-Condition ($Left.Length -eq $Right.Length) ($Message + ' (length mismatch)')
    for ($i = 0; $i -lt $Left.Length; $i++) {
        if ($Left[$i] -ne $Right[$i]) {
            throw ('Assertion failed: ' + $Message + ' (first diff at byte ' + $i + ')')
        }
    }
}

function Invoke-TestCase([string]$Title, [scriptblock]$Body) {
    $work = Join-Path $tempRoot ('go-tc-ps1-' + [Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($work)
    try {
        & $Body $work
        $script:Passed++
        Write-Output ('PASS: ' + $Title)
    } catch {
        $script:Failed++
        [Console]::Error.WriteLine('FAIL: ' + $Title + ' -- ' + $_.Exception.Message)
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

$expectedRecipeBytes = [IO.File]::ReadAllBytes($x86Recipe)
$expectedArm64RecipeBytes = [IO.File]::ReadAllBytes($arm64Recipe)

Invoke-TestCase 'Default install writes exact recipe and hints -ModulePrefix' {
    param($work)
    $localAppData = Join-Path $work 'LocalAppData'
    $r = Invoke-BuildScript $buildScript '-Arch x86_64' @{ LOCALAPPDATA = $localAppData }
    Confirm-Condition ($r.Code -eq 0) ('exit ' + $r.Code + ': ' + $r.Stderr)
    $outDir = Join-Path $localAppData 'go-toolchain'
    $recipe = Join-Path $outDir 'go-1.27.5.json'
    Confirm-Condition (Test-Path -LiteralPath $recipe -PathType Leaf) 'recipe file missing'
    Confirm-ByteEqual ([IO.File]::ReadAllBytes($recipe)) $expectedRecipeBytes 'recipe bytes differ'
    $files = @(Get-ChildItem -LiteralPath $outDir -Force | ForEach-Object { $_.Name })
    Confirm-Condition (($files.Count -eq 1) -and ($files[0] -eq 'go-1.27.5.json')) ('unexpected files: ' + ($files -join ', '))
    Confirm-Condition ($r.Stdout.Contains('hull-core --hull-toolchain add')) 'missing toolchain add hint'
    Confirm-Condition (-not $r.Stdout.Contains('--hull-mirror add')) 'unexpected mirror add hint'
    Confirm-Condition ($r.Stdout.Contains('-ModulePrefix')) 'missing -ModulePrefix guidance'
}

Invoke-TestCase 'Custom -RecipeDir with spaces and apostrophe quotes properly' {
    param($work)
    $outDir = Join-Path $work "operator's recipes dir"
    $r = Invoke-BuildScript $buildScript ('-Arch amd64 -RecipeDir ' + (ConvertTo-PsLiteral $outDir))
    Confirm-Condition ($r.Code -eq 0) ('exit ' + $r.Code + ': ' + $r.Stderr)
    $recipe = Join-Path $outDir 'go-1.27.5.json'
    Confirm-Condition (Test-Path -LiteralPath $recipe -PathType Leaf) 'recipe file missing'
    Confirm-Condition ($r.Stdout.Contains("operator''s recipes dir")) ('apostrophe not doubled in output: ' + $r.Stdout)
}

Invoke-TestCase 'Atomic reinstall replaces stale recipe without leftover temp files' {
    param($work)
    $outDir = Join-Path $work 'out'
    [void][IO.Directory]::CreateDirectory($outDir)
    $recipe = Join-Path $outDir 'go-1.27.5.json'
    [IO.File]::WriteAllText($recipe, '{"stale": true}')
    $r = Invoke-BuildScript $buildScript ('-Arch x64 -RecipeDir ' + (ConvertTo-PsLiteral $outDir))
    Confirm-Condition ($r.Code -eq 0) ('exit ' + $r.Code + ': ' + $r.Stderr)
    Confirm-ByteEqual ([IO.File]::ReadAllBytes($recipe)) $expectedRecipeBytes 'stale recipe not replaced'
    $files = @(Get-ChildItem -LiteralPath $outDir -Force | ForEach-Object { $_.Name })
    Confirm-Condition ($files.Count -eq 1) ('leftover files: ' + ($files -join ', '))
}

Invoke-TestCase 'aarch64 and arm64 select exact aarch64 recipe' {
    param($work)
    foreach ($archArg in @('aarch64', 'arm64')) {
        $outDir = Join-Path $work ('out-' + $archArg)
        $r = Invoke-BuildScript $buildScript ('-Arch ' + $archArg + ' -RecipeDir ' + (ConvertTo-PsLiteral $outDir))
        Confirm-Condition ($r.Code -eq 0) ('exit ' + $r.Code + ': ' + $r.Stderr)
        $recipe = Join-Path $outDir 'go-1.27.5.json'
        Confirm-ByteEqual ([IO.File]::ReadAllBytes($recipe)) $expectedArm64RecipeBytes ('aarch64 bytes differ for ' + $archArg)
    }
}

Invoke-TestCase 'Windows recipes are published read-only, also over a read-only recipe' {
    param($work)
    $outDir = Join-Path $work 'out'
    [void][IO.Directory]::CreateDirectory($outDir)
    $recipes = @('go-1.27.5.json')
    foreach ($name in $recipes) {
        $path = Join-Path $outDir $name
        [IO.File]::WriteAllText($path, '{"stale": true}')
        if ($onWindows) { (Get-Item -LiteralPath $path -Force).IsReadOnly = $true }
    }
    foreach ($pass in 1..2) {
        $r = Invoke-BuildScript $buildScript ('-Arch x64 -RecipeDir ' + (ConvertTo-PsLiteral $outDir))
        Confirm-Condition ($r.Code -eq 0) ('build ' + $pass + ': exit ' + $r.Code + ': ' + $r.Stderr)
        foreach ($name in $recipes) {
            $path = Join-Path $outDir $name
            Confirm-Condition (-not ([IO.File]::ReadAllText($path)).Contains('stale')) ('stale recipe kept: ' + $name)
            if ($onWindows) {
                Confirm-Condition ((Get-Item -LiteralPath $path -Force).IsReadOnly) ('recipe is not read-only: ' + $name)
            }
        }
    }
    $leftovers = @(Get-ChildItem -LiteralPath $outDir -Force | Where-Object { $_.Name.EndsWith('.tmp') })
    Confirm-Condition ($leftovers.Count -eq 0) 'a staged file was left behind'
}

Invoke-TestCase 'Unsupported architectures fail before writing' {
    param($work)
    foreach ($badArch in @('riscv64', 'ppc64le')) {
        $outDir = Join-Path $work ('arch-' + $badArch)
        $r = Invoke-BuildScript $buildScript ('-Arch ' + $badArch + ' -RecipeDir ' + (ConvertTo-PsLiteral $outDir))
        Confirm-Condition ($r.Code -ne 0) ('expected failure for ' + $badArch)
        Confirm-Condition ($r.Stderr.Contains('aarch64')) ('aarch64 not listed: ' + $r.Stderr)
        Confirm-Condition ($r.Stderr.Contains('x86_64')) ('x86_64 not listed: ' + $r.Stderr)
        Confirm-Condition (-not (Test-Path -LiteralPath $outDir)) ('created directory on failure for ' + $badArch)
    }
}

Invoke-TestCase 'Inside-kit -RecipeDir is refused before writing' {
    param($work)
    $null = $work  # the case needs no work directory
    foreach ($bad in @($kit, (Join-Path $kit 'nested-out'))) {
        $r = Invoke-BuildScript $buildScript ('-Arch x86_64 -RecipeDir ' + (ConvertTo-PsLiteral $bad))
        Confirm-Condition ($r.Code -ne 0) ('expected refusal for ' + $bad)
        Confirm-Condition ($r.Stderr.Contains('inside the kit')) ('missing reason: ' + $r.Stderr)
    }
}

if ($onWindows) {
    Invoke-TestCase 'UNC -RecipeDir is refused on Windows' {
        param($work)
        $null = $work  # the case needs no work directory
        $r = Invoke-BuildScript $buildScript "-Arch x86_64 -RecipeDir '\\server\share\go-recipes'"
        Confirm-Condition ($r.Code -ne 0) 'expected refusal for UNC path'
        Confirm-Condition ($r.Stderr.Contains('drive letter')) ('missing drive-letter diagnostic: ' + $r.Stderr)
    }
}

Invoke-TestCase 'Kit cloned directly under home parent uses tests directory for registration' {
    param($work)
    $fakeHome = Join-Path $work 'home'
    $kitCopy = Join-Path $fakeHome 'go-toolchain'
    $recipesCopy = Join-Path $kitCopy 'recipes'
    $testsCopy = Join-Path $kitCopy 'tests'
    [void][IO.Directory]::CreateDirectory($recipesCopy)
    [void][IO.Directory]::CreateDirectory($testsCopy)
    Copy-Item -LiteralPath $buildScript -Destination (Join-Path $kitCopy 'build.ps1')
    Copy-Item -LiteralPath $x86Recipe -Destination (Join-Path $recipesCopy 'go.x86_64.json')
    $localAppData = Join-Path (Join-Path $fakeHome 'AppData') 'Local'
    $r = Invoke-BuildScript (Join-Path $kitCopy 'build.ps1') "-Arch x86_64 -ModulePrefix @('github.com/google/uuid')" @{ LOCALAPPDATA = $localAppData }
    Confirm-Condition ($r.Code -eq 0) ('exit ' + $r.Code + ': ' + $r.Stderr)
    $expectedLoc = "Set-Location -LiteralPath '" + $testsCopy.Replace("'", "''") + "'"
    Confirm-Condition ($r.Stdout.Contains($expectedLoc)) ('expected tests register dir: ' + $r.Stdout)
}

Invoke-TestCase 'Kit placed directly under home without tests directory is refused before writing' {
    param($work)
    $fakeHome = Join-Path $work 'home'
    $kitCopy = Join-Path $fakeHome 'go-toolchain-v1.1.0'
    $recipesCopy = Join-Path $kitCopy 'recipes'
    [void][IO.Directory]::CreateDirectory($recipesCopy)
    Copy-Item -LiteralPath $buildScript -Destination (Join-Path $kitCopy 'build.ps1')
    Copy-Item -LiteralPath $x86Recipe -Destination (Join-Path $recipesCopy 'go.x86_64.json')
    $localAppData = Join-Path (Join-Path $fakeHome 'AppData') 'Local'
    $r = Invoke-BuildScript (Join-Path $kitCopy 'build.ps1') '-Arch x86_64' @{ LOCALAPPDATA = $localAppData }
    Confirm-Condition ($r.Code -ne 0) 'expected refusal without a tests directory'
    $expected = 'the kit has no tests directory (' + (Join-Path $kitCopy 'tests') + '); move the kit into a subdirectory such as C:\Kits\ and run the build again'
    Confirm-Condition ($r.Stderr.Contains($expected)) ('missing relocation guidance: ' + $r.Stderr)
    Confirm-Condition (-not (Test-Path -LiteralPath (Join-Path $localAppData 'go-toolchain'))) 'recipe directory written'
}

Invoke-TestCase 'Generate Go mirror profile with deduplication, ProbePath, LF, and no UTF-8 BOM' {
    param($work)
    $outDir = Join-Path $work 'mirror-out'
    $argsExpr = '-Arch x86_64 -RecipeDir ' + (ConvertTo-PsLiteral $outDir) +
        " -ModulePrefix @('github.com/google/uuid','golang.org/x/text','github.com/google/uuid')" +
        " -ProbePath 'golang.org/x/text/@v/list'"
    $r = Invoke-BuildScript $buildScript $argsExpr
    Confirm-Condition ($r.Code -eq 0) ('exit ' + $r.Code + ': ' + $r.Stderr)
    $mirrorFile = Join-Path $outDir 'go-mirror-1.json'
    Confirm-Condition (Test-Path -LiteralPath $mirrorFile -PathType Leaf) 'mirror file missing'
    $raw = [IO.File]::ReadAllBytes($mirrorFile)
    Confirm-Condition (-not ($raw.Length -ge 3 -and $raw[0] -eq 0xEF -and $raw[1] -eq 0xBB -and $raw[2] -eq 0xBF)) 'UTF-8 BOM present'
    Confirm-Condition (-not ($raw -contains 13)) 'CRLF found in mirror JSON'
    $parsed = [Text.Encoding]::UTF8.GetString($raw) | ConvertFrom-Json
    Confirm-Condition ($parsed.schema -eq 1) 'bad schema'
    Confirm-Condition ($parsed.name -eq 'go') 'bad name'
    Confirm-Condition ($parsed.revision -eq '1') 'bad revision'
    Confirm-Condition ($parsed.default -eq $false) 'default must be false'
    $up = $parsed.upstreams[0]
    Confirm-Condition ($up.id -eq 'goproxy') 'bad upstream id'
    Confirm-Condition ($up.ecosystem -eq 'go') 'bad ecosystem'
    Confirm-Condition ($up.base_url -eq 'https://proxy.golang.org/') 'bad base_url'
    Confirm-Condition ($up.sumdb.base_url -eq 'https://sum.golang.org/') 'bad sumdb'
    Confirm-Condition (($up.module_prefixes.Count -eq 2) -and ($up.module_prefixes[0] -eq 'github.com/google/uuid') -and ($up.module_prefixes[1] -eq 'golang.org/x/text')) 'bad deduplicated prefixes'
    Confirm-Condition ($up.probe_path -eq 'golang.org/x/text/@v/list') 'bad probe_path'
    Confirm-Condition ($r.Stdout.Contains('hull-core --hull-toolchain add')) 'missing toolchain add'
    Confirm-Condition ($r.Stdout.Contains('hull-core --hull-mirror add')) 'missing mirror add'
    Confirm-Condition ($r.Stdout.Contains("hull-core --hull-mirror verify 'go'")) 'missing mirror verify'
}

Invoke-TestCase 'Custom -MirrorName, -MirrorDefault, and -NoRegisterHint' {
    param($work)
    $outDir = Join-Path $work 'custom-mirror'
    $argsExpr = '-Arch x86_64 -RecipeDir ' + (ConvertTo-PsLiteral $outDir) +
        " -ModulePrefix @('github.com/google/uuid') -MirrorName 'go-public' -MirrorDefault -NoRegisterHint"
    $r = Invoke-BuildScript $buildScript $argsExpr
    Confirm-Condition ($r.Code -eq 0) ('exit ' + $r.Code + ': ' + $r.Stderr)
    $mirrorFile = Join-Path $outDir 'go-public-mirror-1.json'
    Confirm-Condition (Test-Path -LiteralPath $mirrorFile -PathType Leaf) 'custom mirror file missing'
    $parsed = [IO.File]::ReadAllText($mirrorFile) | ConvertFrom-Json
    Confirm-Condition (($parsed.name -eq 'go-public') -and ($parsed.default -eq $true)) 'custom fields mismatch'
    Confirm-Condition (-not $r.Stdout.Contains('--hull-toolchain add')) 'toolchain hint not suppressed'
    Confirm-Condition (-not $r.Stdout.Contains('--hull-mirror add')) 'mirror hint not suppressed'
}

Invoke-TestCase 'Mirror-only flags without -ModulePrefix fail before writing' {
    param($work)
    foreach ($flag in @("-ProbePath 'golang.org/x/text/@v/list'", "-MirrorName 'go-public'", '-MirrorDefault')) {
        $outDir = Join-Path $work ('only-' + [Guid]::NewGuid().ToString('N'))
        $r = Invoke-BuildScript $buildScript ('-Arch x86_64 -RecipeDir ' + (ConvertTo-PsLiteral $outDir) + ' ' + $flag)
        Confirm-Condition ($r.Code -ne 0) ('expected failure for ' + $flag)
        Confirm-Condition (-not (Test-Path -LiteralPath $outDir)) ('wrote dir on failure for ' + $flag)
    }
}

Invoke-TestCase 'Invalid mirror inputs are rejected before writing' {
    param($work)
    $cases = @(
        "-ModulePrefix @('*')",
        "-ModulePrefix @('github.com/*')",
        "-ModulePrefix @('GitHub.com/google/uuid')",
        "-ModulePrefix @('127.0.0.1/mod')",
        "-ModulePrefix @('github.com./google/uuid')",
        "-ModulePrefix @('github.com/../etc')",
        "-ModulePrefix @('github.com/google/')",
        "-ModulePrefix @('')",
        "-ModulePrefix @('github.com/google/uuid') -MirrorName 'BadName'",
        "-ModulePrefix @('github.com/google/uuid') -ProbePath '/golang.org/x/text/@v/list'",
        "-ModulePrefix @('github.com/google/uuid') -ProbePath ''"
    )
    foreach ($expr in $cases) {
        $outDir = Join-Path $work ('bad-' + [Guid]::NewGuid().ToString('N'))
        $r = Invoke-BuildScript $buildScript ('-Arch x86_64 -RecipeDir ' + (ConvertTo-PsLiteral $outDir) + ' ' + $expr)
        Confirm-Condition ($r.Code -ne 0) ('expected rejection for ' + $expr)
        Confirm-Condition (-not (Test-Path -LiteralPath $outDir)) ('wrote dir on failure for ' + $expr)
    }
}

Write-Output ('Summary: ' + $script:Passed + ' passed, ' + $script:Failed + ' failed')
if ($script:Failed -gt 0) { exit 1 }
