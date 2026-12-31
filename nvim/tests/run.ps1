$ErrorActionPreference = "Stop"

$TestsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ($env:NVIM_BIN -and $env:NVIM_BIN -ne "") {
  $NvimBin = $env:NVIM_BIN
} else {
  $cmd = Get-Command nvim -ErrorAction SilentlyContinue
  if (-not $cmd) {
    Write-Error "Neovim binary not found (set NVIM_BIN or add nvim to PATH)."
    exit 1
  }
  $NvimBin = $cmd.Source
}

$env:NVIM_BIN = $NvimBin
& $NvimBin -l (Join-Path $TestsDir "run.lua") @args
exit $LASTEXITCODE
