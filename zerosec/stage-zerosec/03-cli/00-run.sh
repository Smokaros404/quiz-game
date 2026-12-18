#!/bin/bash -e
# The zerosec operator CLI.
install -m 755 files/zerosec "${ROOTFS_DIR}/usr/local/bin/zerosec"
install -m 755 files/zerosec-update "${ROOTFS_DIR}/usr/local/sbin/zerosec-update"
