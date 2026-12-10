# Publishing and Verifying Downloads

The GOAD source lives in this git repository, so clone it rather than downloading an archive. GitHub Releases are only for optional extras, such as the screenshot bundle, plus a GitHub-generated source zip for each tag.

## GitHub size limits

| Limit | Value |
|-------|-------|
| Single file in a regular git push | **100 MB hard limit** (warning from 50 MB) |
| Single file attached to a Release | 2 GiB |

Every file in this repo is under 6 MB, and the PDFs are 4.5 MB and 0.3 MB, so **Git LFS isn't needed**.

| Item | Size | Where |
|------|------|-------|
| GOAD source (this repo) | ~96 MB unpacked, ~700 files | git |
| `docs/pdf/GOAD-Installation-Guide-2026.pdf` | 4.5 MB | git |
| `docs/pdf/GOAD-Provisioning-Troubleshooting-Runbook.pdf` | 0.3 MB | git |
| `goad-esxi-guide.zip` (guide `.md` + screenshots, optional) | 7.9 MB | Release asset |

> Don't upload the original working-folder zip of the codebase. It contained a hard-coded ESXi password, `.vagrant/` machine state and editor backups. This repo was built from it with those removed.

## Creating checksums for release assets

```powershell
# from the repo root, with release assets in .\release\ (git-ignored)
Get-ChildItem .\release\* -File | ForEach-Object {
  "{0}  {1}" -f (Get-FileHash $_ -Algorithm SHA256).Hash.ToLower(), $_.Name
} | Out-File -Encoding ascii .\checksums\SHA256SUMS.txt
```

The file uses the standard `sha256sum` format. Use filenames without spaces.

## Publishing a release

```powershell
git tag v1.0.0
git push origin v1.0.0
gh release create v1.0.0 .\release\goad-esxi-guide.zip .\checksums\SHA256SUMS.txt --title "v1.0.0" --notes "GOAD ESXi patched build"
```

## Verifying a download

```powershell
.\tools\verify-archive.ps1 -Archive .\goad-esxi-guide.zip -Sums .\SHA256SUMS.txt
```
```bash
./tools/verify-archive.sh goad-esxi-guide.zip SHA256SUMS.txt   # or: sha256sum -c SHA256SUMS.txt
```

## Before every push or release

- [ ] `git diff --cached` shows no real ESXi hostname or password (`ad/*/providers/vmware_esxi/Vagrantfile` and `.env`).
- [ ] Run `tools/scan-secrets.ps1 -Path <file-or-folder>` on any new files. GOAD's own lab passwords in `ad/*/data/config.json` are expected hits.
- [ ] Screenshots: redact or crop anything that identifies your real environment, not the lab (ESXi hostname, datastore name, non-GOAD VMs, hardware serial, browser tabs, desktop icons).
- [ ] The contact line in the guide is the contact you want public, or replace it with "open a GitHub Issue".
- [ ] Recompute `SHA256SUMS.txt` from the **final** release files.
