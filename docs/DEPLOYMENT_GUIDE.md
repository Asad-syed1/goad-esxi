# GOAD Deployment Guide: VMware ESXi (2026)

The steps and commands come from the reference deployment. IPs in the `172.18.10.x` range are **reference-lab values**: your network will differ, so use your own addresses consistently. Values in `<ANGLE-BRACKETS>` are placeholders.

Unless a step says otherwise, run commands in a terminal on the **Ubuntu management VM**.

---

## Overview and requirements

**How it works:** an Ubuntu management VM runs Vagrant, which creates the Windows Server VMs on ESXi, and Ansible, which turns them into a multi-domain AD lab.

1. Prepare ESXi (SSH enabled, same subnet) and the Ubuntu management VM.
2. Download GOAD, set the ESXi credentials, and run the pre-flight check.
3. Create the five Windows VMs with `vagrant up`.
4. Give each VM two network adapters, and align the IPs in the inventory and Vagrantfile.
5. Install SQL Server Express manually on SRV02 and SRV03.
6. Run Ansible provisioning and confirm it finishes cleanly.

| Item | Requirement (reference lab values) |
|------|-------------------------------------|
| ESXi host | VMware ESXi 7.0 Update 3 with SSH enabled. Reference host: 12 CPU cores, ~128 GB RAM, 1.69 TB storage |
| Capacity for the lab | Five Windows VMs, totalling 14 vCPUs and ~50 GB RAM |
| Management VM | Ubuntu Desktop (26.04.1 in the reference lab), 12 vCPU, 16 GB RAM, 250 GB disk |
| Network | ESXi host, management VM and all GOAD VMs on the same subnet. The management VM needs internet access for tools, Vagrant boxes and the SQL installer |
| Software | Vagrant + plugins, VMware OVF Tool 9.1.1, Ansible, Python 3 with pywinrm, git |

---

## Step 1: Prepare the ESXi host
*Where: ESXi Host Client (browser)*

Vagrant connects to ESXi over SSH, so SSH must be enabled first.

1. Sign in to `https://<ESXI-IP>/ui` as root.
2. **Actions → Services → Enable Secure Shell (SSH)**.
3. Check that the banner confirms SSH is enabled. ESXi will recommend disabling it again; keep it on while you deploy, and turn it off afterwards.

**Same subnet:** the ESXi host, the Ubuntu management VM and every GOAD VM must be on the same subnet.

## Step 2: Base packages on the management VM

```bash
sudo apt update
sudo apt install -y net-tools
sudo apt install -y open-vm-tools
sudo apt install -y open-vm-tools-desktop
sudo timedatectl set-ntp on
sudo systemctl enable fstrim.timer
sudo systemctl start fstrim.timer
```

## Step 3: Vagrant and plugins

```bash
mkdir -p ~/tools
cd ~/tools
wget https://releases.hashicorp.com/vagrant/2.3.7/vagrant_2.3.7-1_amd64.deb
sudo dpkg -i vagrant_2.3.7-1_amd64.deb

vagrant plugin install vagrant-vmware-esxi
vagrant plugin install vagrant-reload
vagrant plugin install vagrant-vmware-desktop
vagrant plugin install vagrant-env
vagrant plugin install winrm
vagrant plugin install winrm-fs
vagrant plugin install winrm-elevated
```

> The guide installs Vagrant 2.3.7, but the reference screenshots show the pre-flight check accepting **Vagrant 2.4.9**. Step 9 tells you whether your installed version is accepted.

## Step 4: Ansible and Python dependencies

```bash
sudo apt install -y software-properties-common python3-pip
sudo add-apt-repository --yes --update ppa:ansible/ansible
sudo apt install -y ansible
sudo apt install -y ansible-core
sudo apt install -y python3-winrm
sudo apt install -y git
```

## Step 5: VMware OVF Tool

1. Download the Linux build of OVF Tool 9.1.1 from the Broadcom developer portal: <https://developer.broadcom.com/tools/open-virtualization-format-ovf-tool/latest>
2. Extract it into `~/tools`, then add the inner `ovftool` folder to your `PATH`:

```bash
cd ~/tools/VMware-ovftool-9.1.1-25678992-lin.x86_64/ovftool
pwd
# Use the path printed by pwd, plus your local bin folder
export PATH=/home/ubuntu/tools/VMware-ovftool-9.1.1-25678992-lin.x86_64/ovftool:/home/ubuntu/.local/bin:$PATH
ovftool --version
```

> The `export` only lasts for the current terminal. Re-run it in every new tab, or add it to `~/.bashrc`. The OVF Tool version should match your ESXi environment.

## Step 6: Download the GOAD repository

```bash
cd ~/Desktop
git clone https://github.com/<YOUR-GITHUB-USER>/<REPO-NAME>.git GOAD
```

