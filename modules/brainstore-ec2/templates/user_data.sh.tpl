#!/bin/bash

# Help prevent immediate failure of apt commands if another background process is holding the lock
echo 'DPkg::Lock::Timeout "60";' > /etc/apt/apt.conf.d/99apt-lock-retry
# Add retries
echo 'Acquire::Retries "5";' >> /etc/apt/apt.conf.d/99apt-lock-retry

sed -i "s|http://[a-z0-9-]\+\.ec2\.ports\.ubuntu\.com|http://ports.ubuntu.com|g" /etc/apt/sources.list.d/ubuntu.sources
rm -rf /var/lib/apt/lists/*
apt-get clean
apt-get update

# Mount the local SSD if it exists
apt-get install -y nvme-cli mdadm${!legacy_filesystem_tuning ? " xfsprogs" : ""}
MOUNT_DIR="/mnt/tmp/brainstore"
mkdir -p "$MOUNT_DIR"

NVME_DEVICES=($(nvme list | grep 'Instance Storage' | awk '{print $1}'))
if [ "$${#NVME_DEVICES[@]}" -ge 2 ]; then
  echo "Multiple NVMe instance storage devices found: $${NVME_DEVICES[*]}"
  # Create RAID0 array
  mdadm --create --verbose /dev/md0 --level=0 --raid-devices=$${#NVME_DEVICES[@]} "$${NVME_DEVICES[@]}"
  # Wait for /dev/md0 to be available
  udevadm settle
  DEVICE="/dev/md0"
else
  DEVICE="$${NVME_DEVICES[0]}"
fi
if [ -n "$DEVICE" ]; then
  echo "Ephemeral device: $DEVICE"
%{ if !legacy_filesystem_tuning ~}
  blkid "$DEVICE" >/dev/null || mkfs.xfs -f -d agcount=32 -l size=512m,version=2,su=256k -i size=512 "$DEVICE"
  FS_TYPE=$(blkid -s TYPE -o value "$DEVICE")
  MOUNT_OPTIONS="noatime,nodiratime,discard"
  if [ "$FS_TYPE" = "xfs" ]; then
    MOUNT_OPTIONS="$MOUNT_OPTIONS,logbufs=8,logbsize=256k,allocsize=64m"
  fi
  mount -o "$MOUNT_OPTIONS" "$DEVICE" "$MOUNT_DIR"
%{ else ~}
  blkid "$DEVICE" >/dev/null || mkfs.ext4 -F "$DEVICE"
  mount "$DEVICE" "$MOUNT_DIR"
%{ endif ~}
  chmod -R 0777 "$MOUNT_DIR"
  # Add to fstab using UUID rather than device name
  UUID=$(blkid -s UUID -o value "$DEVICE")
%{ if !legacy_filesystem_tuning ~}
  echo "UUID=$UUID $MOUNT_DIR $FS_TYPE $MOUNT_OPTIONS 0 0" >> /etc/fstab
%{ else ~}
  echo "UUID=$UUID $MOUNT_DIR ext4 defaults 0 2" >> /etc/fstab
%{ endif ~}
else
  echo "No ephemeral device found. Exiting with failure."
  exit 1
fi

%{ if !legacy_filesystem_tuning ~}
# Size the kernel's free-memory reserve from instance memory: 1% of RAM, never
# below the kernel's own default, and capped at 1 GiB. Linux derives the low and
# high watermarks and MemAvailable from this value, so a fixed 1 GiB reserve on a
# smaller host hides reclaimable page cache and makes earlyoom kill workers.
MEM_TOTAL_KB=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
KERNEL_MIN_FREE_KBYTES=$(cat /proc/sys/vm/min_free_kbytes)
MIN_FREE_KBYTES=$((MEM_TOTAL_KB / 100))
if [ "$MIN_FREE_KBYTES" -lt "$KERNEL_MIN_FREE_KBYTES" ]; then
  MIN_FREE_KBYTES=$KERNEL_MIN_FREE_KBYTES
fi
if [ "$MIN_FREE_KBYTES" -gt 1048576 ]; then
  MIN_FREE_KBYTES=1048576
fi

cat <<EOF > /etc/sysctl.d/99-brainstore.conf
# Start background writeback early (128 MB) to keep the NVMe queue steadily fed
vm.dirty_background_bytes=134217728

# Hard throttle application writes if dirty cache hits 512 MB, preventing giant backlogs
vm.dirty_bytes=536870912

# Age out dirty pages faster (10 seconds instead of 30s) to keep memory turnover active
vm.dirty_expire_centisecs=1000

# Wake up background flush threads more frequently (every 2 seconds instead of 5s)
vm.dirty_writeback_centisecs=200

# Give kswapd a watermark buffer sized from RAM (up to 1 GB) to prevent direct reclaim stalls
vm.min_free_kbytes=$MIN_FREE_KBYTES

# Reduce directory/inode cache pressure slightly to keep active path lookups cached
vm.vfs_cache_pressure=50
EOF
sysctl -p /etc/sysctl.d/99-brainstore.conf

%{ endif ~}
# Raise the file descriptor limit
cat <<EOF > /etc/security/limits.d/brainstore.conf
# Root users has to be set explicitly
root soft nofile 65535
root hard nofile 65535
# All other users
* soft nofile 65535
* hard nofile 65535
EOF

# Set AWS region for CLI commands
export AWS_DEFAULT_REGION=${aws_region}

# Install AWS CLI v2 for all users with the AWS-recommended installer.
(
  set -e
  apt-get install -y ca-certificates curl unzip gnupg libc6 less
  off_cpu_packages=(bpfcc-tools zstd)
  kernel=$(uname -r)
  if ! test -e "/lib/modules/$kernel/build/Makefile"; then
    off_cpu_packages+=("linux-headers-$kernel")
  fi
  if ! DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends groff "$${off_cpu_packages[@]}"; then
    echo "Brainstore off-CPU dependency installation failed" >&2
    apt-get install -y --no-install-recommends groff
  fi
  aws_cli_install_dir=$(mktemp -d)
  trap 'rm -rf "$aws_cli_install_dir"' EXIT
  curl --fail --silent --show-error --location --retry 5 \
    https://awscli.amazonaws.com/v2/install.sh -o "$aws_cli_install_dir/install.sh"
  bash "$aws_cli_install_dir/install.sh" --system
  /usr/local/bin/aws --version
)
[ "$?" -eq 0 ] || exit 1
# Set up docker log rotation
mkdir -p /etc/docker
cat <<EOF > /etc/docker/daemon.json
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "100m",
    "max-file": "3"
  }
}
EOF
apt-get install -y docker.io jq earlyoom dstat
systemctl start docker
systemctl enable docker

# Install CloudWatch agent
arch=$(dpkg --print-architecture)
wget https://s3.amazonaws.com/amazoncloudwatch-agent/ubuntu/$arch/latest/amazon-cloudwatch-agent.deb
dpkg -i amazon-cloudwatch-agent.deb

# Configure CloudWatch agent
# Configure CloudWatch agent (logs + memory)
cat <<EOF > /opt/aws/amazon-cloudwatch-agent/bin/config.json
{
  "logs": {
    "force_flush_interval": 5,
    "logs_collected": {
      "files": {
        "collect_list": [
          {
            "file_path": "/var/lib/docker/containers/*/*.log",
            "log_group_name": "/braintrust/${deployment_name}/brainstore",
            "log_stream_name": "{instance_id}/containers",
            "timezone": "UTC"
          },
          {
            "file_path": "/opt/aws/amazon-cloudwatch-agent/logs/amazon-cloudwatch-agent.log",
            "log_group_name": "/braintrust/${deployment_name}/brainstore",
            "log_stream_name": "{instance_id}/cloudwatch-agent",
            "timezone": "UTC"
          }
        ]
      }
    }
  },
  "metrics": {
    "append_dimensions": {
%{ if cloudwatch_asg_metrics ~}
      "AutoScalingGroupName": "\$${aws:AutoScalingGroupName}",
%{ endif ~}
      "InstanceId": "\$${aws:InstanceId}"
    },
    "aggregation_dimensions": [
      ["InstanceId"],
%{ if cloudwatch_asg_metrics ~}
      ["AutoScalingGroupName"],
%{ endif ~}
      []
    ],
    "metrics_collected": {
      "mem": {
        "measurement": [
          {"name":"mem_used_percent","rename":"MemoryUtilization","unit":"Percent"},
          {"name":"mem_used","unit":"Bytes"},
          {"name":"mem_available","unit":"Bytes"},
          {"name":"mem_total","unit":"Bytes"}
        ],
        "metrics_collection_interval": 60
      }%{ if cloudwatch_statsd_address != "" },
      "statsd": {
        "service_address": "${cloudwatch_statsd_address}",
        "metrics_collection_interval": 10,
        "metrics_aggregation_interval": 10
      }%{ endif }
    }
  }
}
EOF

