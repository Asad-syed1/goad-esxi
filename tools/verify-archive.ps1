<#
.SYNOPSIS
  Verify an archive against a sha256sum-format checksum file.
.EXAMPLE
  .\tools\verify-archive.ps1 -Archive .\goad-esxi-guide.zip -Sums .\checksums\SHA256SUMS.txt
#>
param(
  [Parameter(Mandatory = $true)][string]$Archive,
  [Parameter(Mandatory = $true)][string]$Sums
)

if (-not (Test-Path $Archive)) { Write-Error "Archive not found: $Archive"; exit 2 }
if (-not (Test-Path $Sums))    { Write-Error "Checksum file not found: $Sums"; exit 2 }

$name = Split-Path $Archive -Leaf
$expected = $null
foreach ($line in Get-Content $Sums) {
  $l = $line.Trim()
  if ($l -eq '' -or $l.StartsWith('#')) { continue }
  $parts = $l -split '\s+\*?', 2
  if ($parts.Count -eq 2 -and $parts[1].Trim() -eq $name) { $expected = $parts[0].ToLower() }
}
if (-not $expected) { Write-Error "No checksum entry for '$name' in $Sums"; exit 2 }

$actual = (Get-FileHash -Path $Archive -Algorithm SHA256).Hash.ToLower()
Write-Host "Expected: $expected"
Write-Host "Actual:   $actual"
if ($actual -eq $expected) { Write-Host "OK" -ForegroundColor Green; exit 0 }
Write-Host "MISMATCH - do not use this archive" -ForegroundColor Red
exit 1
