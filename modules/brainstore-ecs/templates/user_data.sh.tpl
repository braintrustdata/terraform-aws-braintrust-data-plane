#!/bin/bash
# Ported from the US CloudFormation ECS Brainstore hosts
# (EcsBrainstoreContainerLaunchTemplate). Keep the two in sync.
set -euxo pipefail

dnf install -y nvme-cli mdadm xfsprogs

MOUNT_DIR="${cache_dir}"
mkdir -p "$MOUNT_DIR"

NVME_DEVICES=($(nvme list | grep 'Instance Storage' | awk '{print $1}'))
NVME_DEVICE_COUNT=$${#NVME_DEVICES[@]}
if [ "$NVME_DEVICE_COUNT" -ge 2 ]; then
  mdadm --create --verbose /dev/md0 --level=0 --raid-devices=$NVME_DEVICE_COUNT "$${NVME_DEVICES[@]}"
  udevadm settle
  DEVICE="/dev/md0"
elif [ "$NVME_DEVICE_COUNT" -eq 1 ]; then
  DEVICE="$${NVME_DEVICES[0]}"
else
  DEVICE=""
fi

if [ -z "$DEVICE" ]; then
  echo "No ephemeral NVMe device found" >&2
  exit 1
fi

blkid "$DEVICE" >/dev/null || mkfs.xfs -f -d agcount=32 -l size=512m,version=2,su=256k -i size=512 "$DEVICE"
FS_TYPE=$(blkid -s TYPE -o value "$DEVICE")
MOUNT_OPTIONS="noatime,nodiratime,discard"
if [ "$FS_TYPE" = "xfs" ]; then
  MOUNT_OPTIONS="$MOUNT_OPTIONS,logbufs=8,logbsize=256k,allocsize=64m"
fi
mount -o "$MOUNT_OPTIONS" "$DEVICE" "$MOUNT_DIR"
chmod 0777 "$MOUNT_DIR"
UUID=$(blkid -s UUID -o value "$DEVICE")
grep -q "$UUID" /etc/fstab || echo "UUID=$UUID $MOUNT_DIR $FS_TYPE $MOUNT_OPTIONS 0 0" >> /etc/fstab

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

cat <<EOF >/etc/sysctl.d/99-brainstore.conf
vm.max_map_count=1048576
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

cat <<EOF >/etc/sysctl.d/90-udp-buffers.conf
net.core.rmem_default=4194304
net.core.rmem_max=8388608
net.core.netdev_max_backlog=5000
EOF
sysctl --system

TOTAL_MEMORY_MIB=$(( $(awk '/MemTotal/ {print int($2 / 1024)}' /proc/meminfo) ))
ECS_RESERVED_MEMORY_MIB=$(( TOTAL_MEMORY_MIB / 20 ))
if [ "$ECS_RESERVED_MEMORY_MIB" -lt 256 ]; then
  ECS_RESERVED_MEMORY_MIB=256
fi

cat <<EOF >> /etc/ecs/ecs.config
ECS_CLUSTER=${cluster_name}
ECS_INSTANCE_ATTRIBUTES=${instance_attributes}
ECS_RESERVED_MEMORY=$ECS_RESERVED_MEMORY_MIB
ECS_ENABLE_TASK_IAM_ROLE_NETWORK_HOST=true
EOF

${backlog_agent}systemctl enable ecs
systemctl start ecs --no-block
