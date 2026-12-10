# GOAD Error Runbook: VMware ESXi

> **This repo already includes the fixes from Stages 4 and 5** (LAPS task, SQL download URL, installer rename, extract-then-setup install) and removes the SSMS, SQL Reporting and WebDAV plays from `servers.yml`. The entries below explain each error and are for anyone patching an upstream checkout, or hitting the same errors again.

Built from real failures hit while provisioning the LAPS, SQL Server and SSMS roles on dc01–dc03, srv02 and srv03, plus the common checks from the installation guide. Each entry gives the **symptom**, **cause**, **fix** and **how to verify**.

Paths assume the project root is `~/Desktop/GOAD` (shown as `/home/ubuntu/Desktop/GOAD` in commands). IPs are reference-lab values.

**Lab layout:** dc01 = sevenkingdoms.local, dc03 = essos.local (separate forests, so separate schemas), srv02 and srv03 = SQL Server members.

---

## Safe log collection (read first)

1. Capture verbose output for the failing playbook only:
   ```bash
   ansible-playbook $INV servers.yml --limit srv02 -vvv 2>&1 | tee ansible-debug.log
   VAGRANT_LOG=info vagrant up 2>&1 | tee vagrant-debug.log
   ```
2. **Redact before sharing.** Logs and the Vagrantfile can contain the ESXi host, the root password and internal hostnames. Run `tools/scan-secrets.ps1 -Path <log>` and replace each hit with `<REDACTED>`.
3. Share only the failing task plus about 50 lines of context.
4. Never commit logs (`*.log` is in `.gitignore`).

---

## Stage 0: Shell setup

The inventory is split across **two files**, so every ad-hoc command and playbook needs both. Set this in **every new terminal**:

```bash
cd /home/ubuntu/Desktop/GOAD/ansible
INV="-i ../ad/GOAD/data/inventory -i ../ad/GOAD/providers/vmware_esxi/inventory"
echo "$INV"   # must print the two GOAD paths
ansible srv02,srv03 $INV -m win_ping
```

### 0.1 "provided hosts list is empty"
- **Cause:** a stale `INV` from an old session pointed at `ad/sevenkingdoms.local/inventory`, so no hosts matched.
- **Fix:** re-set `INV` as above and `echo` it.
- **Verify:** `win_ping` returns `pong` from each host.

---

## Stage 1: Pre-flight check (`goad.sh -t check`)

### 1.1 Missing tool or unsupported version
- **Fix:** repeat Deployment Guide Steps 2–5. Make sure `ovftool` is on your `PATH` (re-run the `export PATH=...` line in every new terminal), and that supported Ansible and Python versions are installed.
- **Verify:** the check ends with `Check is ok, you can start the installation`.

### 1.2 Warning: collection "does not have a MANIFEST.json file"
- **Cause:** a cosmetic warning about the bundled `_protomatter` collection.
- **Fix:** none needed if the check still ends with "Check is ok".

---

## Stage 2: VM creation (`vagrant up`)

### 2.1 `vagrant up` can't reach ESXi
- **Check:** SSH is enabled on ESXi (Guide Step 1), the hostname, user and password in the Vagrantfile are correct (Step 7), and the management VM and ESXi are on the same subnet.
- **Verify:** `vagrant up` starts creating `GOAD-DC01` and the VMs appear in ESXi.

---

## Stage 3: Network / reachability

### 3.1 Ansible reports hosts as unreachable
- **Cause:** the IPs in the inventory and Vagrantfile don't match what the VMs received, or the adapter names are wrong.
- **Fix:** compare `ipconfig` on each VM with `ansible_host` in the inventory and `ip` in the Vagrantfile (Guide Steps 11–12). Confirm `nat_adapter="Ethernet0 2"` and `domain_adapter=Ethernet1`.
- **Verify:** `ansible all $INV -m win_ping` returns `pong` from all five hosts.

---

## Stage 4: LAPS schema on dc03 (`laps/dc`)

File: `ansible/roles/laps/dc/tasks/install.yml`

### 4.1 "The parameter is incorrect"
```
TASK [laps/dc : Add ms-Mcs-AdmPwd to Computer class]
fatal: [dc03 -> dc01(172.18.10.5)]: FAILED! ... The parameter is incorrect
```
- **Cause:** two problems. (1) The tasks were delegated to dc01 (sevenkingdoms schema), but the attributes were created in dc03's own (essos) schema. (2) The `win_ad_object` `mayContain` add isn't idempotent.
- **Diagnose** (on a DC, as schema admin):
  ```powershell
  $schema = (Get-ADRootDSE).schemaNamingContext
  Get-ADObject "CN=Computer,$schema" -Properties mayContain | Select -Expand mayContain | Select-String "Mcs"
  Get-ADObject -SearchBase $schema -Filter 'lDAPDisplayName -like "ms-Mcs-Adm*"' | Select Name, DistinguishedName
  netdom query fsmo
  ```
