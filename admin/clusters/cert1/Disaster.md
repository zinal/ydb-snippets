# Сценарий замены диска на диск меньшего размера

Хост: `ydb-4.ru-central1.internal`
Диск: `4-1000`
Устройство: `/dev/disk/by-partlabel/ydb_disk_02`

## 0. Подготовка

```bash
ydb --profile-file ~/empty --ca-file ../CA/ca.crt \
  -e grpcs://ydb-1.ru-central1.internal:2135 -d /fstek1 --user root \
  auth get-token -f >ydbtoken

alias dstool="ydb-dstool --ca-file ../CA/ca.crt --token-file ydbtoken -e grpcs://ydb-1.ru-central1.internal:2135"
dstool pdisk list
```

## 1. Форматирование устройства

```bash
sudo parted /dev/vdd mklabel gpt -s
sudo parted -a optimal /dev/vdd mkpart primary '0%' '100%'
```

## 2. Остановка PDisk

```
dstool pdisk stop --node-id 4 --pdisk-id 1000
```

## 3. Замена на диск меньшего размера

```bash
ls -l /dev/disk/by-partlabel/
sudo -n sgdisk -c '1:test' /dev/vdc
sudo -n sgdisk -c '1:ydb_disk_02' /dev/vdd
ls -l /dev/disk/by-partlabel/
sudo /opt/ydb/bin/ydbd admin bs disk obliterate /dev/disk/by-partlabel/ydb_disk_02
```

## 4. Запуск PDisk

```bash
dstool pdisk restart --node-id 4 --pdisk-id 1000
```

## 5. Ожидание схождения репликации

Смотрим по UI.

## 6. Остановка PDisk

```bash
dstool pdisk stop --node-id 4 --pdisk-id 1000
```

## 7. Замена на диск штатного размера

```bash
ls -l /dev/disk/by-partlabel/
sudo -n sgdisk -c '1:test2' /dev/vdd
sudo -n sgdisk -c '1:ydb_disk_02' /dev/vdc
ls -l /dev/disk/by-partlabel/
sudo /opt/ydb/bin/ydbd admin bs disk obliterate /dev/disk/by-partlabel/ydb_disk_02
```

## 8. Запуск PDisk

```bash
dstool pdisk restart --node-id 4 --pdisk-id 1000
```

## 9. Ожидание схождения репликации

Смотрим по UI.