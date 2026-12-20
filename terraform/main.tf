locals {
  ssh_public_key = trimspace(file(pathexpand(var.ssh_public_key_path)))
  master_name    = one([for k, v in var.nodes : k if v.role == "master"])
}

resource "local_file" "lima_config" {
  for_each = var.nodes

  filename        = "${path.module}/.generated/${each.key}.yaml"
  file_permission = "0600"
  content = templatefile("${path.module}/templates/lima-node.yaml.tftpl", {
    hostname       = each.key
    cpus           = each.value.cpus
    memory         = each.value.memory
    disk           = each.value.disk
    image_url      = var.ubuntu_image_url
    ssh_public_key = local.ssh_public_key
    corp_ca        = fileexists(pathexpand(var.corp_ca_path)) ? trimspace(file(pathexpand(var.corp_ca_path))) : ""
  })
}

resource "terraform_data" "vm" {
  for_each = var.nodes

  triggers_replace = [local_file.lima_config[each.key].content_sha256]

  input = {
    name   = each.key
    config = abspath(local_file.lima_config[each.key].filename)
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -e
      if ! limactl list --quiet | grep -qx '${self.input.name}'; then
        limactl create --tty=false --name='${self.input.name}' '${self.input.config}'
      fi
      limactl start --tty=false '${self.input.name}'
    EOT
  }

  lifecycle {
    ignore_changes = [triggers_replace]
  }

  provisioner "local-exec" {
    when    = destroy
    command = "limactl delete --force '${self.input.name}'"
  }
}

data "external" "vm_ip" {
  for_each = var.nodes

  program = ["bash", "${path.module}/scripts/vm-ip.sh"]
  query = {
    name           = terraform_data.vm[each.key].output.name
    cluster_prefix = var.cluster_network_prefix
  }
}

locals {
  node_ips   = { for k, v in data.external.vm_ip : k => v.result.cluster_ip }
  host_ips   = { for k, v in data.external.vm_ip : k => v.result.host_ip }
  master_ips = { for k, v in var.nodes : k => local.node_ips[k] if v.role == "master" }
  master_ip  = local.node_ips[local.master_name]
  subnet     = format("%s.0/24", join(".", slice(split(".", local.master_ip), 0, 3)))
}

resource "local_file" "kubespray_inventory" {
  filename        = "${path.module}/../kubespray/inventory/devops/hosts.yaml"
  file_permission = "0644"
  content = templatefile("${path.module}/templates/hosts.yaml.tftpl", {
    all_nodes       = local.node_ips
    masters         = local.master_ips
    ssh_private_key = var.ansible_private_key_path
  })
}