# Start CloudWatch agent
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a fetch-config -m ec2 -s -c file:/opt/aws/amazon-cloudwatch-agent/bin/config.json
sed -i 's/Restart=.*/Restart=always/' /etc/systemd/system/amazon-cloudwatch-agent.service
systemctl daemon-reload
systemctl start amazon-cloudwatch-agent
systemctl enable amazon-cloudwatch-agent

get_secret_value_with_retry() {
  local secret_id="$1"
  local version_id="$${2:-}"
  local attempt
  local retry_delay
  local version_args=()
  if [ -n "$version_id" ]; then
    version_args=(--version-id "$version_id")
%{ if length(extra_secrets) > 0 ~}
  elif [ -n "$${3:-}" ]; then
    version_args=(--version-stage "$3")
%{ endif ~}
  fi

  for attempt in 1 2 3 4 5; do
    if aws secretsmanager get-secret-value --secret-id "$secret_id" "$${version_args[@]}" --query SecretString --output text; then
      return 0
    fi

    if [ "$attempt" -eq 5 ]; then
      echo "Failed to retrieve secret $secret_id from Secrets Manager after $attempt attempts. Exiting with failure." >&2
      return 1
    fi

    retry_delay=$((1 << (attempt - 1)))
    echo "Failed to retrieve secret $secret_id from Secrets Manager. Retrying in $retry_delay seconds." >&2
    sleep "$retry_delay"
  done
}

