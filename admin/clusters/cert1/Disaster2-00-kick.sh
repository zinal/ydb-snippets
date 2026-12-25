#! /bin/bash

sudo systemctl stop ydbd-storage.service
sudo systemctl status ydbd-storage.service
sudo /opt/ydb/bin/ydbd admin bs disk obliterate /dev/disk/by-partlabel/ydb_disk_02
sudo /opt/ydb/bin/ydbd admin bs disk obliterate /dev/disk/by-partlabel/ydb_disk_01
sudo /opt/ydb/bin/ydbd admin bs disk obliterate /dev/disk/by-partlabel/ydb_disk_new
sudo systemctl start ydbd-storage.service
