#!/bin/bash

echo "===== Available Disks ====="
lsblk

echo
read -p "Did you find the disk you expected? (yes/no): " REPLY

if [ "$REPLY" == "no" ]; then
    echo "🔄 Disk not detected — running rescan..."
    for host in /sys/class/scsi_host/host*; do
        echo "- - -" > "$host/scan"
    done
    echo "Rescan completed."
    echo
    echo "===== Available Disks (After Rescan) ====="
    lsblk 
fi

echo
read -p "Enter disk name you want to select (example: sdb): " DISK
if ! lsblk | grep -qw "$DISK"; then
    echo "❌ Invalid disk name!"
    exit 1
fi
DISK="/dev/$DISK"
echo "✔ Selected Disk: $DISK"

echo
echo "🔍 Checking if PV already exists on $DISK..."
if pvs | grep -qw "$DISK"; then
    echo "✔ PV already exists on $DISK — skipping pvcreate"
else
    echo "Creating PV..."
    pvcreate "$DISK" || { echo "❌ pvcreate failed"; exit 1; }
fi

echo
echo "===== Available PVs ====="
pvs

# Correct check if PV belongs to any VG
EXISTING_VG=$(pvs --noheadings -o vg_name "$DISK" | tr -d ' ')

if [[ -n "$EXISTING_VG" ]]; then
    echo "✔ PV $DISK already belongs to VG: $EXISTING_VG"
    VG="$EXISTING_VG"
    SKIP_VG_MENU=1
else
    echo "ℹ PV does NOT belong to any VG — VG selection required"
    SKIP_VG_MENU=0
fi
if [ "$SKIP_VG_MENU" -eq 0 ]; then
    echo
    echo "===== Select VG Option ====="
    echo "1) New VG create"
    echo "2) Extend existing VG"
    read -p "Choose option (1/2): " ACTION

    if [ "$ACTION" == "1" ]; then
        read -p "Enter new VG name to create: " VG
        vgcreate "$VG" "$DISK" || { echo "❌ vgcreate failed"; exit 1; }

    elif [ "$ACTION" == "2" ]; then
        read -p "Enter existing VG name to extend: " VG

        # Prevent extending if disk is already assigned
        if [ "$VG" == "$EXISTING_VG" ]; then
            echo "✔ PV already part of $VG — skipping vgextend"
        else
            vgextend "$VG" "$DISK" || { echo "❌ vgextend failed"; exit 1; }
        fi
    else
        echo "❌ Invalid choice"
        exit 1
    fi
fi

echo "✔ VG Step Completed — Current VG = $VG"
# ---------------- NEXT STEP: LV Operations ----------------
echo
echo "===== Available LVs VGs ====="
lvs
vgs
echo
echo "===== LV Operation Options ====="
echo "1) Create new LV"
echo "2) Extend existing LV"
read -p "Select LV operation (1/2): " LV_OPT

# ---------------- LV CREATE ----------------
if [ "$LV_OPT" == "1" ]; then
    echo "===== Creating New LV ====="
    read -p "Enter LV name: " LVNAME

    echo "Do you want to allocate 100% FREE space? (yes/no): "
    read FULL_ALLOC

    if [[ "$FULL_ALLOC" == "yes" ]]; then
        lvcreate -l 100%FREE -n "$LVNAME" "$VG" || { echo "❌ lvcreate failed"; exit 1; }
    else
        read -p "Enter LV size (example: 50G): " LVSIZE
        lvcreate -L "$LVSIZE" -n "$LVNAME" "$VG" || { echo "❌ lvcreate failed"; exit 1; }
    fi

    LV="/dev/$VG/$LVNAME"

    echo "Formatting LV..."
    mkfs.xfs "$LV"

    read -p "Enter mountpoint directory (example: /data): " MNT
    mkdir -p "$MNT"
    mount "$LV" "$MNT"

    # Backup fstab before edit
    cp /etc/fstab /etc/fstab.backup_$(date +%F_%H%M)

    # Detect filesystem
    blkid "$LV" | grep ext4 >/dev/null 2>&1 && fstype="ext4" || fstype="xfs"
    echo "$LV $MNT $fstype defaults 0 0" >> /etc/fstab

    echo "🔥 LV Created, Formatted & Mounted Successfully at $MNT 🔥"

# ---------------- LV EXTEND ----------------
elif [ "$LV_OPT" == "2" ]; then
    echo "===== Available Logical Volumes ====="
    lvs
    read -p "Enter LV path to extend (example: /dev/vgname/lvname): " LV

    if ! lvdisplay "$LV" >/dev/null 2>&1; then
        echo "❌ Invalid LV path!"
        exit 1
    fi

    echo "Do you want to extend LV using 100% FREE space? (yes/no): "
    read FULL_EXT
    if [[ "$FULL_EXT" == "yes" ]]; then
        lvextend -l +100%FREE "$LV" || { echo "❌ lvextend failed"; exit 1; }
    else
        read -p "Enter size to extend (example: 20G): " SIZE
        lvextend -L +"$SIZE" "$LV" || { echo "❌ lvextend failed"; exit 1; }
    fi

    echo "🔁 Resizing filesystem..."
    blkid "$LV" | grep ext4 >/dev/null 2>&1 && resize2fs "$LV" || xfs_growfs "$(mount | grep $LV | awk '{print $3}')"
    echo "🔥 LV Extended & Filesystem Resized Successfully 🔥"

else
    echo "❌ Invalid choice"
    exit 1
fi

echo
df -hTP
echo
cat /etc/fstab
echo
echo "🎉 All Operations Completed Successfully 🎉"