# Get database credentials from Secrets Manager
if ! DB_CREDS=$(get_secret_value_with_retry "${database_secret_arn}"); then
  exit 1
fi
DB_USERNAME=$(echo $DB_CREDS | jq -r .username)
DB_PASSWORD=$(echo $DB_CREDS | jq -r .password)

if ! FUNCTION_SECRET_KEY=$(get_secret_value_with_retry "${function_secret_arn}"); then
  exit 1
fi
if [[ "$FUNCTION_SECRET_KEY" == *$'\n'* ]]; then
  FUNCTION_SECRET_KEY=$(jq -c . <<< "$FUNCTION_SECRET_KEY") || exit 1
fi

if ! SERVICE_TOKEN_SECRET_KEY=$(get_secret_value_with_retry "${service_token_secret_arn}"); then
  exit 1
fi
if [[ "$SERVICE_TOKEN_SECRET_KEY" == *$'\n'* ]]; then
  SERVICE_TOKEN_SECRET_KEY=$(jq -c . <<< "$SERVICE_TOKEN_SECRET_KEY") || exit 1
fi

%{ if custom_ca_bundle_secret_arn != "" ~}
if ! BRAINTRUST_CUSTOM_CA_BUNDLE=$(get_secret_value_with_retry "${custom_ca_bundle_secret_arn}"); then
  exit 1
