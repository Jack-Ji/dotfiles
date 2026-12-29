<#
.SYNOPSIS
    Install or uninstall the Inkstone Neovim configuration on Windows (PowerShell 5.1 / 7+).

.DESCRIPTION
    Creates a directory junction pointing Neovim's config directory
    ($env:XDG_CONFIG_HOME\nvim if set, otherwise $env:LOCALAPPDATA\nvim)
    to this repository's nvim/ directory. Directory junctions require no
    Administrator or Developer Mode privileges.

.PARAMETER Kaiju
    Install or update the Kaiju native Go workspace plugin from nvim\kaiju\
    (or remove the managed Kaiju plugin when combined with -Uninstall).

.PARAMETER DryRun
    Show planned actions without modifying the filesystem.

.PARAMETER Uninstall
    Remove the config junction/symlink only if it points to this nvim/ directory.

.PARAMETER Help
    Display this help message.
#>
[CmdletBinding()]
param(
    [switch]$Kaiju,
    [switch]$DryRun,
    [switch]$Uninstall,
    [switch]$Help
)

$ErrorActionPreference = "Stop"

if ($Help) {
    Get-Help $MyInvocation.MyCommand.Path -Detailed
    exit 0
}

$ScriptDir = (Resolve-Path -LiteralPath (Split-Path -Parent $MyInvocation.MyCommand.Path)).Path
if (-not [string]::IsNullOrWhiteSpace($env:XDG_CONFIG_HOME)) {
    $ConfigRoot = $env:XDG_CONFIG_HOME
} else {
    $ConfigRoot = $env:LOCALAPPDATA
}
$Target = Join-Path $ConfigRoot "nvim"

function Normalize-WinPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return "" }
    return ([System.IO.Path]::GetFullPath($Path)).TrimEnd('\', '/').ToLowerInvariant()
}

function Get-LinkTargetPath {
    param([System.IO.FileSystemInfo]$Item)
    $t = $Item.Target
    if ($null -eq $t) { return $null }
    if ($t -is [array]) { $t = $t[0] }
    if ([string]::IsNullOrWhiteSpace($t)) { return $null }
    if (-not [System.IO.Path]::IsPathRooted($t)) {
        $t = Join-Path (Split-Path -Parent $Item.FullName) $t
    }
    return $t
}

function Show-LspStatus {
    Write-Host ""
    Write-Host "Detected LSP servers in PATH:"
    $servers = @(
        @{ Bin = "gopls";                      Langs = "go/gomod/gowork" },
        @{ Bin = "templ";                      Langs = "templ" },
        @{ Bin = "rust-analyzer";              Langs = "rust" },
        @{ Bin = "clangd";                     Langs = "c/cpp" },
        @{ Bin = "phpactor";                   Langs = "php" },
        @{ Bin = "zls";                        Langs = "zig/zon" },
        @{ Bin = "ols";                        Langs = "odin" },
        @{ Bin = "dart";                       Langs = "dart" },
        @{ Bin = "goose";                      Langs = "goose" },
        @{ Bin = "lua-language-server";        Langs = "lua" },
        @{ Bin = "pyright-langserver";         Langs = "python" },
        @{ Bin = "typescript-language-server"; Langs = "js/ts" },
        @{ Bin = "agy";                        Langs = "acp ai & InkstoneDev" }
    )
    foreach ($s in $servers) {
        $cmd = Get-Command $s.Bin -ErrorAction SilentlyContinue
        if ($cmd) {
            Write-Host ("  [OK     ] {0,-28} ({1})" -f $s.Bin, $s.Langs)
        } else {
            Write-Host ("  [missing] {0,-28} ({1})" -f $s.Bin, $s.Langs)
        }
    }
}

function Get-KaijuPluginsDir {
    if (-not [string]::IsNullOrWhiteSpace($env:KAIJU_PLUGINS_DIR)) {
        return $env:KAIJU_PLUGINS_DIR
    }
    if (-not [string]::IsNullOrWhiteSpace($env:APPDATA)) {
        return [System.IO.Path]::GetFullPath((Join-Path $env:APPDATA '..\Local\KaijuEngine\Editor\plugins'))
    }
    return Join-Path $env:LOCALAPPDATA 'KaijuEngine\Editor\plugins'
}

