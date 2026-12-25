# Cluster installation commands

## Preparation

Basic directories:

```bash
mkdir -pv Installer/fstek1/binaries
mkdir -pv Installer/fstek1/CA
mkdir -pv Installer/fstek1/deploy
```

Python dependencies:

```bash
cd Installer
python3 -m venv venv
. ./venv/bin/activate
pip3 install -U pip
pip3 install 'ydb[yc]'
pip3 install "ansible-core>=2.11,<2.19"
```

Hosts file:

```bash
for x in `seq 1 12`; do ssh yc-user@ydb-${x}.ru-central1.internal hostname -f; done
ssh yc-user@ydb-db1-1.ru-central1.internal hostname -f

rm -f inv-all
for x in `seq 1 12`; do echo "ydb-${x}.ru-central1.internal ansible_user=yc-user" >>inv-all; done
echo "ydb-db1-1.ru-central1.internal ansible_user=yc-user" >>inv-all
```

## Certificates

### CA and admin key

```bash
cd ~/Installer/CA

openssl genrsa -out ca.key 4096
openssl req -x509 -new -key ca.key -sha256 -days 1825 \
  -subj "/C=RU/O=YDB/OU=ClusterCA/CN=YDB Cluster Root CA" \
  -addext "basicConstraints=critical,CA:TRUE" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" -out ca.crt
chmod 0600 ca.key && chmod 0644 ca.pem

openssl genrsa -out adminKey.key 2048
openssl req -x509 -new -key adminKey.key -sha256 -days 3650 \
  -subj "/C=RU/O=YDB/OU=ClusterAdmin/CN=Config Signer" \
  -addext "basicConstraints=critical,CA:TRUE" -out adminCert.pem
chmod 0600 adminKey.key && chmod 0644 adminCert.pem
```

### gen-node.sh

```bash
#! /bin/bash

NODE="$1"
if [ -z "${NODE}" ]; then
  echo "USAGE: $0 nodename.domain.ru"
  exit 1
fi

mkdir -pv nodes/${NODE}
openssl genrsa -out nodes/${NODE}/node.key 2048
openssl req -new -key nodes/${NODE}/node.key -subj "/C=RU/O=YDB/OU=Nodes/CN=${NODE}" -out nodes/${NODE}/node.csr
printf 'subjectAltName=DNS:'${NODE}',IP:127.0.0.1\nextendedKeyUsage=serverAuth,clientAuth\nkeyUsage=digitalSignature,keyEncipherment\nbasicConstraints=CA:FALSE\n' > nodes/${NODE}/node.ext
openssl x509 -req -in nodes/${NODE}/node.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 3650 -sha256 -extfile nodes/${NODE}/node.ext -out nodes/${NODE}/node.crt
cat nodes/${NODE}/node.crt nodes/${NODE}/node.key > nodes/${NODE}/web.pem
```

### Node keys and certs

```bash
for x in `seq 1 12`; do ./gen-node.sh ydb-${x}.ru-central1.internal; done
./gen-node.sh ydb-db1-1.ru-central1.internal
```

## Host preparation

```bash
ansible-console -i inv-all -f 50
```

```text
sudo apt-get update
sudo apt-get full-upgrade -y
sudo apt-get install -y mc jq logrotate lsof libaio1t64 wget

sudo groupadd ydb
sudo useradd ydb -g ydb
sudo usermod -aG disk ydb

sudo parted /dev/vdb mklabel gpt -s
sudo parted /dev/vdc mklabel gpt -s
sudo parted /dev/vdd mklabel gpt -s

sudo parted -a optimal /dev/vdb mkpart primary '0%' '100%'
sudo parted -a optimal /dev/vdc mkpart primary '0%' '100%'
sudo parted -a optimal /dev/vdd mkpart primary '0%' '100%'

sudo parted /dev/vdb name 1 ydb_disk_01
sudo parted /dev/vdc name 1 ydb_disk_02
sudo parted /dev/vdd name 1 ydb_disk_03

sudo partprobe
sudo ls -l /dev/disk/by-partlabel
```

## Signing configuration

Signing:

```bash
# sed -i '$d' config.yaml
openssl cms -sign -binary -in config1.yaml -signer ../CA/adminCert.pem -inkey ../CA/adminKey.key -outform DER -nodetach -out config1.cms
openssl base64 -A -in config1.cms -out config1.cms.b64
printf '# signature %s\n' "$(cat config1.cms.b64)" >> config1.yaml
```

Verification:

```bash
openssl cms -verify -binary -inform DER -in config1.cms -CAfile ../CA/adminCert.pem -out extracted.yaml
head -n -1 config.yaml | diff - extracted.yaml && echo "SIGNATURE OK"
```

## Deploying files