fi
export BRAINTRUST_CUSTOM_CA_BUNDLE
%{ endif ~}
# license_key_secret_version is baked into user_data so rotating the secret
# changes the launch template and triggers a rolling instance refresh.
if ! BRAINSTORE_LICENSE_KEY=$(get_secret_value_with_retry "${license_key_secret_arn}" "${license_key_secret_version}"); then
  echo "Failed to retrieve BRAINSTORE_LICENSE_KEY from Secrets Manager. Exiting with failure."
  exit 1
fi

# Get the fully-rendered Redis URL from Secrets Manager (version-pinned so the user-data is updated when the version changes to force a refresh)
if ! REDIS_URL=$(get_secret_value_with_retry "${redis_url_secret_arn}" "${redis_url_secret_version_id}"); then
  exit 1
fi

cat <<EOF > /etc/brainstore.env
# WARNING: Do NOT use quotes around values here. They get passed as literals by docker.
BRAINSTORE_VERBOSE=1
BRAINSTORE_PORT=${brainstore_port}
BRAINSTORE_INDEX_URI=s3://${brainstore_s3_bucket}/brainstore/index
BRAINSTORE_REALTIME_WAL_URI=s3://${brainstore_s3_bucket}/brainstore/wal
BRAINSTORE_LOCKS_URI=s3://${brainstore_s3_bucket}/${brainstore_locks_s3_path}
BRAINSTORE_METADATA_URI=postgres://$DB_USERNAME:$DB_PASSWORD@${database_host}:${database_port}/postgres
BRAINSTORE_WAL_URI=postgres://$DB_USERNAME:$DB_PASSWORD@${database_host}:${database_port}/postgres
BRAINSTORE_CACHE_DIR=/mnt/tmp/brainstore
BRAINSTORE_RESPONSE_CACHE_URI=s3://${lambda_responses_bucket_id}/brainstore-cache
BRAINSTORE_CODE_BUNDLE_URI=s3://${code_bundle_bucket_id}
BRAINSTORE_LICENSE_KEY=$BRAINSTORE_LICENSE_KEY
BRAINSTORE_READER_ONLY_MODE=${is_dedicated_reader_node}
BRAINSTORE_CONTROL_PLANE_TELEMETRY=${monitoring_telemetry}
FUNCTION_SECRET_KEY=$FUNCTION_SECRET_KEY
SERVICE_TOKEN_SECRET_KEY=$SERVICE_TOKEN_SECRET_KEY
NO_COLOR=1
AWS_DEFAULT_REGION=${aws_region}
AWS_REGION=${aws_region}
BRAINSTORE_REDIS_URI=$REDIS_URL
BRAINSTORE_XACT_MANAGER_URI=$REDIS_URL
BRAINSTORE_OBJECT_STORE_CACHE_FILE_SIZE=${brainstore_cache_file_size}
%{ if skip_pg_for_brainstore_objects != "" ~}
BRAINSTORE_ASYNC_SCORING_OBJECTS=${skip_pg_for_brainstore_objects}
BRAINSTORE_LOG_AUTOMATIONS_OBJECTS=${skip_pg_for_brainstore_objects}
%{ endif ~}
%{ for env_key, env_value in extra_env_vars ~}
${env_key}=${env_value}
%{ endfor ~}
EOF

