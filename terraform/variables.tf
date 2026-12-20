variable "ssh_public_key_path" {
  type    = string
  default = "~/.devops-final/secrets/id_ed25519.pub"
}

variable "ansible_private_key_path" {
  type    = string
  default = "~/.devops-final/secrets/id_ed25519"
}

variable "corp_ca_path" {
  type    = string
  default = "~/.devops-final/corp-ca.pem"
}

variable "ubuntu_image_url" {
  type    = string
  default = "https://cloud-images.ubuntu.com/releases/noble/release/ubuntu-24.04-server-cloudimg-arm64.img"
}

variable "cluster_network_prefix" {
  type    = string
  default = "192.168.104."
}

variable "nodes" {
  type = map(object({
    role   = string
    cpus   = number
    memory = string
    disk   = string
  }))
  default = {
    k8s-master = {
      role   = "master"
      cpus   = 3
      memory = "3.5GiB"
      disk   = "30GiB"
    }
    k8s-worker1 = {
      role   = "worker"
      cpus   = 4
      memory = "5GiB"
      disk   = "40GiB"
    }
    k8s-worker2 = {
      role   = "worker"
      cpus   = 4
      memory = "5GiB"
      disk   = "40GiB"
    }
  }

  validation {
    condition     = length([for n in var.nodes : n if n.role == "master"]) == 1
    error_message = "Exactly one master node is required."
  }
}