function Write-Utf8NoBom {
    param([string]$Path, [string]$Content)
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
}

function Test-FileBytesEqual {
    param([string]$PathA, [string]$PathB)
    if (-not (Test-Path -LiteralPath $PathA -PathType Leaf) -or -not (Test-Path -LiteralPath $PathB -PathType Leaf)) {
        return $false
    }
    $bytesA = [System.IO.File]::ReadAllBytes($PathA)
    $bytesB = [System.IO.File]::ReadAllBytes($PathB)
    if ($bytesA.Length -ne $bytesB.Length) { return $false }
    for ($i = 0; $i -lt $bytesA.Length; $i++) {
        if ($bytesA[$i] -ne $bytesB[$i]) { return $false }
    }
    return $true
}

function Test-ContentBytesEqual {
    param([string]$Path, [string]$Content)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $false
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $bytesA = [System.IO.File]::ReadAllBytes($Path)
    $bytesB = $utf8NoBom.GetBytes($Content)
    if ($bytesA.Length -ne $bytesB.Length) { return $false }
    for ($i = 0; $i -lt $bytesA.Length; $i++) {
        if ($bytesA[$i] -ne $bytesB[$i]) { return $false }
    }
    return $true
}

function Uninstall-KaijuPlugin {
    $kaijuTarget = Join-Path (Get-KaijuPluginsDir) 'inkstone'
    if (-not (Test-Path -LiteralPath $kaijuTarget)) {
        Write-Host "Nothing to uninstall: Kaiju plugin not found at $kaijuTarget."
        return $true
    }
    $item = Get-Item -LiteralPath $kaijuTarget -Force
    $isReparse = ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
    $marker = Join-Path $kaijuTarget '.inkstone-managed'
    if ($isReparse -or -not (Test-Path -LiteralPath $marker -PathType Leaf)) {
        Write-Error "Skipping: $kaijuTarget is not managed by Inkstone install.ps1"
        return $false
    }
    if ($DryRun) {
        Write-Host "[dry-run] Remove Kaiju plugin: $kaijuTarget"
    } else {
        Remove-Item -LiteralPath $kaijuTarget -Recurse -Force
        Write-Host "Removed Kaiju plugin: $kaijuTarget"
    }
    return $true
}