%{ if length(extra_secrets) > 0 ~}
append_extra_secret() {
  local name="$1" secret_id="$2" version_id="$3" json_key="$4" version_stage="$5" value
  # A Docker env-file name must stay on one line and cannot contain '='.
  [[ -n "$name" && "$name" != *$'\n'* && "$name" != *$'\r'* && "$name" != *=* ]] || return 1
  # Preserve trailing newlines through command substitution. Strip only the
  # newline added by AWS CLI text output and our sentinel.
  value=$(get_secret_value_with_retry "$secret_id" "$version_id" "$version_stage" && printf .) || return 1
  value="$${value%$'\n'.}"

  if [[ -n "$json_key" ]]; then
    # Validate before Bash can strip trailing newlines from the decoded field.
    value=$(jq -ers --arg k "$json_key" '
      select(length == 1) | .[0][$k] | select(. != null) | tostring
      | select(contains("\n") or contains("\r") | not)
    ' <<< "$value") || return 1
  elif [[ "$value" == *$'\n'* || "$value" == *$'\r'* ]]; then
    # Pretty-printed JSON is safe only if it compacts to one document.
    value=$(jq -cs 'select(length == 1) | .[0]' <<< "$value") || return 1
    [[ -n "$value" ]] || return 1
  fi
  printf '%s=%s\n' "$name" "$value" >> /etc/brainstore.env
}

%{ for secret in extra_secrets ~}
# Single-quote each argument and escape embedded quotes before Bash parses it.
if ! append_extra_secret '${replace(secret.name, "'", "'\\''")}' \
    '${replace(secret.secret_id, "'", "'\\''")}' \
    '${replace(secret.version_id, "'", "'\\''")}' \
    '${replace(secret.json_key, "'", "'\\''")}' \
    '${replace(secret.version_stage, "'", "'\\''")}'; then
  echo "Failed to load Brainstore extra secret. Check the secret selector and single-line value." >&2
  exit 1
fi
%{ endfor ~}
%{ endif ~}
# ai_proxy_url_ssm_parameter is either a bare "<name>" or a version-pinned
# "<name>:<version>" selector. When a version is pinned, it is baked into
# user_data, so a value change (e.g. the API URL switching from HTTP to HTTPS)
# bumps the version, changes the launch template, and triggers a rolling
# instance refresh.
BRAINSTORE_AI_PROXY_URL=""
for attempt in $(seq 1 30); do
  BRAINSTORE_AI_PROXY_URL=$(aws ssm get-parameter \
    --name "${ai_proxy_url_ssm_parameter}" \
    --query 'Parameter.Value' \
    --output text \
    --region ${aws_region} 2>/dev/null) && [ -n "$BRAINSTORE_AI_PROXY_URL" ] && break

  echo "Waiting for BRAINSTORE_AI_PROXY_URL SSM parameter ${ai_proxy_url_ssm_parameter} (attempt $attempt/30)"
  sleep 10
done

if [ -n "$BRAINSTORE_AI_PROXY_URL" ]; then
  echo "BRAINSTORE_AI_PROXY_URL=$BRAINSTORE_AI_PROXY_URL" >> /etc/brainstore.env
else
  echo "ERROR: Failed to resolve BRAINSTORE_AI_PROXY_URL from ${ai_proxy_url_ssm_parameter}, aborting" >&2
  exit 1
fi

if [ -n "${internal_observability_api_key_secret_arn}" ]; then
  # internal_observability_api_key_secret_version is baked into user_data so
  # rotating the secret changes the launch template and triggers a rolling
  # instance refresh.
  if ! DD_API_KEY=$(get_secret_value_with_retry "${internal_observability_api_key_secret_arn}" "${internal_observability_api_key_secret_version}"); then
    echo "Failed to retrieve DD_API_KEY from Secrets Manager. Exiting with failure."
    exit 1
  fi
  if [ -n "${internal_observability_env_name}" ]; then
    export DD_ENV="${internal_observability_env_name}"
  fi
  # Install Datadog Agent
  export DD_API_KEY
  export DD_SITE="${internal_observability_region}.datadoghq.com"
  bash -c "$(curl -L https://install.datadoghq.com/scripts/install_script_agent7.sh)"
  usermod -a -G docker dd-agent

  cat <<EOF > /etc/datadog-agent/environment
DD_OTLP_CONFIG_RECEIVER_PROTOCOLS_HTTP_ENDPOINT=0.0.0.0:4318
DD_COLLECT_EC2_TAGS=true
DD_COLLECT_EC2_TAGS_USE_IMDS=true
DD_APM_ENABLED=false
DD_OTLP_CONFIG_TRACES_ENABLED=false
EOF
%{ if datadog_agent_container_logs ~}
  # Configure Datadog Agent to collect Docker logs
  cat <<EOF >> /etc/datadog-agent/datadog.yaml
logs_enabled: true
listeners:
    - name: docker
config_providers:
    - name: docker
      polling: true
logs_config:
    container_collect_all: true
EOF
%{ endif ~}

  # Configure Datadog agent to collect network metrics
  cat <<EOF > /etc/datadog-agent/conf.d/network.d/conf.yaml

instances:
  -
    collect_connection_state: true
    collect_connection_queues: true
    collect_ethtool_metrics: true
    combine_connection_states: false
    collect_aws_ena_metrics: true
EOF

  # Restart Datadog Agent to pick up new configuration
  systemctl restart datadog-agent

  # Configure auto-restart for Datadog agent
  mkdir -p /etc/systemd/system/datadog-agent.service.d
  cat <<EOF > /etc/systemd/system/datadog-agent.service.d/override.conf
[Service]
Restart=always
RestartSec=10
EOF

  systemctl daemon-reload
  systemctl enable datadog-agent

  # Configure Brainstore OTLP export to Datadog
  cat <<EOF >> /etc/brainstore.env
%{ for env_key, env_value in datadog_agent_otlp_env_vars ~}
${env_key}=${env_value}
%{ endfor ~}
EOF
fi

BRAINSTORE_RELEASE_VERSION=${brainstore_release_version}
BRAINSTORE_VERSION_OVERRIDE=${brainstore_version_override}
BRAINSTORE_VERSION=$${BRAINSTORE_VERSION_OVERRIDE:-$${BRAINSTORE_RELEASE_VERSION}}

# Add an 8 GiB swap file on the root volume to absorb short memory spikes
# before earlyoom or the kernel OOM killer stops Brainstore. swappiness=1
# keeps swap for memory pressure only. A swap failure does not fail the boot.
configure_swap() {
  local swapfile=/swapfile
  local swap_size_kib=$((8 * 1024 * 1024))
  local total_memory_kib
  local swappiness=1

  total_memory_kib=$(awk '/^MemTotal:/ { print $2; exit }' /proc/meminfo)
  if [[ -z "$total_memory_kib" || "$swap_size_kib" -gt "$total_memory_kib" ]]; then
    echo "Skipping 8 GiB swap because it exceeds total memory ($${total_memory_kib:-unknown} KiB)"
    return 0
  fi

  if swapon --show=NAME --noheadings | grep -qx "$swapfile"; then
    return 0
  fi
  if [[ ! -e "$swapfile" ]]; then
    fallocate -l 8G "$swapfile" || dd if=/dev/zero of="$swapfile" bs=1M count=8192 status=progress
  fi
  chmod 600 "$swapfile"
  mkswap "$swapfile"
  swapon "$swapfile" || {
    dd if=/dev/zero of="$swapfile" bs=1M count=8192 conv=notrunc status=progress
    mkswap "$swapfile"
    swapon "$swapfile"
  }
  grep -q "^$swapfile " /etc/fstab || echo "$swapfile none swap sw 0 0" >> /etc/fstab

  echo "vm.swappiness=$swappiness" | tee /etc/sysctl.d/99-swappiness.conf
  sysctl -w vm.swappiness=$swappiness
}
%{ if lookup(extra_env_vars, "BRAINSTORE_ENABLE_SWAP", "") != "false" ~}
configure_swap || echo "swap setup failed" >&2
%{ endif ~}

docker run -d \
  --init \
  --network host \
  --name brainstore \
  --env-file /etc/brainstore.env \
%{ if custom_ca_bundle_secret_arn != "" ~}
  --env BRAINTRUST_CUSTOM_CA_BUNDLE \
%{ endif ~}
  --restart always \
  --ulimit nofile=65535:65535 \
  --ulimit memlock=-1:-1 \
  -v /mnt/tmp/brainstore:/mnt/tmp/brainstore \
  public.ecr.aws/braintrust/brainstore:$${BRAINSTORE_VERSION} \
  web

%{ if custom_post_install_script != "" ~}
echo "Running custom post-install script..."
${custom_post_install_script}
%{ endif ~}