This patched version already includes the LAPS, SQL Server and adapter fixes described in the [README](../README.md#changes-from-upstream).

Locations used in the rest of this guide:
- `~/Desktop/GOAD`: root folder, where `goad.sh` lives
- `~/Desktop/GOAD/ad/GOAD/providers/vmware_esxi`: Vagrantfile and inventory for ESXi
- `~/Desktop/GOAD/ansible`: playbooks

## Step 7: ESXi credentials
*Where: `~/Desktop/GOAD/ad/GOAD/providers/vmware_esxi/.env`*

The Vagrantfile reads the connection settings from `.env` through the `vagrant-env` plugin:

```ruby
esxi.esxi_hostname = ENV['GOAD_VAGRANT_ESXIHOSTNAME']
esxi.esxi_username = ENV['GOAD_VAGRANT_ESXIUSERNAME']
esxi.esxi_password = 'env:GOAD_VAGRANT_ESXIPASSWORD'
```

Edit the `.env` file next to it and set your values:

```bash
export GOAD_VAGRANT_ESXIHOSTNAME='<ESXI-IP-OR-HOSTNAME>'
export GOAD_VAGRANT_ESXIUSERNAME='root'
export GOAD_VAGRANT_ESXIPASSWORD='<ESXI-ROOT-PASSWORD>'
```

> 🔒 `.env` is tracked in git as a placeholder. Once it holds real values, stop git from picking it up:
> ```bash
> git update-index --skip-worktree ad/GOAD/providers/vmware_esxi/.env
> ```
> Never commit the real file, and redact the password from any screenshot. Don't reuse a GOAD lab password as your ESXi root password: they're all public.

## Step 8: Ansible Galaxy requirements

```bash
cd ~/Desktop/GOAD
ansible-galaxy install -r ansible/requirements.yml
```

## Step 9: Pre-flight check

```bash
cd ~/Desktop/GOAD
./goad.sh -t check -l GOAD -p vmware_esxi -m local
```

A healthy result lists Vagrant, the vagrant-reload, vagrant-vmware-esxi and vagrant-env plugins, OVF Tool, Python 3, ansible-core, pywinrm and the Galaxy collections (`community.windows`, `community.general`, `ansible.windows`), and ends with:

```
Check is ok, you can start the installation
```

A warning that an Ansible collection has no `MANIFEST.json` can appear. The reference run still passed. Don't continue until you see the final "Check is ok" line.

## Step 10: Deploy the Windows VMs

```bash
cd ~/Desktop/GOAD/ad/GOAD/providers/vmware_esxi
vagrant up
```

Let it run to completion (don't press Ctrl+C). The machines are deployed when GOAD-DC01, -DC02, -DC03, -SRV02 and -SRV03 appear in ESXi. The `.tl-m` suffix comes from the hostname pattern in the Vagrantfile.

> ⚠️ After deployment, **change nothing on the VMs** except the network adapter and IP steps below.

## Step 11: Rebuild the network adapters
*Where: ESXi Host Client, then each Windows VM console*

Each VM needs two adapters: the **domain adapter (`Ethernet1`)** and the **NAT adapter (`Ethernet0 2`)**.

1. In ESXi, open the VM and click **Edit**.
2. Remove all existing network adapters.
3. Click **Add network adapter** twice, then **Save**.
4. Repeat for all five VMs.

Then check which IPs your network assigned:
1. Open each VM's console and sign in with the default Vagrant account.
2. Run `ipconfig`.
3. Write down the IPv4 address of both `Ethernet1` and `Ethernet0 2` on every VM.

> Always check the IPs your network actually assigned first, then use those in Step 12.

## Step 12: Align IPs in the inventory and Vagrantfile
*Where: `~/Desktop/GOAD/ad/GOAD/providers/vmware_esxi`*

**1. Inventory hosts:** set `ansible_host` to each VM's IP. Leave `srv01` commented out.

```ini
dc01 ansible_host=172.18.10.5 dns_domain=dc01 dict_key=dc01
;srv01 ansible_host=172.18.10.21 dns_domain=dc01 dict_key=srv01
dc02 ansible_host=172.18.10.8 dns_domain=dc01 dict_key=dc02
srv02 ansible_host=172.18.10.16 dns_domain=dc02 dict_key=srv02
dc03 ansible_host=172.18.10.9 dns_domain=dc03 dict_key=dc03
srv03 ansible_host=172.18.10.18 dns_domain=dc03 dict_key=srv03
```

**2. Adapter names and connection settings** (same file, `[all:vars]`):

```ini
domain_name=GOAD
force_dns_server=no
dns_server=x.x.x.x
two_adapters=yes
nat_adapter="Ethernet0 2"
domain_adapter=Ethernet1
ansible_user=vagrant
ansible_password=vagrant
ansible_connection=winrm
ansible_winrm_server_cert_validation=ignore
ansible_winrm_operation_timeout_sec=400
ansible_winrm_read_timeout_sec=500
ansible_winrm_transport=basic
ansible_port=5985
enable_http_proxy=no
```

Keep the DNS and proxy defaults unless your environment needs a forced DNS server or an HTTP proxy.

**3. Vagrantfile machine list:** use the same IPs as the inventory:

```ruby
{ name: "GOAD-DC01",  ip: "172.18.10.5",  box: "StefanScherer/windows_2019", box_version: "2021.05.15", cpus: 6, mem: 10000 },
{ name: "GOAD-DC02",  ip: "172.18.10.8",  box: "StefanScherer/windows_2019", box_version: "2021.05.15", cpus: 2, mem: 10000 },
{ name: "GOAD-DC03",  ip: "172.18.10.9",  box: "StefanScherer/windows_2016", box_version: "2017.12.14", cpus: 2, mem: 10000 },
{ name: "GOAD-SRV02", ip: "172.18.10.16", box: "StefanScherer/windows_2019", box_version: "2021.05.15", cpus: 2, mem: 10000 },
{ name: "GOAD-SRV03", ip: "172.18.10.18", box: "StefanScherer/windows_2016", box_version: "2019.02.14", cpus: 2, mem: 10000 }
```

**4. Management VM network:** confirm the Ubuntu VM's adapter is on the same network as the GOAD VMs.

## Step 13: SQL Server Express on SRV02 and SRV03
*Where: GOAD-SRV02 and GOAD-SRV03 consoles*

Provisioning downloads the installer, but it may not run on its own. Install it by hand on both servers **before** running Ansible:

1. On GOAD-SRV02, open `C:\setup\mssql`. It contains `sqlexpr_installer\`, `sql_installer.exe`, `sqlexpr_installer.exe` and `sql_conf.ini`.
2. Open `sqlexpr_installer\` and run `SETUP.EXE`.
3. Do a normal install, following the installer.
4. Repeat on GOAD-SRV03.

If the installer is missing, download SQL Server 2019 Express:
`https://download.microsoft.com/download/7/c/1/7c14e92e-bdcb-4f89-b7cf-93543e7112d1/SQLEXPR_x64_ENU.exe`

> The role expects the **named instance `SQLEXPRESS`** (service `MSSQL$SQLEXPRESS`). If you end up with the default `MSSQLSERVER` instance, see [runbook §5.5](ERROR_RUNBOOK.md#55-wrong-sql-instance-mssqlserver-instead-of-sqlexpress).

## Step 14: Set the Ansible command and re-check

Run these in the **same terminal** so the variable stays set:

```bash
cd ~/Desktop/GOAD/ansible
export ANSIBLE_COMMAND="ansible-playbook -i ../ad/GOAD/data/inventory -i ../ad/GOAD/providers/vmware_esxi/inventory"
cd ~/Desktop/GOAD
./goad.sh -t check -l GOAD -p vmware_esxi -m local -a
```

`-a` runs Ansible only. Expect `Check is ok, you can start the installation`.

## Step 15: Run Ansible provisioning

```bash
cd ~/Desktop/GOAD
./goad.sh -t install -l GOAD -p vmware_esxi -m local -a
```

The reference run took about 36 minutes. Don't press Ctrl+C. Each command runs with a 30-minute timeout. If a task fails, use the [runbook](ERROR_RUNBOOK.md) instead of starting over.

## Step 16: Confirm the lab is ready

The run ends with a final reboot of all machines and a **PLAY RECAP**. For dc01, dc02, dc03, srv02 and srv03, `unreachable=0` and `failed=0`. The last lines read:

```
your lab : GOAD is successfully setup ! have fun ;)
```

## Step 17: Deployment proof

From the management VM, enumerate SMB across the lab subnet with NetExec:

```bash
nxc smb <LAB-SUBNET>/24 -u "" -p "" --shares
```

In the reference run, this listed the lab hosts (KINGSLANDING, WINTERFELL, CASTELBLACK, MEEREEN, BRAAVOS) with their domains and SMB signing status.

---

## Re-running a single playbook

Don't re-run the whole install for one failure. Open a new terminal and run only the failed playbook from `ansible/`:

```bash
cd ~/Desktop/GOAD/ansible
ansible-playbook -i ../ad/GOAD/data/inventory -i ../ad/GOAD/providers/vmware_esxi/inventory servers.yml
```

Use the full playbook with `--limit <hosts>`, **not** `--start-at-task` (see [runbook §5.3](ERROR_RUNBOOK.md#53-lab-is-undefined)).

## Key reminders

- SSH is enabled and reachable on ESXi.
- ESXi, the management VM and all GOAD VMs are on the same subnet.
- All dependencies are installed, with supported Ansible and Python versions.
- Vagrant and OVF Tool are installed, and OVF Tool is on your `PATH`.
- Change nothing after deployment except the adapter and IP steps.
- Check the IPs your network assigned first, then use them in the inventory and Vagrantfile.
- When you're finished, disable SSH on ESXi.
