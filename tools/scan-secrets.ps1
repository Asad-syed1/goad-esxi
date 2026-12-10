<#
.SYNOPSIS
  Pre-publish scan for secrets and sensitive identifiers in a file or folder.
  Prints file:line and the rule name with the matched value MASKED, so the output itself is safe to share.

.PARAMETER Path
  File or directory to scan (e.g. an extracted archive or this repo).
.PARAMETER ExtraTerms
  Your own sensitive strings to flag: company names, internal domains, usernames, hostnames.
  Example: -ExtraTerms 'mycorp','corp.internal','jdoe'

.NOTES
  GOAD itself contains MANY intentional lab passwords (that's the point of the lab).
  Hits inside lab Ansible data are expected; what matters is anything that belongs to YOU:
  hypervisor/ESXi/vCenter creds, cloud keys, real IPs/hostnames, personal or company names.
#>
param(
  [Parameter(Mandatory = $true)][string]$Path,
  [string[]]$ExtraTerms = @()
)

$rules = [ordered]@{
  'Private key block'     = '-----BEGIN [A-Z ]*PRIVATE KEY-----'
  'AWS access key'        = 'AKIA[0-9A-Z]{16}'
  'GitHub token'          = 'gh[pousr]_[A-Za-z0-9]{36,}'
  'Slack token'           = 'xox[abprs]-[A-Za-z0-9-]{10,}'
  'Azure/Generic secret'  = '(?i)(client_secret|secret_key|api[_-]?key|access[_-]?token|auth[_-]?token)\s*[:=]\s*\S+'
  'Password assignment'   = '(?i)(password|passwd|pwd|pass)\s*[:=]\s*["'']?[^\s"'',;]{3,}'
  'Hypervisor endpoint'   = '(?i)(esxi|vcenter|vsphere|proxmox|pve)[_a-z]*\s*[:=]\s*\S+'
  'Ansible Vault blob'    = '\$ANSIBLE_VAULT;'
  'Public IPv4'           = '\b(?!10\.|127\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.|192\.168\.|0\.|255\.)(\d{1,3}\.){3}\d{1,3}\b'
  'Email address'         = '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
  'Windows user path'     = '(?i)C:\\Users\\[^\\\s"'']+'
}
foreach ($t in $ExtraTerms) { if ($t) { $rules["Custom term: $t"] = [regex]::Escape($t) } }

$binaryExt = '.zip','.7z','.iso','.vmdk','.vdi','.ova','.box','.exe','.dll','.msi','.png','.jpg','.jpeg','.gif','.pdf','.docx','.xlsx','.burp','.qcow2','.pyc'
$files = if (Test-Path $Path -PathType Leaf) { Get-Item $Path } else {
  Get-ChildItem -Path $Path -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $binaryExt -notcontains $_.Extension.ToLower() -and $_.Length -lt 20MB }
}

function Hide-Value([string]$s) {
  if ($s.Length -le 6) { return ('*' * $s.Length) }
  return $s.Substring(0, 3) + ('*' * [Math]::Min(12, $s.Length - 3))
}

$hits = 0
foreach ($f in $files) {
  $n = 0
  foreach ($line in [System.IO.File]::ReadLines($f.FullName)) {
    $n++
    foreach ($rule in $rules.GetEnumerator()) {
      foreach ($m in [regex]::Matches($line, $rule.Value)) {
        $hits++
        Write-Output ("{0}:{1}  [{2}]  {3}" -f $f.FullName, $n, $rule.Key, (Hide-Value $m.Value))
      }
    }
  }
}
Write-Output ""
Write-Output "Scanned $(@($files).Count) file(s); $hits potential finding(s). Review each one manually."
if ($hits -gt 0) { exit 1 } else { exit 0 }
