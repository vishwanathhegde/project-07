packer {
  required_plugins {
    qemu = {
      source  = "github.com/hashicorp/qemu"
      version = ">= 1.1.0"
    }
  }
}

# ISO: default is the online Kali 2025.2 installer. build-all.sh overrides the
# URL and checksum with the LOCAL copy pinned in build-all.sh, so the
# build uses no internet for the ISO (the Kali mirror is still used at build
# time for packages - see LAB-PLAN.md, build-time internet).
variable "iso_url" {
  type    = string
  default = "https://old.kali.org/kali-images/kali-2025.2/kali-linux-2025.2-installer-amd64.iso"
}

variable "iso_checksum" {
  type    = string
  default = "5723d46414b45575aa8e199740bbfde49e5b2501715ea999f0573e94d61e39d3"
}

# Password comes from lab.env via PKR_VAR_ssh_password (build-all.sh). The
# default keeps the course build working; no real credential lives in Git.
variable "ssh_password" {
  type      = string
  default   = "TH3P455W0RD"
  sensitive = true
}

# Some sources:
# https://github.com/multani/packer-qemu-debian/tree/master

variable "output_directory" {
  type    = string
  default = "build-kali"
}

# Includes unattended installation and the first reboot on slower hosts.
variable "kali_ssh_timeout" {
  type    = string
  default = "3h"
}

source "qemu" "kali" {
  iso_url          = var.iso_url
  iso_checksum     = var.iso_checksum
  output_directory = "${var.output_directory}"
  shutdown_command = "echo '${var.ssh_password}'  | sudo -S /sbin/shutdown -hP now"
  disk_size        = "40G"
  format           = "qcow2"
  cpus             = "1"
  memory           = "4096"
  accelerator      = "kvm"
  qemuargs         = [["-cpu", "host"]]   # host CPU passthrough (x86-64-v2+)
  # Preseed is a template: Packer fills in the lab.env password (user stays
  # "laboratory", which the provisioning scripts hard-code under /home).
  http_content = {
    "/kali-preseed.cfg" = templatefile("${abspath(path.root)}/http/kali-preseed.cfg", {
      password = var.ssh_password
    })
  }
  http_port_min    = "9000"
  http_port_max    = "9010"
  ssh_username     = "laboratory"
  ssh_password     = "${var.ssh_password}"
  ssh_timeout      = var.kali_ssh_timeout
  host_port_min    = "2000"
  host_port_max    = "2010"
  vm_name          = "kali_base.qcow2"
  net_device       = "virtio-net"
  disk_interface   = "virtio"
  # The installer menu starts the speech installer by itself after 30 seconds.
  # Type well before that, or the preseed is never used and the disk stays blank.
  boot_wait        = "10s"
  headless         = "true"
  boot_command = [
    "<down><tab><wait> auto=true priority=critical ",
    "preseed/url=http://{{ .HTTPIP }}:{{ .HTTPPort }}/kali-preseed.cfg ",
    "language=en locale=de_DE.UTF-8 ",
    "country=DE keymap=de ",
    "hostname=laboratory domain=example.com ",
  "<enter><wait>"]
}

# Necessary:
# https://askubuntu.com/questions/1309029/qemu-display-gtk-and-display-sdl-not-available-ubuntu-20-04-1-lts

build {
  sources = ["source.qemu.kali"]

  ## Copy files

  # Configuration file for autologin
  provisioner "file" {
    sources      = [
      "files/lightdm.conf"
    ]
    destination = "/tmp/"
  }

  # SSH can answer before the guest is ready for persistent writes.
  provisioner "shell" {
    execute_command = "sudo -n env {{ .Vars }} {{ .Path }}"
    script          = "scripts/configure-lightdm.sh"
  }

  # SUASecLab networking
  provisioner "file" {
    sources = [
      "files/ca/suasploitable_ca.crt",
      "files/kali/firefox_policies.json",
      "files/kali/kali_environment.sh",
      "files/kali/network.sh",
      "files/kali/tcp_client.py"
    ]
    destination = "/tmp/"
  }

  # Set up system
  provisioner "shell" {
    environment_vars = ["DEBIAN_FRONTEND=noninteractive"]
    execute_command = "echo 'packer' | sudo -S env {{ .Vars }} {{ .Path }}"
    scripts = [
      # Set up main system
      "scripts/install-kali-packages.sh",
      "scripts/autostart.sh",
      "scripts/fs_share.sh",

      # Setup kali environment
      "scripts/environments/kali.sh",

      # Create desktop entries
      "scripts/desktops/desktop-exercises.sh",
      "scripts/desktops/desktop-resolution.sh",

      # Hide CTF flags
      "scripts/environments/kali_ctf.sh",

      # Fix permissions (must be called last)
      "scripts/permissions.sh"
    ]
  }
  
  # Save flags
  provisioner "file" {
    source = "/tmp/flags.txt"
    destination = "${var.output_directory}/"
    direction   = "download"
  }
}
