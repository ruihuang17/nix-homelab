resource "cloudflare_email_routing_address" "hotmail" {
  account_id = "771530f2167261b760fe01a15734cb05"
  email      = "rui.huang17@hotmail.com"
}

# Enabling Email Routing installs Cloudflare's managed MX and TXT records.
resource "cloudflare_email_routing_settings" "ruihuang" {
  zone_id = local.cloudflare_zones["ruihuang.io"]

  depends_on = [cloudflare_email_routing_catch_all.ruihuang]

  lifecycle {
    precondition {
      condition     = cloudflare_email_routing_address.hotmail.verified != null
      error_message = "Verify the Hotmail destination before switching mail providers."
    }
  }
}

resource "cloudflare_email_routing_catch_all" "ruihuang" {
  zone_id  = local.cloudflare_zones["ruihuang.io"]
  name     = "Forward all ruihuang.io mail to Hotmail"
  enabled  = true
  matchers = [{ type = "all" }]
  actions = [{
    type  = "forward"
    value = [cloudflare_email_routing_address.hotmail.email]
  }]
}