- **Fix:** back up the file (`cp install.yml install.yml.bak`). Delete both `win_ad_object` Computer-class tasks, remove every `delegate_to: dc01`, and put one `win_shell` task before `Apply DACL to OU Containers`:
  ```yaml
  - name: Add LAPS attributes to Computer class in Schema
    win_shell: |
      Import-Module ActiveDirectory
      try {
          $rootDse = [ADSI]"LDAP://RootDSE"
          $rootDse.Put("schemaUpdateNow", 1)
          $rootDse.SetInfo()
      } catch { Write-Output "schemaUpdateNow skipped: $_" }
      $schemaNC = (Get-ADRootDSE).schemaNamingContext
      $computerClass = "CN=Computer,$schemaNC"
      $computer = Get-ADObject -Identity $computerClass -Properties mayContain
      foreach ($attr in @("ms-Mcs-AdmPwd", "ms-Mcs-AdmPwdExpirationTime")) {
          if ($computer.mayContain -notcontains $attr) {
              Set-ADObject -Identity $computerClass -Add @{mayContain=$attr} -ErrorAction Stop
          }
      }
    register: laps_schema_class
    until: laps_schema_class is not failed
    retries: 3
    delay: 30
    become: yes
    become_method: runas
    become_user: SYSTEM
  ```
- **Verify:**
  ```bash
  cd /home/ubuntu/Desktop/GOAD/ansible/roles/laps/dc/tasks
  grep -n "delegate_to" install.yml     # should print nothing
  grep -n "become_user" install.yml     # should show 3 lines
  ```
  If the same error repeats, the file wasn't actually changed. Check with `grep` before re-running.

### 4.2 "Access is denied" (SetInfo / Set-ADObject)
- **Cause:** the replacement task was missing `become: SYSTEM`. The two attribute-creation tasks above it use it and succeed.
- **Fix:** keep the `become` / `become_method: runas` / `become_user: SYSTEM` lines shown in 4.1.
- **Verify:** the LAPS role gets past the schema task.

> Each forest has its own schema. Schema changes must run on **that forest's** DC and never be delegated across forests.

---

## Stage 5: SQL Server (`mssql` role, srv02/srv03)

### 5.1 Installer download returns 404
```
TASK [mssql : get the installer]
Error downloading '.../7f8a9c43-8c8a-4f7c-9f92-83c18d96b681/SQL2019-SSEI-Expr.exe' ... (404) Not Found
```
- **Cause:** Microsoft retired the old direct link. The URL comes from a variable, not from the task itself.
- **Find it:**
  ```bash
  grep -rIn "SQL2019-SSEI-Expr.exe" /home/ubuntu/Desktop/GOAD 2>/dev/null
  grep -rIn "download_url" /home/ubuntu/Desktop/GOAD/ansible/roles/mssql 2>/dev/null
  ```
- **Fix:** point it at the full SQL Server 2019 Express installer (the final, working choice):
  `https://download.microsoft.com/download/7/c/1/7c14e92e-bdcb-4f89-b7cf-93543e7112d1/SQLEXPR_x64_ENU.exe`

  | Link | What it is | Status |
  |------|-----------|--------|
  | `.../7f8a9c43.../SQL2019-SSEI-Expr.exe` | Old Express bootstrapper | Dead (404) |
  | `go.microsoft.com/fwlink/?linkid=866658` | Reported as the 2019 Express bootstrapper | Not verified |
  | `.../204be3c8-.../SQL2019-SSEI-Eval.exe` | Evaluation bootstrapper | Downloads, but fails, see 5.2 |
  | `.../7c14e92e-.../SQLEXPR_x64_ENU.exe` | Full 2019 Express installer | **Works** |

  To check a redirect before using it: `curl -sIL "<url>" | grep -iE "^(HTTP|location)"`
  If you replace URLs with `sed`, escape any `&` as `\&`, because in a `sed` replacement `&` means "the matched text".
- **Verify:** the `Display mssql variables in use` task shows the new URL.

