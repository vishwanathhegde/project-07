# Target VM: BARE Debian 13 (trixie), 1 vCPU / 4 GB RAM, SSH + ping only.
#
# OFFLINE: installs only from the local ISO in target/offline/iso/
# (downloaded once by fetch-offline.sh). No internet is used.
#
# Build network: Packer's built-in QEMU user-mode NAT (only for the preseed
#                HTTP server and Packer's SSH login; no internet needed).
# Run network:   the finished qcow2 is attached to the isolated libvirt
#                network "suaseclab-isolated" (see network/).
# Output:        target/output/target.qcow2
#
#   packer build target/rag.pkr.hcl      (build-all.sh does this)

packer {
  required_plugins {
    qemu = {
      source  = "github.com/hashicorp/qemu"
      version = ">= 1.1.0"
    }
  }
}

# Pinned Debian 13.8.0 netinst, local copy (contains openssh-server,
# iputils-ping and sudo, so no mirror is needed).
variable "iso_file" {
  type    = string
  default = "debian-13.8.0-amd64-netinst.iso"
}

variable "iso_checksum" {
  type    = string
  default = "sha256:3770c7a54890f7574a68a8b402e553806a81d6bccfb379554caad3a9a857931e"
}

# Credentials come from lab.env (git-ignored): build-all.sh passes
# TARGET_USER / TARGET_PASSWORD as PKR_VAR_username / PKR_VAR_password.
# No defaults on purpose: no credentials live in this file.
variable "username" {
  type      = string
  sensitive = true
}

variable "password" {
  type      = string
  sensitive = true
}

source "qemu" "target" {
  iso_url      = "${path.root}/offline/iso/${var.iso_file}"
  iso_checksum = var.iso_checksum

  output_directory = "${path.root}/output"
  vm_name          = "target.qcow2"
  format           = "qcow2"
  disk_size        = "20G"
  disk_interface   = "virtio"
  net_device       = "virtio-net"

  accelerator = "kvm"
  cpus        = 1    # hard limit for the target
  memory      = 4096 # MiB
  headless    = true

  # The preseed is a template: Packer fills in the user and password.
  http_content = {
    "/preseed.cfg" = templatefile("${abspath(path.root)}/http/preseed.cfg", {
      username = var.username
      password = var.password
    })
  }
  boot_wait = "5s"
  boot_command = [
    "<esc><wait>",
    "/install.amd/vmlinuz initrd=/install.amd/initrd.gz ",
    "auto=true priority=critical ",
    "url=http://{{ .HTTPIP }}:{{ .HTTPPort }}/preseed.cfg ",
    "locale=en_US.UTF-8 keymap=us hostname=target domain=lab ",
    "net.ifnames=0 biosdevname=0 ",
    "--- quiet<enter>",
  ]

  communicator     = "ssh"
  ssh_username     = var.username
  ssh_password     = var.password
  ssh_timeout      = "60m"
  shutdown_command = "echo '${var.password}' | sudo -S systemctl poweroff"
}

build {
  sources = ["source.qemu.target"]

  # Nothing installed on purpose: this milestone wants a bare target.
  # Only a sanity check that the build really produced what we expect
  # (fails the build if eth0, sshd or ping is missing).
  provisioner "shell" {
    inline = [
      "echo \"[target] $(hostname) / $(nproc) vCPU / $(free -m | awk '/Mem:/ {print $2}') MiB\"",
      "ip -brief addr show eth0",
      "systemctl is-enabled ssh",
      "ping -c 1 127.0.0.1",
    ]
  }
}
