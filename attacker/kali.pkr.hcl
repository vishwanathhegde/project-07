# Attacker VM: Kali Linux from the official Kali netinst ISO.
#
# Build network: Packer's built-in QEMU user-mode NAT (internet via the host).
# Run network:   the finished qcow2 is attached to the isolated libvirt
#                network "suaseclab-isolated" (see network/).
#
#   packer init  attacker/kali.pkr.hcl
#   packer build attacker/kali.pkr.hcl

packer {
  required_plugins {
    qemu = {
      source  = "github.com/hashicorp/qemu"
      version = ">= 1.1.0"
    }
  }
}

# Pinned Kali 2026.3 netinst. old.kali.org keeps every release permanently.
variable "iso_urls" {
  type = list(string)
  default = [
    "https://cdimage.kali.org/kali-2026.3/kali-linux-2026.3-installer-netinst-amd64.iso",
    "https://old.kali.org/kali-images/kali-2026.3/kali-linux-2026.3-installer-netinst-amd64.iso",
  ]
}

variable "iso_checksum" {
  type    = string
  default = "sha256:0dd3e70f2e0b092286b29355450bc79a034a13fb1d5b4bf83c297149115258cd"
}

locals {
  # Must match passwd/username + passwd/user-password in http/preseed.cfg.
  ssh_user     = "kali"
  ssh_password = "kali"
}

source "qemu" "kali" {
  iso_urls     = var.iso_urls
  iso_checksum = var.iso_checksum

  output_directory = "${path.root}/../output/kali"
  vm_name          = "kali.qcow2"
  format           = "qcow2"
  disk_size        = "40G"
  disk_interface   = "virtio"
  net_device       = "virtio-net"

  accelerator = "kvm"
  cpus        = 2
  memory      = 4096
  headless    = true

  http_directory = "${path.root}/http"
  boot_wait      = "5s"
  boot_command = [
    "<esc><wait>",
    "/install.amd/vmlinuz initrd=/install.amd/initrd.gz ",
    "auto=true priority=critical ",
    "url=http://{{ .HTTPIP }}:{{ .HTTPPort }}/preseed.cfg ",
    "locale=en_US.UTF-8 keymap=us hostname=kali domain=lab ",
    "net.ifnames=0 biosdevname=0 ",
    "--- quiet<enter>",
  ]

  communicator     = "ssh"
  ssh_username     = local.ssh_user
  ssh_password     = local.ssh_password
  ssh_timeout      = "90m"
  shutdown_command = "echo '${local.ssh_password}' | sudo -S systemctl poweroff"
}

build {
  sources = ["source.qemu.kali"]

  provisioner "shell" {
    script          = "${path.root}/scripts/01-install-tools.sh"
    execute_command = "echo '${local.ssh_password}' | sudo -S -E bash '{{ .Path }}'"
  }
}