### 5.2 "Invalid value ... for setting 'ConfigurationFile'"
```
Invalid value 'c:\setup\mssql\sql_conf.ini' for setting 'ConfigurationFile': Index was outside the bounds of the array.
```
- **Cause:** the role was written for the Express bootstrapper, and the Evaluation bootstrapper parses options differently.
- **Fix:** use the full Express installer (5.1), and in `ansible/roles/mssql/tasks/main.yml`:
  ```bash
  cd /home/ubuntu/Desktop/GOAD
  cp ansible/roles/mssql/tasks/main.yml ansible/roles/mssql/tasks/main.yml.bak
  # drop the bootstrapper-only /MEDIAPATH option
  sed -i 's# /MEDIAPATH=c:\\setup\\mssql\\media##' ansible/roles/mssql/tasks/main.yml
  # new filename so the stale bootstrapper already on the VMs isn't reused
  sed -i 's#sql_installer\.exe#sqlexpr_installer.exe#g' ansible/roles/mssql/tasks/main.yml
  ```
  The filename change matters because `get the installer` is skipped when `c:\setup\mssql\sql_installer.exe` already exists.
- **Verify:**
  ```bash
  grep -rIn "SSEI" . 2>/dev/null              # nothing
  grep -rIn "SQLEXPR_x64_ENU" . 2>/dev/null   # new URL
  grep -n "sqlexpr_installer\|MEDIAPATH" ansible/roles/mssql/tasks/main.yml
  ```

### 5.3 'lab' is undefined
```
Error processing keyword 'become_user': 'lab' is undefined
```
- **Cause:** running with `--start-at-task` skips the first play, "Read data files", which loads `config.json` and defines `lab`.
- **Fix:** run the **full** playbook, limited to the hosts you need. Tasks that already completed report `ok` and pass quickly:
  ```bash
  cd /home/ubuntu/Desktop/GOAD/ansible
  ansible-playbook $INV servers.yml --limit srv02,srv03
  ```
- The `skipping vars_files item due to an undefined variable` warning at the start of every run is harmless.

### 5.4 "Install the database" seems to hang
- **First check whether it's working.** A silent `/QUIET` install can take 10–20 minutes:
  ```bash
  ansible srv02,srv03 $INV -m win_shell -a 'Get-Process | Where-Object { $_.Name -match "sqlexpr|setup|sqlservr" } | Select-Object Name,Id,CPU | Format-Table -AutoSize | Out-String'
  ansible srv02,srv03 $INV -m win_shell -a 'Get-ChildItem "C:\Program Files\Microsoft SQL Server\150\Setup Bootstrap\Log" -Recurse -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 5 FullName,LastWriteTime | Format-Table -AutoSize | Out-String -Width 200'
  ```
- **Cause (when idle):** only `sqlexpr_installer` running, with almost no CPU time and no `setup.exe` or `sqlservr` child. The self-extractor is idling in a non-interactive session.
- **Fix:** kill it, then install manually (Guide Step 13):
  ```bash
  ansible srv02,srv03 $INV -m win_shell -a 'Stop-Process -Name sqlexpr_installer -Force -ErrorAction SilentlyContinue'
  ```
- **Role patch (included in this repo, ⚠️ untested end-to-end):** `Install the database` in `ansible/roles/mssql/tasks/main.yml` now runs:
  ```yaml
    win_shell: |
      if (-not (Test-Path 'c:\setup\mssql\media\setup.exe')) {
        Start-Process -FilePath 'c:\setup\mssql\sqlexpr_installer.exe' -ArgumentList '/Q','/x:c:\setup\mssql\media' -Wait -NoNewWindow
      }
      $p = Start-Process -FilePath 'c:\setup\mssql\media\setup.exe' -ArgumentList '/ConfigurationFile=c:\setup\mssql\sql_conf.ini','/IACCEPTSQLSERVERLICENSETERMS','/QUIET','/HIDEPROGRESSBAR' -Wait -PassThru -NoNewWindow
      exit $p.ExitCode
  ```
  GOAD's retry wrapper has a 30-minute per-command timeout, which a slow reboot, download and install can exceed.

### 5.5 Wrong SQL instance (MSSQLSERVER instead of SQLEXPRESS)
- **Context:** the playbook skips `Install the database` when the service `MSSQL$SQLEXPRESS` exists, so a manual install must match the role: instance `SQLEXPRESS`, service `MSSQL$SQLEXPRESS`, registry key `MSSQL15.SQLEXPRESS`.
- **Diagnose:**
  ```bash
  ansible srv02,srv03 $INV -m win_shell -a 'Get-Service -Name MSSQL* | Format-Table -AutoSize | Out-String'
  ansible srv02,srv03 $INV -m win_shell -a "Test-Path 'HKLM:\Software\Microsoft\Microsoft SQL Server\MSSQL15.SQLEXPRESS\MSSQLServer\SuperSocketNetLib\Tcp\IPAll'"
  ```
