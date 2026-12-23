dnf install -y amazon-cloudwatch-agent
cat <<'CONFIG' >/opt/aws/amazon-cloudwatch-agent/bin/config.json
${jsonencode({
  metrics = {
    namespace = namespace
    aggregation_dimensions = [[]]
    metrics_collected = {
      statsd = {
        service_address = "127.0.0.1:8135"
        metrics_collection_interval = 10
        metrics_aggregation_interval = 10
      }
    }
  }
})}
CONFIG
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a fetch-config -m ec2 -c file:/opt/aws/amazon-cloudwatch-agent/bin/config.json
systemctl enable --now --no-block amazon-cloudwatch-agent
