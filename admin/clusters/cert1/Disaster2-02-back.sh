#! /bin/bash

sudo systemctl stop ydbd-storage.service
sudo systemctl status ydbd-storage.service

sudo sgdisk -c '1:ydb_disk_new' /dev/vdd
sudo partx -u /dev/vdd
udevadm settle --timeout=10

sudo sgdisk -c '1:ydb_disk_02' /dev/vdc
sudo partx -u /dev/vdc
udevadm settle --timeout=10

readlink -e /dev/disk/by-partlabel/ydb_disk_02

sudo /opt/ydb/bin/ydbd admin blobstorage disk obliterate /dev/disk/by-partlabel/ydb_disk_02

sudo systemctl start ydbd-storage.service
sudo systemctl show ydbd-storage.service -p ActiveState -p MainPID -p NRestarts