function Install-KaijuPlugin {
    $kaijuSrc = Join-Path $ScriptDir 'kaiju'
    $srcMod = Join-Path $kaijuSrc 'go.mod'
    $srcJson = Join-Path $kaijuSrc 'plugin.json'
    if (-not (Test-Path -LiteralPath $srcMod -PathType Leaf) -or -not (Test-Path -LiteralPath $srcJson -PathType Leaf)) {
        throw "Kaiju plugin source not found at $kaijuSrc"
    }

    $kaijuPluginsDir = Get-KaijuPluginsDir
    $kaijuTarget = Join-Path $kaijuPluginsDir 'inkstone'

    # Remove conflicting legacy Git plugin entries so Kaiju does not register duplicates.
    if (Test-Path -LiteralPath $kaijuPluginsDir -PathType Container) {
        foreach ($entry in (Get-ChildItem -LiteralPath $kaijuPluginsDir -Directory -Filter 'git_*' -ErrorAction SilentlyContinue)) {
            $cfgPath = Join-Path $entry.FullName 'plugin.json'
            if (Test-Path -LiteralPath $cfgPath -PathType Leaf) {
                try {
                    $cfg = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($cfg.GitModule -and ($cfg.GitModule -imatch '^github\.com/jack-ji/(kaiju-inkstone|dotfiles/nvim/kaiju)(@.*)?$')) {
                        Write-Host "Removing conflicting Git plugin: $($entry.FullName)"
                        if ($DryRun) {
                            Write-Host "[dry-run] Remove-Item -Recurse -Force `"$($entry.FullName)`""
                        } else {
                            Remove-Item -LiteralPath $entry.FullName -Recurse -Force
                        }
                    }
                } catch {
                    # Ignore unreadable unrelated plugin manifests.
                }
            }
        }
    }

    if (-not (Test-Path -LiteralPath $kaijuPluginsDir)) {
        if ($DryRun) {
            Write-Host "[dry-run] mkdir $kaijuPluginsDir"
        } else {
            New-Item -ItemType Directory -Path $kaijuPluginsDir -Force | Out-Null
        }
    }

    $isNew = $false
    if (Test-Path -LiteralPath $kaijuTarget) {
        $item = Get-Item -LiteralPath $kaijuTarget -Force
        $isReparse = ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
        $markerPath = Join-Path $kaijuTarget '.inkstone-managed'
        if ($isReparse -or -not (Test-Path -LiteralPath $markerPath -PathType Leaf)) {
            $timestamp = Get-Date -Format "yyyyMMddHHmmss"
            $kbackup = "${kaijuTarget}.bak.${timestamp}"
            Write-Host "Backing up existing Kaiju plugin $kaijuTarget -> $kbackup"
            if ($DryRun) {
                Write-Host "[dry-run] Rename $kaijuTarget -> $kbackup"
            } else {
                Move-Item -LiteralPath $kaijuTarget -Destination $kbackup
            }
            $isNew = $true
        }
    } else {
        $isNew = $true
    }

    if (-not (Test-Path -LiteralPath $kaijuTarget)) {
        if ($DryRun) {
            Write-Host "[dry-run] mkdir $kaijuTarget"
        } else {
            New-Item -ItemType Directory -Path $kaijuTarget -Force | Out-Null
        }
    }

    $changed = $false
    $srcGoFiles = @{}
    foreach ($f in (Get-ChildItem -LiteralPath $kaijuSrc -File -Filter '*.go' -ErrorAction SilentlyContinue)) {
        if ($f.Name -like '*_test.go') { continue }
        $srcGoFiles[$f.Name] = $true
        $dst = Join-Path $kaijuTarget $f.Name
        if (-not (Test-FileBytesEqual $f.FullName $dst)) {
            if ($DryRun) {
                Write-Host "[dry-run] copy $($f.FullName) -> $dst"
            } else {
                Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
            }
            $changed = $true
        }
    }

    foreach ($name in @('go.mod', 'go.sum')) {
        $src = Join-Path $kaijuSrc $name
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { continue }
        $dst = Join-Path $kaijuTarget $name
        if (-not (Test-FileBytesEqual $src $dst)) {
            if ($DryRun) {
                Write-Host "[dry-run] copy $src -> $dst"
            } else {
                Copy-Item -LiteralPath $src -Destination $dst -Force
            }
            $changed = $true
        }
    }

    # Remove stale or test *.go files from the target directory.
    if (Test-Path -LiteralPath $kaijuTarget -PathType Container) {
        foreach ($f in (Get-ChildItem -LiteralPath $kaijuTarget -File -Filter '*.go' -ErrorAction SilentlyContinue)) {
            if (($f.Name -like '*_test.go') -or (-not $srcGoFiles.ContainsKey($f.Name))) {
                if ($DryRun) {
                    Write-Host "[dry-run] remove stale $f"
                } else {
                    Remove-Item -LiteralPath $f.FullName -Force
                }
                $changed = $true
            }
        }
    }

    $meta = Get-Content -LiteralPath $srcJson -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($null -eq $meta.PSObject.Properties['Enabled']) {
        $meta | Add-Member -MemberType NoteProperty -Name 'Enabled' -Value $true
    } else {
        $meta.Enabled = $true
    }
    $renderedJson = (($meta | ConvertTo-Json -Depth 4) -replace "`r`n", "`n") + "`n"
    $dstJson = Join-Path $kaijuTarget 'plugin.json'
    if (-not (Test-ContentBytesEqual $dstJson $renderedJson)) {
        if ($DryRun) {
            Write-Host "[dry-run] write $dstJson (Enabled: true)"
        } else {
            Write-Utf8NoBom $dstJson $renderedJson
        }
        $changed = $true
    }

    $markerPath = Join-Path $kaijuTarget '.inkstone-managed'
    $markerContent = "$kaijuSrc`n"
    if (-not (Test-ContentBytesEqual $markerPath $markerContent)) {
        if ($DryRun) {
            Write-Host "[dry-run] write $markerPath"
        } else {
            Write-Utf8NoBom $markerPath $markerContent
        }
    }

    if ($isNew) {
        Write-Host "Installed Kaiju plugin: $kaijuTarget"
    } elseif ($changed) {
        Write-Host "Updated Kaiju plugin: $kaijuTarget"
    } else {
        Write-Host "Kaiju plugin already up to date: $kaijuTarget"
    }
    if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
        Write-Warning "go not found in PATH (Go 1.27+ is required to compile the Kaiju plugin)."
    }
    Write-Host "Restart Kaiju Editor to accept the 'Recompile now' prompt (or Settings -> Plugins -> Recompile editor)."
}

$ExpectedNorm = Normalize-WinPath $ScriptDir

if ($Uninstall) {
    $exitCode = 0
    if (-not (Test-Path -LiteralPath $Target)) {
        Write-Host "Nothing to uninstall: $Target does not exist."
    } else {
        $item = Get-Item -LiteralPath $Target -Force
        $isReparse = ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
        if (-not $isReparse) {
            Write-Error "Skipping: $Target is not a junction or symlink."
            $exitCode = 1
        } else {
            $linkTarget = Get-LinkTargetPath $item
            if ((Normalize-WinPath $linkTarget) -ne $ExpectedNorm) {
                Write-Error "Skipping: $Target points to '$linkTarget' (expected '$ScriptDir')."
                $exitCode = 1
            } elseif ($DryRun) {
                Write-Host "[dry-run] Remove junction/symlink: $Target"
            } else {
                # Delete ONLY the junction/symlink itself; never recurse into source files.
                [System.IO.Directory]::Delete($Target, $false)
                Write-Host "Removed link: $Target"
            }
        }
    }
    if ($Kaiju) {
        if (-not (Uninstall-KaijuPlugin)) {
            $exitCode = 1
        }
    }
    exit $exitCode
}

if (-not (Test-Path -LiteralPath $ConfigRoot)) {
    if ($DryRun) {
        Write-Host "[dry-run] mkdir $ConfigRoot"
    } else {
        New-Item -ItemType Directory -Path $ConfigRoot -Force | Out-Null
    }
}

$AlreadyLinked = $false
if (Test-Path -LiteralPath $Target) {
    $item = Get-Item -LiteralPath $Target -Force
    $isReparse = ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
    if ($isReparse) {
        $linkTarget = Get-LinkTargetPath $item
        if ((Normalize-WinPath $linkTarget) -eq $ExpectedNorm) {
            Write-Host "Already linked: $Target -> $ScriptDir"
            $AlreadyLinked = $true
        }
    }
    if (-not $AlreadyLinked) {
        $timestamp = Get-Date -Format "yyyyMMddHHmmss"
        $backup = "${Target}.bak.${timestamp}"
        Write-Host "Backing up existing $Target -> $backup"
        if ($DryRun) {
            Write-Host "[dry-run] Rename $Target -> $backup"
        } else {
            Move-Item -LiteralPath $Target -Destination $backup
        }
    }
}

if (-not $AlreadyLinked) {
    if ($DryRun) {
        Write-Host "[dry-run] New-Item -ItemType Junction -Path `"$Target`" -Target `"$ScriptDir`""
    } else {
        New-Item -ItemType Junction -Path $Target -Target $ScriptDir | Out-Null
    }
    Write-Host "Linked: $Target -> $ScriptDir"
}

if ($Kaiju) {
    Write-Host ""
    Install-KaijuPlugin
}

if (-not $AlreadyLinked) {
    $nvimCmd = Get-Command nvim -ErrorAction SilentlyContinue
    if ($nvimCmd) {
        $ver = (& nvim --version | Select-Object -First 1)
        Write-Host "Neovim: $ver"
    } else {
        Write-Warning "nvim not found in PATH."
    }
}

Show-LspStatus
