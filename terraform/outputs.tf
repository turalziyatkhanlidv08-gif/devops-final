output "node_ips" {
  value = local.node_ips
}

output "host_ips" {
  value = local.host_ips
}

output "master_ip" {
  value = local.master_ip
}

output "subnet" {
  value = local.subnet
}

output "vm_specs" {
  value = { for k, v in var.nodes : k => "${v.role} cpus=${v.cpus} memory=${v.memory} disk=${v.disk}" }
}
