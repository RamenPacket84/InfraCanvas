data "custom_inventory" "main" {}
resource "custom_node" "worker" {
  count = true ? 2 : 4
  index = count.index
}
resource "custom_link" "pair" {
  for_each = toset(["blue", "green"])
  label = each.key
  primary = custom_node.worker[0].id
  nodes = custom_node.worker[*].id
  source = data.custom_inventory.main.id
}
resource "custom_node" "pending" { count = data.custom_inventory.main.count }