- **Fix:** uninstall the default instance, then reinstall the named one:
  ```bash
  ansible srv02 $INV -B 1800 -P 15 -m win_shell -a '& "C:\Program Files\Microsoft SQL Server\150\Setup Bootstrap\SQL2019\setup.exe" /Action=Uninstall /FEATURES=SQL /INSTANCENAME=MSSQLSERVER /Q; "exit: $LASTEXITCODE"'
  ```
  If that fails, remove it from **Apps and Features** on the VM. Then, in an elevated PowerShell on the VM:
  ```powershell
  if (-not (Test-Path c:\setup\mssql\media\setup.exe)) {
    c:\setup\mssql\sqlexpr_installer.exe /Q /x:c:\setup\mssql\media | Out-Null
  }
  c:\setup\mssql\media\setup.exe /ConfigurationFile=c:\setup\mssql\sql_conf.ini /IACCEPTSQLSERVERLICENSETERMS /QUIET /HIDEPROGRESSBAR
  ```
- **Verify:** `MSSQL$SQLEXPRESS` is running on both hosts.

### 5.6 Port 1433 never opens
```
TASK [mssql : Wait for port 1433 to become open on the host]
timeout while waiting for 127.0.0.1:1433 to start listening
```
- **Likely cause:** Express ships with TCP/IP disabled, and a manual install doesn't set `TCPENABLED=1` the way the role's config file does.
- **Fix:** enable TCP, pin the port and restart the service. The backtick in ``MSSQL`$SQLEXPRESS`` stops PowerShell from expanding `$SQLEXPRESS`:
  ```bash
  ansible srv02,srv03 $INV -m win_shell -a '$k="HKLM:\Software\Microsoft\Microsoft SQL Server\MSSQL15.SQLEXPRESS\MSSQLServer\SuperSocketNetLib\Tcp"; Set-ItemProperty $k -Name Enabled -Value 1; Set-ItemProperty "$k\IPAll" -Name TcpPort -Value "1433"; Set-ItemProperty "$k\IPAll" -Name TcpDynamicPorts -Value ""; Restart-Service -Name "MSSQL`$SQLEXPRESS" -Force; Start-Sleep 15; Get-NetTCPConnection -State Listen | Where-Object LocalPort -eq 1433 | Select-Object LocalAddress,LocalPort | Out-String'
  ```
- If TCP is enabled but nothing is listening, check the SQL events:
  ```bash
  ansible srv02 $INV -m win_shell -a 'Get-WinEvent -LogName Application -MaxEvents 15 | Where-Object ProviderName -like "MSSQL*" | Select-Object TimeCreated,Message | Format-List | Out-String -Width 200'
  ```
- **Verify:** port 1433 is listening, then re-run the full playbook (5.3). ⚠️ This fix wasn't confirmed in the reference logs.

---

## Stage 6: SSMS (`mssql_ssms` role)

### 6.1 WinRM port 5985 connection refused
```
TASK [mssql_ssms : Install SSMS]
HTTPConnectionPool(host='172.18.10.16', port=5985): ... Connection refused
```
- **Cause:** the host wasn't accepting WinRM at that moment, most likely because it was rebooting.
- **Fix:** wait until **both** hosts answer, then re-run the full playbook:
  ```bash
  for i in $(seq 1 30); do
    [ "$(ansible srv02,srv03 $INV -m win_ping 2>&1 | grep -c pong)" -ge 2 ] && break
    echo "waiting ($i)..."; sleep 20
  done
  ansible-playbook $INV servers.yml --limit srv02,srv03
  ```
- If it still refuses after about 10 minutes, check the VM is powered on with networking, and that WinRM is running (`Get-Service WinRM`, `Start-Service WinRM`).
- **Verify SSMS landed:**
  ```bash
  ansible srv02 $INV -m win_shell -a 'Get-ChildItem "C:\Program Files*\Microsoft SQL Server Management Studio*" -ErrorAction SilentlyContinue | Select-Object FullName | Out-String'
  ```

---

## Rules of thumb

- Run the full playbook with `--limit`, not `--start-at-task`. The first play defines variables that later roles use.
- Set and `echo` `INV` in every terminal before running ad-hoc commands.
- After editing a role file, check the change with `grep` before re-running.
- Back up before editing (`install.yml.bak`, `main.yml.bak`, …).
- A silent `/QUIET` install isn't necessarily hung. Check process CPU and the Setup Bootstrap log timestamps first.
- Keep `become: SYSTEM` on tasks that write to the AD schema.
- When polling hosts, wait for **all** of them to answer, not just the first.

## Known open items

- The extract-then-setup patch (5.4) hasn't been proven on a fresh reprovision.
- Whether the port 1433 fix (5.6) cleared the error wasn't confirmed.
