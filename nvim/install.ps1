<#
.SYNOPSIS
    Install or uninstall the Inkstone Neovim configuration on Windows (PowerShell 5.1 / 7+).

.DESCRIPTION
    Creates a directory junction pointing Neovim's config directory
    ($env:XDG_CONFIG_HOME\nvim if set, otherwise $env:LOCALAPPDATA\nvim)
    to this repository's nvim/ directory. Directory junctions require no
    Administrator or Developer Mode privileges.

.PARAMETER DryRun
    Show planned actions without modifying the filesystem.

.PARAMETER Uninstall
    Remove the config junction/symlink only if it points to this nvim/ directory.

.PARAMETER Help
    Display this help message.
#>
[CmdletBinding()]
param(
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
        @{ Bin = "codex-acp";                  Langs = "acp ai assistant" }
        @{ Bin = "codex";                      Langs = "InkstoneDev" }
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

$ExpectedNorm = Normalize-WinPath $ScriptDir

if ($Uninstall) {
    if (-not (Test-Path -LiteralPath $Target)) {
        Write-Host "Nothing to uninstall: $Target does not exist."
        exit 0
    }
    $item = Get-Item -LiteralPath $Target -Force
    $isReparse = ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
    if (-not $isReparse) {
        Write-Error "Skipping: $Target is not a junction or symlink."
        exit 1
    }
    $linkTarget = Get-LinkTargetPath $item
    if ((Normalize-WinPath $linkTarget) -ne $ExpectedNorm) {
        Write-Error "Skipping: $Target points to '$linkTarget' (expected '$ScriptDir')."
        exit 1
    }
    if ($DryRun) {
        Write-Host "[dry-run] Remove junction/symlink: $Target"
    } else {
        # Delete ONLY the junction/symlink itself; never recurse into source files.
        [System.IO.Directory]::Delete($Target, $false)
        Write-Host "Removed link: $Target"
    }
    exit 0
}

if (-not (Test-Path -LiteralPath $ConfigRoot)) {
    if ($DryRun) {
        Write-Host "[dry-run] mkdir $ConfigRoot"
    } else {
        New-Item -ItemType Directory -Path $ConfigRoot -Force | Out-Null
    }
}

if (Test-Path -LiteralPath $Target) {
    $item = Get-Item -LiteralPath $Target -Force
    $isReparse = ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
    if ($isReparse) {
        $linkTarget = Get-LinkTargetPath $item
        if ((Normalize-WinPath $linkTarget) -eq $ExpectedNorm) {
            Write-Host "Already linked: $Target -> $ScriptDir"
            Show-LspStatus
            exit 0
        }
    }
    $timestamp = Get-Date -Format "yyyyMMddHHmmss"
    $backup = "${Target}.bak.${timestamp}"
    Write-Host "Backing up existing $Target -> $backup"
    if ($DryRun) {
        Write-Host "[dry-run] Rename $Target -> $backup"
    } else {
        Move-Item -LiteralPath $Target -Destination $backup
    }
}

if ($DryRun) {
    Write-Host "[dry-run] New-Item -ItemType Junction -Path `"$Target`" -Target `"$ScriptDir`""
} else {
    New-Item -ItemType Junction -Path $Target -Target $ScriptDir | Out-Null
}
Write-Host "Linked: $Target -> $ScriptDir"

$nvimCmd = Get-Command nvim -ErrorAction SilentlyContinue
if ($nvimCmd) {
    $ver = (& nvim --version | Select-Object -First 1)
    Write-Host "Neovim: $ver"
} else {
    Write-Warning "nvim not found in PATH."
}

Show-LspStatus