```text
become yes

sudo mkdir -pv /etc/ssl/certs/ydb
copy src=../CA/adminCert.pem dest=/etc/ssl/certs/ydb/admin.pem owner=root group=root mode=0644

sudo mkdir -pv /opt/ydb/cfg
sudo mkdir -pv /opt/ydb/versions/26.2.1.ent.9_cert

unarchive src=../../binaries/ydbd-certified-stable-26-2-1-ent-9-stable-linux-amd64.tar.xz dest=/opt/ydb/versions/26.2.1.ent.9_cert extra_opts=--strip-components=1
sudo ln -s /opt/ydb/versions/26.2.1.ent.9_cert/bin /opt/ydb/bin
sudo chown -R root:bin /opt/ydb

copy src=config1.yaml dest=/opt/ydb/cfg/config.yaml owner=root group=ydb mode=0640

file path=/opt/ydb/certs state=directory owner=ydb group=ydb mode=0755
copy src="../CA/nodes/{{ inventory_hostname }}/node.crt" dest=/opt/ydb/certs/node.crt owner=ydb group=ydb mode=0644
copy src="../CA/nodes/{{ inventory_hostname }}/node.key" dest=/opt/ydb/certs/node.key owner=ydb group=ydb mode=0600
copy src="../CA/nodes/{{ inventory_hostname }}/web.pem" dest=/opt/ydb/certs/web.pem owner=ydb group=ydb mode=0600
copy src=../CA/ca.crt dest=/opt/ydb/certs/ca.crt owner=ydb group=ydb mode=0644

copy src=ydbd-storage.service dest=/etc/systemd/system/ydbd-storage.service owner=root group=bin mode=0644
sudo systemctl daemon-reload

sudo /opt/ydb/bin/ydbd admin bs disk obliterate /dev/disk/by-partlabel/ydb_disk_01
sudo /opt/ydb/bin/ydbd admin bs disk obliterate /dev/disk/by-partlabel/ydb_disk_02
sudo /opt/ydb/bin/ydbd admin bs disk obliterate /dev/disk/by-partlabel/ydb_disk_03

sudo systemctl enable ydbd-storage.service
sudo systemctl start ydbd-storage.service
# sudo systemctl stop ydbd-storage.service

copy src=ydbd-db1-a.service dest=/etc/systemd/system/ydbd-db1-a.service owner=root group=bin mode=0644
sudo systemctl daemon-reload

sudo systemctl enable ydbd-db1-a.service
sudo systemctl start ydbd-db1-a.service
# sudo systemctl stop ydbd-db1-a.service
```

## Initialize storage

```bash
ydbd --ca-file ../CA/ca.crt --client-cert-file ../CA/admin-client.crt --client-cert-key-file ../CA/admin-client.key \
    -s grpcs://ydb-1.ru-central1.internal:2135 \
    admin blobstorage config init --yaml-file config1.yaml
```

Set root password

```bash
touch ~/empty

ydb --profile-file ~/empty --ca-file ../CA/ca.crt \
  --client-cert-file ../CA/admin-client.crt \
  --client-cert-key-file ../CA/admin-client.key \
  -e grpcs://ydb-1.ru-central1.internal:2135 -d /fstek1

YQL> ALTER USER root PASSWORD "P@$$w0rd+";
YQL> ALTER USER root LOGIN ;
```

Grant cert-admin cluster-wide permissions

```bash
ydb --ca-file ../CA/ca.crt -e grpcs://ydb-1.ru-central1.internal:2135 -d /fstek1 --user root

YQL> GRANT ALL ON `/fstek1` TO `clusteradmins@cert`;
```

## Disk activation

```bash
ydb --profile-file ~/empty --ca-file ../CA/ca.crt \
  -e grpcs://ydb-1.ru-central1.internal:2135 -d /fstek1 --user root \
  auth get-token -f >ydbtoken

alias dstool="ydb-dstool --ca-file ../CA/ca.crt --token-file ydbtoken -e grpcs://ydb-1.ru-central1.internal:2135"
dstool pdisk list

dstool cluster balance
```


## Create database

```bash
ydbd --ca-file ../CA/ca.crt \
    --client-cert-file ../CA/admin-client.crt \
    --client-cert-key-file ../CA/admin-client.key \
    -s grpcs://ydb-1.ru-central1.internal:2135 \
    admin database '/fstek1/db1' create ssd:7

ydb --ca-file ../CA/ca.crt \
  --client-cert-file ../CA/admin-client.crt \
  --client-cert-key-file ../CA/admin-client.key \
  -e grpcs://ydb-1.ru-central1.internal:2135 -d /fstek1 \
  admin config replace -f dynconf1.yaml
```

## Log collection

```bash
mkdir -p logs/storage

for i in $(seq 1 12); do
  h="ydb-${i}.ru-central1.internal"
  echo "=== $h ==="
  ssh -o BatchMode=yes "yc-user@${h}" \
    "sudo journalctl -u ydbd-storage --since '2 hours ago' --no-pager -o short-iso" \
    > "logs/storage/${h}.journal.log"
  ssh -o BatchMode=yes "yc-user@${h}" \
    "sudo systemctl status ydbd-storage --no-pager -l" \
    > "logs/storage/${h}.status.txt"
done

tar cf - logs/storage | xz -v >logs-storage-0.tar.xz
rm -rf logs
# https://storage.yandexcloud.net/
s3cmd put logs-storage-0.tar.xz s3://yc-data-tools-1/temp/2026-12-25/logs-storage-0.tar.xz
```

## Test data

```sql
CREATE USER test1 PASSWORD "P@$$w0rd+";
GRANT ALL ON `/fstek1/db1` TO test1;
```

```bash
ydb workload tpcc -p tpcc100 init -w 100
ydb workload tpcc -p tpcc100 import -w 100
```