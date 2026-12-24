resource "custom_peer" "a" { peer = custom_peer.b.id }
resource "custom_peer" "b" { peer = custom_peer.a.id }
resource "custom_peer" "missing" { peer = custom_peer.absent.id }
