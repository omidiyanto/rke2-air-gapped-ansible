#!/bin/bash
K8S_VERSION=v1.35.3
RKE2_RELEASE=rke2r1
FOLDER_NAME=${K8S_VERSION}+${RKE2_RELEASE}
mkdir -p ${FOLDER_NAME}
curl -L -o  ${FOLDER_NAME}/rke2-images.linux-amd64.tar.zst https://github.com/rancher/rke2/releases/download/${K8S_VERSION}%2B${RKE2_RELEASE}/rke2-images.linux-amd64.tar.zst
curl -L -o  ${FOLDER_NAME}/rke2.linux-amd64.tar.gz https://github.com/rancher/rke2/releases/download/${K8S_VERSION}%2B${RKE2_RELEASE}/rke2.linux-amd64.tar.gz
curl -L -o  ${FOLDER_NAME}/sha256sum-amd64.txt https://github.com/rancher/rke2/releases/download/${K8S_VERSION}%2B${RKE2_RELEASE}/sha256sum-amd64.txt
curl -L -o  ${FOLDER_NAME}/rke2-images-cilium.linux-amd64.tar.zst https://github.com/rancher/rke2/releases/download/${K8S_VERSION}%2B${RKE2_RELEASE}/rke2-images-cilium.linux-amd64.tar.zst
curl -L -o  ${FOLDER_NAME}/rke2-images-cilium.linux-amd64.txt https://github.com/rancher/rke2/releases/download/${K8S_VERSION}%2B${RKE2_RELEASE}/rke2-images-cilium.linux-amd64.txt
curl -sfL https://get.rke2.io --output install.sh