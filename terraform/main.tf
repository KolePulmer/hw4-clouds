# ── terraform ────────────────────────────

terraform {
  required_version = ">= 1.0"

  required_providers {
    yandex = {
      source = "yandex-cloud/yandex"
    }
  }
}

# ── provider ─────────────────────────────

provider "yandex" {
  zone = "ru-central1-a"
}

# ── network ─────────────────────────────

resource "yandex_vpc_network" "main" {
  name = "hw4-network"
}

# ── subnet ──────────────────────────────

resource "yandex_vpc_subnet" "main" {
  name           = "hw4-subnet"
  zone           = "ru-central1-a"
  network_id     = yandex_vpc_network.main.id
  v4_cidr_blocks = ["10.10.0.0/24"]
}

# ── variables ───────────────────────────

variable "ssh_cidr" {
  type = string
}

# ── security group ──────────────────────

resource "yandex_vpc_security_group" "main" {
  name       = "hw4-ssh-security-group"
  network_id = yandex_vpc_network.main.id

  ingress {
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = [var.ssh_cidr]
  }

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

# ── image ───────────────────────────────

data "yandex_compute_image" "ubuntu" {
  family = "ubuntu-2204-lts"
}

# ── virtual machine ─────────────────────

resource "yandex_compute_instance" "main" {
  name        = "hw4-vm"
  hostname    = "hw4-vm"
  platform_id = "standard-v3"
  zone        = "ru-central1-a"

  resources {
    cores         = 2
    memory        = 2
    core_fraction = 20
  }

  boot_disk {
    auto_delete = true

    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      type     = "network-hdd"
      size     = 20
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.main.id
    security_group_ids = [yandex_vpc_security_group.main.id]
    nat                = true
  }

  metadata = {
    ssh-keys = "ubuntu:${file("~/.ssh/hw4_ed25519.pub")}"
  }
}

# ── balancer subnet ─────────────────────

resource "yandex_vpc_subnet" "balancer" {
  name           = "hw4-balancer-subnet"
  zone           = "ru-central1-a"
  network_id     = yandex_vpc_network.main.id
  v4_cidr_blocks = ["10.10.1.0/24"]
}

# ── web security group ──────────────────

resource "yandex_vpc_security_group" "web" {
  name       = "hw4-web-security-group"
  network_id = yandex_vpc_network.main.id

  ingress {
    protocol       = "TCP"
    port           = 8080
    v4_cidr_blocks = yandex_vpc_subnet.balancer.v4_cidr_blocks
  }

  ingress {
    protocol          = "TCP"
    port              = 22
    security_group_id = yandex_vpc_security_group.main.id
  }

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

# ── web subnets ─────────────────────────

resource "yandex_vpc_subnet" "web" {
  count = 2

  name           = "hw4-web-subnet-${count.index + 1}"
  zone           = ["ru-central1-d", "ru-central1-e"][count.index]
  network_id     = yandex_vpc_network.main.id
  v4_cidr_blocks = ["10.10.${count.index + 2}.0/24"]
}

# ── web servers ─────────────────────────

resource "yandex_compute_instance" "web" {
  count = 2

  name        = "hw4-web-${count.index + 1}"
  hostname    = "hw4-web-${count.index + 1}"
  platform_id = "standard-v3"
  zone        = yandex_vpc_subnet.web[count.index].zone

  resources {
    cores         = 2
    memory        = 2
    core_fraction = 20
  }

  boot_disk {
    auto_delete = true

    initialize_params {
      image_id = data.yandex_compute_image.ubuntu.id
      type     = "network-hdd"
      size     = 20
    }
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.web[count.index].id
    security_group_ids = [yandex_vpc_security_group.web.id]
    nat                = false
  }

  metadata = {
    user-data = <<-EOF
      #cloud-config
      users:
        - name: ubuntu
          sudo: "ALL=(ALL) NOPASSWD:ALL"
          shell: /bin/bash
          ssh_authorized_keys:
            - ${trimspace(file("~/.ssh/hw4_ed25519.pub"))}

      ssh_pwauth: false

      write_files:
        - path: /var/www/hw4/index.html
          content: |
            Hello from hw4-web-${count.index + 1}

        - path: /etc/systemd/system/hw4-web.service
          content: |
            [Unit]
            Description=HW4 HTTP server
            After=network.target

            [Service]
            User=nobody
            ExecStart=/usr/bin/python3 -m http.server 8080 --bind 0.0.0.0 --directory /var/www/hw4
            Restart=always

            [Install]
            WantedBy=multi-user.target

      runcmd:
        - systemctl daemon-reload
        - systemctl enable --now hw4-web.service
    EOF
  }
}

# ── target group ────────────────────────

resource "yandex_alb_target_group" "main" {
  name = "hw4-target-group"

  target {
    subnet_id  = yandex_vpc_subnet.web[0].id
    ip_address = yandex_compute_instance.web[0].network_interface[0].ip_address
  }

  target {
    subnet_id  = yandex_vpc_subnet.web[1].id
    ip_address = yandex_compute_instance.web[1].network_interface[0].ip_address
  }
}

# ── backend group ───────────────────────

resource "yandex_alb_backend_group" "main" {
  name = "hw4-backend-group"

  http_backend {
    name             = "hw4-backend"
    weight           = 1
    port             = 8080
    target_group_ids = [yandex_alb_target_group.main.id]

    load_balancing_config {
      mode            = "ROUND_ROBIN"
      panic_threshold = 0
    }

    healthcheck {
      timeout             = "2s"
      interval            = "5s"
      healthy_threshold   = 2
      unhealthy_threshold = 2

      http_healthcheck {
        path = "/"
      }
    }
  }
}

# ── http router ─────────────────────────

resource "yandex_alb_http_router" "main" {
  name = "hw4-http-router"
}

# ── virtual host ────────────────────────

resource "yandex_alb_virtual_host" "main" {
  name           = "hw4-virtual-host"
  http_router_id = yandex_alb_http_router.main.id

  route {
    name = "hw4-route"

    http_route {
      http_route_action {
        backend_group_id = yandex_alb_backend_group.main.id
        timeout          = "10s"
      }
    }
  }
}

# ── balancer security group ─────────────

resource "yandex_vpc_security_group" "balancer" {
  name       = "hw4-balancer-security-group"
  network_id = yandex_vpc_network.main.id

  ingress {
    protocol       = "TCP"
    port           = 80
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    protocol          = "TCP"
    port              = 30080
    predefined_target = "loadbalancer_healthchecks"
  }

  egress {
    protocol       = "TCP"
    port           = 8080
    v4_cidr_blocks = flatten(yandex_vpc_subnet.web[*].v4_cidr_blocks)
  }
}

# ── load balancer ───────────────────────

resource "yandex_alb_load_balancer" "main" {
  name               = "hw4-balancer"
  network_id         = yandex_vpc_network.main.id
  security_group_ids = [yandex_vpc_security_group.balancer.id]

  allocation_policy {
    location {
      zone_id   = yandex_vpc_subnet.balancer.zone
      subnet_id = yandex_vpc_subnet.balancer.id
    }
  }

  listener {
    name = "http-listener"

    endpoint {
      address {
        external_ipv4_address {}
      }

      ports = [80]
    }

    http {
      handler {
        http_router_id = yandex_alb_http_router.main.id
      }
    }
  }
}

# ── outputs ─────────────────────────────

output "internal_ip" {
  value = yandex_compute_instance.main.network_interface[0].ip_address
}

output "external_ip" {
  value = yandex_compute_instance.main.network_interface[0].nat_ip_address
}

output "web_internal_ips" {
  value = yandex_compute_instance.web[*].network_interface[0].ip_address
}

output "balancer_ip" {
  value = yandex_alb_load_balancer.main.listener[0].endpoint[0].address[0].external_ipv4_address[0].address
}
