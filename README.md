# GOAD on VMware ESXi: Patched Fork, Guide and Error Runbook (2026)

A patched build of **GOAD (Game of Active Directory)** that deploys the `GOAD` lab on a standalone **VMware ESXi 7.0 U3** host with Vagrant and Ansible. It fixes the LAPS-schema, SQL Server and adapter problems hit in real deployments. A step-by-step guide and an error runbook are included.

> ⚠️ **GOAD is a deliberately vulnerable Active Directory lab.** Deploy it only on an isolated lab network, never alongside production systems. See the [Disclaimer](#disclaimer).

---

## What's in this repository

| Path | Purpose |
|------|---------|
| *(repo root)* | GOAD source, based on [`viris/GOAD`](https://github.com/viris/GOAD) @ `20f1356` (2024-05-08), with the patches below |
| `docs/DEPLOYMENT_GUIDE.md` | **Start here:** the 17-step ESXi deployment |
| `docs/ERROR_RUNBOOK.md` | Provisioning failures by stage: symptom, cause, fix, how to verify |
| `docs/ARCHIVE_AND_RELEASES.md` | How release downloads are published and verified |
| `docs/UPSTREAM_README.md` | The original GOAD README |
| `docs/pdf/` | PDF editions of the guide and runbook *(add after sanitising)* |
| `tools/verify-archive.ps1` / `.sh` | Verify a download against `checksums/SHA256SUMS.txt` |
| `tools/scan-secrets.ps1` | Pre-publish scan for credentials and identifying details |

---

## Quickstart

```bash
cd ~/Desktop
git clone https://github.com/<YOUR-GITHUB-USER>/<REPO-NAME>.git GOAD
cd GOAD
# put your ESXi host/user/password in the .env file (never commit it, see Step 7)
nano ad/GOAD/providers/vmware_esxi/.env
./goad.sh -t check   -l GOAD -p vmware_esxi -m local        # pre-flight
cd ad/GOAD/providers/vmware_esxi && vagrant up && cd -      # create VMs
# ...rebuild adapters, align IPs, install SQL Express on SRV02/SRV03 (guide Steps 11-13)...
./goad.sh -t check   -l GOAD -p vmware_esxi -m local -a     # Ansible-only check
./goad.sh -t install -l GOAD -p vmware_esxi -m local -a     # provision
```

Full walkthrough: [docs/DEPLOYMENT_GUIDE.md](docs/DEPLOYMENT_GUIDE.md). If a task fails, **don't restart the whole install**: use [docs/ERROR_RUNBOOK.md](docs/ERROR_RUNBOOK.md) and re-run only the failed playbook.

---

## Changes from upstream

Only the **`GOAD` lab on the `vmware_esxi` provider** was customised. GOAD-Light, NHA and SCCM are unchanged. Run `git diff 20f1356` to see every change.

| # | File | Change | Why |
|---|------|--------|-----|
| 1 | `ansible/roles/laps/dc/tasks/install.yml` | The `win_ad_object` Computer-class task is replaced by one idempotent `win_shell` task. It runs on the DC being provisioned (no `delegate_to`), as `SYSTEM`, with retry delay 120 s → 30 s | Each forest has its own schema; delegating to dc01 failed on dc03 with "The parameter is incorrect" |
| 2 | `ansible/roles/laps/dc/library/win_ad_object.ps1` | `mayContain` add uses `.ToString()` and no longer passes `@common_params` | Same LAPS schema failure |
| 3 | `ansible/roles/mssql/defaults/main.yml` | `download_url_2019` changed from the retired `SQL2019-SSEI-Expr.exe` (404) to the full `SQLEXPR_x64_ENU.exe` | Upstream link is dead |
| 4 | `ansible/roles/mssql/tasks/main.yml` | Installer saved as `sqlexpr_installer.exe`. "Install the database" now extracts the media, then runs `setup.exe` with the role's `sql_conf.ini` (`/MEDIAPATH` removed) | The bootstrapper rejected the config file or hung. ⚠️ Not proven on a fresh reprovision |
| 5 | `ansible/servers.yml` | **Removed** the plays for SQL Server Management Studio, SQL Server Reporting and WebDAV | SSMS install failed over WinRM. **The lab therefore has no SSMS, SSRS or WebDAV compared with upstream** |
| 6 | `ansible/roles/common/tasks/main.yml` | PowerShellGet upgrade hardened (TLS 1.2, NuGet ≥ 2.8.5.201, trusted PSGallery, cleanup of a partial 2.2.6 install). RDP firewall rule now uses the built-in "Remote Desktop - User Mode (TCP-In)" via the `Firewall` DSC resource, with retries | Module install and DSC failures |
| 7 | `ansible/roles/{domain_controller,child_domain}/tasks/main.yml`, `ansible/roles/settings/disable_nat_adapter/tasks/main.yml` | Turns off DNS registration on the NAT adapter, using the hard-coded name `"Ethernet0 2"` regardless of `two_adapters`. `disable_nat_adapter` **no longer disables** the NAT adapter; it only stops its DNS registration | ESXi adapter naming after rebuilding the adapters |
| 8 | `scripts/provisionning.sh` | `MAX_RETRY` 3 → 1000. The wait after creating the child domain is 5 min → 1 min | Long, flaky runs |
| 9 | `ad/GOAD/providers/vmware_esxi/Vagrantfile` | Rewritten: per-VM CPU/RAM (DC01 6 vCPU, others 2, all 10 GB), reference IPs `172.18.10.x`, ESXi VM names `<name>.tl-m`, SRV02 box 2021.05.15. The ELK option and the ESXi network/datastore settings are dropped. Credentials come from `.env` | Reference ESXi deployment |
| 10 | `ad/GOAD/providers/vmware_esxi/inventory` | Reference IPs `172.18.10.x`, `nat_adapter="Ethernet0 2"`, WinRM `basic` on 5985, ELK removed | Matches the Vagrantfile |

> The `172.18.10.x` addresses are the reference lab's. **Change them to your own network** in both the Vagrantfile and the inventory (guide Step 12).

### Reference lab

| VM | Domain / role | Box | vCPU | RAM |
|----|---------------|-----|------|-----|
| GOAD-DC01 | DC, sevenkingdoms.local | StefanScherer/windows_2019 2021.05.15 | 6 | 10 GB |
| GOAD-DC02 | DC, north.sevenkingdoms.local | StefanScherer/windows_2019 2021.05.15 | 2 | 10 GB |
| GOAD-DC03 | DC, essos.local | StefanScherer/windows_2016 2017.12.14 | 2 | 10 GB |
| GOAD-SRV02 | Member (north) + SQL Server Express | StefanScherer/windows_2019 2021.05.15 | 2 | 10 GB |
| GOAD-SRV03 | Member (essos) + SQL Server Express | StefanScherer/windows_2016 2019.02.14 | 2 | 10 GB |

Tested with ESXi 7.0 U3, Ubuntu Desktop 26.04.1 as the management VM, Vagrant 2.4.9, Python 3.14.4, ansible-core 2.21.6 and OVF Tool 9.1.1. The Ansible stage took about 36 minutes.

---

## Credits and licence

- **GOAD** is created by [Orange Cyberdefense](https://github.com/Orange-Cyberdefense/GOAD). This repository is based on the [`viris/GOAD`](https://github.com/viris/GOAD) fork. All credit for the lab design goes to the original authors.
- GOAD is licensed under the **GNU GPL v3** (see [`LICENSE`](LICENSE)). These modifications are distributed under the same licence.

## Support

`[TBD - contact method you want public: GitHub Issues recommended]`

## Disclaimer

GOAD is intentionally insecure and is for **education and authorised security research only**.

- Deploy it only on isolated networks you own or are authorised to use.
- Lab credentials (such as the default `vagrant`/`vagrant` WinRM account and the passwords in `ad/*/data/config.json`) are public lab-only values. **Never reuse them for real systems, including your ESXi host.**
- Use the techniques you practise here only on systems you're explicitly authorised to test.
- No warranty is provided.
