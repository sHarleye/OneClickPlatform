# -----------------------------------------------------------------------------
# monitoring.tf — kênh email + cảnh báo CPU node > 80%
# Bước 4. Chỉ tạo khi có var.alert_email.
# Logging / Monitoring / Managed Prometheus đã bật trong gke.tf.
# -----------------------------------------------------------------------------

resource "google_monitoring_notification_channel" "email" {
  count        = var.enable_gke && var.alert_email != "" ? 1 : 0
  display_name = "Email ${local.name}"
  type         = "email"
  labels       = { email_address = var.alert_email }
}

resource "google_monitoring_alert_policy" "node_cpu" {
  count        = var.enable_gke && var.alert_email != "" ? 1 : 0
  display_name = "[${local.name}] Node CPU > 80%"
  combiner     = "OR"

  conditions {
    display_name = "Node CPU allocatable utilization > 0.8"
    condition_threshold {
      # TODO: kiểm tra lại tên metric và filter trong Metrics Explorer
      filter          = "resource.type = \"k8s_node\" AND resource.labels.cluster_name = \"${local.cluster_name}\" AND metric.type = \"kubernetes.io/node/cpu/allocatable_utilization\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0.8
      duration        = "300s"

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MEAN"
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email[0].id]

  # TODO(thêm sau): cảnh báo pod CrashLoopBackOff, node NotReady, NAT dropped packets
}
